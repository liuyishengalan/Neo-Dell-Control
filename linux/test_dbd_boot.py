"""Exercise power selection with synthetic firmware and a temporary GRUB directory."""

import json
import os
import struct
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

import client
import control
import dbd
import dbd_boot as boot
from test_dbd import DbdFixture, checksum, digest

CMDLINE = "BOOT_IMAGE=/vmlinuz-linux root=UUID=abcd rw loglevel=5 nvidia-drm.modeset=1"
CONFIG = """set default="0"
set timeout_style=menu
set timeout=5
menuentry 'Arch Linux' --id linux {
    load_video
    set gfxpayload=keep
    insmod fat
    search --no-floppy --fs-uuid --set=root 12AB-CD34
    linux /vmlinuz-linux root=UUID=abcd rw loglevel=5 nvidia-drm.modeset=1
    initrd /intel-ucode.img /initramfs-linux.img
}
if [ -f ${config_directory}/custom.cfg ]; then
    source ${config_directory}/custom.cfg
fi
"""


def environment(mode):
    return f"# GRUB Environment Block\ndell_dbd={mode}\n".encode().ljust(1024, b"#")


class BootTests(DbdFixture):
    def setUp(self):
        super().setUp()
        self.grub = self.sys / "boot/grub"
        self.grub.mkdir(parents=True)
        self.entry = boot.parse_entry(CONFIG, CMDLINE)
        self.write("boot/grub/grub.cfg", CONFIG)
        self.write("boot/grub/grubenv", "unchanged")
        self.stock = self.snapshot()
        self.archive = dbd.build(self.sys)
        self.enterContext(patch.object(boot, "SYS", self.sys))
        self.enterContext(patch.object(boot, "GRUB", self.grub))
        self.enterContext(patch.object(boot, "boot_partition", return_value=0))
        self.enterContext(patch.object(boot, "trusted", side_effect=lambda path: path.lstat()))
        self.preflight = self.enterContext(
            patch.object(boot, "preflight", return_value=(CONFIG.encode(), "a" * 64, *self.entry))
        )
        self.nv = self.enterContext(patch.object(boot, "nv_installed", return_value=True))
        self.state = self.enterContext(
            patch.object(client, "request", return_value={"active": False})
        )
        self.run = self.enterContext(patch.object(boot.subprocess, "run"))
        self.enterContext(patch.object(boot, "environment", side_effect=environment))
        table = bytearray(dbd.NV_TABLE_SIZE)
        table[0:4] = b"SSDT"
        table[16:24] = b"NvdTable"
        for offset in (0xA38, 0xA3D, 0xAA5, 0xAAA, 0xB11, 0xB16):
            struct.pack_into("<I", table, offset, 0x55AA55AA)
        self.enterContext(patch.object(dbd, "NV_TABLE_SHA256", digest(checksum(table))))
        struct.pack_into("<I", table, 0xA38, 0xDEAD0000)
        self.nvtable = self.write("firmware/acpi/tables/SSDT21", checksum(table))

    def snapshot(self):
        return {p.name: p.read_bytes() for p in self.grub.iterdir()}

    def test_each_group_and_restore_after_hardware_change(self):
        for gpu, source, target in [
            (None, "DBD0", "DBD4"),
            ("2D39", "DBD1", "DBD5"),
            ("2F38", "DBD2", "DBD6"),
            ("2C39", "DBD3", "DBD7"),
        ]:
            with self.subTest(target=target):
                self.configure(gpu, source)
                mode = "once-nv" if gpu else "once"
                self.assertEqual(boot.status()["nvidia_available"], bool(gpu))
                if not gpu:
                    with self.assertRaises(ValueError):
                        boot.change("once-nv")
                boot.change(mode)
                files, selected = boot.installed()
                self.assertEqual(selected, mode)
                name = boot.ARCHIVES[target]
                self.assertEqual(files[name], dbd.archive(self.original, target))
                self.assertIn(name.encode(), files[boot.MENU])
                self.assertIn(target.encode(), files[boot.MENU])
                self.assertEqual(dbd.NV_BOOT_ARG.encode() in files[boot.MENU], bool(gpu))
                if target == "DBD7":
                    self.configure("2F38", "DBD2")
                else:
                    self.configure("2C39", "DBD3")
                self.assertFalse(boot.status()["available"])
                self.assertTrue(boot.status()["managed"])
                with self.assertRaises(ValueError):
                    boot.change("persistent")
                boot.change("stock")
                self.assertEqual(self.snapshot(), self.stock)

    def test_uma_automatically_uses_intel_only(self):
        self.configure(None, "DBD0")
        self.nv.return_value = False
        self.run.return_value = subprocess.CompletedProcess(
            [], 0, json.dumps({"mode": "once", "exclusive": True})
        )
        with (
            patch.object(os, "access", return_value=True),
            patch.object(boot, "diagnostics", side_effect=lambda i: i),
        ):
            self.assertEqual(boot.request("once")["mode"], "once")
        self.assertEqual(self.run.call_args.args[0], ["/usr/bin/pkexec", boot.HELPER, "once"])

    def test_reject_combined_sets_of_owned_files(self):
        boot.change("persistent")
        self.write("boot/grub/" + boot.ARCHIVES["DBD5"], dbd.archive(self.original, "DBD5"))
        saved = self.snapshot()
        with self.assertRaises(ValueError):
            boot.change("stock")
        self.assertEqual(self.snapshot(), saved)

    def test_trial_persist_and_restore(self):
        self.assertEqual(boot.status()["mode"], "stock")
        self.run.assert_not_called()
        boot.change("once-nv")
        files, mode = boot.installed()
        self.assertEqual(mode, "once-nv")
        self.assertEqual(files[boot.ARCHIVES["DBD7"]], self.archive)
        self.assertIn(
            b"initrd /intel-ucode.img /grub/dell-control-dbd7.cpio /initramfs-linux.img",
            files[boot.MENU],
        )
        self.assertIn(b"dell_nvpcf.enabled=1", files[boot.MENU])
        self.assertNotIn(b"NvdTable", files[boot.ARCHIVES["DBD7"]])
        self.assertIn(b"../vmlinuz-linux", files[boot.SUMS])
        self.assertIn(b"save_env", files[boot.MENU])
        self.state.assert_called_with("State")
        self.write("boot/grub/" + boot.ENV, environment("spent"))
        self.assertEqual(boot.status()["mode"], "spent")
        self.vault.write_bytes(b"18")
        with self.assertRaises(ValueError):
            boot.change("persistent-nv")
        patched = dbd.override(self.original, "DBD7")
        self.table.write_bytes(patched)
        boot.change("persistent-nv")
        later, mode = boot.installed()
        self.assertEqual(mode, "persistent-nv")
        for key in [boot.MENU, boot.ARCHIVES["DBD7"], boot.SUMS]:
            self.assertEqual(files[key], later[key])
        self.preflight.side_effect = ValueError("Kernel changed")
        status = boot.status()
        self.assertTrue(status["managed"])
        self.assertFalse(status["available"])
        self.vault.unlink()
        self.write("class/dmi/id/bios_version", "9.9.9")
        boot.change("stock")
        self.assertEqual(self.snapshot(), self.stock)

    def test_nv_missing_or_unreviewed(self):
        self.nv.return_value = False
        with self.assertRaises(ValueError):
            boot.change("once-nv")
        self.nv.return_value = True
        bad = bytearray(self.nvtable.read_bytes())
        bad[0x1100] ^= 1
        self.nvtable.write_bytes(checksum(bad))
        with self.assertRaises(ValueError):
            boot.change("once-nv")
        self.assertEqual(self.stock, self.snapshot())
        boot.change("once")
        self.assertEqual(boot.installed()[1], "once")
        boot.change("stock")
        self.assertEqual(self.snapshot(), self.stock)

    def test_service_preflight_reports_only_verified_table_flags(self):
        self.assertEqual(dbd.verify_tables(self.sys), {"intel": True, "nvidia": True})
        # The daemon can start before the vault driver. Never cache that race.
        self.vault.unlink()
        patched = dbd.override(self.original, "DBD7")
        self.table.write_bytes(patched)
        self.assertEqual(dbd.verify_tables(self.sys), {"intel": True, "nvidia": True})
        self.nvtable.write_bytes(b"unrecognized")
        self.assertEqual(dbd.verify_tables(self.sys), {"intel": True, "nvidia": False})
        self.write("firmware/acpi/tables/SSDT23", self.original)
        self.assertEqual(dbd.verify_tables(self.sys), {"intel": False, "nvidia": False})

    def test_no_authorization_prompt_for_incompatible_tables_or_session(self):
        with patch.object(os, "access", return_value=True):
            for state in (
                {"active": True},
                {"active": False, "dbd_tables": {"intel": True, "nvidia": False}},
                {"active": False, "dbd_tables": {"intel": False, "nvidia": True}},
            ):
                self.state.return_value = state
                with self.assertRaises((ValueError, RuntimeError)):
                    boot.request("once")
            self.run.assert_not_called()
            self.state.return_value = {
                "active": False,
                "dbd_tables": {"intel": True, "nvidia": False},
            }
            boot.change("once")
            self.state.return_value = {"active": True}
            boot.change("stock")
        self.assertEqual(self.snapshot(), self.stock)

    def test_integrity_and_duplicate_checks(self):
        self.write("firmware/acpi/tables/SSDT22", self.nvtable.read_bytes())
        with self.assertRaises(ValueError):
            boot.change("persistent-nv")
        self.nvtable.write_bytes(b"missing")
        boot.change("persistent-nv")
        self.write("boot/grub/" + boot.MENU, b"# user edit\n")
        edited = self.snapshot()
        for mode in ("stock", "persistent", "once-nv"):
            with self.assertRaises(ValueError):
                boot.change(mode)
        self.assertEqual(self.snapshot(), edited)

    def test_never_clobber_foreign_custom_cfg(self):
        self.write("boot/grub/custom.cfg", b"# my entries\n")
        expected = self.snapshot()
        self.assertFalse(boot.status()["managed"])
        for mode in boot.MODES:
            with self.assertRaises(ValueError):
                boot.change(mode)
        self.assertEqual(self.snapshot(), expected)
        self.run.assert_not_called()

    def test_machine_gate_and_session_guard(self):
        for state in ({"active": True}, {"restore_failed": True, "active": False}, {}):
            self.state.return_value = state
            with self.assertRaises(RuntimeError):
                boot.change("once-nv")
        self.assertEqual(self.snapshot(), self.stock)
        self.write("class/dmi/id/product_name", "Dell Pro Max 18 Plus MB18250")
        self.assertFalse(boot.status()["exclusive"])
        self.assertFalse(boot.status()["available"])
        for mode in boot.MODES:
            with self.assertRaises(ValueError):
                boot.change(mode)
        self.assertEqual(self.snapshot(), self.stock)

    def test_entry_publish_failure_and_recovery(self):
        original = boot.publish

        def fail_on_menu(name, data, fd):
            if name == boot.MENU:
                raise OSError("Full partition")
            original(name, data, fd)

        with patch.object(boot, "publish", side_effect=fail_on_menu), self.assertRaises(OSError):
            boot.change("once-nv")
        self.assertEqual(self.stock, self.snapshot())
        boot.change("once-nv")
        old = self.snapshot()
        with patch.object(os, "replace", side_effect=OSError), self.assertRaises(OSError):
            boot.change("persistent")
        self.assertEqual(self.snapshot(), old)
        self.assertEqual(boot.installed()[1], "once-nv")

    def test_file_appearing_during_staging_is_preserved(self):
        original = boot.publish

        def conflict(name, data, directory):
            if name == boot.MENU:
                (self.grub / name).write_bytes(b"# another editor")
            original(name, data, directory)

        with (
            patch.object(boot, "publish", side_effect=conflict),
            self.assertRaises(FileExistsError),
        ):
            boot.change("once")
        self.assertEqual(self.snapshot(), {**self.stock, boot.MENU: b"# another editor"})

    def test_initial_write_failures_are_inert(self):
        with patch.object(os, "replace", side_effect=OSError), self.assertRaises(OSError):
            boot.change("once-nv")
        self.assertEqual(self.stock, self.snapshot())
        with (
            patch.object(os, "fsync", side_effect=[None, OSError(), None]),
            self.assertRaises(OSError),
        ):
            boot.change("once-nv")
        self.assertEqual(self.stock, self.snapshot())

    def test_status_distinguishes_absent_services_and_offsets(self):
        self.write("class/power_supply/AC/online", "1")
        self.write("firmware/acpi/platform_profile", "performance")
        self.write("devices/platform/INTC1042:00/odvp0", "3")
        self.write("devices/platform/INTC1042:00/uuids/current_uuid", "INVALID\n")
        self.state.return_value = {
            "active": False,
            "power_W": {"package-0": 43.25},
            "dbd_tables": {"intel": True, "nvidia": True},
        }
        self.run.side_effect = [
            subprocess.CompletedProcess([], 0, "LoadState=not-found\nActiveState=inactive\n"),
            subprocess.CompletedProcess([], 0, "LoadState=loaded\nActiveState=active\n"),
        ]
        info = boot.request("status")
        self.assertEqual(info["ac_online"], 1)
        self.assertEqual(info["odv0"], 3)
        self.assertEqual(info["cpu_package_W"], 43.25)
        self.assertEqual(info["verified_tables"], {"intel": True, "nvidia": True})
        self.assertEqual(info["dptf_uuid"], "INVALID")
        self.assertEqual(info["thermald"], "not-found")
        self.assertEqual(info["nvidia-powerd"], "active")
        self.assertEqual(info["nvpcf"], {})
        self.assertEqual(self.snapshot(), self.stock)

    def test_gpu_readout_handles_sleep_and_optional_limits(self):
        slot = dbd.inspect(self.sys)["gpu_pci"]
        state = self.write(f"bus/pci/devices/{slot}/power/runtime_status", "suspended")
        self.assertEqual(control.nvidia_sample(self.sys, slot, limits=True), {})
        self.run.assert_not_called()
        state.write_text("active")
        self.run.return_value = subprocess.CompletedProcess([], 0, "43.1, 51, 115, 150")
        self.assertEqual(
            control.nvidia_sample(self.sys, slot, limits=True),
            {"draw_W": 43.1, "temperature_C": 51, "default_W": 115, "enforced_W": 150},
        )
        self.assertIn(slot, self.run.call_args.args[0])
        self.run.return_value = subprocess.CompletedProcess([], 0, "0, 47, [N/A], [N/A]")
        self.assertEqual(
            control.nvidia_sample(self.sys, slot, limits=True), {"draw_W": 0, "temperature_C": 47}
        )
        self.run.return_value = subprocess.CompletedProcess([], 0, "NaN, 200, -1, infinity")
        self.assertEqual(control.nvidia_sample(self.sys, slot, limits=True), {})
        self.run.side_effect = subprocess.TimeoutExpired("nvidia-smi", 1)
        self.assertEqual(control.nvidia_sample(self.sys, slot, limits=True), {})

    def test_cli_input_and_helper_boundary(self):
        for switches in (
            ["--boot", "once"],
            ["--boot", "persistent", "--table", "/tmp/invalid", "--accept-risk"],
            ["--boot", "stock", "--dbd-only"],
            ["--boot", "once", "--export", "/tmp/invalid", "--accept-risk"],
            ["--boot", "status", "--accept-risk"],
            ["--dbd-only"],
        ):
            with self.subTest(switches=switches), self.assertRaises(ValueError):
                dbd.command(control.parser().parse_args(["dbd", *switches]), self.sys)
        self.run.assert_not_called()
        for extra, mode in [([], "once-nv"), (["--dbd-only"], "once")]:
            args = control.parser().parse_args(["dbd", "--boot", "once", "--accept-risk", *extra])
            self.run.return_value = subprocess.CompletedProcess(
                [], 0, json.dumps({"mode": mode, "exclusive": True})
            )
            with (
                patch.object(os, "access", return_value=True),
                patch.object(boot, "diagnostics", side_effect=lambda i: i),
            ):
                self.assertEqual(dbd.command(args, self.sys)["mode"], mode)
            self.assertEqual(self.run.call_args.args[0], ["/usr/bin/pkexec", boot.HELPER, mode])
        with patch.object(os, "access", return_value=True):
            self.run.return_value = subprocess.CompletedProcess([], 126)
            with self.assertRaisesRegex(RuntimeError, "authorization"):
                boot.request("stock")
        self.assertEqual(self.snapshot(), self.stock)


class GrubTests(unittest.TestCase):
    def test_require_enabled_module_and_readback(self):
        def output(text):
            return subprocess.CompletedProcess([], 0, text)

        with (
            patch.object(Path, "is_file", return_value=True),
            patch.object(subprocess, "run") as run,
        ):
            run.side_effect = [output("2"), output("enabled:bool\nac_offsets:Last offsets")]
            self.assertTrue(boot.nv_installed())
            run.side_effect = [output("2"), output("enabled:bool")]
            self.assertFalse(boot.nv_installed())
            run.side_effect = [output("2"), output("")]
            self.assertFalse(boot.nv_installed())
            run.side_effect = [output("1")]
            self.assertFalse(boot.nv_installed())
            run.side_effect = subprocess.TimeoutExpired("modinfo", 5)
            self.assertFalse(boot.nv_installed())

    def test_require_exact_entry(self):
        arg = " " + dbd.NV_BOOT_ARG
        self.assertEqual(boot.parse_entry(CONFIG, CMDLINE), boot.parse_entry(CONFIG, CMDLINE + arg))
        for before, after in [
            ("set timeout=5", "set timeout=0"),
            ('set default="0"', 'set default="1"'),
            ("source ${config_directory}", "#source ${config_directory}"),
            ("nvidia-drm.modeset=1", "$params"),
            ("initrd /intel-ucode.img", "initrd /user.cpio"),
            ("load_video", "configfile /bad"),
            ("Arch Linux", "Other"),
            ("12AB-CD34", "12AB-CD34;reboot"),
        ]:
            with self.subTest(change=after), self.assertRaises(ValueError):
                boot.parse_entry(CONFIG.replace(before, after), CMDLINE)
        with self.assertRaises(ValueError):
            boot.parse_entry(CONFIG, CMDLINE + " quiet")

    def test_private_environment(self):
        for mode in ("persistent-nv", "once-nv", "persistent", "once", "spent"):
            self.assertEqual(boot.parse_mode(environment(mode)), mode)
        for bad in (b"short", environment("bad"), environment("once\nnext_entry=Windows")):
            with self.assertRaises(ValueError):
                boot.parse_mode(bad)

    @unittest.skipUnless(
        Path(boot.EDIT).is_file() and Path(boot.CHECK).is_file(), "GRUB tools not installed"
    )
    def test_local_grub_tools(self):
        for mode in ("once", "persistent-nv"):
            self.assertEqual(boot.parse_mode(boot.environment(mode)), mode)
        for target in dbd.STOCK:
            data = boot.menu("3.3.2", *boot.parse_entry(CONFIG, CMDLINE), target)
            subprocess.run([boot.CHECK], input=data, check=True, timeout=5)
