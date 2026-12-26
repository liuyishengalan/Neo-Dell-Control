"""Optional ACPICA tests using the two original, reviewed SSDTs.

Set DELL_CONTROL_ACPI_FIXTURES to a directory containing PDatTabl.aml and
NvdTable.aml extracted from a supported BIOS. No binaries are distributed.
"""

import ast
import hashlib
import os
import re
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path

import dbd

FIXTURES = os.getenv("DELL_CONTROL_ACPI_FIXTURES")
DSDT = r"""
DefinitionBlock ("", "DSDT", 2, "LOCAL", "DBDTEST", 1) {
    Name (BMID, Zero)
    Scope (\_SB) {
        Device (PC00) {
            Name (_HID, "PNP0A08")
            Device (RP09) {
                Name (_ADR, One)
                Device (PXSX) {
                    Name (_ADR, 2)
                    Name (NDID, 0x2C39)
                    Name (FDBO, Zero)
                }
            }
        }
        Name (ODV0, 3)
        Device (NPCF) { Name (_HID, "NVDA0820") }
        External (\_SB.NPCF.NPCF, MethodObj, IntObj, {IntObj,IntObj,IntObj,BuffObj})
        External (\_SB.PLDT.GDDV, MethodObj)
        Method (DGET, 2, Serialized) {
            \BMID = Arg0
            \_SB.PC00.RP09.PXSX.NDID = Arg1
            Return (\_SB.PLDT.GDDV())
        }
        Method (QURY, 3, Serialized) {
            \BMID = Arg0
            \_SB.PC00.RP09.PXSX.NDID = Arg1
            ODV0 = Arg2
            Return (\_SB.NPCF.NPCF(Zero, 0x0200, 2, Buffer (0x31) {}))
        }
    }
}
"""


def package(data):
    # AML PkgLength includes the length bytes themselves.
    length = len(data) + 2
    if length >= 4096:
        length += 1
        return bytes([0x80 | length & 15, (length >> 4) & 255, length >> 12]) + data
    return bytes([0x40 | length & 15, length >> 4]) + data


def ssdt(header, body):
    out = bytearray(header + body)
    struct.pack_into("<I", out, 4, len(out))
    out[16:24] = b"TESTGRPH"
    out[9] = (out[9] - sum(out)) % 256
    return out


@unittest.skipUnless(FIXTURES, "Optional firmware fixtures not supplied")
class AcpiTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)

    def compile(self, code):
        (self.work / "fixture.asl").write_text(code)
        subprocess.run(
            ["iasl", "fixture.asl"],
            cwd=self.work,
            check=True,
            timeout=10,
            stdout=subprocess.DEVNULL,
        )

    def evaluate(self, calls, *files):
        result = subprocess.run(
            ["acpiexec", "-di", "-b", ";".join(calls), "fixture.aml", *files],
            cwd=self.work,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
            check=True,
            timeout=20,
        ).stdout
        self.assertNotIn("Error", result)
        responses = [
            bytes.fromhex(
                "".join(re.findall(r"^    [0-9A-F]{4}: ([0-9A-F ]+) //", part, re.MULTILINE))
            )
            for part in result.split("Evaluation of ")[1:]
        ]
        self.assertEqual(len(responses), len(calls))
        return responses

    def test_dptf_selection(self):
        original = (Path(FIXTURES) / "PDatTabl.aml").read_bytes()
        vaults = {}
        for match in re.finditer(rb"\x08DBD([0-8])", original):
            start = original.index(b"\xe5\x1f\x94\0", match.end())
            size = 148 + struct.unpack_from("<I", original, start + 140)[0]
            vaults[int(match[1])] = original[start : start + size]
        for i in range(8):
            self.assertEqual(dbd.VAULTS[hashlib.sha256(vaults[i]).hexdigest()], f"DBD{i}")
        self.compile(DSDT)
        # The same live table must retain both fallback returns, the other
        # display groups, the 18 Plus branches and the unrelated BMID=5 board.
        devices = [
            (0x2DB8, 1),
            (0x2D39, 1),
            (0x2D2C, 1),
            (0x2F38, 2),
            (0x2C39, 3),
            (0x2C38, 3),
            (0x2C2C, 3),
        ]
        cases = [(1, 0, 0, 4)] + [(0, gpu, n, n + 4) for gpu, n in devices]
        cases += [(2, gpu, n + 4, None) for gpu, n in devices]
        cases += [
            (3, 0, 4, None),
            (5, 0, 8, None),
            (0, 0xFFFF, 1, None),
            (0, 0, 1, None),
            (2, 0xFFFF, 5, None),
            (4, 0, 0, None),
        ]
        calls = [rf"evaluate \_SB.DGET {board} {gpu:#x}" for board, gpu, _, _ in cases]
        (self.work / "stock.aml").write_bytes(original)
        self.assertEqual(self.evaluate(calls, "stock.aml"), [vaults[n] for _, _, n, _ in cases])
        for i in range(4, 8):
            target = f"DBD{i}"
            with self.subTest(target=target):
                patched = dbd.override(original, target)
                self.assertEqual(hashlib.sha256(patched).hexdigest(), dbd.OVERRIDE_SHA256[target])
                self.assertEqual(
                    hashlib.sha256(dbd.archive(original, target)).hexdigest(),
                    dbd.ARCHIVE_SHA256[target],
                )
                self.assertEqual(sum(a != b for a, b in zip(original, patched)), 3)
                (self.work / "patched.aml").write_bytes(patched)
                self.assertEqual(
                    self.evaluate(calls, "patched.aml"),
                    [vaults[i if dest == i else n] for _, _, n, dest in cases],
                )

    def test_all_nvpcf_get_bytes(self):
        nv = (Path(FIXTURES) / "NvdTable.aml").read_bytes()
        self.assertEqual(hashlib.sha256(nv).hexdigest(), dbd.NV_TABLE_SHA256)
        source = Path(__file__).with_name("dell_nvpcf.c").read_text()
        raw = source.split("policy[] __initconst = {")[1].split("};")[0]
        policy = bytes(
            ord(n) if isinstance(n, str) else n for n in ast.literal_eval("[" + raw + "]")
        )
        self.compile(DSDT)
        # Keep only the reviewed NVPU, CKNG and NPCF definitions and their
        # named constants. Exclude all memory and device operation regions.
        gpu = nv[0xE44:0x10F8] + nv[0x14FC:0x1502] + nv[0x1522:0x1639]
        npcf = nv[0x2948:0x29C6] + nv[0x2D53:0x3E49]
        scope = b"\x10" + package(b"\x5c\x2f\x04_SB_PC00RP09PXSX" + gpu)
        scope += b"\x10" + package(b"\x5c\x2e_SB_NPCF" + npcf)
        (self.work / "names.aml").write_bytes(ssdt(nv[:36], scope))
        method = b"\x5c\x2f\x05_SB_PC00RP09PXSXNVCT\x08" + nv[0x1100:0x13F6]
        for filename, suffix in [("stock.aml", b""), ("patched.aml", policy)]:
            data = ssdt(nv[:36], b"\x14" + package(method + suffix))
            (self.work / filename).write_bytes(data)
        supported = (0x2C39, 0x2C38, 0x2C2C, 0x2F38, 0x2DB8, 0x2D39, 0x2D2C)
        for gpu_id in (*supported, 0x28B8, 0x2C3A):
            calls = [
                rf"evaluate \_SB.QURY {board} {gpu_id:#x} {profile}"
                for board in (0, 2)
                for profile in (0, 1, 2, 3, 2, 3)
            ]
            with self.subTest(gpu=gpu_id):
                stock = self.evaluate(calls, "names.aml", "stock.aml")
                # Unknown generations can return the firmware's short rejection buffer.
                if gpu_id in supported:
                    self.assertTrue(all(len(response) == 49 for response in stock))
                patched = self.evaluate(calls, "names.aml", "patched.aml")
                self.assertEqual(patched, stock[6:] * 2 if gpu_id in supported else stock)
                if gpu_id in supported:
                    target = dbd.GPU_TARGET[f"{gpu_id:04X}"]
                    performance, other, _ = dbd.NV_OFFSETS[target]
                    for profile, response in enumerate(patched[:4]):
                        fields = tuple(struct.unpack_from("<H", response, k)[0] for k in (5, 25))
                        self.assertEqual(fields, performance if profile == 3 else other)
