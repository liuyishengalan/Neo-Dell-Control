#!/usr/bin/python3 -I
"""System bus owner for a single firmware session."""
import argparse
import json
import queue
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib, GLibUnix

sys.path.insert(0, str(Path(__file__).resolve().parent))
import control as ctl
import dell_settings
import dbd
from client import NAME, PATH, KEYS


PROBE = "org.dellcontrol.probe"
FAN_CONTROL = "org.dellcontrol.fans"
MANAGE = "org.dellcontrol.manage"


def authorize(sender, action):
    probe = action == PROBE
    result = subprocess.run(
        [
            "/usr/bin/pkcheck",
            "--action-id",
            action,
            "--system-bus-name",
            sender,
            *([] if probe else ["--allow-user-interaction"]),
        ],
        timeout=5 if probe else 100,
        check=False,
    )
    if result.returncode:
        raise dbus.exceptions.DBusException(
            (
                "Firmware detection requires an active local desktop session."
                if probe
                else "Authorization denied"
            ),
            name=NAME + ".Denied",
        )


def decode(raw):
    if len(raw) > 8192:
        raise ValueError("Plan too large")
    data = json.loads(raw)
    desktop = data.pop("desktop", False) if isinstance(data, dict) else False
    if (
        type(desktop) is not bool
        or not isinstance(data, dict)
        or set(data) != set(KEYS)
    ):
        raise ValueError("Invalid plan fields")
    for k in KEYS[:-1]:
        if not isinstance(data[k], list) or not all(
            isinstance(x, str) for x in data[k]
        ):
            raise ValueError("Invalid targets")
    if type(data["seconds"]) is not int or not 0 <= data["seconds"] <= 3600:
        raise ValueError("Invalid duration")
    return argparse.Namespace(**data, dry_run=False, desktop=desktop)


class Fans(dbus.service.Object):
    def __init__(self, bus):
        super().__init__(bus, PATH)
        self.dbd_export = dbd.is_16_plus(ctl.SYS)
        # Only read the immutable tables once per service start. The boot helper
        # independently validates the originals again before any boot change.
        self.dbd_tables = dbd.verify_tables(ctl.SYS) if self.dbd_export else {}
        self.worker = None
        self.settings_pending = self.settings_write = False
        self.owner = None
        self.heartbeat = None
        self.adapter = None
        self.power = {}
        self.power_at = 0
        self.observer = None
        self.observed = {}
        self.observed_at = 0
        self.scan = None
        self.snapshot = None
        self.scanned_at = 0
        self.third = {}

        self.connection.add_signal_receiver(
            self.disconnected,
            signal_name="NameOwnerChanged",
            dbus_interface="org.freedesktop.DBus",
            bus_name="org.freedesktop.DBus",
        )
        self.updates = queue.Queue(maxsize=1)
        self.layout = {}
        self.stop = threading.Event()
        self.result = {"message": "Idle"}

    def disconnected(self, name, old, new):
        if name == self.observer and not new:
            self.observer = None
            self.observed = {}
        if name == self.owner and not new:
            self.stop.set()

    def active(self):
        return bool(self.worker and self.worker.is_alive())

    def set_owner(self, sender, args):
        self.owner = sender if args.desktop or not args.seconds else None
        self.heartbeat = time.monotonic() if args.desktop else None

    def alive(self):
        last = self.heartbeat
        return last is None or time.monotonic() - last <= 7.5

    def observe(self, sender):
        if (
            not self.observer
            or sender != self.observer
            or self.active()
            or self.result.get("restore_failed")
        ):
            return {}
        now = time.monotonic()
        if now - self.observed_at < 1.8:
            return self.observed
        self.observed_at = now
        self.observed = {}
        try:
            with ctl.DEVICE.open("rb", buffering=0) as file:
                call = ctl.port(file)
                temps, fans = ctl.sample(call, *self.scan)
                watts = ctl.optional(call, ctl.WATTS)
                self.adapter = watts if watts and 0 < watts <= 1000 else None
            self.observed = {
                i + 1: dict(level=level, rpm=rpm) for i, (level, rpm) in fans.items()
            }
            for i, (level, rpm) in fans.items():
                if level != 3:
                    continue
                profile = ctl.read(ctl.SYS / "firmware/acpi/platform_profile")
                ac = ctl.number(ctl.SYS / "class/power_supply/AC/online")
                self.third[(i, profile, ac)] = dict(
                    fan=i + 1,
                    profile=profile,
                    ac=ac,
                    rpm=rpm,
                    peak_C=max(temps.values()),
                    adapter_W=self.adapter,
                    observed_at=time.strftime("%H:%M:%S"),
                )
                if len(self.third) > 96:
                    self.third.pop(next(iter(self.third)))
        except (OSError, RuntimeError):
            self.adapter = None
        return self.observed

    @dbus.service.method(
        NAME, in_signature="", out_signature="s", sender_keyword="sender"
    )
    def State(self, sender=None):
        if self.heartbeat is not None and sender == self.owner:
            self.heartbeat = time.monotonic()
        # Only expose rounded, low-rate package statistics, never raw counters.
        if time.monotonic() - self.power_at >= 1.4:
            self.power_at = time.monotonic()
            self.power = ctl.power_readings()
        passive = self.observe(sender)
        return json.dumps(
            dict(
                {k: v for k, v in self.result.items() if k != "trace"},
                active=self.active(),
                version=4,
                dbd_export=self.dbd_export,
                dbd_tables=self.dbd_tables,
                passive=passive,
                power_W=self.power,
                adapter_W=self.adapter,
                tables=self.layout if self.active() else {},
            )
        )

    @dbus.service.method(
        NAME, in_signature="sss", out_signature="s", sender_keyword="sender",
        async_callbacks=("respond", "reject")
    )
    def DellSettings(self, key, value, expected, respond, reject, sender=None):
        args = tuple(map(str, (key, value, expected)))
        write = any(args)
        if (self.settings_pending or any(len(arg) > 48 for arg in args)
                or (write and (not all(args) or self.active() or self.result.get("restore_failed")))):
            raise RuntimeError("Dell settings unavailable")
        self.settings_pending = True
        self.settings_write = write

        def complete(data, error):
            self.settings_pending = self.settings_write = False
            if error:
                reject(error)
            else:
                respond(data)
            return False

        def perform():
            try:
                authorize(sender, MANAGE if write else PROBE)
                data = json.dumps(dell_settings.request(*args))
            except Exception as error:
                GLib.idle_add(complete, None, error)
            else:
                GLib.idle_add(complete, data, None)

        # Keep State and the fan session heartbeat responsive during polkit and WMI.
        threading.Thread(target=perform, daemon=True).start()

    @dbus.service.method(
        NAME, in_signature="ii", out_signature="s", sender_keyword="sender"
    )
    def Charge(self, start, stop, sender=None):
        start, stop = int(start), int(stop)
        if self.settings_pending or self.active() or self.result.get("restore_failed"):
            raise RuntimeError("Charging settings unavailable")
        if (start, stop) != (-1, -1):
            if (start, stop) not in ((0, 0), ctl.EXPRESS) and not ctl.valid_charge(start, stop):
                raise ValueError("Invalid charge thresholds")
            authorize(sender, MANAGE)
        return json.dumps(ctl.charge_limit(start, stop))

    @dbus.service.method(
        NAME, in_signature="", out_signature="s", sender_keyword="sender"
    )
    def Probe(self, sender=None):
        data = self.read_firmware(sender)
        self.observer = sender
        self.observed_at = 0
        self.observed = {}
        return json.dumps({i: fan["nominal"] for i, fan in data["fans"].items()})

    @dbus.service.method(
        NAME, in_signature="", out_signature="s", sender_keyword="sender"
    )
    def DbdArchive(self, sender=None):
        import base64

        if self.active() or self.result.get("restore_failed"):
            raise RuntimeError("Restore automatic fan control before exporting a power policy")
        authorize(sender, PROBE)
        # No caller-supplied file names or AML. The desktop saves its own copy.
        return json.dumps({"archive": base64.b64encode(dbd.build(ctl.SYS)).decode("ascii")})

    @dbus.service.method(
        NAME, in_signature="", out_signature="s", sender_keyword="sender"
    )
    def Firmware(self, sender=None):
        return json.dumps(self.read_firmware(sender))

    def read_firmware(self, sender):
        if self.active():
            raise RuntimeError("End the active session before probing")
        if self.result.get("restore_failed"):
            raise RuntimeError("Restore BIOS control before probing")
        authorize(sender, PROBE)
        now = time.monotonic()
        if self.scanned_at and now - self.scanned_at < 2:
            if self.snapshot is None:
                raise RuntimeError("Firmware scan unavailable. Retry shortly.")
            return self.snapshot
        self.scanned_at = now
        self.snapshot = None
        with ctl.DEVICE.open("rb", buffering=0) as file:
            call = ctl.port(file)
            tables, probes = ctl.discover(call)
            ctl.validate_layout(tables, probes)
            temps, fans = ctl.sample(call, tables, probes)
            watts = ctl.optional(call, ctl.WATTS)
            self.adapter = watts if watts and 0 < watts <= 1000 else None
            self.scan = tables, probes
            self.snapshot = dict(
                adapter_W=self.adapter,
                temperatures_C={i + 1: v for i, v in temps.items()},
                fans={
                    i + 1: dict(level=level, rpm=rpm, nominal=tables[i])
                    for i, (level, rpm) in fans.items()
                },
            )
            return self.snapshot

    @dbus.service.method(
        NAME, in_signature="s", out_signature="s", sender_keyword="sender"
    )
    def Apply(self, raw, sender=None):
        args = decode(raw)
        authorize(sender, FAN_CONTROL)
        if not self.active() or self.stop.is_set() or self.updates.full():
            raise RuntimeError("No running session or change pending")
        # Reject a bad edit before it can replace a valid session.
        tables = {i - 1: table for i, table in self.layout.items()}
        ctl.plan(args, tables, {i: (0, 0) for i in tables})
        self.set_owner(sender, args)
        self.updates.put_nowait(args)
        return self.State()

    @dbus.service.method(
        NAME, in_signature="s", out_signature="s", sender_keyword="sender"
    )
    def Profile(self, mode, sender=None):
        authorize(sender, MANAGE)
        if self.settings_write or self.result.get("restore_failed"):
            raise RuntimeError("Finish BIOS operations before changing profiles")
        if self.active():
            if self.stop.is_set() or self.updates.full():
                raise RuntimeError("Control change pending")
            change = {"mode": str(mode), "done": threading.Event()}
            self.updates.put_nowait(change)
            if not change["done"].wait(4):
                self.stop.set()
                raise RuntimeError("Profile change timed out")
            if change.get("error"):
                raise RuntimeError(change["error"])
        else:
            ctl.profile(str(mode))
            self.scanned_at = 0
        return self.State()

    @dbus.service.method(
        NAME, in_signature="", out_signature="s", sender_keyword="sender"
    )
    def Auto(self, sender=None):
        authorize(sender, FAN_CONTROL)
        if self.active():
            self.stop.set()
        else:
            try:
                with ctl.DEVICE.open("r+b", buffering=0) as file:
                    ctl.restore(ctl.port(file))
            except ctl.RestoreError as exc:
                self.result = dict(
                    self.result, restore_failed=True, error=True, message=str(exc)
                )
                raise
            self.result = {"message": "BIOS accepted automatic control"}
        return self.State()

    @dbus.service.method(
        NAME, in_signature="", out_signature="s", sender_keyword="sender"
    )
    def ServiceTag(self, sender=None):
        authorize(sender, MANAGE)
        tag = ctl.read(ctl.SYS / "class/dmi/id/product_serial") or ""
        if len(tag) != 7 or not tag.isascii() or not tag.isalnum():
            raise RuntimeError("No valid Service Tag available")
        return json.dumps({"tag": tag})

    @dbus.service.method(NAME, in_signature="", out_signature="s")
    def Diagnostics(self):
        return json.dumps(
            dict(
                controlled=self.result.get("trace", []),
                uncontrolled_stage_three=list(self.third.values()),
            )
        )

    def publish(self, data):
        self.result = dict(data, message="Running")

    def execute(self, args):
        try:
            with ctl.DEVICE.open("r+b", buffering=0) as file:
                call = ctl.port(file)
                tables, probes = ctl.discover(call)
                self.layout = {i + 1: t for i, t in tables.items()}
                ctl.run(
                    call,
                    args,
                    tables,
                    probes,
                    stop=self.stop,
                    notify=self.publish,
                    alive=self.alive,
                    updates=self.updates,
                )
            self.result = {
                "message": (
                    "Session ended"
                    if self.alive()
                    else "Desktop heartbeat expired. BIOS control restored."
                ),
                "trace": self.result.get("trace", []),
            }
        except Exception as exc:
            self.result = {
                "message": str(exc),
                "error": True,
                "restore_failed": isinstance(exc, ctl.RestoreError),
                "trace": self.result.get("trace", []),
            }

    @dbus.service.method(
        NAME, in_signature="s", out_signature="s", sender_keyword="sender"
    )
    def Start(self, raw, sender=None):
        args = decode(raw)
        if self.settings_write or self.result.get("restore_failed"):
            raise RuntimeError("Finish BIOS operations before starting another session")
        if self.active():
            raise RuntimeError("A session is already running")
        authorize(sender, FAN_CONTROL)
        self.layout = {}
        self.scanned_at = 0
        self.observed_at = 0
        self.updates = queue.Queue(maxsize=1)
        self.set_owner(sender, args)
        self.stop.clear()
        self.result = {"message": "Checking firmware"}
        self.worker = threading.Thread(target=self.execute, args=(args,))
        self.worker.start()
        return self.State()

    @dbus.service.method(
        NAME, in_signature="", out_signature="s", sender_keyword="sender"
    )
    def Stop(self, sender=None):
        authorize(sender, FAN_CONTROL)
        self.stop.set()
        if self.worker:
            self.worker.join(timeout=4)
        return self.State()


if __name__ == "__main__":
    DBusGMainLoop(set_as_default=True)
    owner = dbus.service.BusName(NAME, dbus.SystemBus(), do_not_queue=True)
    fans = Fans(owner)
    loop = GLib.MainLoop()
    GLibUnix.signal_add(GLib.PRIORITY_HIGH, signal.SIGTERM, loop.quit)
    try:
        loop.run()
    finally:
        fans.stop.set()
