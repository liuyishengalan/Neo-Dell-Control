import contextlib
import errno
import io
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import control as ctl


class Firmware:
    def __init__(self):
        self.tables = {0: [0, 2100, 3100, 4300], 1: [0, 2400, 3700]}
        self.temp = 45
        self.speed = 3100
        self.commands = []
        self.fail = None

    def __call__(self, op, i=0, v=0):
        if op >= ctl.TAKE:
            self.commands.append((op, i, v))
        if op == self.fail:
            raise OSError(errno.EIO, "rejected")
        if op == ctl.TEMP:
            return self.temp if i < 2 else 255
        if op in (ctl.STATE, ctl.SPEED, ctl.NOMINAL) and i not in self.tables:
            raise OSError(errno.EIO, "missing fan")
        if op == ctl.STATE:
            return 1
        if op == ctl.SPEED:
            return self.speed
        if op == ctl.NOMINAL:
            return (self.tables[i] + [65535])[v]


class MonitorTests(unittest.TestCase):
    def test_arm_cpu_without_model_name(self):
        with patch.object(ctl.os, "uname") as uname, patch.object(ctl, "read") as read:
            uname.return_value.machine = "aarch64"
            read.return_value = None
            self.assertEqual(ctl.machine()["cpu"], "ARM64")
            read.side_effect = lambda path: "Test SoC" if path.name == "machine" else None
            self.assertEqual(ctl.machine()["cpu"], "Test SoC")

    def test_watch_uses_live_readings_and_ddv_fallback(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(
            ctl, "SYS", Path(tmp)
        ), patch.object(ctl, "machine", return_value={}):
            smm, ddv = [Path(tmp) / "class/hwmon" / f"hwmon{i}" for i in range(2)]
            for folder, driver in [(smm, "dell_smm"), (ddv, "dell_ddv")]:
                folder.mkdir(parents=True)
                (folder / "name").write_text(driver)
                (folder / "fan1_input").write_text("2100")
                (folder / "temp1_input").write_text("48000")
            (ddv / "temp1_label").write_text("CPU")
            labels = {}
            with patch.object(ctl, "read", wraps=ctl.read) as lookup:
                first = ctl.status(labels)
                self.assertEqual(first["sensor_labels"]["temp1"], "CPU")
                (smm / "temp1_input").write_text("52000")
                second = ctl.status(labels)
                self.assertEqual(second["temperatures_C"]["temp1"], 52)
                accessed = [c.args[0] for c in lookup.call_args_list]
                self.assertEqual(accessed.count(ddv / "temp1_label"), 1)
                self.assertNotIn(ddv / "temp1_input", accessed)
                self.assertNotIn(ddv / "fan1_input", accessed)
            (smm / "temp1_input").write_text("")
            (smm / "fan1_input").write_text("")
            fallback = ctl.status(labels)
            self.assertEqual(fallback["temperatures_C"]["temp1"], 48)
            self.assertEqual(fallback["fans"]["fan1"]["rpm"], 2100)


class Tests(unittest.TestCase):
    def setUp(self):
        self.fw = Firmware()
        self.now = 0
        self.enterContext(
            patch.object(
                ctl,
                "status",
                return_value={"fans": {}, "temperatures_C": {}, "model": "test"},
            )
        )
        self.enterContext(patch.object(ctl.time, "monotonic", lambda: self.now))
        self.enterContext(patch.object(ctl.time, "sleep", self.tick))
        self.enterContext(contextlib.redirect_stdout(io.StringIO()))
        self.enterContext(contextlib.redirect_stderr(io.StringIO()))

    def tick(self, s):
        self.now += s

    def session(self, *args):
        plan = ctl.parser().parse_args(["set", *args])
        ctl.run(self.fw, plan, self.fw.tables, [0, 1])

    def test_discovery_read_only(self):
        self.assertEqual(ctl.discover(self.fw), (self.fw.tables, [0, 1]))
        self.session("--rpm", "1=3100", "--dry-run")
        self.assertFalse(self.fw.commands)

    def test_ioctl(self):
        def ioctl(fd, cmd, buf):
            self.assertEqual(cmd, 0xC0104401)
            self.assertEqual(struct.unpack("=4I", buf), (6, 1, 3428, 0))
            buf[12:] = struct.pack("=I", 12)

        with patch.object(ctl.fcntl, "ioctl", ioctl):
            self.assertEqual(ctl.port(5)(ctl.RPM, 1, 3428), 12)

    def test_invalid(self):
        for args in [
            ("--rpm", "1=4301"),
            ("--level", "1=-1"),
            ("--level", "3=1"),
            ("--rpm", "1=0", "--level", "1=0"),
            ("--curve", "1=25:2000,85:max"),
        ]:
            with self.assertRaises(ValueError):
                self.session(*args)
        self.fw.temp = 90
        with self.assertRaises(RuntimeError):
            self.session("--level", "1=0")
        self.assertFalse(self.fw.commands)

    def test_hot_start_at_fixed_maximum(self):
        self.fw.temp = 90
        self.session(
            "--level", "1=3", "--level", "2=2", "--seconds", "1"
        )
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_missing_channel(self):
        ctl.status.return_value["fans"]["fan3"] = {}
        with self.assertRaises(RuntimeError):
            self.session("--level", "1=1")
        self.assertFalse(self.fw.commands)

    def test_independent_targets_leave_profiles_untouched(self):
        with patch.object(ctl, "profile") as profile, patch.object(
            Path, "write_text"
        ) as write:
            self.session("--rpm", "1=3100", "--level", "2=2", "--seconds", "2")
            profile.assert_not_called()
            write.assert_not_called()
        self.assertIn((ctl.RPM, 0, 3100), self.fw.commands)
        self.assertIn((ctl.LEVEL, 1, 2), self.fw.commands)
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def pro_max(self):
        ctl.status.return_value["model"] = "Dell Pro Max 16 Plus MB16250"
        self.fw.tables = {
            0: [0, 4300, 5600],
            1: [0, 2400, 3700, 5400],
            2: [0, 2300, 3600, 4100],
        }

    def test_level3_stays_native_on_pro_max(self):
        self.pro_max()
        args = ctl.parser().parse_args(
            [
                "set",
                "--level",
                "1=2",
                "--level",
                "2=3",
                "--level",
                "3=3",
                "--seconds",
                "2",
            ]
        )
        reports = []
        ctl.run(self.fw, args, self.fw.tables, [0, 1], notify=reports.append)
        writes = [c for c in self.fw.commands if c[0] in (ctl.RPM, ctl.LEVEL)]
        self.assertEqual(
            writes, [(ctl.LEVEL, 0, 2), (ctl.LEVEL, 1, 3), (ctl.LEVEL, 2, 3)]
        )
        self.assertTrue(all(r["full"] for r in reports))
        self.assertEqual(reports[0]["fans"][2]["target_level"], 3)
        self.assertNotIn("target_rpm", reports[0]["fans"][2])

    def test_level3_curve_keeps_native_levels(self):
        self.pro_max()
        self.fw.temp = 69
        args = ctl.parser().parse_args(
            [
                "set",
                "--level-curve",
                "2=25:1,40:1,50:2,60:2,70:3,78:3,85:max",
                "--seconds",
                "4",
            ]
        )
        temps = iter([72, 70, 69, 69])
        reports = []

        def record(data):
            reports.append(data["fans"][2])
            self.fw.temp = next(temps)

        ctl.run(self.fw, args, self.fw.tables, [0, 1], notify=record)
        writes = [c for c in self.fw.commands if c[1] == 1]
        self.assertEqual(
            writes, [(ctl.LEVEL, 1, 2), (ctl.LEVEL, 1, 3), (ctl.LEVEL, 1, 2)]
        )
        self.assertEqual([r["target_level"] for r in reports], [2, 3, 3, 2])

    def test_level3_rejection_restores_without_retry(self):
        self.pro_max()

        def reject_third(op, i=0, v=0):
            if op == ctl.LEVEL and v == 3:
                self.fw.fail = op
            return self.fw(op, i, v)

        args = ctl.parser().parse_args(["set", "--level", "2=3"])
        with self.assertRaises(OSError):
            ctl.run(reject_third, args, self.fw.tables, [0, 1])
        self.assertEqual(
            [c for c in self.fw.commands if c[1] == 1], [(ctl.LEVEL, 1, 3)]
        )
        self.assertFalse(any(c[0] == ctl.RPM for c in self.fw.commands))
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_max_rpm_for_thirty_seconds(self):
        def firmware(op, i=0, v=0):
            if op == ctl.SPEED:
                return self.fw.tables[i][-1]
            return self.fw(op, i, v)

        args = ctl.parser().parse_args(
            ["set", "--rpm", "1=4300", "--rpm", "2=3700", "--seconds", "30"]
        )
        reports = []
        ctl.run(firmware, args, self.fw.tables, [0, 1], notify=reports.append)
        writes = [c for c in self.fw.commands if c[0] in (ctl.RPM, ctl.LEVEL)]
        self.assertEqual(writes, [(ctl.RPM, 0, 4300), (ctl.RPM, 1, 3700)])
        self.assertTrue(reports and all(report["full"] for report in reports))
        self.assertTrue(all(report["fixed_max"] for report in reports))
        self.assertEqual(self.now, 30)
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_curve_at_maximum_is_not_a_fixed_target(self):
        self.fw.temp = 85
        args = ctl.parser().parse_args(
            [
                "set",
                "--level-curve",
                "1=25:1,40:1,50:2,60:2,70:2,78:2,85:max",
                "--level",
                "2=2",
                "--seconds",
                "1",
            ]
        )
        reports = []
        ctl.run(self.fw, args, self.fw.tables, [0, 1], notify=reports.append)
        self.assertTrue(reports[0]["full"])
        self.assertFalse(reports[0]["fixed_max"])

    def test_timer_and_hold(self):
        self.session("--rpm", "1=3100", "--seconds", "2")
        self.assertEqual(
            self.fw.commands,
            [
                (ctl.TAKE, 0, 0),
                (ctl.LEVEL, 1, 1),
                (ctl.RPM, 0, 3100),
                (ctl.BEAT, 0, 0),
                (ctl.BEAT, 0, 0),
                (ctl.AUTO, 0, 0),
            ],
        )

    def test_curves(self):
        nodes = ctl.curve(
            "25:1000,40:2000,50:3000,60:3100,70:3400,78:3500,85:max", self.fw.tables[0]
        )
        self.assertEqual(ctl.interpolate(nodes, 45), 2500)
        self.assertEqual(ctl.interpolate(nodes, 90), 4300)
        self.session(
            "--level-curve", "1=25:0,40:1,50:2,60:2,70:2,78:2,85:max", "--seconds", "1"
        )
        self.assertIn((ctl.LEVEL, 0, 1), self.fw.commands)

    def test_rejection(self):
        self.fw.fail = ctl.RPM
        with self.assertRaises(OSError):
            self.session("--rpm", "1=3000")
        self.assertEqual(
            [c[0] for c in self.fw.commands], [ctl.TAKE, ctl.LEVEL, ctl.RPM, ctl.AUTO]
        )

    def test_overheat(self):
        with patch.object(ctl.time, "sleep", lambda _: setattr(self.fw, "temp", 95)):
            with self.assertRaisesRegex(RuntimeError, "90"):
                self.session("--level", "1=1")
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_max_rpm_continues_at_cutoff(self):
        def heat_up(seconds):
            self.now += seconds
            self.fw.temp = 90

        with patch.object(ctl.time, "sleep", heat_up):
            self.session(
                "--rpm", "1=4300", "--rpm", "2=3700", "--seconds", "2"
            )
        self.assertIn((ctl.RPM, 0, 4300), self.fw.commands)
        self.assertIn((ctl.RPM, 1, 3700), self.fw.commands)
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_curve_still_stops_at_cutoff(self):
        with patch.object(ctl.time, "sleep", lambda _: setattr(self.fw, "temp", 90)):
            with self.assertRaisesRegex(RuntimeError, "90"):
                self.session(
                    "--curve",
                    "1=25:1000,40:2000,50:3000,60:3100,70:3400,78:3500,85:max",
                    "--level",
                    "2=2",
                    "--seconds",
                    "30",
                )
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_mismatch(self):
        for args in [("--level", "1=2"), ("--rpm", "1=4300")]:
            self.now = 0
            with self.assertRaises(RuntimeError):
                self.session(*args)
            self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_interrupt(self):
        with patch.object(ctl.time, "sleep", side_effect=KeyboardInterrupt):
            with self.assertRaises(KeyboardInterrupt):
                self.session("--level", "1=1")
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_restore_failure(self):
        self.fw.fail = ctl.AUTO
        with self.assertRaisesRegex(RuntimeError, "BIOS"):
            self.session("--level", "1=1", "--seconds", "1")

    def test_profile(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "SYS", Path(tmp)):
            acpi = Path(tmp) / "firmware/acpi"
            acpi.mkdir(parents=True)
            (acpi / "platform_profile_choices").write_text("balanced quiet")
            self.assertEqual(ctl.profile("quiet")["profile"], "quiet")
            with self.assertRaises(ValueError):
                ctl.profile("unknown")

    def test_limits(self):
        fb = ctl.Feedback(ctl.RPM, 110, 0, 0)
        for t in range(16):
            fb.check(0, 1, 287, 2100, t, t)
        self.assertEqual(fb.above, 3)
        fb.check(0, 1, 110, 2100, 16, 16)
        self.assertEqual(fb.above, 0)
        with self.assertRaises(RuntimeError):
            fb.check(0, 1, 0, 2100, 17, 17)
        zero = ctl.Feedback(ctl.LEVEL, 0, 2400, 0)
        zero.check(0, 1, 2400, 2400, 10, 10)
        with self.assertRaises(RuntimeError):
            zero.check(0, 1, 2500, 2400, 10, 10)

    def test_live_plan_and_profile(self):
        import threading
        import queue

        changes = queue.Queue()

        def plan(rpm):
            return ctl.parser().parse_args(
                ["set", "--rpm", f"1={rpm}", "--seconds", "4"]
            )

        mode = {"mode": "quiet", "done": threading.Event()}

        def publish(row):
            if self.now == 0:
                changes.put(plan(3110))
            if self.now == 1:
                changes.put(mode)

        with patch.object(ctl, "profile") as write:
            ctl.run(
                self.fw,
                plan(3100),
                self.fw.tables,
                [0, 1],
                notify=publish,
                updates=changes,
            )
            write.assert_called_once_with("quiet")
        self.assertTrue(mode["done"].is_set())
        self.assertEqual(self.now, 4)
        self.assertEqual(self.fw.commands.count((ctl.RPM, 0, 3110)), 2)

    def test_desktop_heartbeat(self):
        args = ctl.parser().parse_args(["set", "--level", "1=1", "--seconds", "30"])
        ctl.run(self.fw, args, self.fw.tables, [0, 1], alive=lambda: self.now <= 7.5)
        self.assertEqual(self.now, 8)
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_rejected_trace(self):
        args = ctl.parser().parse_args(["set", "--level", "1=3", "--seconds", "30"])
        self.fw.fail = ctl.LEVEL
        records = []
        with self.assertRaises(OSError):
            ctl.run(self.fw, args, self.fw.tables, [0, 1], notify=records.append)
        sample = records[-1]["trace"][-1]
        self.assertEqual(
            (sample["target"], sample["rpm"], sample["level"]), (3, 3100, 1)
        )
        self.assertEqual(self.fw.commands[-1][0], ctl.AUTO)

    def test_guard_curve(self):
        args = ctl.parser().parse_args(
            [
                "set",
                "--curve",
                "1=25:0,40:2000,50:3000,60:3200,70:3400,78:3600,85:max",
                "--seconds",
                "6",
            ]
        )
        samples = []
        temps = [44, 42, 54, 55, 85]

        def record(data):
            samples.append((data["governed_C"], data["fans"][1]["target_rpm"]))
            if temps:
                self.fw.temp = temps.pop(0)

        ctl.run(self.fw, args, self.fw.tables, [0, 1], notify=record)
        self.assertEqual(
            samples,
            [(45, 2500), (45, 2500), (42, 2500), (54, 3080), (55, 3080), (85, 4300)],
        )

    def test_legacy_empty_slots(self):
        def call(op, i=0, v=0):
            if i >= 4 and op in (ctl.NOMINAL, ctl.SPEED, ctl.STATE):
                return 0
            return self.fw(op, i, v)

        self.assertEqual(ctl.discover(call)[0], self.fw.tables)

    def test_battery_flow(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            for k, v in dict(
                status="Discharging",
                power_now=12000000,
                energy_full=101000000,
                energy_full_design=100000000,
            ).items():
                (path / k).write_text(str(v))
            row = ctl.battery(path)
            self.assertEqual(row["power_W"], -12)
            self.assertEqual(row["health_pct"], 100)

    def test_power_sources(self):
        with tempfile.TemporaryDirectory() as tmp:
            supply = Path(tmp)
            self.assertIsNone(ctl.external_power(supply))
            for name, kind, online in (("ACAD", "Mains", 0), ("usb-port", "USB_C", 1)):
                path = supply / name
                path.mkdir()
                (path / "type").write_text(kind)
                (path / "online").write_text(str(online))
                self.assertEqual(ctl.external_power(supply), online)
            (supply / "usb-port/scope").write_text("Device")
            self.assertEqual(ctl.external_power(supply), 0)
            (supply / "ACAD/online").write_text("1")
            self.assertEqual(ctl.external_power(supply), 1)

    def test_charge_units_and_cycle_count(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            for k, v in dict(
                status="Discharging", cycle_count=37, serial_number="test-battery",
                voltage_now=12000000, voltage_min_design=11000000, current_now=-1200000,
                charge_now=2500000, charge_full=4000000, charge_full_design=5000000
            ).items():
                (path / k).write_text(str(v))
            data = ctl.battery(path)
            self.assertEqual((data["full_design_Wh"], data["full_Wh"], data["now_Wh"]),
                             (55, 44, 27.5))
            self.assertEqual((data["power_W"], data["cycles"], data["health_pct"]), (-14.4, 37, 80))
            self.assertNotIn("test-battery", str(data))
            (path / "serial_number").write_text("replacement")
            (path / "cycle_count").write_text("-1")
            self.assertNotEqual(data["pack_id"], ctl.battery(path)["pack_id"])
            self.assertIsNone(ctl.battery(path)["cycles"])


class ChargeTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        self.path = root / "class/power_supply/BAT0"
        self.path.mkdir(parents=True)
        self.set_value("start", 70)
        self.set_value("stop", 85)
        self.set_value("mode", "Standard [Custom]")
        self.writes = []
        self.enterContext(patch.object(ctl, "SYS", root))
        self.enterContext(patch.object(ctl, "write_charge", self.write))

    def set_value(self, key, value):
        (self.path / ctl.CHARGE_FILES[key]).write_text(str(value))

    def write(self, path, key, value):
        self.assertEqual(path, self.path)
        self.writes.append((key, value))
        if key == "mode":
            mode = (path / ctl.CHARGE_FILES[key]).read_text().split()
            value = " ".join(f"[{value}]" if m.strip("[]") == value else m.strip("[]") for m in mode)
        self.set_value(key, value)
        self.assertEqual(ctl.charge_state(path)["status"], "ready")

    def test_charge_order(self):
        self.assertEqual(ctl.charge_limit(-1, -1)["start"], 70)
        self.assertEqual(ctl.charge_limit(70, 85)["status"], "saved")
        self.assertFalse(self.writes)
        self.assertEqual(ctl.charge_limit(95, 100)["status"], "saved")
        self.assertEqual(ctl.charge_limit(50, 55)["status"], "saved")
        self.assertEqual(self.writes, [("stop", 100), ("start", 95),
                                       ("start", 50), ("stop", 55)])

    def test_charge_modes(self):
        self.assertEqual(ctl.charge_limit(0, 0)["mode"], "Standard")
        self.assertEqual(ctl.charge_limit(60, 80)["mode"], "Custom")
        self.assertEqual(self.writes, [("mode", "Standard"), ("start", 60),
                                       ("stop", 80), ("mode", "Custom")])

    def test_fast_requires_explicit_support(self):
        vendor = ctl.SYS / "class/dmi/id/sys_vendor"
        vendor.parent.mkdir(parents=True)
        self.set_value("mode", "[Standard] Custom Fast")
        self.assertFalse(ctl.charge_limit(-1, -1)["express"])
        with self.assertRaises(ValueError):
            ctl.charge_limit(-2, -2)
        self.assertEqual(self.writes, [])
        vendor.write_text("Dell Inc.")
        self.assertTrue(ctl.charge_limit(-1, -1)["express"])
        self.assertEqual(ctl.charge_limit(-2, -2)["mode"], "Fast")
        self.assertEqual(ctl.charge_limit(0, 0)["mode"], "Standard")
        self.assertEqual(self.writes, [("mode", "Fast"), ("mode", "Standard")])
        (self.path / ctl.CHARGE_FILES["start"]).unlink()
        self.assertFalse(ctl.charge_limit(-1, -1)["custom"])
        self.assertEqual(ctl.charge_limit(-2, -2)["status"], "saved")
        with self.assertRaises(ValueError):
            ctl.charge_limit(50, 60)

    def test_charge_validation(self):
        for values in [(49, 55), (80, 84), (70, 101), (-1, 75), (0, 85)]:
            with self.assertRaises(ValueError):
                ctl.charge_limit(*values)
        self.set_value("mode", "[Adaptive] Standard")
        self.assertEqual(ctl.charge_limit(60, 80)["status"], "unsupported")
        (self.path / ctl.CHARGE_FILES["mode"]).unlink()
        self.assertEqual(ctl.charge_limit(-1, -1)["status"], "unsupported")
        self.assertFalse(self.writes)

    def test_charge_rollback(self):
        for silent in [True, False]:
            def reject(path, key, value):
                if key == "stop" and value == 80:
                    if silent:
                        return
                    raise OSError("Firmware rejected the change")
                self.write(path, key, value)

            with patch.object(ctl, "write_charge", reject):
                state = ctl.charge_limit(60, 80)
            self.assertEqual((state["status"], state["start"], state["stop"]),
                             ("failed", 70, 85))
