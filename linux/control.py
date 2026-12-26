#!/usr/bin/python3 -I
"""Dell Control for Linux. Monitoring never takes fan ownership."""
import argparse
import errno
import fcntl
import hashlib
import json
import os
import subprocess
import signal
import struct
import sys
import time
from pathlib import Path

SYS = Path("/sys")
DEVICE = Path("/dev/dell-fan")
STATE, SPEED, NOMINAL, TEMP, TAKE, LEVEL, RPM, BEAT, AUTO, WATTS = range(10)
OPS = "state speed nominal temp take level rpm beat auto watts".split()


def read(path):
    try:
        return path.read_text().strip()
    except OSError:
        return None


def number(path):
    value = read(path)
    return int(value) if value and value.lstrip("-").isdigit() else None


CHARGE_FILES = {
    "start": "charge_control_start_threshold",
    "stop": "charge_control_end_threshold",
    "mode": "charge_types",
}
# Preserve the two-integer D-Bus signature. -1 queries, 0 restores Standard,
# and -2 selects an advertised Dell ExpressCharge mode.
EXPRESS = (-2, -2)


def valid_charge(start, stop):
    return 50 <= start <= 95 and 55 <= stop <= 100 and stop - start >= 5


def charge_state(path):
    if not (path / CHARGE_FILES["mode"]).is_file():
        return {"status": "unsupported"}
    modes = (read(path / CHARGE_FILES["mode"]) or "").split()
    active = [m[1:-1] for m in modes if m.startswith("[") and m.endswith("]")]
    available = {m.strip("[]") for m in modes}
    start = number(path / CHARGE_FILES["start"])
    stop = number(path / CHARGE_FILES["stop"])
    if len(active) != 1:
        return {"status": "failed"}
    custom = ("Custom" in available and start is not None and stop is not None
              and valid_charge(start, stop))
    # dell-laptop maps BAT_EXPRESS_MODE_TOKEN to POWER_SUPPLY_CHARGE_TYPE_FAST.
    express = "Fast" in available and (read(SYS / "class/dmi/id/sys_vendor") or "").lower().startswith("dell")
    if not custom and (active[0] == "Custom" or not express or "Standard" not in available):
        return {"status": "unsupported"}
    return dict(status="ready", mode=active[0], standard="Standard" in available,
                custom=custom, express=express,
                start=start, stop=stop, minStart=50, maxStart=95, minStop=55, maxStop=100)


def write_charge(path, key, value):
    (path / CHARGE_FILES[key]).write_text(f"{value}\n")


def charge_limit(start, stop):
    """Use the Dell primary battery interface only. Never accept a caller path."""
    path = SYS / "class/power_supply/BAT0"
    before = charge_state(path)
    if (start, stop) == (-1, -1) or before["status"] != "ready":
        return before
    if (start, stop) == EXPRESS and before["express"]:
        target = {"mode": "Fast"}
    elif (start, stop) == (0, 0) and before["standard"]:
        target = {"mode": "Standard"}
    elif before["custom"] and valid_charge(start, stop):
        # Widen before narrowing so the kernel never clamps an intermediate pair.
        target = {"start": start, "stop": stop}
        if start > before["stop"] - 5:
            target = {"stop": stop, "start": start}
        target["mode"] = "Custom"
    else:
        raise ValueError("Invalid charge thresholds")

    changed = []
    try:
        for key, value in target.items():
            if before[key] != value:
                write_charge(path, key, value)
                changed.append(key)
        result = charge_state(path)
        if all(result.get(key) == value for key, value in target.items()):
            return dict(result, status="saved")
    except OSError:
        pass

    # Restore completed writes in reverse order, then report actual firmware values.
    for key in reversed(changed):
        try:
            write_charge(path, key, before[key])
        except OSError:
            pass
    return dict(charge_state(path), status="failed")


def battery(path):
    count = number(path / "cycle_count")
    result = dict(
        status=read(path / "status"),
        percent=number(path / "capacity"),
        cycles=count if count is not None and 0 <= count < 0x7fffffff else None,
    )
    serial = read(path / "serial_number")
    if serial:
        result["pack_id"] = hashlib.sha256(serial.encode()).hexdigest()
    for unit in ("energy", "charge"):
        full, design = (
            number(path / (unit + suffix)) for suffix in ("_full", "_full_design")
        )
        if full and design and full > 0 and design > 0:
            result["health_pct"] = min(100, round(100 * full / design, 1))
            break
    voltage = number(path / "voltage_now")
    design_v = number(path / "voltage_min_design")
    if voltage:
        result["voltage_V"] = round(voltage / 1e6, 2)
    for key in ("now", "full", "full_design"):
        energy = number(path / ("energy_" + key))
        charge = number(path / ("charge_" + key))
        if energy is not None and (energy > 0 or (key == "now" and energy == 0)):
            result[key + "_Wh"] = round(energy / 1e6, 2)
        elif (charge is not None and (charge > 0 or (key == "now" and charge == 0))
              and design_v and design_v > 0):
            result[key + "_Wh"] = round(charge * design_v / 1e12, 2)
    power = number(path / "power_now")
    if not power:
        current = number(path / "current_now")
        if voltage is not None and current is not None:
            power = voltage * current / 1e6
    if power is not None:
        result["power_W"] = round(abs(power) / 1e6, 2) * (
            -1 if result["status"] == "Discharging" else 1
        )
    return result


def power_readings():
    # Integrate package energy over a short window only where permission allows.
    result = {}
    channels = {}
    for path in (SYS / "class/powercap").glob("intel-rapl:[0-9]*"):
        name = read(path / "name") or ""
        energy = number(path / "energy_uj")
        if energy is not None and name:
            channels[path] = (name, energy)
    if channels:
        before = time.monotonic()
        time.sleep(0.1)
        for path, (name, start) in channels.items():
            end = number(path / "energy_uj")
            interval = time.monotonic() - before
            if end is not None and end >= start and interval > 0:
                result[name] = round(
                    result.get(name, 0) + (end - start) / (1e6 * interval), 2
                )
    return result


def machine():
    cpu = next(
        (
            line.split(":", 1)[1].strip()
            for line in (read(Path("/proc/cpuinfo")) or "").splitlines()
            if line.startswith("model name")
        ),
        None,
    )
    if not cpu and os.uname().machine in ("arm64", "aarch64"):
        cpu = read(SYS / "devices/soc0/machine") or "ARM64"
    ram = (read(Path("/proc/meminfo")) or "").split()
    cards = []
    for path in Path("/proc/driver/nvidia/gpus").glob("*/information"):
        for line in (read(path) or "").splitlines():
            if line.startswith("Model:"):
                cards.append(line.split(":", 1)[1].strip())
    if any(
        read(path / "device/vendor") == "0x8086"
        for path in (SYS / "class/drm").glob("card[0-9]*")
    ):
        cards.append("Intel Graphics")
    return dict(
        cpu=cpu,
        memory_GiB=round(int(ram[1]) / 1048576, 1) if len(ram) > 1 else None,
        graphics=cards,
    )


def nvidia_sample(sys, slot, *, limits=False):
    """Use one driver query only for a PCI device already reporting active."""
    if read(sys / "bus/pci/devices" / slot / "power/runtime_status") != "active":
        return {}
    fields = ["power.draw", "temperature.gpu"]
    if limits:
        fields += ["power.default_limit", "enforced.power.limit"]
    try:
        result = subprocess.run(
            [
                "/usr/bin/nvidia-smi",
                "-i",
                slot,
                "--query-gpu=" + ",".join(fields),
                "--format=csv,noheader,nounits",
            ],
            capture_output=True, text=True, check=True, timeout=1,
        )
    except (OSError, subprocess.SubprocessError):
        return {}
    values = {}
    # Some laptop drivers expose draw but return N/A for one or both limits.
    for key, raw in zip(("draw_W", "temperature_C", "default_W", "enforced_W"),
                        result.stdout.strip().split(",")):
        try:
            value = float(raw)
        except ValueError:
            continue
        if key == "temperature_C":
            if 0 < value <= 127:
                values[key] = round(value)
        elif 0 < value <= 1000 or (key == "draw_W" and value == 0):
            values[key] = round(value, 2)
    return values


def monitor_sample(labels=None):
    data = status(labels)
    if "nvidia" in data["power_W"] and "nvidia" in data["temperatures_C"]:
        return data
    # Never poll nvidia-smi inside fan control. Match the internal GPU on MB16250.
    slot = data.get("dbd", {}).get("gpu_pci")
    for card in Path("/proc/driver/nvidia/gpus").glob("*"):
        if slot and card.name != slot:
            continue
        values = nvidia_sample(SYS, card.name, limits=bool(slot))
        if not values:
            continue
        if "draw_W" in values:
            data["power_W"]["nvidia"] = values["draw_W"]
        if "temperature_C" in values:
            data["temperatures_C"]["nvidia"] = values["temperature_C"]
        if slot:
            data["dbd"]["nvidia"] = values
        break
    return data


def external_power(supply):
    # AC, ACAD and ADP0 are common names. USB-C ports can also source power
    # to peripherals, so check their online state instead of their presence.
    direct = number(supply / "AC/online")
    if direct == 1:
        return 1
    result = 0 if direct == 0 else None
    for path in supply.glob("*"):
        if path.name == "AC" or path.name.startswith("BAT"):
            continue
        if read(path / "type") not in ("Mains", "USB", "USB_C", "USB_PD"):
            continue
        if read(path / "scope") == "Device":
            continue
        online = number(path / "online")
        if online == 1:
            return 1
        if online == 0:
            result = 0
    return result


def status(labels=None):
    if labels is None:
        labels = {}
    dmi = SYS / "class/dmi/id"
    devices = {read(p / "name"): p for p in (SYS / "class/hwmon").glob("hwmon*")}
    supply = SYS / "class/power_supply"
    result = dict(
        machine=machine(),
        profiles=(read(SYS / "firmware/acpi/platform_profile_choices") or "").split(),
        model=read(dmi / "product_name"),
        bios=read(dmi / "bios_version"),
        profile=read(SYS / "firmware/acpi/platform_profile"),
        ac_online=external_power(supply),
        batteries={p.name: battery(p) for p in sorted(supply.glob("BAT*")) if number(p / "present") != 0},
        module=DEVICE.exists(),
        fans={},
        temperatures_C={},
        sensor_labels={},
        power_W=power_readings(),
    )
    if result["model"] == "Dell Pro Max 16 Plus MB16250":
        import dbd

        if "dbd" not in labels:
            labels["dbd"] = dbd.inspect(SYS)
        if labels["dbd"]["exclusive"]:
            result["dbd"] = dict(labels["dbd"], limits=dbd.limits(SYS), nvpcf=dbd.nvpcf(SYS, labels["dbd"].get("target")))
    for kind in ("fan", "temp"):
        for driver in ("dell_smm", "dell_ddv"):
            path = devices.get(driver)
            if not path:
                continue
            for p in sorted(path.glob(kind + "[0-9]*_input")):
                name = p.name.split("_")[0]
                # DDV may expose the same sensor through a second firmware call.
                # Keep it as a fallback and only cache static names, never readings.
                key = (driver, path, name)
                if key not in labels:
                    labels[key] = read(path / (name + "_label"))
                label = labels[key]
                if kind == "fan":
                    fan = result["fans"].setdefault(name, {})
                    if label and not fan.get("label"):
                        fan["label"] = label
                    if fan.get("rpm") is None:
                        fan["rpm"] = number(p)
                    if driver == "dell_smm":
                        fan["max_rpm"] = number(path / (name + "_max"))
                        fan["pwm"] = number(path / ("pwm" + name[3:]))
                else:
                    if label:
                        result["sensor_labels"].setdefault(name, label)
                    temps = result["temperatures_C"]
                    if temps.get(name) is None:
                        value = number(p)
                        temps[name] = value / 1000 if value is not None else None
    for driver in ("coretemp", "amdgpu", "nouveau", "nvidia"):
        path = devices.get(driver)
        if path:
            for metric in ("power1_average", "power1_input"):
                watts = number(path / metric)
                if watts is not None:
                    result["power_W"][driver] = round(watts / 1e6, 2)
                    break
            value = number(path / "temp1_input")
            if value is not None:
                result["temperatures_C"][driver] = value / 1000
    return result


def display(data, as_json):
    if as_json:
        print(json.dumps(data, ensure_ascii=False), flush=True)
        return
    for key, value in data.items():
        if isinstance(value, dict):
            print(key)
            for name, item in value.items():
                if isinstance(item, dict):
                    item = "  ".join(f"{k}={v}" for k, v in item.items())
                print(f"  {name}  {item}")
        else:
            print(f"{key:<16}{value}")
    sys.stdout.flush()


def profile(mode):
    path = SYS / "firmware/acpi/platform_profile"
    choices = read(path.with_name("platform_profile_choices"))
    if not choices:
        raise RuntimeError("The kernel does not expose platform_profile")
    if mode:
        if mode not in choices.split():
            raise ValueError("Available profiles: " + choices)
        path.write_text(mode + "\n")
        if read(path) != mode:
            raise RuntimeError("The active profile differs from the requested profile")
    return dict(profile=read(path), choices=choices.split())


def port(file):
    def call(op, fan=0, value=0):
        # _IOWR('D', 1, struct request), Linux x86-64 and AArch64
        buf = bytearray(struct.pack("=4I", op, fan, value, 0))
        try:
            fcntl.ioctl(file, 0xC0104401, buf)
        except OSError as exc:
            raise OSError(
                exc.errno, f"{OPS[op]} fan={fan+1} value={value} {exc.strerror}"
            ) from exc
        return struct.unpack("=4I", buf)[3]

    return call


def optional(call, *args):
    try:
        return call(*args)
    except OSError as exc:
        if exc.errno != errno.EIO:
            raise
        return None


def temperature(call, i):
    value = call(TEMP, i)
    if value == 153:
        time.sleep(0.1)
        value = call(TEMP, i)
    return value


def discover(call):
    tables = {}
    empty = 0
    for i in range(16):
        state = optional(call, STATE, i)
        table = []
        if state is not None:
            for k in range(7):
                speed = optional(call, NOMINAL, i, k)
                if speed is None or speed > 30000 or (table and speed <= table[-1]):
                    break
                table.append(speed)
        if state is None or (
            i >= 4 and not any(table) and not optional(call, SPEED, i)
        ):
            if i >= 4:
                empty += 1
                if empty >= 3:
                    break
            continue
        empty = 0
        tables[i] = table
    probes = [i for i in range(10) if 0 < (optional(temperature, call, i) or 0) <= 127]
    return tables, probes


def sample(call, tables, probes):
    temps = {i: temperature(call, i) for i in probes}
    fans = {i: (call(STATE, i), call(SPEED, i)) for i in tables}
    if not tables or 0 not in temps or any(not 0 < t <= 127 for t in temps.values()):
        raise RuntimeError("Incomplete fan or temperature readings")
    for i, (level, speed) in fans.items():
        if (
            len(tables[i]) < 2
            or not 0 <= level < len(tables[i])
            or not 0 <= speed <= 30000
        ):
            raise RuntimeError(
                f"Fan {i+1} has an invalid level table or reading: {tables[i]} {fans[i]}"
            )
    return temps, fans


def validate_layout(tables, probes):
    # Never take global ownership with fewer channels than the native driver sees.
    native = status()
    required = {int(k[3:]) - 1 for k in native["fans"]}
    sensors = {int(k[4:]) - 1 for k in native["temperatures_C"] if k.startswith("temp")}
    model = native["model"] or ""
    if "DA16260" in model:
        required.update(range(2))
        sensors.update(range(8))
    if "MB16250" in model:
        required.update(range(3))
    if not required.issubset(tables) or not sensors.issubset(probes):
        raise RuntimeError(
            "Firmware discovery missed a known fan or temperature sensor"
        )


def curve(text, table, op=RPM):
    top = table[-1] if op == RPM else len(table) - 1
    nodes = []
    for pair in text.split(","):
        t, v = pair.split(":")
        nodes.append((int(t), top if v == "max" else int(v)))
    if (op == RPM and len(table) < 3) or len(nodes) != 7 or nodes[-1][1] != top:
        raise ValueError(
            "Curves require seven points ending at the maximum. RPM curves require two positive levels."
        )
    for j, (t, v) in enumerate(nodes):
        if not 20 <= t <= 90 or not 0 <= v <= top:
            raise ValueError("Curve temperature or speed is out of range")
        if j and (t - nodes[j - 1][0] < 3 or v < nodes[j - 1][1]):
            raise ValueError(
                "Space temperatures at least 3 C apart and keep speeds constant or increasing"
            )
    return nodes


def interpolate(nodes, temp, op=RPM):
    if temp <= nodes[0][0]:
        return nodes[0][1]
    for (x, a), (y, b) in zip(nodes, nodes[1:]):
        if temp < y:
            if op == LEVEL:
                return a
            return a + round((b - a) * (temp - x) / (y - x))
    return nodes[-1][1]


def plan(args, tables, fans):
    targets = {}
    for kind in ("level", "rpm", "curve", "level_curve"):
        for spec in getattr(args, kind):
            fan, value = spec.split("=", 1)
            i = int(fan) - 1
            if i not in tables or i in targets:
                raise ValueError("Unknown or duplicate fan ID: " + fan)
            table = tables[i]
            if kind.endswith("curve"):
                op = RPM if kind == "curve" else LEVEL
                targets[i] = (op, curve(value, table, op))
            else:
                v = int(value)
                if kind == "rpm" and (len(table) < 3 or not 0 <= v <= table[-1]):
                    raise ValueError(
                        f"Fan {fan} does not support this RPM target. Nominal speeds: {table}"
                    )
                if kind == "level" and not 0 <= v < len(table):
                    raise ValueError(
                        f"Fan {fan} level is out of range. Nominal speeds: {table}"
                    )
                targets[i] = (RPM if kind == "rpm" else LEVEL, v)
    if not targets:
        raise ValueError("Specify --level, --rpm, --curve or --level-curve")
    for i in tables:
        targets.setdefault(i, (LEVEL, fans[i][0]))
    return targets


class RestoreError(RuntimeError):
    pass


def restore(call):
    try:
        call(AUTO)
    except OSError as exc:
        raise RestoreError(
            "Could not confirm BIOS control. Stop heavy workloads, check the fans and retry 'auto'. Restart if necessary."
        ) from exc
    print("The BIOS accepted the automatic control request", file=sys.stderr)


class Feedback:
    def __init__(self, op, target, speed, now):
        self.op, self.target, self.changed = op, target, now
        self.moving = speed > 0
        self.above = self.misses = 0

    def check(self, i, level, speed, low, age, now):
        target = self.target
        since = now - self.changed
        if self.op == LEVEL:
            low_policy = target == 0 and level == 1 and speed <= low
            if target and age >= 8 and speed == 0:
                raise RuntimeError(f"Fan {i+1} stopped")
            if since >= 8 and level != target and not low_policy:
                raise RuntimeError(
                    f"Fan {i+1} requested level {target}, reported level {level} at {speed} RPM"
                )
            return
        if target and speed == 0 and (self.moving or since >= 5):
            raise RuntimeError(f"Fan {i+1} stopped")
        self.moving |= speed > 0
        if since < 13:
            return
        tolerance = max(40 if target < low else 150, target // 20)
        floor = target < low and target + tolerance < speed <= low + max(150, low // 20)
        self.above = min(3, self.above + 1) if floor else 0
        self.misses = (
            0 if floor or abs(speed - target) <= tolerance else self.misses + 1
        )
        if self.misses >= 3:
            raise RuntimeError(
                f"Fan {i+1} requested {target} RPM, measured {speed} RPM"
            )


def priority(item):
    op, value = item[1]
    return 1 if op == RPM else 2 if value == 0 else 0


def all_fixed_maximum(targets, tables):
    return all(
        not isinstance(value, list)
        and value == (tables[i][-1] if op == RPM else len(tables[i]) - 1)
        for i, (op, value) in targets.items()
    )


def run(
    call, args, tables, probes, *, stop=None, notify=None, updates=None, alive=None
):
    validate_layout(tables, probes)
    temps, fans = sample(call, tables, probes)
    targets = plan(args, tables, fans)
    held = max(temps.values())
    if held >= 90 and not all_fixed_maximum(targets, tables):
        raise RuntimeError("Temperature reached 90 C")
    if args.dry_run:
        display(
            {
                "peak_C": held,
                "targets": {i + 1: {OPS[k]: v} for i, (k, v) in targets.items()},
            },
            args.json,
        )
        return
    last = {}
    initial = fans
    start = time.monotonic()
    deadline = start + args.seconds if args.seconds else float("inf")

    def done():
        return (
            time.monotonic() >= deadline
            or (stop and stop.is_set())
            or (alive and not alive())
        )

    if done():
        return
    mode_request = None
    trace = []
    try:
        call(TAKE)
        while not done():
            applied = False
            if updates is not None and not updates.empty():
                change = updates.get_nowait()
                if isinstance(change, dict):
                    # Relinquish the old lease before firmware can reset ownership.
                    mode_request = change
                    call(AUTO)
                    try:
                        profile(change["mode"])
                    except (OSError, ValueError, RuntimeError) as exc:
                        change["error"] = str(exc)
                    temps, fans = sample(call, tables, probes)
                    if done():
                        break
                    if max(temps.values()) >= 90 and not all_fixed_maximum(
                        targets, tables
                    ):
                        raise RuntimeError("Temperature reached 90 C")
                    call(TAKE)
                    last.clear()
                else:
                    targets = plan(change, tables, initial)
                    if args.seconds != change.seconds:
                        deadline = (
                            time.monotonic() + change.seconds
                            if change.seconds
                            else float("inf")
                        )
                    args = change
                    applied = True
                    held = 0
            peak = max(temps.values())
            if peak >= 90 and not all_fixed_maximum(targets, tables):
                raise RuntimeError("Temperature reached 90 C")
            if peak >= held or peak <= held - 3:
                held = peak
            report = {}
            full = True
            for i, (op, value) in sorted(targets.items(), key=priority):
                if done():
                    break
                level, speed = fans[i]
                now = time.monotonic()
                curve_target = isinstance(value, list)
                target = interpolate(value, held, op) if curve_target else value
                prev = last.get(i)
                if (
                    op == RPM
                    and curve_target
                    and not applied
                    and prev
                    and prev.op == RPM
                ):
                    old = prev.target
                    if old and not speed:
                        prev.check(i, level, speed, tables[i][1], now - start, now)
                    if (
                        old
                        and target
                        and (
                            not speed
                            or (
                                target != tables[i][-1]
                                and (abs(target - old) < 60 or now - prev.changed < 3)
                            )
                        )
                    ):
                        target = old
                full &= target == (tables[i][-1] if op == RPM else len(tables[i]) - 1)
                if not prev or prev.op != op or prev.target != target:
                    try:
                        call(op, i, target)
                    except OSError as exc:
                        if notify:
                            trace.append(
                                dict(
                                    fan=i + 1,
                                    command=OPS[op],
                                    target=target,
                                    level=level,
                                    rpm=speed,
                                    peak_C=peak,
                                    error=str(exc),
                                )
                            )
                            notify(dict(trace=trace[-60:]))
                        raise
                    last[i] = Feedback(op, target, speed, now)
                else:
                    prev.check(i, level, speed, tables[i][1], now - start, now)
                report[i + 1] = {
                    "rpm": speed,
                    "level": level,
                    "target_" + OPS[op]: target,
                    "limited": last[i].above == 3,
                }
            if done():
                break
            call(BEAT)
            now = time.monotonic()
            data = dict(
                peak_C=peak,
                governed_C=held,
                temperatures_C={f"temp{i+1}": v for i, v in temps.items()},
                full=full,
                fixed_max=full and not (args.curve or args.level_curve),
                sampled_ms=int(now * 1000),
                duration_s=args.seconds,
                remaining_s=round(deadline - now, 1) if args.seconds else None,
                fans=report,
            )
            if notify:
                trace.append(data)
                trace = trace[-60:]
                notify(dict(data, trace=trace))
            else:
                display(data, args.json)
            if mode_request:
                mode_request["done"].set()
                mode_request = None
            delay = min(1, max(0, deadline - time.monotonic()))
            if stop:
                if stop.wait(delay):
                    break
            else:
                time.sleep(delay)
            temps, fans = sample(call, tables, probes)
    finally:
        if mode_request:
            mode_request["error"] = (
                "Could not resume fan control after the profile change"
            )
            mode_request["done"].set()
        restore(call)


def parser():
    p = argparse.ArgumentParser(
        description="Dell Control for Linux - fan and thermal management"
    )
    sub = p.add_subparsers(dest="command", required=True)
    for cmd, help_text in [
        ("status", "Show sensor readings without changing settings"),
        ("dbd", "Inspect, export or stage the experimental 18 Plus power policy on the MB16250"),
        ("profile", "Show or set the thermal profile"),
        ("probe", "List firmware fan levels without changing settings"),
        ("set", "Set individual fan targets without changing power profiles"),
        ("auto", "Restore automatic BIOS fan control"),
        ("session", "Show the background fan session"),
        ("stop", "Stop the background fan session"),
    ]:
        s = sub.add_parser(cmd, help=help_text, description=help_text)
        if cmd == "set":
            s.add_argument(
                "--background",
                action="store_true",
                help="Run through the system D-Bus service",
            )
            s.epilog = (
                "Firmware control is global. Unspecified fans stay at their initial "
                "levels until the session returns all fans to BIOS control."
            )
        if cmd != "auto":
            s.add_argument("--json", action="store_true")
        if cmd == "dbd":
            s.add_argument("--export", metavar="FILE", help="Create a new early initrd without installing it")
            s.add_argument("--table", metavar="AML", help="Use a verified local PDatTabl instead of sysfs")
            s.add_argument("--boot", choices=("status", "once", "persistent", "stock"),
                           help="Inspect or change the GRUB policy for future boots (matching 18 Plus policy)")
            s.add_argument("--dbd-only", action="store_true",
                           help="Stage the Intel policy without changing NVIDIA policy")
            s.add_argument("--accept-risk", action="store_true",
                           help="Acknowledge the higher power and thermal limits before staging")
            s.epilog = ("MB16250 only. The 18 Plus policy may exceed cooling capacity. "
                        "Export saves the matching Intel policy. Boot changes require administrator approval and a reboot.")
        if cmd == "profile":
            s.add_argument("mode", nargs="?")
        if cmd == "status":
            s.add_argument("--watch", type=float, metavar="SECONDS")
        if cmd == "set":
            for name, example in [
                ("level", "1=2"),
                ("rpm", "2=3000"),
                ("curve", "1=25:1500,...,85:max"),
                ("level-curve", "1=25:1,...,85:max"),
            ]:
                s.add_argument(
                    "--" + name, action="append", default=[], metavar=example
                )
            s.add_argument(
                "--seconds",
                type=int,
                default=30,
                help="Session duration in seconds (1-3600, default 30)",
            )
            s.add_argument(
                "--dry-run",
                action="store_true",
                help="Validate the plan without changing fan settings",
            )
    return p


def main():
    args = parser().parse_args()
    if args.command == "dbd":
        import dbd

        return display(dbd.command(args, SYS), args.json)
    if args.command == "status":
        if args.watch is not None and not 0.5 <= args.watch <= 3600:
            raise ValueError(
                "The monitoring interval must be between 0.5 and 3600 seconds"
            )
        labels = {}
        refreshed = time.monotonic()
        while True:
            if time.monotonic() - refreshed >= 60:
                labels.clear()
                refreshed = time.monotonic()
            display(monitor_sample(labels), args.json)
            if args.watch is None:
                return
            time.sleep(args.watch)
    if args.command == "profile":
        return display(profile(args.mode), args.json)
    if args.command == "set" and not 1 <= args.seconds <= 3600:
        raise ValueError("The session duration must be between 1 and 3600 seconds")
    if args.command == "probe" and os.geteuid() != 0:
        import client

        return display(client.request("Firmware"), args.json)
    if args.command in ("session", "stop") or getattr(args, "background", False):
        import client

        if args.command == "set":
            if args.dry_run:
                raise ValueError("Use --dry-run without --background")
            data = {k: getattr(args, k) for k in client.KEYS}
            return display(client.request("Start", data), args.json)
        return display(
            client.request("Stop" if args.command == "stop" else "State"), args.json
        )
    if not DEVICE.exists():
        raise RuntimeError(
            "Missing /dev/dell-fan. Build and load dell_fan.ko as described in linux/README.md."
        )
    with DEVICE.open("r+b", buffering=0) as file:
        call = port(file)
        if args.command == "auto":
            return restore(call)
        tables, probes = discover(call)
        if args.command == "probe":
            watts = optional(call, WATTS)
            display(
                dict(
                    adapter_W=watts if watts and watts <= 1000 else None,
                    temperatures_C={i + 1: temperature(call, i) for i in probes},
                    fans={
                        i
                        + 1: dict(
                            level=call(STATE, i), rpm=call(SPEED, i), nominal=table
                        )
                        for i, table in tables.items()
                    },
                ),
                args.json,
            )
            validate_layout(tables, probes)
            sample(call, tables, probes)
            return
        run(call, args, tables, probes)


def entry():
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    signal.signal(signal.SIGHUP, signal.default_int_handler)
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
    except (OSError, ValueError, RuntimeError) as exc:
        sys.exit(f"dell-control: {exc}")
