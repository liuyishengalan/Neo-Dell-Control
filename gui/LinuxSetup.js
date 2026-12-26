.pragma library

// Only offer commands for a confirmed missing device or service. An empty
// sample at startup, a monitor crash and a failed probe are separate states.
function guide(data, session, version, recovery) {
    const info = data.linux_setup;
    if (!info || typeof data.module !== "boolean")
        return null;
    const driver = !data.module;
    const offline = !!session.service_unavailable;
    const outdated = session.active !== undefined && session.version < 4;
    if (!driver && !offline && !outdated)
        return null;

    const steps = [];
    const add = (label, command) => steps.push({label, command});
    const target = info.target;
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
    const showInstall = !locked && ((driver && !info.loaded) || outdated || (offline && !info.unit));
    const issue = driver ? (info.loaded ? "DeviceMissing" : "DriverMissing") :
                  offline ? "FanServiceOffline" : "FanServiceOld";

    if (driver) {
        if (locked || info.loaded) {
            add("CheckDevice", "ls -l /dev/dell-fan");
            add("KernelLogs", "journalctl -k -b --no-pager | grep -i dell_fan");
        } else {
            add("LoadDriver", "sudo modprobe dell_fan");
            add(packaged ? "InstallDriver" : "BuildDriver", packaged
                ? install("dell-control-dkms") + " && sudo modprobe dell_fan"
                : "make && sudo modprobe wmi && sudo insmod ./dell_fan.ko");
        }
    }
    if (offline || outdated) {
        if (!locked) {
            if (!info.unit || outdated)
                add("InstallService", packaged ? install("dell-control")
                                               : "make gui && sudo make install");
            const action = outdated ? "restart" : "start";
            add(outdated ? "RestartService" : "StartService",
                "sudo systemctl daemon-reload && sudo systemctl " + action + " dell-control.service");
        }
        add("ServiceLogs", "journalctl -u dell-control.service -b -n 30 --no-pager");
    }
    return {issue, steps, packaged, showInstall, locked: !!locked};
}
