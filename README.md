# ZXHN-F6610T OpenWrt Adaptation

OpenWrt (`main` SNAPSHOT + PR #25469, Linux `6.18.60` / `sanechips` target) adaptation for the **ZTE ZXHN F6610T** (Sanechips `ZX279128S`, 512 MiB RAM, 256 MiB SPI-NAND, MT7916AN DBDC Wi-Fi 6, 4x GbE, USB 3.0), featuring `luci-theme-material`, automatic factory MAC & Wi-Fi (WPA3-SAE Strong) provisioning from `/wlan/paramtag`, and bidirectional lossless dual-boot flashing.

## Directory Structure

- `docs/github-repos.md` — GitHub API manifest of `openwrt` org and ZXHN-F6610T / ZX279128S related repos
- `docs/stock-firmware-analysis.md` — REA binary audit of stock U-Boot (`0x47f00000`), MTD layout, U-Boot env (`0x280000`, `0x1f000`), and Wi-Fi caldata
- `docs/building.md` — Complete OpenWrt build guide (macOS/Linux Podman setup, source fetching, full & incremental builds, output artifacts)
- `docs/flashing-and-recovery.md` — Complete end-to-end flashing, initialization, and bidirectional lossless recovery guide
- `overlay/` — OpenWrt target overlay (`zx279128s-zte-zxhn-f6610t.dts`, `Makefile.f6610t`, `platform.sh`, `02_network` factory MAC, `11-mt76-caldata`, `f6610t-wifi-load` IRQ affinity + paramtag WPA3-SAE provisioning, `f6610t-userdata-init`, `f6610t-switch-stock`)
- `seed/f6610t.config` — OpenWrt `.config` seed (`CONFIG_SOFT_FLOAT=y`, `luci-theme-material`, `uboot-envtools`, `kmod-mt7915e`, `kmod-usb3`)
- `flash-scripts/` — Bidirectional lossless flashing scripts (`stock-to-openwrt.sh`, `openwrt-to-stock.sh`, `uboot-commands.txt`)
- `podman/Containerfile` & `scripts/` — Fedora Podman OpenWrt build environment (`fetch-sources.sh`, `apply.sh`, `podman-build.sh`)
- `tests/verify_f6610t.py` — Automated verification suite (7/7 checks: DTS partition alignment, U-Boot env CRC32, FIT `.itb` headers/load addresses, `kernel.config`, static `fw_setenv`, PCIe/IRQ/paramtag WPA3-SAE provisioning, and flashing scripts)

## Quick Start

```bash
# 1. Fetch upstream sources & build firmware via Fedora Podman (see docs/building.md)
./scripts/fetch-sources.sh
./scripts/podman-build.sh

# 2. Run all verification tests (7/7)
python3 tests/verify_f6610t.py -v

# 3. Flash Stock -> OpenWrt (zero-invasive, upper 124 MiB plugin_data; see docs/flashing-and-recovery.md)
./flash-scripts/stock-to-openwrt.sh \
  --kernel out/openwrt-f6610t-kernel.itb \
  --ubi out/openwrt-f6610t-ubi.img \
  --fw-setenv out/fw_setenv

# 4. Revert OpenWrt -> Stock (lossless)
./flash-scripts/openwrt-to-stock.sh
```
