"""Run with the CHECK build only. No commands are sent to a production bridge."""
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import unittest


class BridgeTest(unittest.TestCase):
    def launch(self, **settings):
        executable = Path(BRIDGE).resolve()
        if executable.name != "BridgeTest.exe":
            raise ValueError("Expected BridgeTest.exe")
        command = [str(executable)]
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
