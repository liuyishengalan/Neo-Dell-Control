"""Synthetic sysfs fixtures only. No accesses to host firmware."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import dell_settings as hw


class SettingsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.enterContext(patch.object(hw, "SYS", self.root))
        self.vendor = self.root / "class/dmi/id/sys_vendor"
        self.vendor.parent.mkdir(parents=True)
        self.vendor.write_text("Dell Inc.\n")
        self.choice("fnLock", "Enabled")
        self.choice("fnMode", "EnableSecondary", "EnableSecondary;DisableStandard;")
        self.choice("light", "Bright", "Disabled;Dim;Bright;Auto")
        self.choice("timeoutAc", "1m", "5s;1m;Never")

    def choice(self, key, value, options="Disabled;Enabled;"):
        folder = self.root / hw.ATTRIBUTES / hw.NAMES[key]
        folder.mkdir(parents=True)
        (folder / "type").write_text("enumeration\n")
        (folder / "current_value").write_text(value + "\n")
        (folder / "possible_values").write_text(options)
        return folder

    def test_no_model_assumptions(self):
        items = hw.request()["items"]
        self.assertNotIn("graphics", items)
        self.assertNotIn("usb", items)
        self.choice("graphics", "Enabled")
        self.choice("usb", "Disabled")
        self.assertEqual(hw.request("graphics", "Disabled", "Enabled")["status"], "saved")
        self.assertEqual(hw.request("usb", "Enabled", "Disabled")["status"], "saved")
        self.vendor.write_text("Another vendor")
        self.assertEqual(hw.request()["status"], "unsupported")

    def test_independent_graphics_switches(self):
        self.choice("direct", "Enabled")
        self.assertEqual(hw.request("direct", "Disabled", "Enabled")["status"], "saved")
        self.choice("graphics", "Enabled")
        self.assertEqual(hw.request("direct", "Enabled", "Disabled")["items"]["graphics"]["current"], "Enabled")
        off = hw.request("graphics", "Disabled", "Enabled")
        self.assertNotIn("direct", off["items"])
        with self.assertRaises(ValueError):
            hw.request("direct", "Disabled", "Enabled")
        self.assertEqual(hw.request("graphics", "Enabled", "Disabled")["items"]["direct"]["current"], "Enabled")

    def test_optional_legacy_and_unreadable_switches(self):
        self.choice("optimus", "Enabled")
        self.choice("dock", "Enabled")
        switch = self.choice("switchable", "Enabled")
        self.assertEqual(hw.request("dock", "Disabled", "Enabled")["status"], "saved")
        items = hw.request("switchable", "Disabled", "Enabled")["items"]
        self.assertNotIn("dock", items)
        self.assertEqual(items["optimus"]["current"], "Enabled")
        self.choice("direct", "Enabled")
        (switch / "current_value").write_text("Unavailable")
        items = hw.request()["items"]
        self.assertNotIn("direct", items)
        self.assertNotIn("dock", items)
        forced = self.choice("usb", "Enabled")
        (forced / "dell_value_modifier").write_text("Disabled[ForceIf:LidSwitch=Disabled];")
        self.assertTrue(hw.request()["items"]["usb"]["locked"])
        with self.assertRaises(ValueError):
            hw.request("usb", "Disabled", "Enabled")

    def test_fresh_values_and_rules(self):
        self.assertEqual(hw.request("light", "Dim", "Auto")["status"], "stale")
        self.assertEqual(hw.request()["items"]["light"]["current"], "Bright")
        self.assertEqual(hw.request("light", "Disabled", "Bright")["status"], "saved")
        self.assertTrue(hw.request()["items"]["timeoutAc"]["locked"])
        self.assertNotIn("fnMode", hw.request("fnLock", "Disabled", "Enabled")["items"])
        self.choice("lid", "Enabled")
        opened = self.choice("open", "Enabled")
        (opened / "dell_modifier").write_text("[SuppressIfNot:LidSwitch=Enabled]")
        self.assertIn("open", hw.request()["items"])
        self.assertNotIn("open", hw.request("lid", "Disabled", "Enabled")["items"])

    def test_reject_unknown_and_read_only(self):
        for key, value in [("light", "Bright\n"), ("light", "100"), ("pl1", "25"),
                           ("../Admin", "Disabled"), ("", "Enabled")]:
            with self.assertRaises(ValueError):
                hw.request(key, value, "Bright")
        folder = self.choice("usb", "Disabled")
        (folder / "current_value").chmod(0o444)
        with self.assertRaises(ValueError):
            hw.request("usb", "Enabled", "Disabled")
        with patch.object(Path, "write_text", side_effect=OSError()):
            self.assertEqual(hw.request("light", "Auto", "Bright")["status"], "failed")
        with patch.object(Path, "write_text", return_value=4) as write:
            self.assertEqual(hw.request("light", "Auto", "Bright")["status"], "unverified")
            write.assert_called_once()

    def test_rapl_package_names_units_and_bounds(self):
        path = self.root / "class/powercap/intel-rapl:0"
        path.mkdir(parents=True)
        (path / "name").write_text("package-0")
        (path / "enabled").write_text("1")
        for i, name, watts in [(1, "long_term", 35), (0, "short_term", 65)]:
            (path / f"constraint_{i}_name").write_text(name)
            (path / f"constraint_{i}_power_limit_uw").write_text(str(watts * 1_000_000))
            (path / f"constraint_{i}_max_power_uw").write_text("90000000")
            (path / f"constraint_{i}_min_power_uw").write_text("5000000")
        items = hw.request()["items"]
        self.assertEqual(items["pl1"]["current"], "35000000")
        self.assertEqual(items["pl1"]["scale"], 1_000_000)
        for key, value in [("pl1", "1000000"), ("pl1", "90000000"), ("pl2", "91000000"),
                           ("pl2", "12000000"), ("pl1", "3e7"), ("pl1", "0")]:
            with self.assertRaises(ValueError):
                hw.request(key, value, items[key]["current"])
        self.assertEqual(hw.request("pl1", "30000000", "35000000")["status"], "saved")
        self.assertEqual((path / "constraint_1_power_limit_uw").read_text(), "30000000\n")
        (path / "constraint_1_max_power_uw").unlink()
        self.assertTrue(hw.request()["items"]["pl1"]["locked"])
        (path / "name").write_text("psys")
        self.assertNotIn("pl1", hw.request()["items"])

    def test_systemd_write_allowlist_covers_all_settings(self):
        unit = Path(__file__).with_name("packaging").joinpath("dell-control.service").read_text()
        for attr in hw.NAMES.values():
            self.assertIn(f"ReadWritePaths=-/sys/{hw.ATTRIBUTES}/{attr}/current_value\n", unit)
        self.assertNotIn("ReadWritePaths=-/sys/class/firmware-attributes\n", unit)
