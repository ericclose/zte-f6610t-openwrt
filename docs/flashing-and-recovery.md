# ZXHN-F6610T OpenWrt 刷入、初始化与双向无损恢复全流程

本方案将 OpenWrt（Linux `6.18.60` / `sanechips`）安装在 256 MiB 闪存的高 124 MiB 区域（原厂 `plugin_data`，`0x08300000..0x0ff00000`），**原厂低 131 MiB 完整双系统、U-Boot 与校准分区（`0x00000000..0x08300000`）全程只读保护、永不覆盖**。

```mermaid
flowchart TD
    A["1. 设备准备与全量备份<br/>恢复出厂 -> zteOnu 开临时 Telnet -> U 盘备份 mtd0..mtd13"] --> B["2. 固件构建与校验<br/>./scripts/podman-build.sh & verify_f6610t.py"]
    B --> C["3. 写入 OpenWrt 与双启动变量<br/>mtd11 写入 kernel.itb + ubi.img，mtd1 写入 bootcmd_owrt"]
    C --> D["4. 断电重启并切至 LAN 口 DHCP<br/>访问 192.168.10.1 (LuCI Material)"]
    D --> E["5. 自动初始化与持久化<br/>自动读取 paramtag MAC/Wi-Fi(WPA3-SAE) + f6610t-userdata-init"]
    E --> F["6. 日常升级与无损互切<br/>sysupgrade 升级 / f6610t-switch-stock 一键回原厂"]
```

---

## 1. 双向无损机制核对表

| 维度 | 实测结论 |
|---|---|
| 原厂 U-Boot 恢复入口 | `bootdelay=2`，2 秒倒计时按任意键进入 `=>` 命令行，无密码锁（REA `0x47f164c0` 证实） |
| 签名与启动兼容性 | `bootm` 不做 RSA 校验（`CONFIG_FIT_SIGNATURE` 未开启）；采用无签名 FIT 镜像（`.itb`）满足 `boot_prep_linux` FDT 非空要求，启动前 `mw.l 0x00800628 0` 关闭 TWD 看门狗 |
| 原厂分区只读保护 | OpenWrt DTS 中 `mtd1..mtd9`（`others`、`parameter_tags`、`wlan`、`usercfg`、`framework`、`framework1`、`dbus`、`kernel1`、`kernel2`）全部标记 `read-only` |
| U-Boot 环境变量 | OpenWrt `/dev/mtd0`（原厂 `/dev/mtd1`）偏移 `0x280000`、大小 `0x1f000`、扇区 `0x20000`（CRC32 已核验）；`out/fw_setenv` 为全静态软浮点 ELF，原厂与 OpenWrt 通用 |
| 出厂配置自动继承 | 启动时自动从只读 `wlan` 分区 `/paramtag` TLV 读取出厂 MAC（LAN=`base`，WAN=`base+1`）、MT7916AN `192 KiB` 校准数据及机身标签同款 2.4G/5G SSID 与密钥，默认以 **仅 WPA3-SAE（Strong，`ieee80211w=2`）** 启用 |
| OpenWrt 恢复模式 | 支持串口 `f` + 回车及物理 `restore` 键（`gpio3 14`）进入 Failsafe，且 Failsafe 模式下自动跳过挂载 `/overlay` |

---

## 2. 阶段一：设备准备与全量备份（推荐）

1. 对光猫执行**恢复出厂设置**，电脑网卡设置静态 IP `192.168.1.2/24` 连接光猫任意网口。
2. 使用 [Septrum101/zteOnu](https://github.com/Septrum101/zteOnu) 开启临时工厂 Telnet（不修改持久配置）：
   ```bash
   zteonu -i 192.168.1.1 --port 80 --iface en5 -u factorymode -p 'nE%jA@5b'
   ```
3. 插入 FAT32 U 盘后通过 Telnet 登录设备，使用内置 `mtd_debug read` 导出 `mtd0..mtd13` 至 U 盘并生成 `SHA256SUMS.txt` 妥善保存。

---

## 3. 阶段二：固件构建与自动化校验

```bash
# 在 Fedora Podman 容器中构建完整固件（含静态 flash_erase / nandwrite / fw_setenv）
./scripts/podman-build.sh

# 运行全套 7 项自动化校验
python3 tests/verify_f6610t.py -v
```

构建产物位于 `out/`：
- `out/openwrt-f6610t-kernel.itb`：无签名 FIT 内核镜像（刷入 `owrt_kernel`）
- `out/openwrt-f6610t-ubi.img`：UBI SquashFS 根文件系统（刷入 `owrt_ubi`）
- `out/openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin`：OpenWrt 系统内升级包
- `out/openwrt-sanechips-generic-zte_zxhn-f6610t-initramfs.itb`：TFTP 零写入内存试跑镜像
- `out/flash_erase`、`out/nandwrite`、`out/fw_setenv`：全静态软浮点 ARM ELF 工具

---

## 4. 阶段三：原厂 → OpenWrt（双向无损刷入）

### 方式 A：免拆机原厂 Telnet 刷入（已实机验证）

> [!NOTE]
> 原厂系统约束（实机确认）：
> - `/upgtempfile` 挂载为 `noexec`，所有二进制工具与脚本必须放在 **`/tmp/`** 下执行；
> - 原厂无 `dd` 与 `nandwrite`，且自带 `mtd_debug` 仅支持 `info/read`（不支持擦写），必须使用 `out/flash_erase` 与 `out/nandwrite -p`；
> - `nandwrite -p` 会自动按 `2048` 字节 NAND 页大小补齐写入；使用 `mtd_debug read` 回读校验 SHA-256 时，读取长度需按 `2048` 字节向上取整对齐；
> - 原厂屏蔽了 BusyBox `reboot` 命令，写完并校验环境变量后直接**断电重启**即可。

1. **上传文件至光猫 `/tmp/`**（可通过临时 HTTP/FTP 或 U 盘中转，若用 `flash-scripts/stock-to-openwrt.sh` 可直接传至设备执行）：
   ```sh
   chmod +x /tmp/stock-to-openwrt.sh /tmp/flash_erase /tmp/nandwrite /tmp/fw_setenv
   ln -sf /tmp/fw_setenv /tmp/fw_printenv
   ```
2. **卸载原厂 `plugin_data`（`mtd11`）并擦写 OpenWrt 分区**：
   ```sh
   umount /opt/upt/apps 2>/dev/null || true
   ubidetach -m 11 2>/dev/null || true
   /tmp/flash_erase /dev/mtd11 0 0
   /tmp/nandwrite -p -s 0x0 /dev/mtd11 /tmp/openwrt-f6610t-kernel.itb
   /tmp/nandwrite -p -s 0x800000 /dev/mtd11 /tmp/openwrt-f6610t-ubi.img
   ```
3. **回读校验（强烈建议）**：使用 `mtd_debug read /dev/mtd11 0x0 <kernel_padded_len> /tmp/rb_k` 与 `0x800000 <ubi_len> /tmp/rb_u` 对比 `sha256sum`，确保与源文件完全一致。
4. **写入并回读验证 U-Boot 双启动环境变量**：
   ```sh
   echo "/dev/mtd1 0x280000 0x1f000 0x20000 1" > /tmp/fw_env.config
   /tmp/fw_setenv -c /tmp/fw_env.config bootcmd_stock "zxboot"
   /tmp/fw_setenv -c /tmp/fw_env.config bootcmd_owrt "dcache off; mw.l 0x00800628 0; nand read 0x44000000 0x8300000 0x800000; bootm 0x44000000"
   /tmp/fw_setenv -c /tmp/fw_env.config bootcmd "run bootcmd_owrt"
   /tmp/fw_printenv -c /tmp/fw_env.config bootcmd bootcmd_stock bootcmd_owrt
   sync
   ```
5. **断电重启设备**：关闭电源开关或拔插电源，等待约 25–30 秒。

### 方式 B：U-Boot TFTP 刷入（带 3.3V TTL 串口）
完整命令见 [flash-scripts/uboot-commands.txt](../flash-scripts/uboot-commands.txt)，可先用 `initramfs.itb`（加载地址 `0x48008000`，避开 U-Boot 网卡 DMA 缓冲区 `0x41000000..0x41800000`）零写入内存试跑，再刷入闪存。

---

## 5. 阶段四：首次进入 OpenWrt 与初始化

1. **切换网口与 DHCP**：
   - 将网线插到 **LAN 口（`lan1` / `lan2` / `lan3`）**——注意 `wan` 口默认作为 DHCP 客户端并受防火墙拦截；
   - 电脑网卡改回 **自动获取 IP（DHCP）**，获取 `192.168.10.x` 网段地址。
2. **登录管理界面 / SSH**：
   - Web 界面：**http://192.168.10.1/**（默认 `luci-theme-material` 主题，简体中文，用户名 `root`，默认无密码）
   - SSH 登录：`ssh root@192.168.10.1`
3. **自动就绪的功能**：
   - 双频 Wi-Fi 6（MT7916AN `pcie0` + `pcie1`）已自动读取设备 `/wlan/paramtag` TLV 中的原厂标签 SSID 与密钥，并以 **仅 WPA3-SAE（Strong，`ieee80211w=2`）** 自动启用；
   - 以太网（`92000000.ethernet`）、IDM 与 `mt7915e` 中断自动绑定至 CPU1，硬件流表卸载（`flow_offloading_hw=1`）已开启。
4. **启用 92 MiB 持久化扩展分区（`owrt_userdata`）**（可选）：
   ```sh
   f6610t-userdata-init
   reboot
   ```

---

## 6. 阶段五：系统升级与一键无损切回原厂

### OpenWrt 系统内升级（`sysupgrade`）
在 LuCI **系统 → 备份与升级** 或 SSH 中刷入 `out/openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin`：
```sh
sysupgrade -n /tmp/openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin
```
`platform.sh` 仅更新 `owrt_kernel` 与 `owrt_ubi`，不触碰原厂分区与 `owrt_userdata`。

### OpenWrt → 原厂（一键无损回退）
- **OpenWrt SSH 内一键回退**（脚本会自动执行 `fw_setenv bootcmd "zxboot" && sync && reboot`）：
  ```sh
  f6610t-switch-stock
  # 或运行 flash-scripts/openwrt-to-stock.sh（含回读校验）
  ```
- **U-Boot 串口即时回退**：
  ```text
  setenv bootcmd 'zxboot'
  saveenv
  reset
  ```
- **实机无损回退前提已核验**：OpenWrt 下 `mtd1..mtd9` 内核标志均为 `flags=0x0`（只读不可写），实机回读 `mtd0`（`0..0x280000` U-Boot 主体）、`mtd1`（`others`）、`mtd2`（`parameter_tags`）、`mtd3`（`wlan`）与 `mtd8`（`kernel1` 头部）SHA-256 均与原厂 `stock/` 备份 100% 一致；`mtd0`（`flags=0x400`）可由 `fw_setenv` 正常切换 `bootcmd`。
- **回退后 `mtd11` 行为说明**：切回原厂首次启动时，原厂系统会自动将 `mtd11`（`plugin_data`）重新格式化并挂载为干净的原厂 `plugin_ubifs`（`/opt/upt/apps`）。因此如需日后再次切回 OpenWrt，需重新向 `mtd11` 写入 `kernel.itb` 与 `ubi.img` 后再设置 `bootcmd=run bootcmd_owrt`。
- **可选：恢复原厂 `plugin_data` 备份**：切回原厂系统后，如需恢复电信插件区，可使用备份的 `stock/mtd11-plugin_data.bin` 执行 `ubidetach -m 11 && ubiformat /dev/mtd11 -f stock/mtd11-plugin_data.bin`。

---

## 7. 常见问题（FAQ）

1. **刷入 OpenWrt 断电重启后，电脑拿不到 DHCP 或无法访问 `192.168.10.1`？**
   - 优先检查网线是否插在了 OpenWrt 映射为 **`wan`** 的网口上（`wan` 口默认作为 DHCP 客户端且防火墙拒绝入站）。将网线改插到另外 3 个 LAN 口（`lan1`–`lan3`）并将电脑网卡切回自动 DHCP，即可立刻获得 `192.168.10.x` 地址。
2. **切回原厂系统后，直接把 U-Boot `bootcmd` 改回 `run bootcmd_owrt` 为什么无法启动 OpenWrt？**
   - 原厂系统首次开机时，发现 `mtd11`（`plugin_data`）不含原厂 `plugin_ubifs` 卷，会自动将其重新格式化为干净的原厂 `plugin_ubifs`（清除之前写入的 OpenWrt 内核与 UBI）。如需再次使用 OpenWrt，按第 4 节重新向 `mtd11` 写入 `kernel.itb` 与 `ubi.img` 后再切换 `bootcmd` 即可。
