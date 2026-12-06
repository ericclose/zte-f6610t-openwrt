#!/usr/bin/env bash
# Fetch upstream OpenWrt (PR #25469 sanechips target) and zte-e2631-openwrt patches
# required to build the ZXHN-F6610T firmware from a clean clone.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$ROOT_DIR/repo"
mkdir -p "$REPO_DIR"

if [ ! -d "$REPO_DIR/openwrt/target/linux/sanechips" ]; then
	echo "=== Fetching OpenWrt main + PR #25469 (sanechips target) ==="
	if [ ! -d "$REPO_DIR/openwrt/.git" ]; then
		git clone --depth 1 https://github.com/openwrt/openwrt.git "$REPO_DIR/openwrt"
	fi
	git -C "$REPO_DIR/openwrt" fetch --depth 1 origin pull/25469/head:pr-25469
	git -C "$REPO_DIR/openwrt" checkout pr-25469
else
	echo "=== repo/openwrt (sanechips) already present ==="
fi

if [ ! -d "$REPO_DIR/zte-e2631-openwrt/overlay" ]; then
	echo "=== Fetching zte-e2631-openwrt (ZX279128S SoC/MT76 helper patches) ==="
	git clone --depth 1 https://github.com/Zlion-Y/zte-e2631-openwrt.git "$REPO_DIR/zte-e2631-openwrt"
else
	echo "=== repo/zte-e2631-openwrt already present ==="
fi

echo "=== Upstream sources ready ==="
