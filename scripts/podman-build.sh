#!/usr/bin/env bash
# Build ZXHN-F6610T OpenWrt firmware using the Fedora Podman container
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONTAINER_NAME="${CONTAINER_NAME:-f6610t-builder}"
IMAGE_NAME="registry.fedoraproject.org/fedora:latest"
VOL_NAME="f6610t-openwrt-build"
JOBS="${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

mkdir -p "$ROOT_DIR/out"
if [ ! -d "$ROOT_DIR/repo/openwrt/target/linux/sanechips" ] || [ ! -d "$ROOT_DIR/repo/zte-e2631-openwrt/overlay" ]; then
	bash "$ROOT_DIR/scripts/fetch-sources.sh"
fi
DL_MOUNT=()
if [ -n "${OPENWRT_DL_DIR:-}" ] && [ -d "$OPENWRT_DL_DIR" ]; then
	DL_MOUNT=(-v "$OPENWRT_DL_DIR:/dl")
fi

if ! podman container exists "$CONTAINER_NAME"; then
	echo "=== Creating Fedora container $CONTAINER_NAME ==="
	podman volume exists "$VOL_NAME" || podman volume create "$VOL_NAME"
	podman run -d --name "$CONTAINER_NAME" \
		-v "$ROOT_DIR:/src:ro" \
		-v "$ROOT_DIR/out:/out" \
		-v "$VOL_NAME:/build" \
		"${DL_MOUNT[@]}" \
		"$IMAGE_NAME" sleep infinity
fi

echo "=== Starting $CONTAINER_NAME ==="
podman start "$CONTAINER_NAME" >/dev/null

echo "=== Ensuring OpenWrt build dependencies on Fedora ==="
podman exec "$CONTAINER_NAME" bash -lc "
	if ! command -v gcc >/dev/null 2>&1 || ! command -v mkimage >/dev/null 2>&1 || ! command -v patch >/dev/null 2>&1 || ! perl -MTime::Piece -MJSON::PP -e 1 2>/dev/null || ! rpm -q glibc-gconv-extra >/dev/null 2>&1; then
		dnf install -y gcc gcc-c++ make git flex bison gawk gettext ncurses-devel \
			openssl-devel python3 python3-setuptools rsync swig unzip zlib-devel \
			file wget curl ccache uboot-tools mtd-utils dtc xz tar bzip2 \
			findutils which patch diffutils util-linux glibc-gconv-extra \
			perl-Thread-Queue perl-FindBin perl-File-Copy perl-File-Compare perl-IPC-Cmd \
			perl-Time-Piece perl-Digest-MD5 perl-JSON-PP perl-Text-ParseWords perl-English perl-Storable
	fi
"

echo "=== Syncing openwrt + applying F6610T overlay & building (-j$JOBS) ==="
podman exec -e FORCE_UNSAFE_CONFIGURE=1 "$CONTAINER_NAME" bash -lc '
	set -euo pipefail
	mkdir -p /build/openwrt
	rsync -a --delete --exclude="/.git" --exclude="/dl/" --exclude="/build_dir/" --exclude="/staging_dir/" --exclude="/bin/" --exclude="/tmp/" --exclude="/feeds/" --exclude="/package/feeds/" /src/repo/openwrt/ /build/openwrt/
	cd /build/openwrt
	echo "r29000-96f7a03" > version
	if [ -d /dl ]; then
		rm -rf dl && ln -s /dl dl
	fi

	# Single source of truth: apply overlay & kernel config via /src/scripts/apply.sh
	bash /src/scripts/apply.sh /build/openwrt

	./scripts/feeds update -a
	./scripts/feeds install -a
	make defconfig
	make -j'"${JOBS}"' V=s

	rm -f /out/openwrt-sanechips-generic-zte_zxhn-f6610t-initramfs.uImage /out/openwrt-f6610t-kernel.uImage
	cp -v bin/targets/sanechips/generic/*f6610t* /out/ || true
	cp -v bin/targets/sanechips/generic/openwrt-sanechips-generic.manifest /out/ || true
	cp -v build_dir/target-arm_cortex-a9_musl_eabi/linux-sanechips_generic/linux-6.18.60/.config /out/kernel.config || true

	# Link static soft-float fw_setenv, flash_erase, nandwrite (no PT_INTERP; runs on stock glibc & OpenWrt musl)
	UBOOT_DIR=$(ls -d build_dir/target-arm_cortex-a9_musl_eabi/u-boot-* 2>/dev/null | head -n 1 || true)
	MTD_DIR=$(ls -d build_dir/target-arm_cortex-a9_musl_eabi/mtd-utils-* 2>/dev/null | head -n 1 || true)
	TC=staging_dir/toolchain-arm_cortex-a9_gcc-14.4.0_musl_eabi/bin
	if [ -n "$UBOOT_DIR" ] && [ -d "$UBOOT_DIR/tools/env" ]; then
		STAGING_DIR=/build/openwrt/staging_dir "$TC/arm-openwrt-linux-muslgnueabi-gcc" -static -Os "$UBOOT_DIR"/tools/env/*.o -o /out/fw_setenv
		"$TC/arm-openwrt-linux-muslgnueabi-strip" /out/fw_setenv
	fi
	if [ -n "$MTD_DIR" ] && [ -f "$MTD_DIR/libmtd.a" ]; then
		STAGING_DIR=/build/openwrt/staging_dir "$TC/arm-openwrt-linux-muslgnueabi-gcc" -static -Os "$MTD_DIR/misc-utils/flash_erase.o" "$MTD_DIR/libmtd.a" -o /out/flash_erase
		STAGING_DIR=/build/openwrt/staging_dir "$TC/arm-openwrt-linux-muslgnueabi-gcc" -static -Os "$MTD_DIR/nand-utils/nandwrite.o" "$MTD_DIR/libmtd.a" -o /out/nandwrite
		"$TC/arm-openwrt-linux-muslgnueabi-strip" /out/flash_erase /out/nandwrite
	fi

	if [ -f /out/openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin ]; then
		mkdir -p /tmp/f6610t_pack
		tar -xf /out/openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin -C /tmp/f6610t_pack
		cp -v /tmp/f6610t_pack/sysupgrade-zte_zxhn-f6610t/kernel /out/openwrt-f6610t-kernel.itb
		cat <<"UBICFG" > /tmp/f6610t_pack/ubi.cfg
[rootfs]
mode=ubi
image=/tmp/f6610t_pack/sysupgrade-zte_zxhn-f6610t/root
vol_id=0
vol_type=dynamic
vol_name=rootfs
vol_flags=autoresize
UBICFG
		./staging_dir/host/bin/ubinize -o /out/openwrt-f6610t-ubi.img -m 2048 -p 128KiB -s 2048 -O 2048 /tmp/f6610t_pack/ubi.cfg
		rm -rf /tmp/f6610t_pack
	fi

	(cd /out && sha256sum openwrt-f6610t-kernel.itb openwrt-f6610t-ubi.img openwrt-sanechips-generic-zte_zxhn-f6610t-initramfs.itb openwrt-sanechips-generic-zte_zxhn-f6610t-squashfs-sysupgrade.bin fw_setenv > SHA256SUMS.txt)
'
