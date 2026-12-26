"""Dell BIOS attributes and Intel package limits. No caller-supplied paths."""
import os
import re
import time
from pathlib import Path

SYS = Path("/sys")
ATTRIBUTES = "class/firmware-attributes/dell-wmi-sysman/attributes"
NAMES = {
    "light": "KeyboardIllumination",
    "lightExt": "KeyboardIlluminationExt",
    "timeoutAc": "KbdBacklightTimeoutAc",
    "timeoutBattery": "KbdBacklightTimeoutBatt",
    "fnLock": "FnLock",
    "fnMode": "FnLockMode",
    "fnBehavior": "FunctionKeyBehavior",
    "lid": "LidSwitch",
    "open": "PowerOnLidOpen",
    "usb": "UsbPowerShare",
    "graphics": "HybridGraphics",
    "switchable": "SwitchableGraphics",
    "direct": "GraphicSpecMode",
    "optimus": "Optimus",
    "dock": "DockDisplayThruIntGfx",
}
TOKEN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_% .+-]{0,47}")


def read(path):
    try:
        return path.read_text().strip()
    except (OSError, UnicodeError):
        return ""


def writable(path):
    try:
        return bool(path.stat().st_mode & 0o200) and not os.statvfs(path).f_flag & os.ST_RDONLY
    except OSError:
        return False


def modifier(folder):
    """Treat unrecognized or inaccessible dependencies as read-only."""
    raw = read(folder / "dell_modifier")
    if not raw:
        return ""
    rule = re.fullmatch(r"\[?(Suppress|ReadOnly)If(Not)?:([A-Za-z0-9]+)=([\w.-]+)\]?", raw)
    if not rule or rule[3] not in NAMES.values():
        return "ReadOnly"
    current = read(folder.parent / rule[3] / "current_value")
    if not current:
        return "ReadOnly"
    return rule[1] if (current == rule[4]) != bool(rule[2]) else ""


def package_limits():
    """Only package 0. Never expose psys, subdomains or assumed constraint numbers."""
    package = SYS / "class/powercap/intel-rapl:0"
    if read(package / "name") != "package-0" or read(package / "enabled") != "1":
        return {}
    limits = {}
    for number in range(2):
        prefix = f"constraint_{number}_"
        key = {"long_term": "pl1", "short_term": "pl2"}.get(read(package / (prefix + "name")))
        if not key or key in limits:
            return {}
        path = package / (prefix + "power_limit_uw")
        try:
            now = int(read(path))
            low = int(read(package / (prefix + "min_power_uw")) or 0)
            high = int(read(package / (prefix + "max_power_uw")) or 0)
        except ValueError:
            return {}
        if now <= 0 or now > 1_000_000_000:
            return {}
        # Some firmware supplies no maximum. Preserve visibility without guessing one.
        low = max(low, 1_000_000)
        allowed = low <= now <= high <= 1_000_000_000 and low < high
        limits[key] = (path, dict(current=str(now), min=low, max=high, scale=1_000_000,
                                  step=1, locked=not (allowed and writable(path))))
    if int(limits["pl1"][1]["current"]) > int(limits["pl2"][1]["current"]):
        return {}
    return limits


def discover():
    if not read(SYS / "class/dmi/id/sys_vendor").lower().startswith("dell"):
        return {}
    found = {}
    for key, name in NAMES.items():
        folder = SYS / ATTRIBUTES / name
        if read(folder / "type").lower() != "enumeration":
            continue
        path = folder / "current_value"
        current = read(path)
        choices = [v.strip() for v in read(folder / "possible_values").strip(";").split(";")]
        condition = modifier(folder)
        if (condition == "Suppress" or current not in choices or not 2 <= len(choices) <= 32
                or len(set(s.casefold() for s in choices)) != len(choices)
                or not all(TOKEN.fullmatch(s) for s in choices)):
            continue
        # A ForceIf rule can override an accepted value.
        forced = bool(read(folder / "dell_value_modifier").strip(";"))
        locked = condition == "ReadOnly" or forced or not writable(path)
        found[key] = (path, dict(current=current, options=choices, locked=locked))
    for preferred, alternative in (("lightExt", "light"), ("graphics", "switchable"),
                                   ("fnMode", "fnBehavior")):
        if preferred in found:
            found.pop(alternative, None)
    for key, targets in (("light", ("timeoutAc", "timeoutBattery")),
                         ("lightExt", ("timeoutAc", "timeoutBattery")),
                         ("lid", ("open",)), ("fnLock", ("fnMode",))):
        if key in found and found[key][1]["current"] == "Disabled":
            for target in targets:
                if target == "fnMode":
                    found.pop(target, None)
                elif target in found:
                    found[target][1]["locked"] = True
    # Direct output can be a standalone BIOS attribute. When a hybrid
    # switch exists it takes precedence over the stored external route.
    video = found.get("graphics") or found.get("switchable")
    if ((video and video[1]["current"].casefold() not in ("enabled", "hybrid"))
            or (not video and any((SYS / ATTRIBUTES / NAMES[key]).is_dir()
                                   for key in ("graphics", "switchable")))):
        found.pop("direct", None)
        found.pop("dock", None)
    found.update(package_limits())
    return found


def request(key="", value="", expected=""):
    fields = discover()
    status = "ready" if fields else "unsupported"
    if (key, value, expected) != ("", "", ""):
        if key not in fields or not TOKEN.fullmatch(value):
            raise ValueError("Invalid Dell setting")
        path, item = fields[key]
        if item["locked"]:
            raise ValueError("Read-only Dell setting")
        if "options" in item:
            if value not in item["options"]:
                raise ValueError("Unknown BIOS option")
        else:
            if (not re.fullmatch(r"[1-9][0-9]{0,9}", value)
                    or not item["min"] <= int(value) <= item["max"]
                    or (key == "pl1" and int(value) > int(fields["pl2"][1]["current"]))
                    or (key == "pl2" and int(value) < int(fields["pl1"][1]["current"]))):
                raise ValueError("Invalid CPU package limit")
        if expected != item["current"]:
            status = "stale"
        elif value != expected:
            try:
                path.write_text(value + "\n")
            except OSError:
                return {"status": "failed"}
            # Read twice if needed. Never replay an unconfirmed write.
            status = "unverified"
            for retry in range(2):
                if retry:
                    time.sleep(.35)
                fields = discover()
                if key in fields and fields[key][0] == path and fields[key][1]["current"] == value:
                    status = "saved"
                    break
    return {"status": status, "items": {k: v for k, (_, v) in fields.items()},
            "pendingReboot": read(SYS / ATTRIBUTES / "pending_reboot") == "1"}
