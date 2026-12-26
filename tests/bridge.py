"""Run with the CHECK build only. No commands are sent to a production bridge."""
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import unittest


class BridgeTest(unittest.TestCase):
    def launch(self, recovery=False, **settings):
        executable = Path(BRIDGE).resolve()
        if executable.name != "BridgeTest.exe":
            raise ValueError("Expected BridgeTest.exe")
        command = [str(executable)]
        if recovery:
            command.append("--recovery")
        if os.name != "nt":
            command.insert(0, "mono")
        self.proc = subprocess.Popen(
            command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            env={**os.environ, **settings}, encoding="utf-8",
        )
        self.addCleanup(self.finish)
        state = self.send("State")
        self.assertEqual(state["sample"]["bios"], "Test")
        self.assertEqual(state["result"]["tables"]["1"], [0, 4300, 5600])
        self.assertFalse(state["result"]["active"])
        return state["sample"]

    def finish(self):
        self.proc.stdin.close()
        self.assertEqual(self.proc.wait(12), 0)
        self.proc.stdout.close()

    def send(self, method, **plan):
        if method in ("Start", "Apply"):
            plan = dict(dict(level=[], rpm=[], level_curve=[], curve=[], seconds=30), **plan)
        self.proc.stdin.write(json.dumps(dict(method=method, plan=plan)) + "\n")
        self.proc.stdin.flush()
        response = json.loads(self.proc.stdout.readline())
        self.assertEqual(response["method"], method)
        return response

    def test_session(self):
        self.launch()
        self.assertEqual(self.send("ServiceTag")["result"]["tag"], "ABC1234")
        self.assertEqual(self.send("Probe")["result"]["2"][-1], 5400)
        for plan in [dict(rpm=["1=6001"]), dict(level=["1=1"], rpm=["1=0"]),
                     dict(rpm=["3=4100"]), dict(level_curve=["2=25:1,85:3"]), {}]:
            self.assertIn("error", self.send("Start", **plan))
        start = self.send("Start", rpm=["1=5600", "2=5400"])["result"]
        self.assertTrue(start["active"] and start["full"])
        self.assertEqual(start["fans"]["1"]["target_rpm"], 5600)
        self.assertIn("error", self.send("Auto"))
        time.sleep(1.1)
        applied = self.send("Apply", rpm=["1=0"])["result"]
        self.assertEqual(applied["fans"]["1"]["target_rpm"], 0)
        self.assertEqual(applied["fans"]["2"]["target_level"], 2)
        self.assertLess(applied["remaining_s"], start["remaining_s"])
        curves = self.send(
            "Apply", seconds=0,
            level_curve=["1=25:1,40:1,50:1,60:2,70:2,78:2,85:2"],
            curve=["2=25:900,40:1500,50:3000,60:3500,70:4000,78:4600,85:5400"],
        )["result"]
        self.assertEqual(curves["fans"]["1"]["target_level"], 1)
        self.assertEqual(curves["fans"]["2"]["target_rpm"], 3000)
        self.assertIsNone(curves["remaining_s"])
        self.assertTrue(self.send("Profile", mode="quiet")["result"]["active"])
        self.assertFalse(self.send("Stop")["result"]["active"])
        self.assertEqual(self.send("Diagnostics")["result"]["guard"], "take profile 2 take restore")

    def test_thermal_cutoff(self):
        self.launch(TEST_HOT="1")
        result = self.send("Start", level=["1=1"])["result"]
        self.assertFalse(result["active"])
        self.assertIn("90 °C", result["message"])

    def test_curve_cutoff(self):
        self.launch(TEST_HOT="1")
        result = self.send("Start", curve=[
            "1=25:900,40:1500,50:3000,60:3500,70:4000,78:4600,85:5600",
            "2=25:900,40:1500,50:3000,60:3500,70:4000,78:4600,85:5400",
        ])["result"]
        self.assertFalse(result["active"])
        self.assertIn("90 °C", result["message"])

    def test_hot_maximum(self):
        self.launch(TEST_HOT="1")
        maximum = self.send("Start", rpm=["1=5600", "2=5400"])["result"]
        self.assertTrue(maximum["active"] and maximum["full"] and maximum["fixed_max"])
        mixed = self.send("Apply", level=["1=2"], rpm=["2=5400"])["result"]
        self.assertTrue(mixed["active"] and mixed["full"])
        reduced = self.send("Apply", rpm=["1=5590", "2=5400"])["result"]
        self.assertFalse(reduced["active"])
        self.assertTrue(reduced["error"])
        self.assertIn("restore", self.send("Diagnostics")["result"]["guard"])

    def test_three_fans_and_adapter(self):
        self.launch(TEST_THREE="1")
        self.assertEqual(self.send("State")["result"]["adapter_W"], 65)
        session = self.send("Start", level=["1=2", "2=3"], rpm=["3=3500"], seconds=0)["result"]
        self.assertEqual(session["adapter_W"], 130)
        self.assertIsNone(session["remaining_s"])
        self.assertEqual(session["fans"]["3"]["target_rpm"], 3500)
        self.assertTrue(self.send("Profile", mode="quiet")["result"]["active"])
        self.assertEqual(self.send("State")["result"]["fans"]["3"]["target_rpm"], 3500)
        self.assertFalse(self.send("Stop")["result"]["active"])
        self.assertEqual(self.send("State")["result"]["adapter_W"], 65)

    def test_restore_failure(self):
        self.launch(TEST_FAIL_RESTORE="1")
        self.assertTrue(self.send("Start", level=["1=0"])["result"]["active"])
        self.assertTrue(self.send("Stop")["result"]["restore_failed"])
        self.assertIn("error", self.send("Start", level=["1=1"]))
        self.assertIn("error", self.send("Auto"))

    def dell(self, **changes):
        reply = self.send("DellSettings", **changes)
        if "error" in reply:
            return reply
        self.assertEqual(reply["result"]["status"], "pending")
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            data = self.send("State")["result"]
            if "dell_settings" in data:
                return data["dell_settings"]
            time.sleep(.02)
        self.fail("Dell settings operation timed out")

    def test_settings_model_and_dependencies(self):
        self.launch(TEST_BASIC_BIOS="1")
        first = self.dell()["items"]
        self.assertNotIn("graphics", first)
        self.assertNotIn("direct", first)
        self.assertNotIn("usb", first)
        self.assertNotIn("pl1", first)
        self.assertIn("Never", first["timeoutAc"]["options"])
        self.assertIn("fnMode", first)
        result = self.dell(key="fnLock", value="Disabled", expected="Enabled")
        self.assertEqual(result["status"], "saved")
        self.assertNotIn("fnMode", result["items"])
        self.assertEqual(self.dell(key="fnLock", value="Enabled", expected="Enabled")["status"], "stale")
        self.assertEqual(self.dell(key="light", value="Disabled", expected="Auto")["status"], "saved")
        self.assertIn("error", self.dell(key="timeoutBattery", expected="1m", value="Never"))
        self.assertIn("error", self.dell(key="graphics", expected="Enabled", value="Disabled"))
        self.assertIn("error", self.dell(key="AdminPassword", expected="", value="test"))
        self.assertIn("error", self.dell(key="lid", expected="Enabled", value="Disabled", extra=1))
        self.assertTrue(self.dell(key="lid", expected="Enabled", value="Disabled")["items"]["open"]["locked"])

    def test_settings_readback_and_limits(self):
        self.launch(TEST_LOCKED_USB="1")
        self.assertTrue(self.dell()["items"]["usb"]["locked"])
        self.assertIn("error", self.dell(key="usb", value="Disabled", expected="Enabled"))
        self.assertIn("error", self.dell(key="light", value="Extreme", expected="Auto"))
        self.assertIn("error", self.dell(key="light", value="Bright\n", expected="Auto"))
        self.assertEqual(self.dell(key="graphics", value="Disabled", expected="Enabled")["status"], "saved")
        for value in ["0", "-1000", "34001", "035000", "100000", "66000", "3e4"]:
            self.assertIn("error", self.dell(key="pl1", value=value, expected="35000"))
        self.assertIn("error", self.dell(key="pl2", value="20000", expected="65000"))
        self.assertEqual(self.dell(key="pl1", value="36500", expected="35000")["items"]["pl1"]["current"], "36500")

    def test_hybrid_and_direct_are_separate(self):
        self.launch()
        changed = self.dell(key="direct", value="Disabled", expected="Enabled")
        self.assertEqual(changed["items"]["graphics"]["current"], "Enabled")
        self.assertEqual(changed["items"]["direct"]["current"], "Disabled")
        disabled = self.dell(key="graphics", value="Disabled", expected="Enabled")
        self.assertNotIn("direct", disabled["items"])
        self.assertIn("error", self.dell(key="direct", value="Enabled", expected="Disabled"))
        restored = self.dell(key="graphics", value="Enabled", expected="Disabled")
        self.assertEqual(restored["items"]["direct"]["current"], "Disabled")

    def test_standalone_external_route(self):
        self.launch(TEST_DIRECT_ONLY="1")
        fields = self.dell()["items"]
        self.assertNotIn("graphics", fields)
        self.assertEqual(self.dell(key="direct", value="Disabled", expected="Enabled")["status"], "saved")

    def test_other_graphics_controls(self):
        self.launch(TEST_LEGACY_GRAPHICS="1")
        items = self.dell()["items"]
        self.assertIn("switchable", items)
        self.assertNotIn("graphics", items)
        self.assertNotIn("direct", items)
        self.assertEqual(self.dell(key="dock", value="Disabled", expected="Enabled")["status"], "saved")
        items = self.dell(key="switchable", value="Disabled", expected="Enabled")["items"]
        self.assertNotIn("dock", items)
        self.assertEqual(items["optimus"]["current"], "Enabled")
        self.assertIn("error", self.dell(key="dock", value="Enabled", expected="Disabled"))

    def test_settings_do_not_guess_units_or_ignore_rejection(self):
        self.launch(TEST_PL_LABEL="Power Limit", TEST_REJECT_SETTING="1")
        self.assertNotIn("pl1", self.dell()["items"])
        result = self.dell(key="usb", value="Disabled", expected="Enabled")
        self.assertEqual(result["status"], "unverified")
        self.assertEqual(result["items"]["usb"]["current"], "Enabled")

    def test_bios_queue_excludes_conflicts(self):
        self.launch(TEST_SETTINGS_DELAY_MS="550")
        self.assertEqual(self.send("DellSettings")["result"]["status"], "pending")
        self.assertIn("error", self.send("Charge", start=-1, stop=-1))
        self.assertTrue(self.send("Start", level=["1=1"])["result"]["active"])
        time.sleep(.7)
        data = self.send("State")["result"]
        self.assertTrue(data["active"])
        self.assertEqual(data["dell_settings"]["status"], "ready")
        self.assertIn("error", self.dell(key="light", value="Dim", expected="Auto"))
        self.assertFalse(self.send("Stop")["result"]["active"])
        self.send("DellSettings", key="light", value="Dim", expected="Auto")
        self.assertIn("error", self.send("Start", level=["1=1"]))
        self.assertIn("error", self.send("Profile", mode="quiet"))
        self.assertIn("error", self.send("Charge", start=60, stop=80))

    def charge(self, low, high):
        reply = self.send("Charge", start=low, stop=high)
        if "error" in reply:
            return reply
        self.assertEqual(reply["result"]["status"], "pending")
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            state = self.send("State")["result"]
            if "charge" in state:
                return state["charge"]
            time.sleep(0.02)
        self.fail("charge operation timed out")

    def test_charge_read_is_nonblocking(self):
        self.launch(TEST_CHARGE_DELAY_MS="2500")
        start = time.monotonic()
        self.assertEqual(self.send("Charge", start=-1, stop=-1)["result"]["status"], "pending")
        self.assertFalse(self.send("State")["result"]["active"])
        self.assertLess(time.monotonic() - start, 2)
        self.assertIn("error", self.send("Charge", start=-1, stop=-1))
        time.sleep(2.8)
        self.assertEqual(self.send("State")["result"]["charge"]["status"], "ready")

    def test_charge_does_not_stall_monitor(self):
        self.launch(TEST_CHARGE_DELAY_MS="16000")
        start = time.monotonic()
        self.assertEqual(self.send("Charge", start=55, stop=80)["result"]["status"], "pending")
        self.assertLess(time.monotonic() - start, 2)
        self.assertIn("error", self.send("Start", level=["1=1"]))
        self.assertIn("error", self.send("Charge", start=60, stop=85))
        frames = 0
        while time.monotonic() - start < 22:
            tick = time.monotonic()
            reply = self.send("State")
            self.assertLess(time.monotonic() - tick, 2)
            if "sample" in reply:
                self.assertEqual(reply["sample"]["temperatures_C"]["temp1"], 50)
                self.assertEqual(reply["sample"]["fans"]["fan1"]["rpm"], 4300)
                frames += 1
            if "charge" in reply["result"]:
                self.assertEqual(reply["result"]["charge"]["status"], "saved")
                break
            time.sleep(0.3)
        else:
            self.fail("no charge completion")
        self.assertGreaterEqual(frames, 6)
        self.assertNotIn("charge", self.send("State")["result"])
        self.assertTrue(self.send("Start", level=["1=1"])["result"]["active"])

    def test_battery_native_fallback(self):
        sample = self.launch(TEST_BATTERY="partial")
        self.assertFalse(sample["ac_online"])
        self.assertEqual(sample["batteries"]["BAT0"], dict(
            status="Discharging", percent=50, power_W=-12.5, voltage_V=12.03,
            full_design_Wh=80, full_Wh=72, now_Wh=36, health_pct=90, cycles=48,
        ))

    def test_battery_unknown_rate(self):
        pack = self.launch(TEST_BATTERY="unknown")["batteries"]["BAT0"]
        self.assertEqual(pack["cycles"], 42)
        self.assertNotIn("power_W", pack)

    def test_relative_battery_has_no_energy_units(self):
        pack = self.launch(TEST_BATTERY="relative")["batteries"]["BAT0"]
        self.assertEqual(pack, dict(status="Discharging", percent=50, voltage_V=12.03, health_pct=90))

    def test_charge_limits(self):
        self.launch()
        info = self.charge(-1, -1)
        self.assertEqual(info["mode"], "Standard")
        self.assertEqual([info[k] for k in ("minStart", "maxStart", "minStop", "maxStop")],
                         [50, 95, 55, 100])
        for low, high in [(49, 80), (68, 72), (80, 60), (95, 101), (0, 80), (-1, 100)]:
            self.assertIn("error", self.charge(low, high))
        for low, high in [(50, 55), (95, 100), (53, 78), (63, 78), (63, 90)]:
            result = self.charge(low, high)
            self.assertEqual((result["status"], result["mode"], result["start"], result["stop"]),
                             ("saved", "Custom", low, high))
        self.assertEqual(self.charge(0, 0)["mode"], "Standard")
        self.send("Start", level=["1=1"])
        self.assertIn("error", self.send("Charge", start=50, stop=60))

    def test_charge_rollback(self):
        self.launch(TEST_CHARGE_FAIL="1")
        data = self.charge(52, 60)
        self.assertEqual((data["status"], data["mode"], data["start"], data["stop"]),
                         ("failed", "Standard", 75, 90))

    def test_express_charge(self):
        self.launch(TEST_EXPRESS="ExpressCharge")
        self.assertTrue(self.charge(-1, -1)["express"])
        self.assertEqual(self.charge(60, 80)["status"], "saved")
        self.assertIn("error", self.charge(-2, 80))
        fast = self.charge(-2, -2)
        self.assertEqual((fast["status"], fast["mode"], fast["start"], fast["stop"]),
                         ("saved", "Express", 60, 80))
        self.assertEqual(self.charge(0, 0)["mode"], "Standard")
        self.send("Start", level=["1=1"])
        self.assertIn("error", self.send("Charge", start=-2, stop=-2))

    def test_express_without_thresholds(self):
        self.launch(TEST_NO_CUSTOM="1")
        self.assertFalse(self.charge(-1, -1)["custom"])
        self.assertIn("error", self.charge(60, 80))
        self.assertEqual(self.charge(-2, -2)["mode"], "Express")
        self.assertEqual(self.charge(0, 0)["mode"], "Standard")

    def test_express_not_advertised(self):
        self.launch(TEST_EXPRESS="Adaptive")
        self.assertFalse(self.charge(-1, -1)["express"])
        self.assertIn("error", self.charge(-2, -2))
        self.assertEqual(self.charge(-1, -1)["mode"], "Standard")

    def test_express_rejected(self):
        self.launch(TEST_EXPRESS_REJECT="1")
        self.assertEqual(self.charge(50, 60)["status"], "saved")
        state = self.charge(-2, -2)
        self.assertEqual((state["status"], state["mode"], state["start"], state["stop"]),
                         ("failed", "Custom", 50, 60))

    def test_reconnect_requires_recovery(self):
        self.launch(recovery=True)
        self.assertTrue(self.send("State")["result"]["restore_failed"])
        self.assertIn("error", self.send("Start", level=["1=1"]))
        self.assertIn("error", self.send("Profile", mode="quiet"))
        self.assertIn("error", self.send("Probe"))
        self.assertFalse(self.send("Auto")["result"]["restore_failed"])
        self.assertIn("result", self.send("Probe"))

    def test_lost_heartbeat(self):
        self.launch()
        self.assertTrue(self.send("Start", level=["1=1"])["result"]["active"])
        time.sleep(6.5)
        result = self.send("State")["result"]
        self.assertFalse(result["active"])
        self.assertTrue(result["error"])
        self.assertIn("restore", self.send("Diagnostics")["result"]["guard"])


if __name__ == "__main__":
    BRIDGE = sys.argv.pop(1)
    unittest.main()
