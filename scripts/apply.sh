#!/usr/bin/env bash
# Apply ZXHN-F6610T overlay and ZX279128S SoC/driver fixes onto repo/openwrt (pr-25469)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TREE_DIR="${1:-$ROOT_DIR/repo/openwrt}"
E2631_OVERLAY="$ROOT_DIR/repo/zte-e2631-openwrt/overlay"

if [ ! -d "$TREE_DIR/target/linux/sanechips" ]; then
	echo "ERROR: $TREE_DIR does not look like openwrt-sanechips (missing target/linux/sanechips)" >&2
	exit 1
fi

echo "=== Applying ZX279128S SoC/JFFS2/PCIe patches from zte-e2631-openwrt ==="
if [ -d "$E2631_OVERLAY/target/linux/sanechips/files/arch" ]; then
	cp -a "$E2631_OVERLAY/target/linux/sanechips/files/arch/." "$TREE_DIR/target/linux/sanechips/files/arch/"
fi
for p in 029 030 031 036 037 038; do
	cp -a "$E2631_OVERLAY/target/linux/sanechips/patches-6.18/${p}-"*.patch "$TREE_DIR/target/linux/sanechips/patches-6.18/" 2>/dev/null || true
done
if [ -d "$E2631_OVERLAY/package/kernel/mt76/patches" ]; then
	mkdir -p "$TREE_DIR/package/kernel/mt76/patches"
	cp -a "$E2631_OVERLAY/package/kernel/mt76/patches/." "$TREE_DIR/package/kernel/mt76/patches/"
fi

echo "=== Removing mt7915e AutoProbe (loaded safely at START=95 after eeprom staging) ==="
MT76_MK="$TREE_DIR/package/kernel/mt76/Makefile"
if [ -f "$MT76_MK" ]; then
	sed -i.bak '/AUTOLOAD:=$(call AutoProbe,mt7915e)/d' "$MT76_MK"
	rm -f "${MT76_MK}.bak"
fi

echo "=== Applying ZXHN-F6610T overlay ==="
cp -a "$ROOT_DIR/overlay/." "$TREE_DIR/"
chmod +x "$TREE_DIR/target/linux/sanechips/base-files/etc/init.d/"* \
	"$TREE_DIR/target/linux/sanechips/base-files/etc/board.d/"* \
	"$TREE_DIR/target/linux/sanechips/base-files/etc/uci-defaults/"* \
	"$TREE_DIR/target/linux/sanechips/base-files/etc/hotplug.d/firmware/"* \
	"$TREE_DIR/target/linux/sanechips/base-files/sbin/"* 2>/dev/null || true

CFG="$TREE_DIR/target/linux/sanechips/config-6.18"
echo "=== Patching kernel config-6.18 (disable VFP/NEON, force OpenWrt cmdline, enable failsafe/lockup) ==="
for opt in VFP VFPv3 NEON KERNEL_MODE_NEON ARM_THUMBEE; do
	sed -i.bak -E "s|^CONFIG_(${opt})=y\$|# CONFIG_\1 is not set|I" "$CFG"
done
sed -i.bak \
	-e '/^# F6610T:/d' \
	-e '/^CONFIG_CMDLINE_BOOL=/d' \
	-e '/^CONFIG_CMDLINE=/d' \
	-e '/^CONFIG_CMDLINE_FORCE=/d' \
	-e '/^CONFIG_ARM_APPENDED_DTB=/d' \
	-e '/^CONFIG_KEYBOARD_GPIO_POLLED=/d' \
	-e '/^CONFIG_LEDS_GPIO=/d' \
	-e '/^CONFIG_SOFTLOCKUP_DETECTOR=/d' \
	-e '/^CONFIG_DETECT_HUNG_TASK=/d' \
	-e '/^CONFIG_DEFAULT_HUNG_TASK_TIMEOUT=/d' \
	-e '/^CONFIG_MAGIC_SYSRQ_SERIAL=/d' \
	"$CFG"
rm -f "${CFG}.bak"

cat <<'KCFG' >> "$CFG"
# F6610T: ZX279128S has no VFP/NEON; force OpenWrt UBI rootfs cmdline; enable failsafe button & diagnostics
# CONFIG_VFP is not set
# CONFIG_VFPv3 is not set
# CONFIG_NEON is not set
# CONFIG_KERNEL_MODE_NEON is not set
# CONFIG_ARM_THUMBEE is not set
CONFIG_CMDLINE_BOOL=y
CONFIG_CMDLINE="console=ttyAMA0,115200n8 earlycon ubi.mtd=owrt_ubi ubi.block=0,0 root=/dev/ubiblock0_0 rootfstype=squashfs rootwait"
CONFIG_CMDLINE_FORCE=y
CONFIG_KEYBOARD_GPIO_POLLED=y
CONFIG_LEDS_GPIO=y
CONFIG_SOFTLOCKUP_DETECTOR=y
CONFIG_DETECT_HUNG_TASK=y
CONFIG_DEFAULT_HUNG_TASK_TIMEOUT=25
CONFIG_MAGIC_SYSRQ_SERIAL=y
KCFG

IMG_MK="$TREE_DIR/target/linux/sanechips/image/Makefile"
if ! grep -q "Makefile.f6610t" "$IMG_MK"; then
	sed -i.bak 's|\$(eval \$(call BuildImage))|include Makefile.f6610t\n$(eval $(call BuildImage))|' "$IMG_MK"
	rm -f "${IMG_MK}.bak"
fi

echo "=== Copying seed config (.config) ==="
cp "$ROOT_DIR/seed/f6610t.config" "$TREE_DIR/.config"

echo "=== Overlay applied successfully to $TREE_DIR ==="
