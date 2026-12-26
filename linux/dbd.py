"""DPTF table validation and export for the verified Pro Max 16 Plus platform.

Only the reviewed PDatTabl image and a matching live GDDV are eligible.
Boot installation is isolated in dbd_boot. Never accept AML over D-Bus.
"""

import base64
import hashlib
import re
import struct
from pathlib import Path

TABLE_SHA256 = "7f33d097e7191eb13c1b8783f74447a6deb0fff5b8b1d87dffc1e700f1e744ba"
# One archive per hardware group. Never patch the unrecognized-device fallback.
STOCK = {"DBD4": "DBD0", "DBD5": "DBD1", "DBD6": "DBD2", "DBD7": "DBD3"}
GPU_TARGET = {
    "2DB8": "DBD5",
    "2D39": "DBD5",
    "2D2C": "DBD5",
    "2F38": "DBD6",
    "2C39": "DBD7",
    "2C38": "DBD7",
    "2C2C": "DBD7",
}
# cTGP and TPP for performance, other profiles, then the maximum, in 1/8 W.
NV_OFFSETS = {
    "DBD5": ((40, 544), (0, 464), 120),
    "DBD6": ((40, 520), (0, 400), 200),
    "DBD7": ((280, 464), (240, 240), 200),
}
OVERRIDE_SHA256 = {
    "DBD4": "11b3c39b7a9bfd693c8dc89a0c4d2aa00727cafdcf0aaf7da235022964d49421",
    "DBD5": "3a99750eff73dda109417066dca26e062f707c4c8783fa2cecab278b7c84b6e5",
    "DBD6": "ad33d06aa394379c55a093f98764a0eb205449a971070a63980df285c943aeda",
    "DBD7": "4ad61a99dddd741dae0438a7ef258f01a8a5b5fbc9e46887f8bd27797c75fe31",
}
ARCHIVE_SHA256 = {
    "DBD4": "1c963b1e4598555526384c077e6920b363460b63c00908c7464461a4698335c2",
    "DBD5": "7263ff0b48d9388037d2bab80d8df3ff5e52cb197567acd72bc3544bea93b500",
    "DBD6": "dee7bc422d27baab1b699e31366520cc7d2dbf07ad246344c86b8a17b1b4ec80",
    "DBD7": "dcd2dbb532949f32e57fd97525d5010e2cc009b0f853c841814ba8608bae3dd2",
}
VAULTS = {
    "bcb7413aa0a2061614173e8f4125a742b8c968c936dce72625c664336fa184d4": "DBD0",
    "2f69f18656c76f823d6ac9daf601cfb200022589de6af114e2e2b660c2d386a4": "DBD1",
    "6e8949851f13a84c0d60f2851c7ad37327c541bf85db69a80585f93dcd37d55e": "DBD2",
    "00f43a99ef1970297785228748de437bf539983d3ebdc4ad575ac3443775bc79": "DBD3",
    "1b0ec22720b5ca0281c2e5651a4eb86ad7c6bbb21548592763b199215ba3d409": "DBD4",
    "7ea2b594832fae1ccefd62efbbfd14928b34aa54bf7fea96f3e09e19a217a886": "DBD5",
    "3ab1d2fc80b079b83d7118fd0e3f7884e74a590d259675280d670411cb236580": "DBD6",
    "93f4d3513b5578ea1c84caf1ce76322ede6cebfa2240e032be96c58862fd08d7": "DBD7",
}
VERSIONS = ("3.3.2", "3.5.2", "3.7.0")
TABLE_ID = b"INTEL PDatTabl"
TABLE_SIZE = 29891
ARCHIVE_ENTRY = b"kernel/firmware/acpi/PDatTabl.aml"
GPU_PATH = r"\_SB_.PC00.RP09.PXSX"
NV_TABLE_SIZE = 17596
NV_TABLE_SHA256 = "0ec23425f37917b7aafb841318be82fe5ef1762d6ae666b9d25c104081ccf5cb"
NV_BOOT_ARG = "dell_nvpcf.enabled=1"


def is_16_plus(sys):
    dmi = sys / "class/dmi/id"
    try:
        return (
            (dmi / "sys_vendor").read_text().strip() == "Dell Inc."
            and (dmi / "product_name").read_text().strip() == "Dell Pro Max 16 Plus MB16250"
            and (dmi / "product_sku").read_text().strip() == "0D12"
        )
    except (OSError, UnicodeError):
        return False


def inspect(sys):
    """Read only cached kernel data. Avoid waking the GPU or calling ACPI."""
    dmi = sys / "class/dmi/id"
    info = {
        "current": "unknown",
        "eligible": False,
        "reason": "unsupported",
        "exclusive": is_16_plus(sys),
    }
    if not info["exclusive"]:
        return info
    try:
        info["bios"] = (dmi / "bios_version").read_text().strip()
        vault = (sys / "devices/platform/INTC1042:00/data_vault").read_bytes()
        digest = hashlib.sha256(vault).hexdigest()
        info.update(current=VAULTS.get(digest, "unknown"), sha256=digest)
        if info["current"] == "unknown" or info["bios"] not in VERSIONS:
            return info
        # UMA also has an explicit board branch. Never infer it from missing PCI data.
        graphics = []
        integrated = False
        for entry in (sys / "bus/pci/devices").glob("*/modalias"):
            alias = entry.read_text().strip().upper()
            match = re.match(
                r"PCI:V0000(8086|10DE)D0000([0-9A-F]{4})SV([0-9A-F]{8})SD([0-9A-F]{8})BC03", alias
            )
            if not match:
                continue
            path = (entry.parent / "firmware_node/path").read_text().strip()
            if path not in (GPU_PATH, r"\_SB_.PC00.GFX0"):
                continue
            if match.groups()[2:] != ("00001028", "00000D12"):
                return info
            if path == GPU_PATH:
                if match[1] != "10DE" or match[2] not in GPU_TARGET:
                    return info
                graphics.append((match[2], entry.parent.name))
            elif match[1] == "8086":
                integrated = True
        if len(graphics) == 1:
            gpu, slot = graphics[0]
            target = GPU_TARGET[gpu]
            info.update(gpu=gpu, gpu_pci=slot)
        elif not graphics and integrated:
            target = "DBD4"
        else:
            return info
        if info["current"] not in (STOCK[target], target):
            return info
        info.update(stock=STOCK[target], target=target, has_nvidia=target in NV_OFFSETS)
        lockdown = sys / "kernel/security/lockdown"
        if lockdown.exists() and "[none]" not in lockdown.read_text():
            info["reason"] = "locked"
            return info
        if info["current"] == target:
            info["reason"] = "active"
        else:
            info.update(eligible=True, reason="ready")
    except (OSError, UnicodeError):
        info["reason"] = "unavailable"
    return info


def require_nv_table(sys):
    """Verify the live NvdTable without retaining its boot-specific addresses."""
    tables = []
    for path in (sys / "firmware/acpi/tables").glob("SSDT*"):
        with path.open("rb") as stream:
            header = stream.read(24)
            if header[16:] == b"NvdTable":
                tables.append(header + stream.read(NV_TABLE_SIZE - 23))
    if len(tables) != 1 or len(tables[0]) != NV_TABLE_SIZE or sum(tables[0]) % 256:
        raise ValueError("Missing, duplicated or invalid NVIDIA NvdTable")
    normalized = bytearray(tables[0])
    # VBOR, SGOP and NOPR each have a runtime address and size.
    for offset in (0xA38, 0xA3D, 0xAA5, 0xAAA, 0xB11, 0xB16):
        struct.pack_into("<I", normalized, offset, 0x55AA55AA)
    normalized[9] = (-sum(normalized) + normalized[9]) % 256
    if hashlib.sha256(normalized).hexdigest() != NV_TABLE_SHA256:
        raise ValueError("Unrecognized NVIDIA NvdTable. No boot changes made.")


def limits(sys):
    """Read configured package limits. They are not measured consumption."""
    values = {}
    for label, interface in (("msr", "intel-rapl:0"), ("mmio", "intel-rapl-mmio:0")):
        node = sys / "class/powercap" / interface
        try:
            if (node / "name").read_text().strip() != "package-0" or (
                node / "enabled"
            ).read_text().strip() != "1":
                continue
            for index in (0, 1):
                name = (node / f"constraint_{index}_name").read_text().strip()
                key = {"long_term": "pl1", "short_term": "pl2"}.get(name)
                if key:
                    raw = int((node / f"constraint_{index}_power_limit_uw").read_text())
                    if raw > 0:
                        values[f"{label}_{key}_W"] = raw / 1_000_000
        except (OSError, ValueError):
            continue
    return values


def nvpcf(sys, target):
    """Compare the last AC GET with the MB18250 branch for the current ODV0."""
    if target not in NV_OFFSETS:
        return {}
    module = sys / "module/dell_nvpcf"
    try:
        if (module / "initstate").read_text().strip() != "live":
            return {}
        raw = (module / "parameters/ac_offsets").read_text().split()
        ctgp, tpp, maximum, minimum, disabled = map(int, raw)
        profile = int((sys / "devices/platform/INTC1042:00/odvp0").read_text())
    except (OSError, ValueError):
        return {}
    if profile not in (0, 1, 2, 3):
        return {}
    performance, other, max_offset = NV_OFFSETS[target]
    expected = performance if profile == 3 else other
    return {
        "odv0": profile,
        "ctgp_offset_W": ctgp / 8,
        "tpp_offset_W": tpp / 8,
        "max_offset_W": maximum / 8,
        "min_offset_W": minimum / 8,
        "ac_enabled": disabled == 0,
        "matches_18_plus": (ctgp, tpp) == expected
        and (maximum, minimum, disabled) == (max_offset, -40, 0),
    }


def override(table, target):
    """Redirect one explicit DBDV return, leaving all other branches intact."""
    if (
        len(table) != TABLE_SIZE
        or table[:4] != b"SSDT"
        or table[10:24] != TABLE_ID
        or struct.unpack_from("<I", table, 4)[0] != len(table)
        or sum(table) % 256
        or hashlib.sha256(table).hexdigest() != TABLE_SHA256
    ):
        raise ValueError("Unrecognized PDatTabl. No override generated.")
    # In the pinned SSDT the explicit BMID=1 (UMA) and BMID=0 (discrete)
    # returns precede both generic fallbacks, which also return DBD0 and DBD1.
    if target not in STOCK:
        raise ValueError("Unknown 18 Plus policy")
    old, new = b"\xa4" + STOCK[target].encode(), b"\xa4" + target.encode()
    if table.count(old) != (2 if target in ("DBD4", "DBD5") else 1) or new not in table:
        raise ValueError("Unexpected DBDV selector")
    result = bytearray(table.replace(old, new, 1))
    revision = struct.unpack_from("<I", table, 24)[0]
    struct.pack_into("<I", result, 24, revision + 1)
    result[9] = (table[9] - sum(result)) % 256
    return bytes(result)


def _pack(patched):
    """Create an uncompressed newc archive for the Linux early ACPI scanner."""

    def record(name, data, mode):
        fields = (1, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(name) + 1, 0)
        header = b"070701" + b"".join(b"%08X" % x for x in fields) + name + b"\0"
        return header + bytes(-len(header) % 4) + data + bytes(-len(data) % 4)

    raw = record(ARCHIVE_ENTRY, patched, 0o100644) + record(b"TRAILER!!!", b"", 0)
    return raw + bytes(-len(raw) % 512)


def archive(table, target):
    return _pack(override(table, target))


def read_intel_table(sys, source=None):
    if source is None:
        candidates = []
        for path in (sys / "firmware/acpi/tables").glob("SSDT*"):
            with path.open("rb") as stream:
                if stream.read(24)[10:] == TABLE_ID:
                    candidates.append(path)
        if len(candidates) != 1:
            raise ValueError("Expected exactly one live PDatTabl")
        source = candidates[0]
    with source.open("rb") as stream:
        return stream.read(TABLE_SIZE + 1)


def build(sys, source=None, *, allow_active=False):
    info = inspect(sys)
    # A successful trial can be made persistent using the exact live override.
    active = allow_active and source is None and info["reason"] == "active"
    if not info["eligible"] and not active:
        raise ValueError("Intel policy export blocked: " + info["reason"])
    table = read_intel_table(sys, source)
    target = info["target"]
    if active:
        if hashlib.sha256(table).hexdigest() != OVERRIDE_SHA256[target]:
            raise ValueError("The live Intel table does not match this configuration")
        return _pack(table)
    return archive(table, target)


def verify_tables(sys):
    """Report matches only. The service never sends the protected SSDTs to callers."""
    result = {"intel": False, "nvidia": False}
    # PCI and DPTF drivers may still be probing at service startup. Only cache
    # the immutable SSDT checks here, never the device or driver state.
    try:
        digest = hashlib.sha256(read_intel_table(sys)).hexdigest()
        result["intel"] = digest == TABLE_SHA256 or digest in OVERRIDE_SHA256.values()
    except (OSError, ValueError):
        pass
    try:
        require_nv_table(sys)
        result["nvidia"] = True
    except (OSError, ValueError):
        pass
    return result


def command(args, sys):
    if (getattr(args, "dbd_only", False) or getattr(args, "accept_risk", False)) and getattr(
        args, "boot", None
    ) not in ("once", "persistent"):
        raise ValueError("--dbd-only and --accept-risk require --boot once or persistent")
    if getattr(args, "boot", None):
        import dbd_boot

        if args.table or args.export:
            raise ValueError("A boot change cannot use an input table or export path")
        if args.boot in ("once", "persistent") and not args.accept_risk:
            raise ValueError(
                "The 18 Plus policy may exceed cooling capacity. Read the guide and use --accept-risk."
            )
        return dbd_boot.request(args.boot, dbd_only=args.dbd_only)
    info = inspect(sys)
    if not args.export:
        if args.table:
            raise ValueError("--table requires --export")
        return info
    if not info["eligible"]:
        raise ValueError("Intel policy export blocked: " + info["reason"])
    try:
        data = build(sys, Path(args.table) if args.table else None)
    except PermissionError:
        if args.table:
            raise
        import client

        data = base64.b64decode(client.request("DbdArchive")["archive"], validate=True)
    digest = hashlib.sha256(data).hexdigest()
    if digest != ARCHIVE_SHA256[info["target"]]:
        raise ValueError("Unexpected Intel policy archive. No file written.")
    with Path(args.export).open("xb") as stream:
        stream.write(data)
    info.update(
        exported=str(args.export),
        archive_sha256=digest,
        notice="Experimental Intel policy archive only. No boot or firmware changes. "
        "Higher thermal limits may exceed this chassis' cooling capacity.",
    )
    return info
