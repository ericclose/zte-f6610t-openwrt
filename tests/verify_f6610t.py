#!/usr/bin/env python3
import os
import re
import struct
import subprocess
import tempfile
import unittest
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DTS_PATH = os.path.join(ROOT, "overlay/target/linux/sanechips/dts/zx279128s-zte-zxhn-f6610t.dts")
FW_ENV_PATH = os.path.join(ROOT, "overlay/target/linux/sanechips/base-files/etc/fw_env.config")
SEED_PATH = os.path.join(ROOT, "seed/f6610t.config")
MK_PATH = os.path.join(ROOT, "overlay/target/linux/sanechips/image/Makefile.f6610t")
DEFAULTS_PATH = os.path.join(ROOT, "overlay/target/linux/sanechips/base-files/etc/uci-defaults/99_f6610t_defaults")
OUT_DIR = os.path.join(ROOT, "out")


class TestZXHNF6610T(unittest.TestCase):
    def test_dts_partitions_and_readonly_protection(self):
        with open(DTS_PATH) as f:
            dts = f.read()

        pattern = re.compile(r'partition@[0-9a-fA-F]+\s*\{([^}]+)\}', re.MULTILINE)
        parts = []
        for m in pattern.finditer(dts):
            body = m.group(1)
            label_m = re.search(r'label\s*=\s*"([^"]+)"', body)
            reg_m = re.search(r'reg\s*=\s*<(0x[0-9a-fA-F]+)\s+(0x[0-9a-fA-F]+)>', body)
            self.assertIsNotNone(label_m, f"Missing label in {body}")
            self.assertIsNotNone(reg_m, f"Missing reg in {body}")
            label = label_m.group(1)
            off = int(reg_m.group(1), 16)
            sz = int(reg_m.group(2), 16)
            ro = "read-only;" in body
            parts.append((label, off, sz, ro))

        self.assertGreaterEqual(len(parts), 13)
        parts.sort(key=lambda x: x[1])

        erasesize = 0x20000
        prev_end = 0
        for label, off, sz, ro in parts:
            self.assertEqual(off % erasesize, 0, f"{label} offset not 128K aligned")
            self.assertEqual(sz % erasesize, 0, f"{label} size not 128K aligned")
            self.assertEqual(off, prev_end, f"Gap/overlap before {label}: expected 0x{prev_end:x}, got 0x{off:x}")
            prev_end = off + sz
            if 0x300000 <= off < 0x8300000:
                self.assertTrue(ro, f"Stock partition {label} must be read-only")
            if label.startswith("owrt_"):
                self.assertGreaterEqual(off, 0x8300000)
                self.assertLessEqual(off + sz, 0xff00000)
                self.assertFalse(ro)

        self.assertEqual(prev_end, 0xff00000)

    def test_fw_env_config_matches_stock_uboot(self):
        with open(FW_ENV_PATH) as f:
            lines = [l.strip() for l in f if l.strip() and not l.strip().startswith("#")]
        self.assertEqual(len(lines), 1)
        dev, off_s, sz_s, sec_s, *_ = lines[0].split()
        off = int(off_s, 16)
        sz = int(sz_s, 16)
        sec = int(sec_s, 16)
        self.assertEqual(dev, "/dev/mtd0")
        self.assertEqual(off, 0x280000)
        self.assertEqual(sz, 0x1f000)
        self.assertEqual(sec, 0x20000)

        uboot_bin = os.path.join(ROOT, "stock/mtd1-u-boot.bin")
        if os.path.exists(uboot_bin):
            with open(uboot_bin, "rb") as f:
                data = f.read()
            crc = struct.unpack("<I", data[off:off + 4])[0]
            calc = zlib.crc32(data[off + 4:off + sz]) & 0xffffffff
            self.assertEqual(crc, calc, "U-Boot env CRC32 mismatch")

    def test_luci_theme_material_enabled(self):
        with open(SEED_PATH) as f:
            self.assertIn("CONFIG_PACKAGE_luci-theme-material=y", f.read())
        with open(MK_PATH) as f:
            self.assertIn("luci-theme-material", f.read())
        with open(DEFAULTS_PATH) as f:
            self.assertIn("/luci-static/material", f.read())

    def test_shell_scripts_syntax_and_dry_run(self):
        sh_scripts = [
            "flash-scripts/stock-to-openwrt.sh",
            "flash-scripts/openwrt-to-stock.sh",
            "overlay/target/linux/sanechips/base-files/etc/uci-defaults/99_f6610t_defaults",
            "overlay/target/linux/sanechips/base-files/etc/board.d/02_network",
            "overlay/target/linux/sanechips/base-files/etc/hotplug.d/firmware/11-mt76-caldata",
            "overlay/target/linux/sanechips/base-files/sbin/f6610t-switch-stock",
            "overlay/target/linux/sanechips/base-files/sbin/f6610t-userdata-init",
            "overlay/target/linux/sanechips/base-files/etc/init.d/f6610t-wifi-load",
            "overlay/target/linux/sanechips/base-files/lib/preinit/79_f6610t_userdata",
            "overlay/target/linux/sanechips/base-files/lib/upgrade/platform.sh",
        ]
        for rel in sh_scripts:
            p = os.path.join(ROOT, rel)
            res = subprocess.run(["sh", "-n", p], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"sh -n failed for {rel}: {res.stderr}")

        for rel in ["scripts/fetch-sources.sh", "scripts/apply.sh", "scripts/podman-build.sh"]:
            p = os.path.join(ROOT, rel)
            res = subprocess.run(["bash", "-n", p], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"bash -n failed for {rel}: {res.stderr}")

        with tempfile.TemporaryDirectory() as td:
            k = os.path.join(td, "k.itb")
            u = os.path.join(td, "r.ubi")
            with open(k, "wb") as fk:
                fk.write(b"\x00" * 1024)
            with open(u, "wb") as fu:
                fu.write(b"\x00" * 1024)
            r1 = subprocess.run(
                [os.path.join(ROOT, "flash-scripts/stock-to-openwrt.sh"), "--kernel", k, "--ubi", u, "--dry-run"],
                capture_output=True, text=True
            )
            self.assertEqual(r1.returncode, 0, r1.stderr)
            self.assertTrue(
                "nandwrite -p -s 0x0 /dev/mtd11" in r1.stdout or "mtd_debug write /dev/mtd11 0x0" in r1.stdout,
                r1.stdout
            )

            r2 = subprocess.run(
                [os.path.join(ROOT, "flash-scripts/openwrt-to-stock.sh"), "--dry-run"],
                capture_output=True, text=True
            )
            self.assertEqual(r2.returncode, 0, r2.stderr)
            self.assertIn("[DRY-RUN] fw_setenv bootcmd zxboot", r2.stdout)

    def test_built_kernel_config_boot_readiness(self):
        kcfg = os.path.join(OUT_DIR, "kernel.config")
        if not os.path.exists(kcfg):
            self.skipTest("out/kernel.config not built yet")
        with open(kcfg) as f:
            txt = f.read()
        self.assertNotIn("\nCONFIG_VFP=y\n", txt, "ZX279128S has no VFP; CONFIG_VFP must be disabled")
        self.assertIn("# CONFIG_VFP is not set", txt)
        self.assertIn("CONFIG_CMDLINE_FORCE=y", txt)
        self.assertIn('ubi.mtd=owrt_ubi ubi.block=0,0 root=/dev/ubiblock0_0 rootfstype=squashfs rootwait', txt)
        for sym in [
            "CONFIG_MTD_UBI=y",
            "CONFIG_MTD_UBI_BLOCK=y",
            "CONFIG_MTD_SPI_NAND=y",
            "CONFIG_SPI_ZX=y",
            "CONFIG_MTD_OF_PARTS=y",
            "CONFIG_SQUASHFS=y",
            "CONFIG_SERIAL_AMBA_PL011_CONSOLE=y",
        ]:
            self.assertIn(sym, txt, f"Missing boot-critical kernel symbol: {sym}")
        self.assertTrue(
            "CONFIG_LEDS_GPIO=y" in txt or "CONFIG_LEDS_GPIO=m" in txt,
            "CONFIG_LEDS_GPIO must be enabled (=y or =m)"
        )

    def test_built_fit_images_and_manifest(self):
        k_itb = os.path.join(OUT_DIR, "openwrt-f6610t-kernel.itb")
        init_itb = os.path.join(OUT_DIR, "openwrt-sanechips-generic-zte_zxhn-f6610t-initramfs.itb")
        ubi_img = os.path.join(OUT_DIR, "openwrt-f6610t-ubi.img")
        manifest = os.path.join(OUT_DIR, "openwrt-sanechips-generic.manifest")
        if not os.path.exists(k_itb):
            self.skipTest("out/openwrt-f6610t-kernel.itb not built yet")

        for p, max_sz, expected_load in [
            (k_itb, 8 * 1024 * 1024, "0x40008000"),
            (init_itb, 16 * 1024 * 1024, "0x48008000"),
        ]:
            self.assertTrue(os.path.exists(p), f"Missing {p}")
            sz = os.path.getsize(p)
            self.assertLessEqual(sz, max_sz, f"{p} too large: {sz}")
            with open(p, "rb") as f:
                magic = struct.unpack(">I", f.read(4))[0]
            self.assertEqual(magic, 0xd00dfeed, f"{p} is not a valid FIT/FDT image")
            res = subprocess.run(["dtc", "-I", "dtb", "-O", "dts", p], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertIn("kernel-1", res.stdout)
            self.assertIn("fdt-1", res.stdout)
            self.assertIn(f"load = <{expected_load}>", res.stdout)

        with open(ubi_img, "rb") as f:
            self.assertEqual(f.read(4), b"UBI#", "Invalid UBI magic")
        self.assertLessEqual(os.path.getsize(ubi_img), 24 * 1024 * 1024)

        with open(manifest) as f:
            mtxt = f.read()
        for pkg in [
            "luci-theme-material",
            "uboot-envtools",
            "kmod-gpio-button-hotplug",
            "kmod-mt7915e",
            "kmod-mt7916-firmware",
            "kmod-usb3",
            "kmod-usb-dwc3-generic-plat",
            "kmod-usb-storage",
        ]:
            self.assertIn(pkg, mtxt, f"Missing package in manifest: {pkg}")

        fw_setenv = os.path.join(OUT_DIR, "fw_setenv")
        if os.path.exists(fw_setenv):
            with open(fw_setenv, "rb") as f:
                elf = f.read()
            self.assertEqual(elf[:4], b"\x7fELF", "fw_setenv is not an ELF")
            e_phoff, = struct.unpack_from("<I", elf, 28)
            e_phentsize, e_phnum = struct.unpack_from("<HH", elf, 42)
            p_types = [struct.unpack_from("<I", elf, e_phoff + i * e_phentsize)[0] for i in range(e_phnum)]
            self.assertNotIn(3, p_types, "fw_setenv must be statically linked (no PT_INTERP) for stock glibc compatibility")


    def test_pcie_wifi_and_irq_affinity(self):
        with open(DTS_PATH) as f:
            dts = f.read()
        self.assertIn("&pcie0 {", dts)
        self.assertIn("&pcie1 {", dts)
        self.assertIn("reset-gpios = <&gpio3 5 GPIO_ACTIVE_LOW>;", dts)
        self.assertIn("enable-gpios = <&gpio3 7 GPIO_ACTIVE_HIGH>;", dts)
        self.assertNotIn("led-wlan", dts, "gpio3 5 must not be claimed by leds-gpio")
        self.assertNotIn("led-wps", dts, "gpio3 7 must not be claimed by leds-gpio")
        self.assertIn("function-enumerator = <0>;", dts)

        wifi_init = os.path.join(ROOT, "overlay/target/linux/sanechips/base-files/etc/init.d/f6610t-wifi-load")
        with open(wifi_init) as f:
            init_txt = f.read()
        self.assertIn("92000000.ethernet", init_txt)
        self.assertIn("mt7915", init_txt)
        self.assertIn("encryption='sae'", init_txt)
        self.assertIn("ieee80211w='2'", init_txt)
        self.assertIn("provision_wifi_from_paramtag", init_txt)

        # Verify read_paramtag_wifi TLV parser with a synthetic 4-byte aligned fixture
        fn_m = re.search(r'(read_paramtag_wifi\(\)\s*\{.*?\n\})', init_txt, re.DOTALL)
        self.assertIsNotNone(fn_m)
        with tempfile.TemporaryDirectory() as td:
            sample = os.path.join(td, "paramtag")
            buf = bytearray(b"TAGH0201" + b"\x00" * 12)
            for tag, val in (
                (0x0400, b"TestNet-1234"),
                (0x0510, b"pass5678"),
                (0x0404, b"TestNet-1234-5G"),
                (0x0530, b"pass5678"),
            ):
                buf += struct.pack("<HHH", tag, len(val), len(val)) + val
                if len(buf) % 4:
                    buf += b"\x00" * (4 - (len(buf) % 4))
            with open(sample, "wb") as f:
                f.write(buf)
            res = subprocess.run(
                ["sh", "-c", fn_m.group(1) + f'\nread_paramtag_wifi "{sample}"'],
                capture_output=True, text=True
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            kv = dict(line.split("=", 1) for line in res.stdout.strip().splitlines())
            self.assertEqual(kv.get("0400"), "TestNet-1234")
            self.assertEqual(kv.get("0510"), "pass5678")
            self.assertEqual(kv.get("0404"), "TestNet-1234-5G")
            self.assertEqual(kv.get("0530"), "pass5678")

    def test_github_actions_workflow(self):
        wf_path = os.path.join(ROOT, ".github/workflows/build-release.yml")
        self.assertTrue(os.path.exists(wf_path), "Missing .github/workflows/build-release.yml")
        with open(wf_path) as f:
            wf = f.read()
        for expected in (
            "runs-on: ubuntu-24.04",
            "podman/Containerfile",
            "actions/checkout@v7.0.1",
            "actions/cache@v6.1.0",
            "actions/upload-artifact@v7.0.2",
            "softprops/action-gh-release@v3.0.5",
            "workflow_dispatch:",
            "make_latest: true",
            "python3 tests/verify_f6610t.py -v",
            "device-tree-compiler",
            '"Fetch upstream OpenWrt (PR #25469) & helper patches"',
            '--exclude="/bin/"',
        ):
            self.assertIn(expected, wf, f"Workflow missing {expected}")
        self.assertNotIn('--exclude="bin/"', wf, "Unanchored --exclude=bin/ breaks tools/missing-macros/src/bin")
        with open(os.path.join(ROOT, "scripts/podman-build.sh")) as f:
            pb = f.read()
        self.assertIn('--exclude="/bin/"', pb)
        self.assertNotIn('--exclude="bin/"', pb)
        try:
            import yaml
            parsed = yaml.safe_load(wf)
            self.assertIn("jobs", parsed)
            self.assertIn("build-and-release", parsed["jobs"])
        except ImportError:
            res = subprocess.run(
                ["ruby", "-ryaml", "-e", "d = YAML.load_file(ARGV[0]); raise 'missing jobs' unless d['jobs']['build-and-release']", wf_path],
                capture_output=True, text=True
            )
            self.assertEqual(res.returncode, 0, f"YAML parse failed: {res.stderr}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
