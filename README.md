# ZXHN-F6610T OpenWrt Adaptation

OpenWrt (`main` SNAPSHOT + PR #25469, Linux `6.18.60` / `sanechips` target) adaptation for the **ZTE ZXHN F6610T** (Sanechips `ZX279128S`, 512 MiB RAM, 256 MiB SPI-NAND, MT7916AN DBDC Wi-Fi 6, 4× GbE, USB 3.0), featuring `luci-theme-material`, automatic factory MAC & Wi-Fi (WPA3-SAE Strong) provisioning from `/wlan/paramtag`, and bidirectional lossless dual-boot flashing.

## Hardware & Feature Status

| Feature | Status | Notes |
| :--- | :--- | :--- |
| **SoC / RAM / Flash** | Working | ZX279128S Dual Cortex-A9 (soft-float, no VFP/NEON), 512 MiB RAM, 256 MiB SPI-NAND |
| **4× Gigabit Ethernet** | Working | 3× LAN (`192.168.10.1/24`) + 1× WAN, factory MAC auto-loaded from `/wlan/paramtag`, HW flow offload + CPU1 IRQ affinity |
| **MT7916AN Wi-Fi 6 (2.4G + 5G)** | Working | Dual-PCIe (`pcie0` + `pcie1`), 192 KiB factory EEPROM, auto-provisioned label SSID/key in **WPA3-SAE (Strong)** mode |
| **USB 3.0 Host** | Working | `xhci-hcd` SuperSpeed (`usb@09100000`), `vfat` / `ext4` storage support |
| **Web UI & Storage** | Working | `luci-theme-material` (简体中文), persistent UBIFS `/overlay` + 92 MiB `owrt_userdata` (`f6610t-userdata-init`) |
| **Bidirectional Lossless Revert** | Working | Stock `mtd1..mtd9` strictly read-only; one-command revert via `f6610t-switch-stock` (verified bit-for-bit on hardware) |
| **GPON / Optical Module** | Not supported | Currently intended for use as a standalone Wi-Fi 6 router (optical PON driver not ported) |

## Directory Structure

- `docs/building.md` — Complete OpenWrt build guide (macOS/Linux Podman setup, source fetching, full & incremental builds, output artifacts)
- `docs/flashing-and-recovery.md` — Complete end-to-end flashing, initialization, FAQ, and bidirectional lossless recovery guide
- `docs/stock-firmware-analysis.md` — REA binary audit of stock U-Boot (`0x47f00000`), MTD layout, U-Boot env (`0x280000`, `0x1f000`), PCIe GPIOs, and Wi-Fi caldata
- `docs/github-repos.md` — Reference manifest of ZXHN-F6610T / ZX279128S related repos and `openwrt` org repos
- `overlay/` — OpenWrt target overlay (`zx279128s-zte-zxhn-f6610t.dts`, `Makefile.f6610t`, `platform.sh`, `02_network`, `11-mt76-caldata`, `f6610t-wifi-load`, `99_f6610t_defaults`, `79_f6610t_userdata`, `f6610t-userdata-init`, `f6610t-switch-stock`)
- `seed/f6610t.config` — OpenWrt `.config` seed (`CONFIG_SOFT_FLOAT=y`, `luci-theme-material`, `uboot-envtools`, `kmod-mt7915e`, `kmod-usb3`)
- `flash-scripts/` — Bidirectional lossless flashing scripts (`stock-to-openwrt.sh`, `openwrt-to-stock.sh`, `uboot-commands.txt`)
- `.github/workflows/build-release.yml` — GitHub Actions CI (`ubuntu-24.04` + Fedora container from `podman/Containerfile`), date-tag & manual `workflow_dispatch` triggers, automatic Latest Release publishing
- `podman/Containerfile` & `scripts/` — Fedora Podman OpenWrt build environment (`fetch-sources.sh`, `apply.sh`, `podman-build.sh`)
- `tests/verify_f6610t.py` — Automated verification suite (8/8 checks: DTS partition alignment, U-Boot env CRC32, FIT `.itb` headers/load addresses, `kernel.config`, static `fw_setenv`, PCIe/IRQ/paramtag WPA3-SAE provisioning, flashing scripts, and GitHub Actions workflow)

## Quick Start

### On Host (Build & Verify)
```bash
# 1. Fetch upstream sources & build firmware via Fedora Podman (see docs/building.md)
./scripts/fetch-sources.sh
./scripts/podman-build.sh

# 2. Run all verification tests (7/7)
python3 tests/verify_f6610t.py -v
```

### On ZXHN-F6610T (Flash & Revert)
```sh
# 3. Stock -> OpenWrt (run in stock Telnet /tmp/; see docs/flashing-and-recovery.md)
/tmp/stock-to-openwrt.sh \
  --kernel /tmp/openwrt-f6610t-kernel.itb \
  --ubi /tmp/openwrt-f6610t-ubi.img \
  --fw-setenv /tmp/fw_setenv

# 4. OpenWrt -> Stock (run in OpenWrt SSH, lossless revert)
f6610t-switch-stock
```
