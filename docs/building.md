# ZXHN-F6610T OpenWrt 构建指南

本仓库采用 **Fedora Podman 容器** 在区分大小写的 Linux 卷中构建 OpenWrt（`main` SNAPSHOT + PR #25469 `sanechips` 目标，Linux `6.18.60`，软浮点 `arm_cortex-a9_musl_eabi`），兼容 macOS 与 Linux 宿主机。

---

## 1. 环境准备

### 宿主机依赖
- **Podman**（macOS 可通过 `brew install podman` 安装）
- **Git**、**Python 3**（用于运行自动化测试）
- **磁盘空间**：完整首次编译约需 **25–30 GiB** 空间。

### macOS Podman 虚拟机扩容（重要）
macOS 默认 Podman 虚拟机磁盘仅 40 GiB，首次编译 OpenWrt 容易空间不足，建议初始化时分配 **80 GiB** 磁盘与足够内存：

```bash
podman machine init --cpus 4 --memory 8192 --disk-size 80
podman machine start
```

> 若已有 `podman-machine-default`，可先 `podman machine stop && podman machine set --disk-size 80 && podman machine start`，并在虚拟机内执行 `podman machine ssh sudo xfs_growfs /var` 生效。

---

## 2. 拉取上游源码

仓库不含体积庞大的上游源码树，执行脚本一键浅克隆所需上游仓库到 `repo/`：

```bash
./scripts/fetch-sources.sh
```

脚本会拉取：
1. `repo/openwrt`：`openwrt/openwrt` + PR #25469（`sanechips` 目标，Linux `6.18.60`）
2. `repo/zte-e2631-openwrt`：`Zlion-Y/zte-e2631-openwrt`（ZX279128S SoC / JFFS2 / MT76 辅助补丁）

> `./scripts/podman-build.sh` 也会在检测到 `repo/` 缺失时自动调用 `scripts/fetch-sources.sh`。

---

## 3. 完整构建固件

```bash
./scripts/podman-build.sh
```

### 可选环境变量
| 变量 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `JOBS` | 宿主机 CPU 核数 | `make -j` 并发数 |
| `OPENWRT_DL_DIR` | 空 | 挂载已有 OpenWrt `dl/` 源码缓存目录到容器 `/dl`，大幅加速首次构建 |
| `CONTAINER_NAME` | `f6610t-builder` | Podman 构建容器名称 |

示例（复用本地 `dl/` 缓存并指定 8 核）：
```bash
OPENWRT_DL_DIR=/path/to/openwrt-dl JOBS=8 ./scripts/podman-build.sh
```

### 构建流程说明
1. 创建/启动 Fedora 容器 `f6610t-builder` 及独立区分大小写卷 `f6610t-openwrt-build`（挂载至 `/build`），自动安装 [podman/Containerfile](../podman/Containerfile) 中列出的全部编译依赖。
2. 同步 `repo/openwrt` 至 `/build/openwrt` 并写入 `version`（供 `apk mkpkg` 生成合法版本号）。
3. 执行 [scripts/apply.sh](../scripts/apply.sh)：
   - 合入 ZX279128S SoC 与 `mt76` 辅助补丁；
   - 移除 `mt7915e` 的 `AutoProbe`（由 `START=95` 的 `f6610t-wifi-load` 在校准文件就绪后安全加载）；
   - 覆写 `overlay/`（DTS、Image Makefile、`02_network`、`11-mt76-caldata`、`f6610t-wifi-load`、`99_f6610t_defaults`、`79_f6610t_userdata`、`platform.sh`、`f6610t-userdata-init`、`f6610t-switch-stock`）；
   - 关闭 `VFP/VFPv3/NEON`、强制编入 `CONFIG_CMDLINE`、开启 GPIO 按键与看门狗诊断，并应用 `seed/f6610t.config`。
4. 更新并安装 `feeds`，执行 `make defconfig && make -j$JOBS`。
5. 导出全部镜像与全静态软浮点工具至 `out/`，并生成 `out/SHA256SUMS.txt`。

---

## 4. 快速增量编译（仅修改 DTS / `base-files`）

首次完整编译耗时约 35–50 分钟；后续若仅修改 `overlay/` 下的 DTS 或脚本，无需重跑完整构建，在容器内增量编译仅需 **20–30 秒**：

```bash
# 1. 同步修改后的文件到容器（示例：同步整个 overlay）
podman cp overlay/. f6610t-builder:/build/openwrt/

# 2. 增量重新打包 rootfs、DTB、FIT 与 sysupgrade 镜像
podman exec f6610t-builder bash -lc '
  cd /build/openwrt
  make package/base-files/compile package/install target/linux/install -j$(nproc)
'

# 3. 导出新生成的 sysupgrade.bin 与 initramfs.itb 至宿主机 out/
podman cp f6610t-builder:/build/openwrt/bin/targets/sanechips/generic/openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin out/
podman cp f6610t-builder:/build/openwrt/bin/targets/sanechips/generic/openwrt-sanechips-generic-zte_zxhn-f6610t-initramfs.itb out/
```

---

## 5. 构建产物与自动化校验

构建完成后，`out/` 目录下会生成：
- `openwrt-f6610t-kernel.itb` — 无签名 FIT 内核镜像（`zImage` + DTB，写入 `owrt_kernel`）
- `openwrt-f6610t-ubi.img` — UBI SquashFS 根文件系统（写入 `owrt_ubi`）
- `openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin` — OpenWrt 系统内升级包
- `openwrt-sanechips-generic-zte_zxhn-f6610t-initramfs.itb` — TFTP 零写入内存试跑镜像（加载地址 `0x48008000`）
- `fw_setenv`、`flash_erase`、`nandwrite` — 全静态软浮点 ARM ELF（无 `PT_INTERP`，兼容原厂 glibc 与 OpenWrt musl）
- `kernel.config`、`openwrt-sanechips-generic.manifest`、`SHA256SUMS.txt`

刷入设备前务必运行全套 7 项自动化校验：

```bash
python3 tests/verify_f6610t.py -v
```

---

## 6. GitHub Actions 自动构建与 Latest Release 发布

仓库内置 [.github/workflows/build-release.yml](../.github/workflows/build-release.yml)，在 `ubuntu-24.04` Runner 上清理冗余磁盘后，直接使用与本地完全一致的 [podman/Containerfile](../podman/Containerfile)（Fedora 容器）构建固件、运行自动化校验，并将全套产物发布至 GitHub **Latest Release**：

- **日期 Tag 自动触发**：推送形如 `v2026.12.06`、`2026.12.06` 或 `2026-12-06` 的 Tag 自动构建并发布为 Latest Release：
  ```bash
  git tag v2026.12.06 && git push origin v2026.12.06
  ```
- **手动触发（`workflow_dispatch`）**：在 GitHub 仓库 **Actions → Build and Release ZXHN-F6610T OpenWrt → Run workflow** 中触发，可自定义 `release_tag`（留空默认按北京时间生成 `vYYYY.MM.DD`）并选择是否发布至 Latest Release。

