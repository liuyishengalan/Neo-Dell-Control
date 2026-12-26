.pragma library

// An explicit menu request shows the full installation. Automatic help
// stays limited to confirmed device or service issues.
function guide(data, session, version, recovery, selected, full = false) {
    const info = data.linux_setup;
    if (!info || typeof data.module !== "boolean")
        return null;
    const driver = !data.module;
    const offline = !!session.service_unavailable;
    const outdated = session.active !== undefined && session.version < 4;
    if (!full && !driver && !offline && !outdated)
        return null;

    const steps = [];
    const add = (label, command) => steps.push({label, command});
    const target = selected || info.target;
    const cpu = info.cpu || "x86_64";
    const arm = cpu === "arm64" || cpu === "aarch64";
    const arch = arm ? "aarch64" : "x86_64";
    const packaged = (arm || cpu === "x86_64") &&
                     ["arch", "deb13", "ubuntu26.04", "fc44"].includes(target) &&
                     /^v\d+\.\d+\.\d+$/.test(version) && /^[1-9]\d*$/.test(info.pkgrel);
    const install = (name) => {
        const revision = version.slice(1) + "-" + info.pkgrel;
        if (target === "arch")
            return "sudo pacman -U ./" + name + "-" + revision + "-" + arch + ".pkg.tar.zst";
        if (target === "fc44")
            return "sudo dnf install ./" + name + "-" + revision + ".fc44." + arch + ".rpm";
        return "sudo apt install ./" + name + "_" + revision + "." + target + (arm ? "_arm64.deb" : "_amd64.deb");
    };
    const locked = recovery || session.active || session.restore_failed;
    const showInstall = !locked && (full || (driver && !info.loaded) || outdated || (offline && !info.unit));
    const issue = full ? "LinuxInstall" : driver ? (info.loaded ? "DeviceMissing" : "DriverMissing") :
                  offline ? "FanServiceOffline" : "FanServiceOld";

    const serviceCommand = packaged ? install("dell-control") : "make gui && sudo make install";
    if (full && !locked)
        add("InstallService", serviceCommand);
    if (driver || full) {
        if (locked || (!full && info.loaded)) {
            add("CheckDevice", "ls -l /dev/dell-fan");
            add("KernelLogs", "journalctl -k -b --no-pager | grep -i dell_fan");
        } else {
            if (!full)
                add("LoadDriver", "sudo modprobe dell_fan");
            if (packaged) {
                if (target === "arch")
                    add("ArchHeaders", "sudo pacman -S --needed dkms linux-headers");
                else if (target === "fc44")
                    add("LinuxHeaders", 'sudo dnf install dkms "kernel-devel-$(uname -r)"');
                else
                    add("LinuxHeaders", 'sudo apt install dkms "linux-headers-$(uname -r)"');
                add(full ? "LinuxDriver" : "InstallDriver",
                    install("dell-control-dkms") + " && sudo modprobe dell_fan");
            } else {
                add(full ? "LinuxBuild" : "BuildDriver", "make && sudo modprobe wmi && sudo insmod ./dell_fan.ko");
            }
        }
    }
    if (offline || outdated || full) {
        if (!locked) {
            if (!full && (!info.unit || outdated))
                add("InstallService", serviceCommand);
            const restart = outdated || full;
            add(restart ? "RestartService" : "StartService",
                "sudo systemctl daemon-reload && sudo systemctl " + (restart ? "restart" : "start") + " dell-control.service");
        }
        if (!full || locked)
            add("ServiceLogs", "journalctl -u dell-control.service -b -n 30 --no-pager");
    }
    return {issue, steps, packaged, showInstall, locked: !!locked};
}
