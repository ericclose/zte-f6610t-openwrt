# ZTE ZXHN-F6610T Stock Firmware Analysis

Analyzed from `stock/` flash dumps, runtime snapshots, and REA (`inspect_kernel_module`) + `binwalk` + `dtc` + `unsquashfs`.

## 1. Hardware & SoC Specifications

| Component | Observed Value | Source |
|---|---|---|
| SoC | Sanechips `ZX279128S` (Dual Cortex-A9, ARMv7, **no VFP/NEON**) | `stock/cpuinfo.txt`, `dtb_4_0xcd3c8.dts` |
| RAM | **512 MiB** (`0x40000000`, size `0x20000000`) | `stock/cmdline.txt` (`mem=512M`) |
| Flash | **256 MiB** SPI-NAND (`0x10000000`, erasesize `0x20000` / 128 KiB, LEB `126976` B) | `stock/proc-mtd.txt`, `stock/ubinfo.txt` |
| Stock Kernel | Linux `4.19.136` SMP (`4.19.136 SMP mod_unload ARMv7 p2v8`) | `stock/uname.txt`, REA `inspect_kernel_module` on `plat_128s.ko` |
| Bootloader | `U-Boot 2021.01 (May 11 2024 - 17:17:10 +0800)`, `vid=41` | `stock/mtd1-u-boot.bin`, `stock/cmdline.txt` |
| Wi-Fi | MediaTek **MT7916AN** (`pci:v000014C3d00007906` + `790A`) DBDC 2.4G + 5G Wi-Fi 6 | REA `inspect_kernel_module` on `mt7916.ko` |
| Wi-Fi EEPROM | `/wlan/caldata` (655360 B, magic `0x7916`) inside JFFS2 on `mtd4` (`wlan`) | `stock/mtd4-wlan.bin` |
| Ethernet | `ethernet@92000000` + `mdio@9a101000`, 4x integrated GbE PHYs (`0xa..0xd`) | `dtb_4_0xcd3c8.dts` |
| UART | `serial@94404000` (`ttyAMA0,115200n8`, PL011) | `stock/cmdline.txt`, `dtb_4_0xcd3c8.dts` |

## 2. Stock MTD Partition Table (`part@256`)

| Stock MTD | Offset | Size | Name | Notes |
|---|---|---|---|---|
| `mtd1` | `0x00000000` | `0x00300000` (3 MiB) | `u-boot` | U-Boot + 5 DTBs + env at **`0x280000`** (`0x1f000` bytes, CRC32 verified) |
| `mtd2` | `0x00300000` | `0x00200000` (2 MiB) | `others` | `BootImageNum=0x00000000,...` |
| `mtd3` | `0x00500000` | `0x00200000` (2 MiB) | `parameter tags` | JFFS2 at `+0x60000` |
| `mtd4` | `0x00700000` | `0x00200000` (2 MiB) | `wlan` | JFFS2 at `+0x60000` (`caldata` + `paramtag`) |
| `mtd5` | `0x00900000` | `0x00800000` (8 MiB) | `usercfg` | JFFS2 |
| `mtd6` | `0x01100000` | `0x01000000` (16 MiB) | `framework` | SquashFS (xz) |
| `mtd7` | `0x02100000` | `0x01000000` (16 MiB) | `framework1` | Backup framework |
| `mtd8` | `0x03100000` | `0x00600000` (6 MiB) | `dbus` | JFFS2 |
| `mtd9` | `0x03700000` | `0x02600000` (38 MiB) | `kernel1` | Kernel (`+0x0`, 4.125 MiB) + `rootfs1` (`+0x420000`, JFFS2) |
| `mtd10` | `0x05d00000` | `0x02600000` (38 MiB) | `kernel2` | Backup kernel2 + rootfs2 |
| `mtd11` | `0x08300000` | `0x07c00000` (124 MiB) | `plugin_data` | UBI/UBIFS (`plugin_ubifs`) — ideal zero-invasive OpenWrt region |

## 3. GPIO LEDs, Buttons & PCIe Control (from `dtb_4_0xcd3c8.dts` + REA `bspdriver.ko`)

- **LEDs**: `led_power` (`gpio0 6`), `led_phone1` (`gpio0 14`), `led_wan` (`gpio1 1`), `led_pon` (`gpio2 8`), `led_los` (`gpio2 9`), `led_lan0..3` (`gpio3 8..11`, `function-enumerator = <0..3>`).
- **MT7916AN Dual-PCIe (`pcie0` + `pcie1`)**: `gpio3 4` / `gpio3 6` are hardware `PCIE0/1_PERST#` (pinmux `0x9420000c` bits 14/1, verified via REA `bspdriver.ko:set_pcie0_reset`); board-level Wi-Fi reset/enable are **`gpio3 5` (`ACTIVE_LOW`)** and **`gpio3 7` (`ACTIVE_HIGH`)** (must NOT be claimed by `leds-gpio`).
- **Buttons**: `restore` (`gpio3 14`, active low), `wps` (`gpio0 0`, active low), `wlan` (`gpio3 13`, active low).
- **Factory `/wlan/paramtag` TLV** (696 B, 4-byte aligned records starting at `0x14`): `0x0886` (`0x102`) base MAC, `0x0400` 2.4G SSID, `0x0510` 2.4G key, `0x0404` 5G SSID, `0x0530` 5G key.

## 4. REA U-Boot 2021.01 Binary Audit (`0x47f00000`)

Disassembled `stock/mtd1-u-boot.bin` (U-Boot image at file offset `0x20800`, `CONFIG_SYS_TEXT_BASE = 0x47f00000`) via REA `execute_rizin_command`:

| Symbol / Address | Observed Behavior | Implication |
|---|---|---|
| `abortboot_normal` (`0x47f164c0`) | Reads `bootdelay=2`, polls `tstc()`, aborts on **any keypress** without password | UART (`115200 8N1`) always enters `=>` recovery CLI |
| `process_fdt_options` (`0x47f1e6b8`) | Reads `/config/bootsecure` from control FDT (absent → `0`) | Secure-boot CLI lock is disabled |
| `do_zxboot_kernel` (`0x47f05fb0`) | RSA check (`0x47f05690`) exists **only** inside `zxboot`, which then calls standard `bootm` | Standard `bootm` has **no** RSA check (`CONFIG_FIT_SIGNATURE` absent) |
| `boot_prep_linux` (`0x47f00f7c`) | Checks `images->ft_len != 0`; if `0`, prints `"FDT and ATAGS support not compiled in - hanging."` and calls `hang()` | Must boot **FIT images (`.itb`)** bundling `zImage` + DTB |
| `stock/sbin/mtd_debug` vs `out/fw_setenv` | REA `inspect_elf_dependencies`: stock uses `/lib/ld-linux.so.3` (glibc) | `out/fw_setenv` is statically linked (`PT_INTERP` absent) for stock compatibility |

## 5. Bidirectional Lossless Dual-Boot Layout

By placing OpenWrt in the `plugin_data` region (`0x08300000..0x0ff00000`) and marking `0x00300000..0x08300000` (`others`..`kernel2`) as `read-only` in OpenWrt's DTS:

- `owrt_kernel`: `0x08300000` (`0x00800000`, 8 MiB) — unsigned FIT image (`openwrt-f6610t-kernel.itb`)
- `owrt_ubi`: `0x08b00000` (`0x01800000`, 24 MiB) — UBI volume `rootfs` (`openwrt-f6610t-ubi.img`, SquashFS)
- `owrt_userdata`: `0x0a300000` (`0x05c00000`, 92 MiB) — UBIFS `/overlay` (initialized via `f6610t-userdata-init`)

Switching between OpenWrt and Stock only updates `bootcmd` in U-Boot env (`0x280000`, size `0x1f000`) via `fw_setenv` or U-Boot console (`setenv bootcmd zxboot; saveenv; reset`). Stock partitions (`0x00000000..0x08300000`) are never overwritten.
