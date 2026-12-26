"""Synthetic SSDTs and fake sysfs. No hardware access or boot changes."""

import argparse
import base64
import hashlib
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import dbd


def digest(data):
    return hashlib.sha256(data).hexdigest()


def checksum(table):
    table[9] = (table[9] - sum(table)) % 256
    return bytes(table)


class DbdFixture(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.sys = Path(temp.name)
        self.write("class/dmi/id/sys_vendor", "Dell Inc.")
        self.write("class/dmi/id/product_name", "Dell Pro Max 16 Plus MB16250")
        self.write("class/dmi/id/product_sku", "0D12")
        self.write("class/dmi/id/bios_version", "3.3.2")
        self.alias = self.write(
            "bus/pci/devices/0000:30:00.0/modalias",
            "pci:v000010DEd00002C39sv00001028sd00000D12bc03sc00i00",
        )
        self.write("bus/pci/devices/0000:30:00.0/firmware_node/path", dbd.GPU_PATH)
        self.vault = self.write("devices/platform/INTC1042:00/data_vault", "16")
        self.write("kernel/security/lockdown", "[none] integrity confidentiality")
        table = bytearray(dbd.TABLE_SIZE)
        struct.pack_into("<4sI", table, 0, b"SSDT", len(table))
        table[10:24] = dbd.TABLE_ID
        struct.pack_into("<I", table, 24, 4096)
        returns = b"".join(b"\xa4DBD%d" % n for n in (0, 1, 2, 3, 1, 4, 5, 6, 7, 5, 0))
        table[185 : 185 + len(returns)] = returns
        self.original = checksum(table)
        self.table = self.write("firmware/acpi/tables/SSDT11", self.original)
        self.output = self.sys / "test.cpio"
        self.args = argparse.Namespace(table=None, export=str(self.output))
        self.enterContext(patch.object(dbd, "TABLE_SHA256", digest(self.original)))
        self.buffers = {f"DBD{i}": f"fixture{i}".encode() for i in range(8)}
        self.buffers.update(DBD3=b"16", DBD7=b"18")
        self.enterContext(
            patch.object(dbd, "VAULTS", {digest(v): k for k, v in self.buffers.items()})
        )
        self.enterContext(
            patch.object(
                dbd,
                "OVERRIDE_SHA256",
                {target: digest(dbd.override(self.original, target)) for target in dbd.STOCK},
            )
        )
        self.enterContext(
            patch.object(
                dbd,
                "ARCHIVE_SHA256",
                {target: digest(dbd.archive(self.original, target)) for target in dbd.STOCK},
            )
        )

    def configure(self, gpu, vault):
        self.vault.write_bytes(self.buffers[vault])
        if gpu:
            self.alias.write_text(f"pci:v000010DEd0000{gpu}sv00001028sd00000D12bc03sc00i00")
        else:
            self.alias.unlink(missing_ok=True)
            self.write(
                "bus/pci/devices/0000:00:02.0/modalias",
                "pci:v00008086d00007D67sv00001028sd00000D12bc03sc00i00",
            )
            self.write("bus/pci/devices/0000:00:02.0/firmware_node/path", r"\_SB_.PC00.GFX0")

    def write(self, name, value):
        path = self.sys / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(value if isinstance(value, bytes) else value.encode())
        return path


class DbdTests(DbdFixture):
    def test_hardware_groups(self):
        for gpu, n in [
            (None, 0),
            ("2DB8", 1),
            ("2D39", 1),
            ("2D2C", 1),
            ("2F38", 2),
            ("2C39", 3),
            ("2C38", 3),
            ("2C2C", 3),
        ]:
            stock, target = f"DBD{n}", f"DBD{n + 4}"
            with self.subTest(gpu=gpu):
                self.configure(gpu, stock)
                self.table.write_bytes(self.original)
                info = dbd.inspect(self.sys)
                self.assertTrue(info["eligible"])
                self.assertEqual(info["stock"], stock)
                self.assertEqual(info["target"], target)
                self.assertEqual(info["has_nvidia"], gpu is not None)
                patched = dbd.override(self.original, target)
                self.assertEqual(patched[185 + n * 5 : 190 + n * 5], b"\xa4" + target.encode())
                self.assertEqual(patched[205:], self.original[205:])
                data = dbd.build(self.sys)
                self.assertEqual(data, dbd._pack(patched))
                self.vault.write_bytes(self.buffers[target])
                self.assertEqual(dbd.inspect(self.sys)["reason"], "active")
                self.table.write_bytes(patched)
                self.assertEqual(dbd.build(self.sys, allow_active=True), data)
                self.table.write_bytes(dbd.override(self.original, "DBD5" if n != 1 else "DBD6"))
                with self.assertRaises(ValueError):
                    dbd.build(self.sys, allow_active=True)
                self.vault.write_bytes(self.buffers["DBD2" if n != 2 else "DBD1"])
                self.assertFalse(dbd.inspect(self.sys)["eligible"])

    def test_unknown_gpu_cannot_use_either_fallback(self):
        for stock in ("DBD0", "DBD1"):
            self.configure(None, stock)
            self.configure("FFFF", stock)
            with self.assertRaises(ValueError):
                dbd.build(self.sys)
        self.configure(None, "DBD0")
        (self.sys / "bus/pci/devices/0000:00:02.0/modalias").unlink()
        self.assertFalse(dbd.inspect(self.sys)["eligible"])
        self.configure("2C39", "DBD3")
        self.write("bus/pci/devices/0000:30:01.0/modalias", self.alias.read_text())
        self.write("bus/pci/devices/0000:30:01.0/firmware_node/path", dbd.GPU_PATH)
        self.assertFalse(dbd.inspect(self.sys)["eligible"])

    def test_group_specific_ac_offsets(self):
        self.write("module/dell_nvpcf/initstate", "live")
        for target, peak, other, maximum in (("DBD5", 544, 464, 120), ("DBD6", 520, 400, 200)):
            for mode in range(4):
                self.write("devices/platform/INTC1042:00/odvp0", str(mode))
                ctgp, tpp = (40, peak) if mode == 3 else (0, other)
                self.write(
                    "module/dell_nvpcf/parameters/ac_offsets", f"{ctgp} {tpp} {maximum} -40 0"
                )
                self.assertTrue(dbd.nvpcf(self.sys, target)["matches_18_plus"])
                self.assertFalse(dbd.nvpcf(self.sys, "DBD7")["matches_18_plus"])
                self.assertEqual(dbd.nvpcf(self.sys, "DBD4"), {})

    def test_detect_and_revert(self):
        info = dbd.inspect(self.sys)
        self.assertTrue(info["eligible"])
        self.assertEqual(info["current"], "DBD3")
        self.vault.write_bytes(b"18")
        self.assertEqual(dbd.inspect(self.sys)["reason"], "active")
        with self.assertRaises(ValueError):
            dbd.build(self.sys)
        self.vault.write_bytes(b"unrecognized")
        self.assertFalse(dbd.inspect(self.sys)["eligible"])
        self.vault.unlink()
        self.assertEqual(dbd.inspect(self.sys)["reason"], "unavailable")

    def test_reject_wrong_platform(self):
        for key, value in [
            ("product_name", "MB18250"),
            ("product_sku", "0D13"),
            ("bios_version", "1.2.3"),
            ("sys_vendor", "Other"),
        ]:
            with self.subTest(key=key):
                path = self.sys / "class/dmi/id" / key
                original = path.read_bytes()
                path.write_text(value)
                with self.assertRaises(ValueError):
                    dbd.build(self.sys)
                path.write_bytes(original)
        self.alias.write_text("pci:v000010DEd00002F38sv00001028sd00000D12bc03")
        self.assertFalse(dbd.inspect(self.sys)["eligible"])

    def test_require_onboard_device(self):
        self.write("bus/pci/devices/0000:30:00.0/firmware_node/path", r"\_SB_.PCI0.RP05.PXSX")
        self.assertFalse(dbd.inspect(self.sys)["eligible"])

    def test_offsets_compare_the_active_profile(self):
        self.assertEqual(dbd.nvpcf(self.sys, "DBD7"), {})
        self.write("module/dell_nvpcf/initstate", "live")
        offsets = self.write("module/dell_nvpcf/parameters/ac_offsets", "280 240 200 -40 0")
        profile = self.write("devices/platform/INTC1042:00/odvp0", "3")
        self.assertFalse(dbd.nvpcf(self.sys, "DBD7")["matches_18_plus"])
        offsets.write_text("280 464 200 -40 0")
        result = dbd.nvpcf(self.sys, "DBD7")
        self.assertEqual((result["ctgp_offset_W"], result["tpp_offset_W"]), (35, 58))
        self.assertTrue(result["matches_18_plus"])
        profile.write_text("0")
        self.assertFalse(dbd.nvpcf(self.sys, "DBD7")["matches_18_plus"])
        offsets.write_text("240 240 200 -40 0")
        for mode in ("0", "1", "2"):
            profile.write_text(mode)
            self.assertTrue(dbd.nvpcf(self.sys, "DBD7")["matches_18_plus"])
        offsets.write_text("240 240 200 -40 1")
        self.assertFalse(dbd.nvpcf(self.sys, "DBD7")["matches_18_plus"])
        offsets.write_text("incomplete")
        self.assertEqual(dbd.nvpcf(self.sys, "DBD7"), {})

    def test_package_limits_are_separate_from_power_readings(self):
        base = "class/powercap/intel-rapl:0/"
        self.write(base + "name", "package-0")
        enabled = self.write(base + "enabled", "1")
        for index, name, value in [(0, "short_term", "160000000"), (1, "long_term", "98000000")]:
            self.write(base + f"constraint_{index}_name", name)
            self.write(base + f"constraint_{index}_power_limit_uw", value)
        self.assertEqual(dbd.limits(self.sys), {"msr_pl1_W": 98, "msr_pl2_W": 160})
        enabled.write_text("0")
        self.assertEqual(dbd.limits(self.sys), {})

    def test_lockdown(self):
        self.write("kernel/security/lockdown", "none [integrity] confidentiality")
        self.assertEqual(dbd.inspect(self.sys)["reason"], "locked")
        with self.assertRaises(ValueError):
            dbd.command(self.args, self.sys)
        self.assertFalse(self.output.exists())

    def test_newc(self):
        data = dbd.build(self.sys)
        self.assertEqual(len(data) % 512, 0)
        self.assertEqual(data[:6], b"070701")
        size = int(data[54:62], 16)
        namesize = int(data[94:102], 16)
        self.assertEqual(data[110 : 110 + namesize], dbd.ARCHIVE_ENTRY + b"\0")
        start = (110 + namesize + 3) & ~3
        table = data[start : start + size]
        self.assertEqual(size, len(self.original))
        self.assertEqual(sum(table) % 256, 0)
        self.assertEqual(struct.unpack_from("<I", table, 24)[0], 4097)
        self.assertEqual(table[200:210], b"\xa4DBD7\xa4DBD1")
        self.assertEqual(
            [i for i, (x, y) in enumerate(zip(self.original, table)) if x != y],
            [9, 24, 204],
        )
        self.assertTrue(data[(start + size + 3 & ~3) + 110 :].startswith(b"TRAILER!!!\0"))
        self.assertEqual(self.table.read_bytes(), self.original)

    def test_unknown_or_duplicate_table(self):
        self.write("firmware/acpi/tables/SSDT42", self.original)
        with self.assertRaises(ValueError):
            dbd.build(self.sys)
        other = bytearray(self.original)
        other[100] = 1
        with self.assertRaises(ValueError):
            dbd.override(checksum(other), "DBD7")
        with self.assertRaises(ValueError):
            dbd.override(self.original[:-1], "DBD7")

    def test_file_export_is_exclusive(self):
        self.args.table = str(self.table)
        data = dbd.build(self.sys)
        dbd.command(self.args, self.sys)
        self.assertEqual(self.output.read_bytes(), data)
        self.output.write_bytes(b"keep")
        with self.assertRaises(FileExistsError):
            dbd.command(self.args, self.sys)
        self.assertEqual(self.output.read_bytes(), b"keep")

    def test_service_fallback(self):
        data = dbd.build(self.sys)
        with (
            patch.object(dbd, "build", side_effect=PermissionError),
            patch("client.request") as request,
        ):
            request.return_value = {
                "archive": base64.b64encode(dbd.archive(self.original, "DBD6")).decode()
            }
            with self.assertRaises(ValueError):
                dbd.command(self.args, self.sys)
            self.assertFalse(self.output.exists())
            request.return_value = {"archive": base64.b64encode(data).decode()}
            dbd.command(self.args, self.sys)
            self.assertEqual(self.output.read_bytes(), data)
            request.assert_called_with("DbdArchive")
