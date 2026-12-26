"""Exercise the real D-Bus transport with simulated firmware on a private bus."""

import os
import sys
import time
from unittest.mock import patch, MagicMock

import client
import control
from test_control import Firmware


def server():
    import dbus
    from dbus.mainloop.glib import DBusGMainLoop
    from gi.repository import GLib
    import service
    import json
    from pathlib import Path
    import xml.etree.ElementTree as ET

    policy = ET.parse(Path(__file__).parent / "packaging/org.dellcontrol.manage.policy")
    DBusGMainLoop(set_as_default=True)
    owner = dbus.service.BusName(client.NAME, dbus.SystemBus(), do_not_queue=True)
    fans = service.Fans(owner)
    plan = json.dumps(dict(level=["1=2"], rpm=[], curve=[], level_curve=[], seconds=30))
    # Deny each method at the authorization boundary. No hardware or profile
    # operation may run before a successful check of the actual D-Bus sender.
    with (
        patch.object(service.subprocess, "run") as check,
        patch.object(control, "DEVICE", MagicMock()) as device,
        patch.object(control, "profile") as profile,
        patch.object(control, "read") as read_file,
    ):
        check.return_value.returncode = 1
        for method, params, action in [
            (fans.DbdArchive, (), "org.dellcontrol.probe"),
            (fans.Probe, (), "org.dellcontrol.probe"),
            (fans.Firmware, (), "org.dellcontrol.probe"),
            (fans.Start, (plan,), "org.dellcontrol.fans"),
            (fans.Apply, (plan,), "org.dellcontrol.fans"),
            (fans.Auto, (), "org.dellcontrol.fans"),
            (fans.Stop, (), "org.dellcontrol.fans"),
            (fans.Charge, (65, 85), "org.dellcontrol.manage"),
            (fans.Charge, (-2, -2), "org.dellcontrol.manage"),
            (fans.Profile, ("balanced",), "org.dellcontrol.manage"),
            (fans.ServiceTag, (), "org.dellcontrol.manage"),
        ]:
            check.reset_mock()
            try:
                method(*params, sender=":1.42")
            except dbus.exceptions.DBusException as error:
                assert error.get_dbus_name() == client.NAME + ".Denied"
            else:
                raise AssertionError("Denied request was accepted")
            check.assert_called_once()
            args = check.call_args.args[0]
            assert args[args.index("--action-id") + 1] == action
            assert args[args.index("--system-bus-name") + 1] == ":1.42"
            probe = action == "org.dellcontrol.probe"
            assert ("--allow-user-interaction" in args) == (not probe)
            rules = policy.find(f"action[@id='{action}']/defaults")
            assert rules.findtext("allow_active") == (
                "yes" if probe else "auth_admin_keep"
            )
            assert (
                rules.findtext("allow_any") == rules.findtext("allow_inactive") == "no"
            )
        # DellSettings authorizes asynchronously. Only private test-bus calls
        # reach this service, and the real settings provider is never used.
        with patch.object(service.dell_settings, "request") as access:
            for args, action in [(("", "", ""), service.PROBE), (("direct", "Enabled", "Disabled"), service.MANAGE)]:
                check.reset_mock()
                results, rejected = [], []
                fans.DellSettings(*args, results.append, rejected.append, sender=":1.42")
                deadline = time.monotonic() + 3
                while fans.settings_pending and time.monotonic() < deadline:
                    GLib.MainContext.default().iteration(False)
                    time.sleep(.005)
                assert len(rejected) == 1 and not results
                assert rejected[0].get_dbus_name() == client.NAME + ".Denied"
                assert not fans.settings_write and not fans.settings_pending
                check.assert_called_once()
                opts = check.call_args.args[0]
                assert opts[opts.index("--action-id") + 1] == action
                assert opts[opts.index("--system-bus-name") + 1] == ":1.42"
                assert ("--allow-user-interaction" in opts) == (action == service.MANAGE)
            access.assert_not_called()
        device.open.assert_not_called()
        profile.assert_not_called()
        read_file.assert_not_called()
        assert not fans.stop.is_set() and not fans.active()

    fw = Firmware()
    fw.tables[1].append(5400)
    fw.tables[2] = [0, 2300, 3600, 4100]
    with (
        patch.object(service, "authorize") as auth,
        patch.object(service.dell_settings, "request", side_effect=lambda key, value, expected: dict(
            status="saved" if key else "ready", key=key, value=value
        )),
        patch("dbd.build", return_value=b"test"),
        patch.object(control, "charge_limit", side_effect=lambda start, stop: dict(
            start=start, stop=stop, status="ready" if start == -1 else "saved"
        )),
        patch.object(control, "DEVICE", MagicMock()),
        patch.object(control, "port", return_value=fw),
        patch.object(
            control,
            "status",
            return_value=dict(
                model="Dell Pro Max 16 Plus MB16250", fans={}, temperatures_C={}
            ),
        ),
    ):
        loop = GLib.MainLoop()

        def complete():
            if (
                any(op == control.TAKE for op, _, _ in fw.commands)
                and not fans.active()
            ):
                assert fw.commands[-1][0] == control.AUTO
                assert (control.RPM, 0, 3100) in fw.commands
                assert (control.LEVEL, 1, 2) in fw.commands
                assert (control.RPM, 0, 3300) in fw.commands
                assert (control.RPM, 1, 5400) not in fw.commands
                assert (control.LEVEL, 1, 3) in fw.commands
                assert fw.commands.count((control.TAKE, 0, 0)) == 1
                assert [c.args[1] for c in auth.call_args_list] == [
                    service.PROBE,
                    service.MANAGE,
                    service.PROBE,
                    service.MANAGE,
                    service.MANAGE,
                    service.PROBE,
                    service.PROBE,
                    service.FAN_CONTROL,
                    service.FAN_CONTROL,
                ]
                assert fw.commands[: fw.commands.index((control.TAKE, 0, 0))] == [
                    (control.WATTS, 0, 0)
                ]
                loop.quit()
                return False
            return True

        GLib.timeout_add(150, complete)
        loop.run()


if __name__ == "__main__":
    import subprocess

    # Never send simulated control commands on the machine's system bus.
    if sys.argv[1:] == ["daemon"]:
        server()
    elif sys.argv[1:] == ["private"]:
        os.environ["DBUS_SYSTEM_BUS_ADDRESS"] = os.environ["DBUS_SESSION_BUS_ADDRESS"]
        proc = subprocess.Popen([sys.executable, __file__, "daemon"])
        try:
            for _ in range(60):
                try:
                    assert not client.request("State")["active"]
                    break
                except RuntimeError:
                    time.sleep(0.05)
            import dbus
            import json
            proxy = dbus.SystemBus().get_object(client.NAME, client.PATH)
            settings = proxy.get_dbus_method("DellSettings", client.NAME)
            assert json.loads(settings("", "", ""))["status"] == "ready"
            assert json.loads(settings("light", "Bright", "Dim")) == dict(status="saved", key="light", value="Bright")
            assert client.request("DbdArchive") == {"archive": "dGVzdA=="}
            charge = proxy.get_dbus_method("Charge", client.NAME)
            assert json.loads(charge(-1, -1))["status"] == "ready"
            assert json.loads(charge(65, 85)) == dict(start=65, stop=85, status="saved")
            assert json.loads(charge(-2, -2)) == dict(start=-2, stop=-2, status="saved")
            assert client.request("Probe")["1"][-1] == 4300

            if os.geteuid() == 0:
                snapshot = client.request("Firmware")
            else:
                from pathlib import Path

                snapshot = json.loads(
                    subprocess.check_output(
                        [
                            Path(__file__).resolve().with_name("dell-control"),
                            "probe",
                            "--json",
                        ]
                    )
                )
            assert snapshot["fans"]["1"] == dict(
                nominal=[0, 2100, 3100, 4300], level=1, rpm=3100
            )
            plan = dict(
                level=["2=2"], rpm=["1=3100"], curve=[], level_curve=[], seconds=30
            )
            assert client.request("Start", plan)["active"]
            try:
                settings("graphics", "Disabled", "Enabled")
            except dbus.exceptions.DBusException as error:
                assert "Dell settings unavailable" in str(error)
            else:
                raise AssertionError("Settings write allowed during an active fan session")
            for _ in range(30):
                state = client.request("State")
                if "fans" in state:
                    break
                time.sleep(0.05)
            assert state["fans"]["1"]["target_rpm"] == 3100
            import dbus

            bus = dbus.SystemBus(private=True)
            proxy = bus.get_object(client.NAME, client.PATH, introspect=False)
            plan.update(seconds=0, rpm=["1=3300"], level=["2=3"], desktop=True)
            proxy.get_dbus_method("Apply", client.NAME)(json.dumps(plan))
            for _ in range(45):
                state = client.request("State")
                if state.get("remaining_s") is None:
                    break
                time.sleep(0.05)
            assert state["fans"]["1"]["target_rpm"] == 3300
            assert state["remaining_s"] is None
            assert state["version"] == 4
            assert state["fans"]["2"]["target_level"] == 3
            assert "target_rpm" not in state["fans"]["2"]
            assert (
                client.request("Diagnostics")["controlled"][-1]["fans"]["1"][
                    "target_rpm"
                ]
                == 3300
            )
            # Closing the controller must end continuous control.
            bus.close()
            assert proc.wait(timeout=3) == 0
            print("D-Bus fan session passed")
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait()
    else:
        subprocess.run(
            ["/usr/bin/dbus-run-session", "--", sys.executable, __file__, "private"],
            check=True,
        )
