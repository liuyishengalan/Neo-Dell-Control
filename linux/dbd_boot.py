#!/usr/bin/python3 -I
"""Isolated, administrator-authorized GRUB changes for the 18 Plus power policy.

Only the fixed operations below may run with privileges. The fan daemon
keeps ProtectSystem=strict and never writes to /boot. Use a private GRUB
environment so that a test cannot replace the user's saved or next entry.
"""

import fcntl
import gzip
import hashlib
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import client
import dbd

SYS = Path("/sys")
GRUB = Path("/boot/grub")
HELPER = "/usr/lib/dell-control/dbd_boot.py"
MODES = ("once", "persistent", "once-nv", "persistent-nv", "stock")
NV_UNIT = Path("/usr/lib/systemd/system/sysinit.target.wants/dell-control-nvpcf.service")
EFI_GUID = "8be4df61-93ca-11d2-aa0d-00e098032b8c"
ARCHIVES = {target: f"dell-control-{target.lower()}.cpio" for target in dbd.STOCK}
ENV = "dell-control.env"
SUMS = "dell-control.sha256"
MENU = "custom.cfg"
MARKS = {target: f"# Dell Control {target} v1\n".encode() for target in dbd.STOCK}
CHECK = "/usr/bin/grub-script-check"
EDIT = "/usr/bin/grub-editenv"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def trusted(path, directory=False):
    st = path.lstat()
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if st.st_uid or st.st_mode & 0o022 or not expected(st.st_mode):
        raise ValueError(f"Unsafe ownership, permissions or type for {path}")
    return st


def read(name, limit=65536):
    path = GRUB / name
    if trusted(path).st_size > limit:
        raise ValueError(f"Unexpected file size for {name}")
    return path.read_bytes()


def boot_partition():
    boot = GRUB.parent
    dev = trusted(boot, True).st_dev
    if trusted(GRUB, True).st_dev != dev or not boot.is_mount():
        raise ValueError("Expected a separate partition mounted at /boot")
    if not any(
        row.split()[4] == "/boot" and " - vfat /dev/" in row and "rw" in row.split()[5].split(",")
        for row in Path("/proc/self/mountinfo").read_text().splitlines()
    ):
        raise ValueError("A writable FAT /boot partition is required")
    return dev


def preflight(dev):
    def efi(name):
        return (SYS / f"firmware/efi/efivars/{name}-{EFI_GUID}").read_bytes()[4:]

    current = efi("BootCurrent")
    if len(current) != 2 or efi("SecureBoot") != b"\0":
        raise ValueError("Secure Boot or unsupported EFI configuration")
    entry = efi(f"Boot{int.from_bytes(current, 'little'):04X}")
    if "\\grubx64.efi\0".encode("utf-16-le") not in entry.lower():
        raise ValueError("The active EFI boot entry is not x86-64 GRUB")
    with gzip.open("/proc/config.gz", "rt") as config:
        if "CONFIG_ACPI_TABLE_UPGRADE=y" not in config.read().splitlines():
            raise ValueError("Kernel ACPI table upgrades are unavailable")
    for module in ("smbios", "hashsum", "gcry_sha256", "loadenv"):
        trusted(GRUB / f"x86_64-efi/{module}.mod")
    if not all(os.access(p, os.X_OK) for p in (CHECK, EDIT)):
        raise ValueError("GRUB tools are unavailable")
    config = read("grub.cfg", 1024 * 1024)
    uuid, linux, initrd = parse_entry(config.decode(), Path("/proc/cmdline").read_text())
    if (Path("/dev/disk/by-uuid") / uuid).stat().st_rdev != dev:
        raise ValueError("GRUB and the mounted boot partition do not match")
    for image in [linux.split()[1], *initrd.split()[1:]]:
        if not trusted(GRUB.parent / image[1:]).st_size:
            raise ValueError("Missing or empty boot image")
    kernel = Path("/usr/lib/modules") / os.uname().release / "vmlinuz"
    if not kernel.is_file():
        raise ValueError("Boot the installed Arch kernel before changing the power policy")
    with kernel.open("rb") as source, (GRUB.parent / "vmlinuz-linux").open("rb") as image:
        kernel_digest = hashlib.file_digest(source, "sha256").hexdigest()
        if kernel_digest != hashlib.file_digest(image, "sha256").hexdigest():
            raise ValueError("The installed Arch kernel differs from the boot image")
    if re.search(rb"^next_entry=.+$", read("grubenv"), re.MULTILINE):
        raise ValueError("Another GRUB one-time boot is pending")
    return config, kernel_digest, uuid, linux, initrd


def parse_entry(text, cmdline):
    """Accept only a direct, matching Arch entry with an external initramfs."""
    lines = [line.strip() for line in text.splitlines()]
    if not all(
        part in lines
        for part in (
            'set default="0"',
            "set timeout_style=menu",
            "source ${config_directory}/custom.cfg",
        )
    ) or not any(re.fullmatch(r"set timeout=[1-9]\d*", line) for line in lines):
        raise ValueError("Expected a visible GRUB menu with a custom.cfg hook")
    entry = re.search(r"^menuentry [^\n]+\{\n(.*?)^\}", text, re.MULTILINE | re.DOTALL)
    if (
        not entry
        or not entry[0].startswith("menuentry 'Arch Linux' ")
        or not any(
            line.strip() == "source ${config_directory}/custom.cfg"
            for line in text[entry.end() :].splitlines()
        )
    ):
        raise ValueError("The first GRUB entry must be Arch Linux")
    lines = [line.strip() for line in entry[1].splitlines() if line.strip()]
    # Never copy arbitrary GRUB commands or shell expressions into our entry.
    commands = [
        line
        for line in lines
        if not line.startswith(("echo", "insmod ", "load_video", "set gfxpayload="))
    ]
    if len(commands) != 3:
        raise ValueError("Unsupported GRUB entry layout")
    search, linux, initrd = [" ".join(line.split()) for line in commands]
    match = re.fullmatch(
        r"search --no-floppy --fs-uuid --set=root ([A-Fa-f0-9]{4}-[A-Fa-f0-9]{4})", search
    )
    running = cmdline.split()
    if running and running[-1] == dbd.NV_BOOT_ARG:
        running.pop()
    if (
        not match
        or not re.fullmatch(r"linux /vmlinuz-linux [a-zA-Z0-9 /_,.:=@+%-]+", linux)
        or initrd
        not in ("initrd /intel-ucode.img /initramfs-linux.img", "initrd /initramfs-linux.img")
        or "dell_nvpcf." in linux
        or running != ("BOOT_IMAGE=" + linux[6:]).split()
    ):
        raise ValueError("The running kernel and GRUB entry must match the supported Arch layout")
    return match[1], linux, initrd


def menu(bios, uuid, linux, initrd, target):
    """Check firmware and file identity in GRUB before offering the new entry."""
    archive = ARCHIVES[target]
    entry_id = f"dell-control-{target.lower()}"
    initrd = initrd.replace("/initramfs-linux.img", f"/grub/{archive} /initramfs-linux.img")
    # Preserve the original DBD7 menu byte for byte, including the marker.
    boot_line = linux
    if target in dbd.NV_OFFSETS:
        boot_line = f"""if [ "$dell_nv" = on ]; then
                    {linux} {dbd.NV_BOOT_ARG}
                else
                    {linux}
                fi"""
    return (
        MARKS[target]
        + f"""set dell_dbd=off
set dell_bios=unknown
set dell_model=unknown
set dell_sku=unknown
set dell_nv=off
if [ -z "$boot_once" -a "$default" = "0" ]; then
    load_env -f "$config_directory/{ENV}" dell_dbd
fi
if [ "$dell_dbd" = once-nv -o "$dell_dbd" = persistent-nv ]; then
    set dell_nv=on
fi
export dell_nv
if [ "$dell_dbd" = once -o "$dell_dbd" = once-nv ]; then
    set dell_dbd=spent
    if save_env -f "$config_directory/{ENV}" dell_dbd; then
        set dell_dbd=off
        load_env -f "$config_directory/{ENV}" dell_dbd
        if [ "$dell_dbd" = spent ]; then
            set dell_dbd=test
        else
            set dell_dbd=off
        fi
    fi
fi
if [ "$dell_dbd" = test -o "$dell_dbd" = persistent -o "$dell_dbd" = persistent-nv ]; then
    insmod smbios
    smbios --type 0 --get-string 5 --set dell_bios
    smbios --type 1 --get-string 5 --set dell_model
    smbios --type 1 --get-string 25 --set dell_sku
    if [ "$dell_bios" = "{bios}" -a "$dell_model" = "Dell Pro Max 16 Plus MB16250" -a "$dell_sku" = "0D12" ]; then
        insmod hashsum
        insmod gcry_sha256
        if hashsum --hash sha256 --check "$config_directory/{SUMS}" --prefix "$config_directory/"; then
            menuentry 'Arch Linux (Dell Control {target})' --id {entry_id} {{
                load_video
                set gfxpayload=keep
                insmod gzio
                insmod part_gpt
                insmod fat
                search --no-floppy --fs-uuid --set=root {uuid}
                {boot_line}
                {initrd}
            }}
            set default={entry_id}
        fi
    fi
fi
""".encode()
    )


def checksums(config, kernel_digest, custom, target):
    return (
        f"{digest(config)}  grub.cfg\n{kernel_digest}  ../vmlinuz-linux\n{digest(custom)}  {MENU}\n"
        f"{dbd.ARCHIVE_SHA256[target]}  {ARCHIVES[target]}\n"
    ).encode()


def environment(mode):
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / ENV
        for args in (["create"], ["set", f"dell_dbd={mode}"]):
            subprocess.run([EDIT, path, *args], check=True, timeout=5, capture_output=True)
        data = path.read_bytes()
        if parse_mode(data) != mode:
            raise ValueError("Could not prepare a GRUB environment")
        return data


def parse_mode(data):
    match = re.fullmatch(
        rb"# GRUB Environment Block\n(?:#[^\n]*\n)*dell_dbd=((?:once|persistent)(?:-nv)?|spent)\n#+",
        data,
    )
    if len(data) != 1024 or not match:
        raise ValueError("Unrecognized Dell Control environment")
    return match[1].decode()


def installed():
    """Recognize only our own complete set. Never replace a user custom.cfg."""
    files = {}
    for name in (MENU, *ARCHIVES.values(), SUMS, ENV):
        try:
            files[name] = read(name)
        except FileNotFoundError:
            continue
    if not files:
        return files, "stock"
    target = next((key for key, name in ARCHIVES.items() if name in files), None)
    if (
        not target
        or set(files) != {MENU, ARCHIVES[target], SUMS, ENV}
        or not files[MENU].startswith(MARKS[target])
        or digest(files[ARCHIVES[target]]) != dbd.ARCHIVE_SHA256[target]
        or not re.fullmatch(
            rb"[a-f0-9]{64}  grub\.cfg\n[a-f0-9]{64}  \.\./vmlinuz-linux\n"
            + re.escape(checksums(b"", "", files[MENU], target).split(b"\n", 2)[2]),
            files[SUMS],
        )
    ):
        raise ValueError("Existing or modified GRUB files. No files replaced.")
    return files, parse_mode(files[ENV])


def plan(info, dev, files):
    if info["reason"] not in ("ready", "active"):
        raise ValueError("Unsupported hardware or kernel lockdown")
    config, kernel_digest, uuid, linux, initrd = preflight(dev)
    custom = menu(info["bios"], uuid, linux, initrd, info["target"])
    sums = checksums(config, kernel_digest, custom, info["target"])
    if files and (files[MENU] != custom or files[SUMS] != sums):
        raise ValueError("Hardware, GRUB, kernel or BIOS changed. Restore the stock entry first.")
    return custom, sums


def nv_installed():
    """Require the matching module for the running kernel and early boot unit."""
    if not NV_UNIT.is_file():
        return False
    try:

        def field(name):
            return subprocess.run(
                ["/usr/bin/modinfo", "-F", name, "dell_nvpcf"],
                capture_output=True,
                text=True,
                timeout=5,
                check=True,
            ).stdout.strip()

        # Unsupported kernels build a stub without the boot and readback parameters.
        return field("version") == "2" and {"enabled", "ac_offsets"} <= {
            line.partition(":")[0] for line in field("parm").splitlines()
        }
    except (OSError, subprocess.SubprocessError):
        return False


def status():
    info = dbd.inspect(SYS)
    info.update(mode="unknown", managed=False, available=False, nvidia_available=False)
    if not info["exclusive"]:
        return info
    info["helper_available"] = os.access(HELPER, os.X_OK)
    module = SYS / "module/dell_nvpcf"
    try:
        info["nvidia_active"] = (module / "initstate").read_text().strip() == "live"
    except OSError:
        info["nvidia_active"] = False
    info["nvidia_requested"] = dbd.NV_BOOT_ARG in Path("/proc/cmdline").read_text().split()
    try:
        dev = boot_partition()
        files, mode = installed()
        info.update(managed=bool(files), mode=mode)
        plan(info, dev, files)
        info["available"] = True
        info["nvidia_available"] = info["has_nvidia"] and nv_installed()
    except (OSError, ValueError) as exc:
        info["detail"] = str(exc)
    return info


def publish(name, data, directory, *, replace=False):
    """Stage in the destination directory and flush before publishing."""
    with tempfile.NamedTemporaryFile(dir=GRUB, delete=False) as stream:
        tmp = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
            if tmp.read_bytes() != data:
                raise OSError("GRUB file verification failed")
            target = GRUB / name
            if not replace:
                # FAT lacks hard links. Reserve a fresh name before the rename.
                # An empty custom.cfg is inert if power fails at this point.
                with target.open("xb"):
                    pass
            try:
                os.replace(tmp, target)
                os.fsync(directory)
            except OSError:
                if not replace:
                    target.unlink(missing_ok=True)
                raise
        finally:
            tmp.unlink(missing_ok=True)


def check_session(mode):
    state = client.request("State")
    if state.get("active") is not False or state.get("restore_failed"):
        raise RuntimeError("Restore automatic fan control first")
    tables = state.get("dbd_tables", {})
    if tables.get("intel") is False:
        raise ValueError("The service could not verify the live Intel PDatTabl")
    if mode.endswith("-nv") and tables.get("nvidia") is False:
        raise ValueError("The service could not verify the live NVIDIA NvdTable")


def change(mode):
    if mode not in MODES:
        raise ValueError("Unknown boot policy")
    if not dbd.is_16_plus(SYS):
        raise ValueError("This boot policy is exclusive to the Pro Max 16 Plus MB16250")
    dev = boot_partition()
    directory = os.open(GRUB, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(directory, fcntl.LOCK_EX | fcntl.LOCK_NB)
        files, previous = installed()
        if mode == "stock":
            # Removing the menu first also works after a BIOS or kernel update.
            for name in files:
                (GRUB / name).unlink()
                os.fsync(directory)
            return
        info = dbd.inspect(SYS)
        custom, sums = plan(info, dev, files)
        target = info["target"]
        if mode.endswith("-nv"):
            if not info["has_nvidia"]:
                raise ValueError("This configuration supports the Intel policy only")
            if not nv_installed():
                raise ValueError(
                    "Install the matching Dell Control DKMS module and desktop package first"
                )
            dbd.require_nv_table(SYS)
        check_session(mode)
        archive = dbd.build(SYS, allow_active=True)
        if digest(archive) != dbd.ARCHIVE_SHA256[target]:
            raise ValueError("The live ACPI archive did not match")
        subprocess.run([CHECK], input=custom, check=True, timeout=5, capture_output=True)
        if mode == previous:
            return
        env = environment(mode)
        if files:
            # The menu and archive are immutable across mode changes.
            publish(ENV, env, directory, replace=True)
            return
        # The menu is the only activation point. Publish it last.
        new = {ARCHIVES[target]: archive, SUMS: sums, ENV: env, MENU: custom}
        created = []
        try:
            for name, data in new.items():
                publish(name, data, directory)
                created.append(name)
        except OSError:
            for name in reversed(created):
                path = GRUB / name
                if path.exists() and read(name) == new[name]:
                    path.unlink()
            os.fsync(directory)
            raise
    finally:
        os.close(directory)


def request(mode, *, dbd_only=False):
    if mode == "status":
        return diagnostics(status())
    if mode not in ("once", "persistent", "stock"):
        raise ValueError("Unknown boot policy")
    if not dbd.is_16_plus(SYS):
        raise ValueError("This boot policy is exclusive to the Pro Max 16 Plus MB16250")
    if not os.access(HELPER, os.X_OK):
        raise RuntimeError("Install the matching Dell Control package for GRUB switching")
    if mode != "stock":
        info = dbd.inspect(SYS)
        if info["reason"] not in ("ready", "active"):
            raise ValueError("Unsupported hardware or kernel lockdown")
        if info["has_nvidia"] and not dbd_only:
            mode += "-nv"
        if mode.endswith("-nv") and not nv_installed():
            raise ValueError(
                "Install the matching Dell Control DKMS module and desktop package first"
            )
        check_session(mode)
    result = subprocess.run(
        ["/usr/bin/pkexec", HELPER, mode], capture_output=True, text=True, check=False
    )
    if result.returncode:
        if result.returncode in (126, 127):
            raise RuntimeError("Administrator authorization denied or cancelled")
        raise RuntimeError(result.stderr.strip() or "Failed to change the boot policy")
    info = json.loads(result.stdout)
    if info.get("mode") != mode:
        raise RuntimeError("Could not verify the selected boot policy")
    return diagnostics(info)


def diagnostics(info):
    """Report evidence separately for the kernel policy and its consumers."""
    if not info["exclusive"]:
        return info
    info["limits"] = dbd.limits(SYS)
    info["nvpcf"] = dbd.nvpcf(SYS, info.get("target"))
    try:
        state = client.request("State")
    except RuntimeError:
        state = {}
    info["verified_tables"] = state.get("dbd_tables", {})
    package = state.get("power_W", {}).get("package-0")
    if package is not None:
        info["cpu_package_W"] = package
    if info.get("gpu_pci"):
        import control

        info["nvidia"] = control.nvidia_sample(SYS, info["gpu_pci"], limits=True)
    for name, path, parse in (
        ("profile", "firmware/acpi/platform_profile", str),
        ("ac_online", "class/power_supply/AC/online", int),
        ("odv0", "devices/platform/INTC1042:00/odvp0", int),
        ("dptf_uuid", "devices/platform/INTC1042:00/uuids/current_uuid", str),
    ):
        try:
            info[name] = parse((SYS / path).read_text().strip())
        except (OSError, ValueError):
            pass
    for name in ("thermald", "nvidia-powerd"):
        if name == "nvidia-powerd" and info.get("has_nvidia") is False:
            continue
        try:
            result = subprocess.run(
                [
                    "/usr/bin/systemctl",
                    "show",
                    name + ".service",
                    "-p",
                    "LoadState",
                    "-p",
                    "ActiveState",
                    "--no-pager",
                ],
                capture_output=True,
                text=True,
                timeout=3,
                check=False,
            )
            props = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
            info[name] = (
                "not-found"
                if props.get("LoadState") == "not-found"
                else props.get("ActiveState", "unknown")
            )
        except (OSError, subprocess.SubprocessError):
            info[name] = "unknown"
    return info


if __name__ == "__main__":
    if os.geteuid() or len(sys.argv) != 2 or sys.argv[1] not in MODES:
        sys.exit("Use dell-control dbd --boot with a supported mode")
    try:
        change(sys.argv[1])
        print(json.dumps(status()))
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        sys.exit(str(exc))
