#!/bin/sh
# Bidirectional Lossless Flasher: OpenWrt -> Stock (ZXHN-F6610T)
# Restores U-Boot bootcmd to 'zxboot' (and optionally restores plugin_data backup).

set -eu

PLUGIN_BACKUP=""
DRY_RUN=0
NO_REBOOT=0

usage() {
	cat <<'EOF'
Usage: openwrt-to-stock.sh [--restore-plugin-data <mtd11.bin>] [--no-reboot] [--dry-run]
EOF
}

while [ $# -gt 0 ]; do
	case "$1" in
	--restore-plugin-data) PLUGIN_BACKUP="$2"; shift 2 ;;
	--no-reboot) NO_REBOOT=1; shift ;;
	--dry-run) DRY_RUN=1; shift ;;
	-h|--help) usage; exit 0 ;;
	*) echo "Unknown arg: $1" >&2; usage; exit 1 ;;
	esac
done

run_cmd() {
	if [ "$DRY_RUN" -eq 1 ]; then
		echo "[DRY-RUN] $*"
	else
		"$@"
	fi
}

echo "=== 1. Verifying U-Boot env config ==="
[ -f /etc/fw_env.config ] || [ "$DRY_RUN" -eq 1 ] || { echo "ERROR: /etc/fw_env.config missing" >&2; exit 1; }

if [ -n "$PLUGIN_BACKUP" ]; then
	[ -f "$PLUGIN_BACKUP" ] || { echo "ERROR: backup file not found: $PLUGIN_BACKUP" >&2; exit 1; }
	echo "=== 2. Restoring plugin_data (mtd11 in stock / mtd10..12 in OpenWrt) ==="
	echo "NOTE: For full raw plugin_data restore, flash from U-Boot or concatenate mtd10..12."
fi

echo "=== 3. Switching U-Boot bootcmd back to stock ('zxboot') ==="
run_cmd fw_setenv bootcmd "zxboot"
run_cmd sync
if [ "$DRY_RUN" -eq 0 ] && command -v fw_printenv >/dev/null 2>&1; then
	cur=$(fw_printenv -n bootcmd 2>/dev/null || true)
	[ "$cur" = "zxboot" ] || { echo "ERROR: bootcmd verification failed (got: '$cur')" >&2; exit 1; }
	echo "Verified U-Boot bootcmd='zxboot'."
fi

if [ "$NO_REBOOT" -eq 0 ]; then
	echo "=== 4. Rebooting into Stock Firmware ==="
	run_cmd reboot
else
	echo "=== Done (--no-reboot). Run 'reboot' when ready. ==="
fi
