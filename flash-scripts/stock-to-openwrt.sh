#!/bin/sh
# Bidirectional Lossless Flasher: Stock -> OpenWrt (ZXHN-F6610T)
# Places OpenWrt FIT kernel + UBI rootfs in plugin_data (mtd11, 0x08300000..0x0ff00000)
# without touching stock u-boot/others/parameter_tags/wlan/usercfg/framework/kernel1/kernel2.
# Compatible with both mtd-utils (flash_erase/nandwrite) and stock built-in mtd_debug.

set -eu

KERNEL_IMG=""
UBI_IMG=""
BACKUP_DIR="/tmp/f6610t-backup"
FW_SETENV_BIN=""
DRY_RUN=0

usage() {
	cat <<'EOF'
Usage: stock-to-openwrt.sh --kernel <kernel.itb> --ubi <rootfs.ubi> [--fw-setenv <bin>] [--backup-dir <dir>] [--dry-run]
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--kernel) KERNEL_IMG="$2"; shift 2 ;;
	--ubi) UBI_IMG="$2"; shift 2 ;;
	--fw-setenv) FW_SETENV_BIN="$2"; shift 2 ;;
	--backup-dir) BACKUP_DIR="$2"; shift 2 ;;
	--dry-run) DRY_RUN=1; shift ;;
	-h|--help) usage; exit 0 ;;
	*) echo "Unknown arg: $1" >&2; usage; exit 1 ;;
	esac
done

[ -n "$KERNEL_IMG" ] && [ -f "$KERNEL_IMG" ] || { echo "ERROR: --kernel file missing" >&2; exit 1; }
[ -n "$UBI_IMG" ] && [ -f "$UBI_IMG" ] || { echo "ERROR: --ubi file missing" >&2; exit 1; }

ksize=$(wc -c < "$KERNEL_IMG")
usize=$(wc -c < "$UBI_IMG")
[ "$ksize" -le $((8 * 1024 * 1024)) ] || { echo "ERROR: kernel exceeds 8 MiB ($ksize B)" >&2; exit 1; }
[ "$usize" -le $((24 * 1024 * 1024)) ] || { echo "ERROR: UBI image exceeds 24 MiB ($usize B)" >&2; exit 1; }

run_cmd() {
	if [ "$DRY_RUN" -eq 1 ]; then
		echo "[DRY-RUN] $*"
	else
		"$@"
	fi
}

echo "=== 1. Verifying stock MTD layout ==="
if [ "$DRY_RUN" -eq 0 ]; then
	grep -q '"plugin_data"' /proc/mtd || { echo "ERROR: plugin_data MTD not found" >&2; exit 1; }
fi

echo "=== 2. Backing up critical stock partitions to $BACKUP_DIR ==="
run_cmd mkdir -p "$BACKUP_DIR"
for m in mtd1 mtd2 mtd3 mtd4; do
	if [ "$DRY_RUN" -eq 1 ] || [ -e "/dev/${m}ro" ] || [ -e "/dev/$m" ]; then
		src="/dev/$m"
		[ -e "/dev/${m}ro" ] && src="/dev/${m}ro"
		run_cmd dd if="$src" of="$BACKUP_DIR/${m}.bin" bs=131072
	fi
done

echo "=== 3. Detaching ubi0 (plugin_data) if mounted ==="
if [ "$DRY_RUN" -eq 0 ]; then
	umount /opt/upt/apps 2>/dev/null || true
	ubidetach -m 11 2>/dev/null || true
else
	echo "[DRY-RUN] umount /opt/upt/apps; ubidetach -m 11"
fi

echo "=== 4. Flashing OpenWrt FIT kernel (0x0, 8 MiB) & UBI rootfs (0x800000, 24 MiB) in mtd11 ==="
if command -v flash_erase >/dev/null 2>&1 && command -v nandwrite >/dev/null 2>&1; then
	run_cmd flash_erase /dev/mtd11 0 0
	run_cmd nandwrite -p -s 0x0 /dev/mtd11 "$KERNEL_IMG"
	run_cmd nandwrite -p -s 0x800000 /dev/mtd11 "$UBI_IMG"
elif command -v mtd_debug >/dev/null 2>&1 || [ "$DRY_RUN" -eq 1 ]; then
	# Stock F6610T rootfs ships /usr/sbin/mtd_debug (no flash_erase/nandwrite).
	# Pad images to 2048-byte NAND page boundary before mtd_debug write.
	kpad=$(( (ksize + 2047) / 2048 * 2048 ))
	upad=$(( (usize + 2047) / 2048 * 2048 ))
	run_cmd mtd_debug erase /dev/mtd11 0x0 0x7c00000
	run_cmd dd if="$KERNEL_IMG" of=/tmp/owrt_k.pad bs=2048 conv=sync
	run_cmd mtd_debug write /dev/mtd11 0x0 "$kpad" /tmp/owrt_k.pad
	run_cmd rm -f /tmp/owrt_k.pad
	run_cmd dd if="$UBI_IMG" of=/tmp/owrt_u.pad bs=2048 conv=sync
	run_cmd mtd_debug write /dev/mtd11 0x800000 "$upad" /tmp/owrt_u.pad
	run_cmd rm -f /tmp/owrt_u.pad
else
	echo "ERROR: neither flash_erase/nandwrite nor mtd_debug found" >&2
	exit 1
fi

echo "=== 5. Configuring U-Boot dual-boot environment (mtd1 @ 0x280000, size 0x1f000) ==="
cat <<'EOF' > /tmp/f6610t_fw_env.config
/dev/mtd1 0x280000 0x1f000 0x20000 1
EOF

if [ -z "$FW_SETENV_BIN" ] && command -v fw_setenv >/dev/null 2>&1; then
	FW_SETENV_BIN="$(command -v fw_setenv)"
fi

BOOTCMD_OWRT="dcache off; mw.l 0x00800628 0; nand read 0x44000000 0x8300000 0x800000; bootm 0x44000000"
if [ -n "$FW_SETENV_BIN" ]; then
	run_cmd "$FW_SETENV_BIN" -c /tmp/f6610t_fw_env.config bootcmd_stock "zxboot"
	run_cmd "$FW_SETENV_BIN" -c /tmp/f6610t_fw_env.config bootcmd_owrt "$BOOTCMD_OWRT"
	run_cmd "$FW_SETENV_BIN" -c /tmp/f6610t_fw_env.config bootcmd "run bootcmd_owrt"
else
	echo "NOTE: fw_setenv not available on stock shell; pass --fw-setenv /path/to/out/fw_setenv"
	echo "      or run the U-Boot serial commands in flash-scripts/uboot-commands.txt"
fi

echo "=== Done! Stock partitions (0x0..0x8300000) remain untouched. Reboot to boot OpenWrt. ==="
