import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import QtCore
import "ManualTargets.js" as ManualTargets
import "LinuxSetup.js" as LinuxSetup
import "Charging.js" as Charging
import "DellSettings.js" as Dell

ApplicationWindow {
    id: root
    required property var backend
    width: 1190
    height: 790
    minimumWidth: 990
    minimumHeight: 680
    property bool armBeta: false
    property bool startHidden: false
    visible: !startHidden
    title: "Dell Control"
    flags: Qt.Window | Qt.FramelessWindowHint
    readonly property bool windows: Qt.platform.os === "windows"
    readonly property string platformName: windows ? "Windows" : "Linux"
    readonly property bool maximized: visibility === Window.Maximized
    readonly property string symbolFont: {
        const fonts = Qt.fontFamilies();
        return fonts.includes("Segoe Fluent Icons") ? "Segoe Fluent Icons" : fonts.includes("Segoe MDL2 Assets") ? "Segoe MDL2 Assets" : "";
    }
    function toggleZoom() {
        if (maximized)
            showNormal();
        else
            showMaximized();
    }
    MouseArea {
        anchors.top: parent.top
        width: parent.width
        height: 70
        onPositionChanged: if (pressed)
            root.startSystemMove()
        onDoubleClicked: root.toggleZoom()
    }
    Repeater {
        model: [Qt.TopEdge, Qt.BottomEdge, Qt.LeftEdge, Qt.RightEdge, Qt.LeftEdge | Qt.TopEdge, Qt.RightEdge | Qt.TopEdge, Qt.LeftEdge | Qt.BottomEdge, Qt.RightEdge | Qt.BottomEdge]
        delegate: MouseArea {
            required property int modelData
            required property int index
            visible: !root.maximized
            z: 100
            width: index < 2 ? root.width : index < 4 ? 5 : 12
            height: index < 2 ? 5 : index < 4 ? root.height : 12
            x: modelData & Qt.RightEdge ? root.width - width : 0
            y: modelData & Qt.BottomEdge ? root.height - height : 0
            cursorShape: index < 2 ? Qt.SizeVerCursor : index < 4 ? Qt.SizeHorCursor : index === 4 || index === 7 ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
            onPressed: root.startSystemResize(modelData)
        }
    }
    readonly property var words: backend.strings
    readonly property bool motion: saved.animations && backend.animations
    readonly property bool canAnimate: motion && visible && visibility !== Window.Minimized
    readonly property var device: backend.device
    readonly property string displayName: {
        let name = device.name || d.model || "Dell Control";
        name = name.replace(/ (MB16250|DA16260)$/i, "");
        return name.startsWith("Dell ") ? name : "Dell " + name;
    }
    property int page: 0
    Repeater {
        model: root.pages.length
        delegate: Item {
            required property int index
            Shortcut {
                sequence: "Ctrl+" + (parent.index + 1)
                onActivated: root.page = parent.index
            }
        }
    }
    readonly property bool dark: Qt.styleHints.colorScheme === Qt.Dark
    property color ink: dark ? "#f2f6ff" : "#142338"
    property color muted: dark ? "#acbdd3" : "#52647b"
    property color surface: dark ? "#1e2531" : "#ffffff"
    property color edge: dark ? "#343e4e" : "#dee5ee"
    property color accent: dark ? "#77baff" : "#0762c5"
    property color violet: dark ? "#bfabff" : "#7051c5"
    property color green: dark ? "#4edac3" : "#007a69"
    readonly property color updateWarning: dark ? "#ffad75" : "#a84210"
    property color soft: dark ? "#203c5f" : "#dcebff"
    color: "transparent"
    background: Rectangle {
        radius: root.maximized ? 0 : 18
        color: root.canvasTone
        border.color: root.edge
    }
    property color canvasTone: dark ? "#11151d" : "#f4f6fa"
    palette.window: surface
    palette.windowText: ink
    palette.button: surface
    palette.buttonText: ink
    palette.text: ink
    palette.base: surface
    palette.highlight: accent
    font.pixelSize: 14
    readonly property var pages: [root.words.Overview, root.words.FanControl, root.words.Temperatures, root.words.PowerAndBattery, root.words.DeviceAndSupport, root.words.Plans, root.words.DellSettings]
    readonly property var d: backend.data
    readonly property var s: backend.session
    property var fans: []
    readonly property var temps: Object.assign({}, d.temperatures_C || {}, s.temperatures_C || {})
    readonly property var sensors: Object.keys(temps).sort((a, b) => (Number(!a.startsWith("temp")) - Number(!b.startsWith("temp"))) || (a.startsWith("temp") ? Number(a.slice(4)) - Number(b.slice(4)) : a.localeCompare(b)))
    readonly property var battery: d.batteries?.BAT0 || Object.values(d.batteries || {})[0] || ({})
    readonly property var healthHistory: backend.batteryHistory || []
    readonly property bool discharging: battery.status === "Discharging" && !d.ac_online
    readonly property string batteryState: {
        if (battery.status === "Full") return words.BatteryFull;
        if (battery.status === "Not charging") return d.ac_online ? words.PluggedIn : words.OnBattery;
        if (battery.status === "Discharging" || battery.status === "Charging" || battery.status === "PluggedIn")
            return words[battery.status];
        return battery.percent == null ? words.BatteryUnavailable : (d.ac_online ? words.PluggedIn : words.OnBattery);
    }
    readonly property string runtimeText: {
        const minutes = battery.minutes_left;
        if (!discharging) return "";
        if (!(minutes > 0)) return battery.power_W < 0 && (battery.now_Wh > 0 ||
            (battery.percent > 0 && battery.full_Wh > 0)) ? words.EstimatingRuntime : "—";
        if (minutes < 60) return words.RuntimeMinutes.replace("{0}", minutes);
        return words.RuntimeHours.replace("{0}", Math.floor(minutes / 60)).replace("{1}", minutes % 60);
    }
    readonly property var cpu: temps.temp1 ?? temps.coretemp
    readonly property var gpu: temps.gpu ?? temps.amdgpu ?? temps.nvidia ?? temps.nouveau ?? temps[sensors.find(k => d.sensor_labels?.[k] === "Video")]
    readonly property int peak: s.peak_C ?? Math.max(0, ...sensors.filter(k => k.startsWith("temp")).map(k => temps[k] || 0))
    readonly property bool online: s.active !== undefined
    readonly property bool running: !!s.active
    readonly property bool modern: s.version >= 3
    // Never treat a missing monitor channel as an implicit Hold request.
    readonly property bool ready: online && modern && !s.restore_failed && !!d.module && editorLayout === layoutKey &&
                                  fans.length > 0 && fans.length === Object.keys(backend.tables).length &&
                                  fans.every(k => d.fans?.[k]?.rpm != null && levels(k).length >= 2)
    readonly property var adapterWatts: d.ac_online === false || d.ac_online === 0 ? undefined : s.adapter_W
    readonly property var profiles: ["balanced", "cool", "quiet", "performance"]
    readonly property var modeNames: [root.words.Optimized, root.words.Cool, root.words.Quiet, root.words.UltraPerformance]
    readonly property var powerNames: [root.words.CpuPackage, root.words.Cores, root.words.Uncore, root.words.Memory, root.words.Battery, "GPU"]
    readonly property var watts: Object.assign({}, d.power_W || {}, s.power_W || {})
    readonly property var powers: [watts["package-0"], watts.core, watts.uncore, watts.dram, battery.power_W, watts.gpu ?? watts.nvidia ?? watts.amdgpu ?? watts.nouveau]
    property var history: []
    property int sensor: 0
    property string sensorKey: ""
    onSensorChanged: sensorKey = sensors[sensor] || ""
    onSensorsChanged: {
        sensor = Math.max(0, sensors.indexOf(sensorKey));
        sensorKey = sensors[sensor] || "";
    }
    property int powerIndex: 0
    property var alternates: ({})
    property int selected: 0
    property int fanPage: 0
    readonly property var pageFans: fans.slice(fanPage * 3, fanPage * 3 + 3)
    function changeFans(step) {
        let pages = Math.ceil(fans.length / 3);
        fanPage = (fanPage + step + pages) % pages;
        selected = fanPage * 3;
    }
    function sensorTitle(k) {
        if (!k)
            return "—";
        if (k === "temp1")
            return "CPU";
        if (!k.startsWith("temp"))
            return d.sensor_labels?.[k] || k;
        let n = Number(k.slice(4)) - 1;
        return words.SensorPrefix + n;
    }
    component Pager: RowLayout {
        visible: root.fans.length > 3
        Btn {
            glyph: "previous"
            glyphSize: 13
            horizontalPadding: 7
            implicitHeight: 25
            Accessible.name: root.words.PreviousFans
            onClicked: root.changeFans(-1)
        }
        Btn {
            glyph: "next"
            glyphSize: 13
            horizontalPadding: 7
            implicitHeight: 25
            Accessible.name: root.words.NextFans
            onClicked: root.changeFans(1)
        }
    }
    property bool curve: false
    property bool timed: !windows
    property int seconds: 30
    property var manual: ({})
    property var otherTargets: ({})
    property var maps: ({})
    property var draft: curve ? maps : manual
    property var submitted: ({})
    property bool quitting: false
    property bool showTag: false
    onVisibleChanged: if (!root.visible)
        showTag = false
    onVisibilityChanged: if (root.visibility === Window.Minimized)
        showTag = false
    onPageChanged: {
        showTag = false;
        if (page === 3) readCharge();
        if (page === 6) readSettings();
        if (windows && page === 4)
            backend.startup("status");
    }
    onActiveChanged: if (!active)
        showTag = false
    property double hotSince: -1
    property double lastReading: -1
    function resetAlert() {
        hotSince = -1;
        lastReading = -1;
        warned = false;
        alertText = "";
    }
    function sampleAlert() {
        let now = s.sampled_ms;
        if (!saved.alert || !running || s.full || !now || !(s.peak_C > saved.threshold) || s.peak_C > 127) {
            resetAlert();
            return;
        }
        if (lastReading === now)
            return;
        if (lastReading < 0 || now < lastReading || now - lastReading > 2500) {
            hotSince = now;
            warned = false;
        }
        lastReading = now;
        if (!warned && now - hotSince >= saved.delay * 1000) {
            warned = true;
            alertText = words.HeatAlertMessage.replace("{0}", saved.threshold).replace("{1}", saved.delay).replace("{2}", s.peak_C);
            backend.alert(alertText);
        }
    }
    property bool wasActive: false
    property bool pendingRecovery: false
    readonly property bool unconfirmed: !!s.restore_failed || (!online && pendingRecovery)
    property bool awaitingControlResult: false
    property bool warned: false
    property string alertText: ""
    readonly property string key: fans[selected] || "fan1"
    readonly property var current: maps[key] || preset(key, 4)
    readonly property bool stepped: current.mode === 3
    readonly property var actual: s.fans?.[key.slice(3)]?.rpm ?? d.fans?.[key]?.rpm
    readonly property bool initializing: !!d.initializing && !online && !backend.error && !unconfirmed
    readonly property string statusText: initializing ? words.Sampling : unconfirmed ? words.RestoreUnconfirmed : !online ? words.Disconnected :
                                         running ? (s.remaining_s == null ? words.Continuous : words.TimeLeft + Math.ceil(s.remaining_s) + " s") : words.NotControlled
    readonly property var linuxGuide: windows ? null : LinuxSetup.guide(d, s, Qt.application.version, unconfirmed)
    readonly property string notice: {
        if (initializing)
            return words.Waiting + "…";
        if (unconfirmed)
            return online ? words.RestoreWarning : words.ControllerDisconnected;
        if (backend.error || alertText || s.error)
            return backend.error || alertText || serviceNotice() || words.ControlFailed;
        if (windows && (!d.module || !online))
            return words.WindowsMonitorOnly;
        if (linuxGuide)
            return words[linuxGuide.issue];
        if (!d.module || !online)
            return words.Sampling;
        if (!ready)
            return words.IncompleteFanData;
        if (!running)
            return page === 6 ? words.BiosFooter : words.ProfileSwitchHint;
        if (s.fixed_max)
            return windows ? words.MaximumActive : words.MaximumActive + " " + words.CutoffHint;
        return words.CutoffHint;
    }
    Settings {
        id: saved
        objectName: "preferences"
        property bool animations: true
        property string plans: "[]"
        property string acPlan: ""
        property string dcPlan: ""
        property string autoLayout: ""
        property bool automatic: false
        property bool adapterBadge: true
        property bool adapterNotice: true
        property bool checkUpdates: true
        property string preset: ""
        property string layoutKey: ""
        property string plan: ""
        property string since: ""
        property string until: ""
        property bool alert: false
        onAlertChanged: root.resetAlert()
        onThresholdChanged: root.resetAlert()
        onDelayChanged: root.resetAlert()
        // Samples are integer degrees, strictly above the threshold and below 90.
        Component.onCompleted: threshold = Math.max(1, Math.min(88, threshold))
        property int threshold: 80
        property int delay: 10
    }
    readonly property string layoutKey: JSON.stringify([d.model, d.bios, backend.tables])
    property var library: {
        try {
            let list = JSON.parse(saved.plans);
            if (Array.isArray(list))
                return list.filter(p => p && typeof p.name === "string" && p.manual && p.maps);
        } catch (_) {}
        return [];
    }
    function validPreset(p) {
        if (p.layout !== layoutKey || typeof p.curve !== "boolean" || typeof p.timed !== "boolean" ||
                ![30, 60, 300, 600, 1800, 3600].includes(p.seconds) || !p.name.trim())
            return false;
        let targets = p.curve ? p.maps : p.manual;
        let keys = Object.keys(targets);
        return keys.length > 0 && keys.every(k => {
            let target = targets[k];
            if (!fans.includes(k) || !target) return false;
            if (!p.curve) return [1, 2].includes(target.mode) && Number.isInteger(target.value)
                && target.value >= 0 && target.value <= (target.mode === 1 ? levels(k).length - 1 : maximum(k));
            return [3, 4].includes(target.mode) && Array.isArray(target.points) && target.points.length >= 2 &&
                target.points.every(n => Array.isArray(n) && n.length === 2 && n.every(Number.isInteger));
        });
    }
    readonly property var compatible: library.filter(p => validPreset(p))
    readonly property list<string> trayPlans: compatible.map(p => p.name)
    readonly property bool showAdapterBadge: saved.adapterBadge
    property string chosenName: ""
    readonly property var chosenPlan: compatible.find(p => p.name === chosenName) || compatible[0]
    property string reviewProfile: ""
    property var afterProfile: null
    property int lastPower: -1
    property int nextPower: -1
    property bool awaitingWatts: false
    property int waitSamples: 0
    function saveNamed(name, mode) {
        if (!ready || !name || compatible.some(p => p.name === name))
            return;
        let p = {name, layout: layoutKey, profile: mode, manual, maps, otherTargets, curve, seconds, timed};
        saved.plans = JSON.stringify(library.concat([p]));
        chosenName = name;
    }
    function forget(p) {
        if (!p) return;
        if (saved.autoLayout === p.layout && (saved.acPlan === p.name || saved.dcPlan === p.name)) {
            saved.automatic = false;
            if (saved.acPlan === p.name) saved.acPlan = "";
            if (saved.dcPlan === p.name) saved.dcPlan = "";
        }
        saved.plans = JSON.stringify(library.filter(v => v.layout !== p.layout || v.name !== p.name));
    }
    function loadNamed(p) {
        if (!ready || !p || p.layout !== layoutKey) return false;
        let copy = JSON.parse(JSON.stringify(p));
        manual = copy.manual;
        maps = copy.maps;
        otherTargets = copy.otherTargets || {};
        alternates = ({});
        timed = !!copy.timed;
        seconds = copy.seconds;
        curve = !!copy.curve;
        chosenName = p.name;
        return true;
    }
    function planPayload(p) {
        return payload(false, p.curve ? p.maps : p.manual, p.timed ? p.seconds : 0);
    }
    function runPlan(p, direct) {
        if (!p || !validPreset(p) || !ready || backend.busy || quitting || unconfirmed ||
                (p.profile && !(d.profiles || []).includes(p.profile))) {
            backend.alert(words.PlanUnavailable);
            return;
        }
        let plan = planPayload(p);
        if (!direct) {
            reviewProfile = p.profile || "";
            confirm.preset = p;
            submitted = plan;
            confirm.reviewedLayout = layoutKey;
            confirm.updateOnly = running;
            confirm.open();
            return;
        }
        loadNamed(p);
        execute(plan, p.profile);
    }
    function execute(plan, mode) {
        if (!ready || backend.busy || quitting || unconfirmed) return;
        if (mode && mode !== d.profile) {
            if (!(d.profiles || []).includes(mode)) {
                backend.alert(words.PlanUnavailable);
                return;
            }
            afterProfile = {plan, layout: layoutKey, active: running};
            backend.profile(mode);
            return;
        }
        awaitingControlResult = pendingRecovery = true;
        if (running) backend.apply(plan);
        else backend.start(plan);
    }
    function powerSample() {
        if (d.ac_online == null || !online) {
            nextPower = lastPower = -1;
            awaitingWatts = false;
            return;
        }
        let ac = d.ac_online ? 1 : 0;
        if (lastPower === -1) {
            lastPower = ac;
            return;
        }
        if (ac !== lastPower) {
            lastPower = ac;
            nextPower = switchTimer.running ? -1 : ac;
            if (nextPower < 0) switchTimer.stop();
            else switchTimer.restart();
            awaitingWatts = !!ac && saved.adapterNotice;
            waitSamples = 0;
        } else if (awaitingWatts && saved.adapterNotice && ac) {
            if (adapterWatts > 0 || ++waitSamples >= 6) {
                awaitingWatts = false;
                backend.notifyInfo(words.PluggedIn + " · " + words.Adapter + " " +
                                   (adapterWatts > 0 ? adapterWatts + " W" : words.Unavailable));
            }
        }
    }
    function switchPower() {
        const ac = nextPower;
        nextPower = -1;
        if (ac < 0 || !online || ac !== lastPower || !saved.automatic || saved.autoLayout !== layoutKey)
            return;
        const name = ac ? saved.acPlan : saved.dcPlan;
        if (!name) return;
        if (confirm.visible || profileDialog.visible || chargeDialog.visible || quitting || backend.busy || !ready) {
            backend.alert(words.PlanUnavailable);
            return;
        }
        runPlan(compatible.find(p => p.name === name), true);
    }
    Timer {
        id: switchTimer
        interval: 2300
        onTriggered: root.switchPower()
    }
    Timer {
        objectName: "startupUpdateTimer"
        running: saved.checkUpdates
        interval: 15000
        onTriggered: if (!updateDialog.visible) backend.checkRelease(true)
    }
    Timer {
        objectName: "periodicUpdateTimer"
        running: saved.checkUpdates
        interval: 3600000
        repeat: true
        onTriggered: if (!updateDialog.visible) backend.checkRelease(true)
    }
    readonly property var charging: backend.charge || ({})
    readonly property bool savingCharge: backend.chargeOperation === "writing"
    readonly property bool readingCharge: backend.chargeOperation === "reading"
    readonly property bool settingsBusy: !!backend.settingsOperation
    readonly property var dellInfo: backend.dellSettings || ({})
    readonly property var entries: dellInfo.items || ({})
    readonly property bool canEditBios: online && !running && !unconfirmed && !backend.busy &&
                                        !settingsBusy && !savingCharge && !readingCharge
    function readSettings() {
        if (page !== 6 || !online || settingsBusy) return;
        if (backend.busy || readingCharge || savingCharge) settingsRetry.restart();
        else backend.configureDell("", "", "");
    }
    Timer {
        id: settingsRetry
        interval: 400
        onTriggered: root.readSettings()
    }
    function readCharge() {
        if (savingCharge || readingCharge) return;
        if (page !== 3 || !online || running || unconfirmed) return;
        if (backend.busy || settingsBusy) chargeRetry.restart();
        else backend.chargeLimit(-1, -1);
    }
    Timer {
        id: chargeRetry
        interval: 500
        onTriggered: root.readCharge()
    }
    onRunningChanged: if (!running) Qt.callLater(readCharge)
    onOnlineChanged: {
        if (!online) {
            switchTimer.stop();
            nextPower = lastPower = -1;
            awaitingWatts = false;
            afterProfile = null;
        } else {
            Qt.callLater(readCharge);
            if (page === 6) Qt.callLater(readSettings);
        }
    }
    function levels(k) {
        return backend.tables[k.slice(3)] || [];
    }
    function maximum(k) {
        let a = levels(k);
        return a.length ? a[a.length - 1] : d.fans?.[k]?.max_rpm || 0;
    }
    function shown(v, unit = "") {
        return v == null || v === "" ? "—" : v + unit;
    }
    function tint(i) {
        return [accent, green, violet][i % 3];
    }
    function series(k) {
        return history.map(x => x[k]);
    }
    function roundEven(value) {
        let n = Math.floor(value);
        return Math.abs(value - n - .5) < 1e-8 ? n + n % 2 : Math.round(value);
    }
    function preset(k, mode) {
        let a = levels(k), m = mode === 3 ? Math.max(1, a.length - 1) : maximum(k);
        let ratios = mode === 3 ? [0, 0, .2, .45, 1, 1, 1] : [.30, .36, .46, .62, .83, .95, 1];
        function nearest(ratio) {
            if (a.length < 2)
                return 1;
            let target = a[1] + Math.floor((a[m] - a[1]) * ratio), best = 1;
            for (let j = 2; j <= m; j++)
                if (Math.abs(a[j] - target) <= Math.abs(a[best] - target))
                    best = j;
            return best;
        }
        return {
            mode: mode,
            points: [25, 40, 50, 60, 70, 78, 85].map((t, i) => [t, mode === 3 ? nearest(ratios[i]) : i === 6 ? m : Math.min(m, root.roundEven(m * ratios[i] / 10) * 10)])
        };
    }
    function configure(mode) {
        curve = true;
        let prev = maps[key], alt = alternates[key];
        if (mode === 4 && levels(key).length === 2)
            mode = 3;
        if (prev && prev.mode === mode)
            return;
        if (prev) {
            let a = Object.assign({}, alternates);
            a[key] = prev;
            alternates = a;
        }
        setCurve(key, alt?.mode === mode ? alt : preset(key, mode));
    }
    function setCurve(k, p) {
        let a = Object.assign({}, maps);
        a[k] = p;
        maps = a;
    }
    function syncWarranty() {
        backend.syncDevice("embedded");
    }
    function openSupport() {
        if (!backend.webView2)
            return Qt.openUrlExternally("https://www.dell.com/support/home/en-us");
        return Qt.openUrlExternally("https://www.dell.com/support/home/" + (backend.serviceTag ? "en-us/product-support/servicetag/" + backend.serviceTag + "/overview" : ""));
    }
    function switchTargetMode(k, custom) {
        let previous = manual[k] || { mode: 0, value: 0 };
        let next = ManualTargets.targetForMode(levels(k), d.fans?.[k]?.rpm, previous, otherTargets[k], custom);
        if (!next)
            return;
        otherTargets[k] = previous;
        setTarget(k, next.mode, next.value);
    }
    function setTarget(k, mode, value) {
        if (manual[k]?.mode === mode && manual[k].value === value)
            return;
        let a = Object.assign({}, manual);
        if (mode)
            a[k] = {
                mode: mode,
                value: value
            };
        else
            delete a[k];
        manual = a;
    }
    readonly property var maxRpmPlan: ManualTargets.maxRpmPlan(fans, backend.tables)
    function payload(boost, targets = draft, duration = timed ? seconds : 0) {
        if (boost)
            return maxRpmPlan;
        let out = {
            level: [],
            rpm: [],
            level_curve: [],
            curve: [],
            seconds: duration
        };
        for (let k of fans) {
            let p = targets[k];
            if (!p)
                continue;
            let v = p.mode >= 3 ? p.points.map(n => n.join(":")).join(",") : p.value;
            out[["", "level", "rpm", "level_curve", "curve"][p.mode]].push(k.slice(3) + "=" + v);
        }
        return out;
    }
    function measured(k) {
        return k === "fan1" && /DA16260/i.test(d.model) && d.bios === "1.13.0" && levels(k)[1] === 2800 && maximum(k) === 3900;
    }
    function caution(p) {
        let warnings = [];
        let third = p.level.some(v => v.endsWith("=3")) || p.level_curve.some(v => /:3(,|$)/.test(v));
        if (/MB16250|Pro Max/i.test(d.model) && third)
            warnings.push(words.ProMaxLevelThreeWarning);
        if (p.rpm.concat(p.curve).some(v => !measured("fan" + v.split("=")[0])))
            warnings.push(words.UntestedRpmWarning);
        if (p.rpm.some(v => v.endsWith("=0")) || p.curve.some(v => /:0(,|$)/.test(v)))
            warnings.push(words.ZeroRpmWarning.trim());
        if (p.level.some(v => v.endsWith("=0")))
            warnings.push(words.LevelZeroWarning.trim());
        return warnings.join("\n");
    }
    function manualHint() {
        let rpm = fans.filter(k => manual[k]?.mode === 2);
        if (rpm.some(k => manual[k].value === 0))
            return words.ZeroRpmHint;
        let limited = fans.filter(k => s.fans?.[k.slice(3)]?.limited);
        if (limited.length)
            return words.FanPrefix + limited.map(k => k.slice(3)).join(", ") + words.HoldingMinimum;
        if (rpm.some(k => manual[k].value < levels(k)[1]))
            return words.LowRpmWarning;
        if (rpm.length)
            return rpm.every(measured) ? words.MeasuredRpmHint : words.ExperimentalRpmHint;
        if (fans.some(k => manual[k]?.value === 0))
            return words.LevelZeroHint;
        if (/Pro Max|MB16250/i.test(d.model) && fans.some(k => manual[k]?.value === 3))
            return words.ProMaxLevelThreeWarning;
        return words.ManualModeHint;
    }
    function serviceNotice() {
        if (s.message === "Temperature reached 90 C")
            return words.ThermalCutoff;
        let result = /level fan=(\d+) value=(\d+)/.exec(s.message || "");
        return result ? words.StageRejectedHint.replace("{0}", result[1]).replace("{1}", result[2]) : s.message;
    }
    property string editorLayout: ""
    function resetPlans() {
        if (!Object.keys(backend.tables).length || editorLayout === layoutKey)
            return;
        editorLayout = layoutKey;
        history = [];
        root.otherTargets = ({});
        root.alternates = ({});
        let a = {}, defaults = {};
        for (let k of Object.keys(root.backend.tables).map(id => "fan" + id))
            if (root.levels(k).length >= 2) {
                a[k] = root.preset(k, root.measured(k) ? 4 : 3);
                defaults[k] = {
                    mode: 1,
                    value: root.levels(k).length - 1
                };
            }
        root.manual = defaults;
        root.maps = a;
    }
    function reviewText() {
        if (!submitted.level)
            return "";
        let summary = [running && s.duration_s === submitted.seconds ? statusText : submitted.seconds ? words.RestoreAfter + submitted.seconds + words.SecondsSuffix : words.UntimedSession];
        if (reviewProfile)
            summary.push(words.ThermalMode + " · " + modeNames[profiles.indexOf(reviewProfile)] + " · " + words.SavedInBios);
        let warning = caution(submitted);
        if (warning)
            summary.push(warning);
        let lines = [];
        for (let kind of ["level", "rpm", "curve", "level_curve"]) {
            for (let item of submitted[kind]) {
                let pair = item.split("=");
                let unit = kind === "level" ? words.LevelFormat.replace("{0}", pair[1]) : kind === "rpm" ? pair[1] + " RPM" : (kind === "curve" ? words.RpmCurve : words.Levels) + "    " + pair[1];
                lines.push(words.FanPrefix + pair[0] + "    " + unit);
            }
        }
        for (let k of fans)
            if (!submitted.level.concat(submitted.rpm, submitted.curve, submitted.level_curve).some(v => v.startsWith(k.slice(3) + "=")))
                lines.push(words.FanPrefix + k.slice(3) + "    " + words.Hold + " · " + words.InitialLevel);
        summary.push(lines.join("\n"));
        return summary.join("\n\n");
    }
    function showDiagnostics() {
        diagnostics.open();
    }
    function review(boost) {
        confirm.preset = null;
        reviewProfile = "";
        let plan = payload(boost);
        if (!plan)
            return;
        submitted = plan;
        confirm.updateOnly = running;
        confirm.reviewedLayout = layoutKey;
        confirm.open();
    }
    function exitApp() {
        if (backend.busy || updateDialog.verifying)
            return;
        if (unconfirmed) {
            root.show();
            exitWarning.open();
            return;
        }
        if (running) {
            quitting = true;
            backend.stop();
        } else
            Qt.quit();
    }
    onClosing: evt => {
        if (updateDialog.locked || updateDialog.verifying) {
            evt.accepted = false;
        } else if (backend.trayAvailable) {
            evt.accepted = false;
            hide();
        } else if (running || unconfirmed || savingCharge || backend.settingsOperation === "writing") {
            evt.accepted = false;
            exitApp();
        }
    }
    property double chartStamp: -1
    function appendSample() {
        let entry = Object.assign({}, root.temps, {
            cpu: root.cpu,
            gpu: root.gpu
        });
        root.powers.forEach((v, i) => entry["w" + i] = v);
        for (let k of root.fans)
            entry[k] = root.s.fans?.[k.slice(3)]?.rpm ?? root.d.fans?.[k]?.rpm;
        root.history = root.history.concat([entry]).slice(-61);
    }
    property string fanDevice: ""
    property var knownFans: []
    function refreshFans() {
        // Keep firmware channels visible and edits intact across temporary sample loss.
        let deviceKey = JSON.stringify([d.model, d.bios]);
        if (d.model && fanDevice !== deviceKey) {
            fanDevice = deviceKey;
            knownFans = [];
            history = [];
        }
        let ids = Object.keys(d.fans || {});
        // Both the monitor and controller can lose the same channel on reconnect.
        for (let id of Object.keys(backend.tables))
            if (!knownFans.includes(id))
                knownFans.push(id);
        for (let id of knownFans)
            if (!ids.includes("fan" + id))
                ids.push("fan" + id);
        ids.sort((a, b) => Number(a.slice(3)) - Number(b.slice(3)));
        if (ids.join(",") !== fans.join(",")) {
            fanPage = 0;
            selected = 0;
            fans = ids;
        }
        if ((d.model || d.module) && knownFans.every(id => !!backend.tables[id]))
            resetPlans();
    }
    Connections {
        target: root.backend
        function onQuickPlan(name) {
            root.runPlan(root.compatible.find(p => p.name === name), true);
        }
        function onProfileFinished(ok) {
            let next = root.afterProfile;
            root.afterProfile = null;
            if (!next) return;
            if (ok && next.layout === root.layoutKey && next.active === root.running && root.ready && !root.backend.busy)
                root.execute(next.plan, "");
            else
                backend.alert(root.words.PlanUnavailable);
        }
        function onSampled() {
            Qt.callLater(root.powerSample);
            if (saved.preset && saved.layoutKey === root.layoutKey && !root.compatible.length) {
                try {
                    let old = JSON.parse(saved.preset);
                    old.layout = root.layoutKey;
                    old.name = root.words.FanControl;
                    saved.plans = JSON.stringify(root.library.concat([old]));
                    saved.preset = "";
                } catch (_) {}
            }
            if (saved.plan && !root.device.plan) {
                root.backend.coverage(saved.plan, saved.since, saved.until);
                if (root.device.plan) {
                    saved.plan = "";
                    saved.since = "";
                    saved.until = "";
                }
            }
            root.refreshFans();
            if (!root.running || !root.s.sampled_ms)
                root.appendSample();
        }
        function onBrowserImportRequested(openBrowser) {
            root.show();
            root.page = 4;
            importDialog.open();
            importDialog.openFailed = openBrowser && !root.openSupport();
        }
        function onDiscovered() {
            root.refreshFans();
        }
        function onCopyReady() {
            root.backend.copy(root.report());
        }
        function onUpdated() {
            if (root.online && !root.backend.busy)
                root.pendingRecovery = root.running || !!root.s.restore_failed;
            if (root.running && root.s.sampled_ms && root.chartStamp !== root.s.sampled_ms) {
                root.chartStamp = root.s.sampled_ms;
                root.appendSample();
            }
            root.sampleAlert();
            // A refusal can arrive in the Start reply or after a later curve step.
            // Consume each outcome once, even if the service keeps the error.
            if (!root.running && (root.wasActive || (root.awaitingControlResult && !root.backend.busy))) {
                let fan = ManualTargets.rejectedLevelThree(root.s, root.fans, root.words.StageRejectedHint);
                if (fan && !root.backend.error) {
                    levelRefusal.fan = fan;
                    levelRefusal.open();
                }
                if (!root.visible && !root.quitting)
                    root.backend.alert(root.unconfirmed ? root.notice : fan ? levelRefusal.explanation : root.serviceNotice() || root.notice);
            }
            if (!root.backend.busy)
                root.awaitingControlResult = false;
            root.wasActive = root.running;
            if (root.quitting && !root.backend.busy) {
                if (!root.online || root.unconfirmed || root.backend.error || root.s.error) {
                    root.quitting = false;
                    root.show();
                } else if (!root.running)
                    Qt.quit();
            }
        }
    }
    component PopupEnter: Transition {
        NumberAnimation {
            property: "opacity"
            from: 0
            to: 1
            duration: root.canAnimate ? 140 : 0
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            property: "scale"
            from: 0.965
            to: 1
            duration: root.canAnimate ? 170 : 0
            easing.type: Easing.OutCubic
        }
    }
    component PopupExit: Transition {
        NumberAnimation {
            property: "opacity"
            to: 0
            duration: root.canAnimate ? 95 : 0
            easing.type: Easing.InQuad
        }
        NumberAnimation {
            property: "scale"
            to: 0.98
            duration: root.canAnimate ? 95 : 0
            easing.type: Easing.InQuad
        }
    }
    component AppDialog: Dialog {
        // Qt's default labels follow the OS, not the selected app language.
        property string acceptLabel: root.words.ConfirmAction
        onAboutToShow: {
            for (let [role, label] of [[Dialog.Ok, acceptLabel], [Dialog.Cancel, root.words.Cancel],
                                       [Dialog.Save, root.words.Save], [Dialog.Close, root.words.Close]]) {
                let button = standardButton(role);
                if (button)
                    button.text = label;
            }
        }
        enter: PopupEnter {}
        exit: PopupExit {}
    }
    component Txt: Text {
        color: root.ink
        font.pixelSize: 14
        elide: Text.ElideRight
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.PlainText
    }
    component Hint: Txt {
        color: root.muted
        font.pixelSize: 13
    }
    component Head: Txt {
        font.pixelSize: 18
        font.weight: Font.DemiBold
    }
    component Card: Rectangle {
        color: root.surface
        radius: 17
        border.color: root.edge
        Layout.fillWidth: true
    }
    component Rule: Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: root.edge
    }
    component Space: Item {
        Layout.fillWidth: true
    }
    component Btn: Button {
        id: b
        property bool primary: false
        property bool link: false
        property bool chosen: false
        property bool alignLeft: false
        implicitHeight: 36
        horizontalPadding: link ? 4 : 14
        opacity: enabled ? (down ? .65 : 1) : .57
        property string glyph: ""
        property string suffix: ""
        property int glyphSize: 16
        property color glyphColor: primary ? "white" : link || chosen ? root.accent : root.muted
        contentItem: Item {
            implicitWidth: inner.implicitWidth
            implicitHeight: inner.implicitHeight
            Row {
                id: inner
                spacing: 8
                x: b.alignLeft ? 0 : Math.round((parent.width - width) / 2)
                anchors.verticalCenter: parent.verticalCenter
                Glyph {
                    visible: !!kind
                    kind: b.glyph
                    size: b.glyphSize
                    tint: b.glyphColor
                    anchors.verticalCenter: parent.verticalCenter
                }
                Txt {
                    visible: !!text
                    text: b.text
                    color: b.primary ? "white" : b.link || b.chosen ? root.accent : root.ink
                    font.pixelSize: 13
                    font.weight: b.link ? Font.Normal : Font.Medium
                    anchors.verticalCenter: parent.verticalCenter
                }
                Glyph {
                    visible: !!kind
                    kind: b.suffix
                    size: 13
                    tint: b.glyphColor
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
        background: Rectangle {
            radius: 9
            color: b.primary ? (b.hovered ? "#0054b3" : "#006bd6") : b.hovered || b.chosen ? root.soft : b.link ? "transparent" : root.canvasTone
            border.color: b.visualFocus || b.chosen ? root.accent : b.hovered ? "#6D94BF" : "transparent"
        }
    }
    component OptionCheck: CheckBox {
        id: option
        padding: 8
        spacing: 8
        indicator: Rectangle {
            width: 18
            height: 18
            radius: 5
            x: option.leftPadding
            anchors.verticalCenter: parent.verticalCenter
            color: option.checked ? "#006bd6" : root.surface
            border.color: option.checked ? "#006bd6" : root.muted
            Glyph {
                anchors.centerIn: parent
                visible: option.checked
                kind: "check"
                size: 11
                tint: "white"
            }
        }
        contentItem: Txt {
            leftPadding: 26
            text: option.text
            color: option.checked ? root.accent : root.ink
            font.weight: Font.DemiBold
        }
        opacity: !enabled ? .57 : down ? .65 : 1
        background: Rectangle {
            color: option.checked ? root.soft : root.canvasTone
            border.color: option.visualFocus || option.hovered ? root.accent : "transparent"
            radius: 9
        }
    }
    component AlertNumber: TextField {
        id: input
        required property int maximum
        required property int amount
        signal commit(int number)
        Layout.preferredWidth: 58
        Layout.preferredHeight: 32
        text: String(amount)
        enabled: saved.alert
        color: root.ink
        opacity: enabled ? 1 : .55
        horizontalAlignment: TextInput.AlignHCenter
        font.pixelSize: 15
        font.weight: Font.DemiBold
        maximumLength: String(maximum).length
        validator: IntValidator {
            bottom: 1
            top: input.maximum
        }
        onActiveFocusChanged: if (activeFocus)
            selectAll()
        onEditingFinished: {
            if (acceptableInput)
                commit(Number(text));
            text = Qt.binding(() => String(amount));
        }
        Keys.onEscapePressed: {
            text = Qt.binding(() => String(amount));
            focus = false;
        }
        background: Rectangle {
            color: root.canvasTone
            radius: 8
            border.color: !input.acceptableInput ? "#df8125" : input.activeFocus ? root.accent : root.edge
        }
    }
    component Logo: Shape {
        implicitWidth: 37
        implicitHeight: 37
        ShapePath {
            strokeColor: "transparent"
            fillColor: root.accent
            PathSvg {
                path: root.backend.logo
            }
        }
    }
    component Metric: RowLayout {
        property string label
        property var value
        property color tone: root.ink
        Layout.fillWidth: true
        Hint {
            text: parent.label
        }
        Txt {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
            text: root.shown(parent.value)
            color: parent.tone
            font.weight: Font.Medium
        }
    }
    component Hero: Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 190
        radius: 18
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop {
                position: 0
                color: root.dark ? "#1e2a3e" : "#edf5ff"
            }
            GradientStop {
                position: 1
                color: root.dark ? "#204b71" : "#accee9"
            }
        }
        Canvas {
            anchors.fill: parent
            property bool dark: root.dark
            onDarkChanged: requestPaint()
            onPaint: {
                let c = getContext("2d"), w = width, h = height;
                c.reset();
                c.beginPath();
                c.roundedRect(0, 0, w, h, 18, 18);
                c.clip();
                c.save();
                c.scale(.39 * w, h);
                let glow = c.createRadialGradient(.77 / .39, .37, 0, .77 / .39, .37, 1);
                glow.addColorStop(0, dark ? "#78398de6" : "#d2ffffff");
                glow.addColorStop(1, "transparent");
                c.fillStyle = glow;
                c.fillRect(0, 0, 3, 1);
                c.restore();
                let ribbon = c.createLinearGradient(w * .32, 0, w, 0);
                ribbon.addColorStop(0, "transparent");
                ribbon.addColorStop(1, dark ? "#4affffff" : "#a5ffffff");
                c.strokeStyle = ribbon;
                c.lineWidth = .9;
                for (let i = 0; i < 36; i++) {
                    let t = i / 35;
                    c.beginPath();
                    c.moveTo(w * .32, h * (1.2 + .4 * t));
                    c.bezierCurveTo(.55 * w, h * (1.12 - .92 * t), .64 * w, h * (.01 + 1.4 * t), 1.03 * w, h * (-.13 + t * .74));
                    c.stroke();
                }
            }
        }
        Image {
            id: laptop
            anchors.right: parent.right
            anchors.rightMargin: 42
            anchors.verticalCenter: parent.verticalCenter
            height: parent.height * .94
            width: height * 1.33
            fillMode: Image.PreserveAspectFit
            cache: false
            source: root.device.photo || ""
            Image {
                anchors.fill: parent
                visible: laptop.status !== Image.Ready
                source: visible ? "laptop-placeholder.png" : ""
                sourceSize.width: 720
                fillMode: Image.PreserveAspectFit
                mipmap: true
            }
        }
        Column {
            x: 25
            anchors.verticalCenter: parent.verticalCenter
            width: laptop.x - 28
            spacing: 10
            Head {
                text: root.displayName
                font.pixelSize: 25
                width: Math.min(implicitWidth, parent.width - 100)
                Rectangle {
                    x: parent.width + 15
                    anchors.verticalCenter: parent.verticalCenter
                    visible: /MB16250|DA16260/i.test(root.d.model || "")
                    width: 82
                    height: 26
                    radius: 6
                    color: root.surface
                    Hint {
                        anchors.centerIn: parent
                        text: (root.d.model || "").match(/MB16250|DA16260/i)?.[0] || ""
                    }
                }
            }
            Txt {
                text: root.shown(root.d.machine?.cpu).replace(/\((?:TM|R)\)/g, "") + "    /    " + root.shown(root.d.machine?.memory_GiB, root.windows ? root.words.MemorySuffix : " GiB " + root.words.Memory)
                width: parent.width
            }
            Hint {
                text: "GPU    " + root.shown(root.d.machine?.graphics?.join("   /   "))
                width: parent.width
            }
            Row {
                spacing: 13
                Btn {
                    link: true
                    height: 21
                    enabled: root.modern && !root.backend.busy
                    ToolTip.visible: hovered
                    ToolTip.text: root.showTag ? root.words.HideTag : root.words.ShowTag
                    text: root.words.ServiceTag + "   " + (!root.backend.serviceTag ? "•••••••" : root.showTag ? root.backend.serviceTag : root.backend.serviceTag.slice(0, 3) + "••••")
                    onClicked: {
                        if (!root.backend.serviceTag) {
                            root.showTag = false;
                            root.backend.readTag();
                        } else
                            root.showTag = !root.showTag;
                    }
                }
                Btn {
                    visible: !!root.backend.serviceTag
                    link: true
                    glyph: "copy"
                    Accessible.name: root.words.CopyTag
                    height: 21
                    ToolTip.visible: hovered
                    ToolTip.text: root.words.CopyTag
                    onClicked: root.backend.copy(root.backend.serviceTag)
                }
                Hint {
                    height: 21
                    text: "|     BIOS   " + root.shown(root.d.bios)
                }
            }
            Btn {
                glyph: "shield"
                glyphColor: root.green
                glyphSize: 17
                suffix: "next"
                text: ((root.device.plan || saved.plan) || root.words.DeviceAndSupport) + (root.device.until ? "    ·    " + (root.device.until < Qt.formatDate(new Date(), "yyyy-MM-dd") ? root.words.Expired : root.words.Expires) + "  " + root.device.until : "")
                link: true
                height: 21
                onClicked: root.page = 4
            }
        }
    }
    component FanCard: Card {
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 5
            RowLayout {
                Head {
                    text: root.words.FanSpeed
                }
                Pager {}
                Space {}
                Btn {
                    visible: root.page === 0
                    link: true
                    suffix: "next"
                    text: root.words.AdjustFans
                    implicitHeight: 24
                    onClicked: root.page = 1
                }
                Hint {
                    visible: root.page !== 0
                    text: root.statusText
                }
            }
            Hint {
                visible: !root.fans.length
                text: root.words.NoFanSensors
            }
            Repeater {
                model: root.pageFans
                delegate: RowLayout {
                    required property int index
                    required property string modelData
                    property var f: root.d.fans?.[modelData]
                    property var target: root.s.fans?.[modelData.slice(3)] ?? root.s.passive?.[modelData.slice(3)]
                    Layout.fillHeight: true
                    Layout.fillWidth: true
                    spacing: 12
                    Rotor {
                        implicitWidth: 40
                        implicitHeight: 40
                        rpm: parent.target?.rpm ?? parent.f?.rpm ?? 0
                        maximum: root.maximum(modelData)
                        tint: root.tint(index)
                    }
                    Column {
                        spacing: 1
                        Hint {
                            text: root.words.FanPrefix + modelData.slice(3) + "   " + (target?.target_rpm != null ? (target.limited ? root.words.MinimumPrefix : root.words.TargetPrefix) + target.target_rpm : target?.target_level != null ? root.words.LevelFormat.replace("{0}", target.target_level) + (target.target_level === 0 ? " → " + target.level : "") : target?.level != null ? root.words.LevelFormat.replace("{0}", target.level) : f?.label || "")
                        }
                        Head {
                            text: root.shown(target?.rpm ?? f?.rpm, " RPM")
                        }
                    }
                    Space {}
                    Trend {
                        cadence: root.running && root.s.sampled_ms ? 1000 : 2000
                        Layout.preferredWidth: 130
                        Layout.preferredHeight: 35
                        unit: "RPM"
                        values: root.series(modelData)
                        line: root.tint(index)
                    }
                }
            }
        }
    }
    component Modes: GridLayout {
        property bool compact: false
        columns: compact ? 4 : 2
        rowSpacing: 10
        columnSpacing: 10
        Layout.fillWidth: true
        Layout.fillHeight: !compact
        Repeater {
            model: root.modeNames
            delegate: Btn {
                required property int index
                required property string modelData
                glyph: parent.compact ? "" : ["optimized", "temperature", "quiet", "performance"][index]
                glyphSize: 18
                text: modelData
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: !parent.compact
                chosen: root.d.profile === root.profiles[index]
                enabled: root.modern && !root.s.restore_failed && (!root.running || root.s.version >= 3) && !root.backend.busy && (root.d.profiles || []).includes(root.profiles[index])
                ToolTip.visible: hovered
                ToolTip.text: [root.words.OptimizedHint, root.words.CoolHint, root.words.QuietHint, root.words.UltraPerformanceHint][index] + root.words.ConfirmBiosSave
                onClicked: {
                    profileDialog.index = index;
                    profileDialog.open();
                }
            }
        }
    }
    component Thermal: Card {
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 19
            spacing: 16
            RowLayout {
                Head {
                    text: root.words.ThermalMode
                }
                Space {}
                Hint {
                    text: root.modeNames[root.profiles.indexOf(root.d.profile)] || root.shown(root.d.profile)
                }
            }
            Modes {}
            Hint {
                text: root.page === 0 ? root.words.SavedInBios : root.words.ProfileSwitchHint
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
        }
    }
    component Stat: Card {
        id: stat
        required property int idx
        property color tone: [root.accent, root.violet, root.green][idx]
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 6
            RowLayout {
                Glyph {
                    kind: ["cpu", "gpu", "battery"][stat.idx]
                    tint: stat.tone
                    size: 19
                }
                Txt {
                    text: ["CPU", "GPU", root.words.Battery][stat.idx]
                    font.weight: Font.DemiBold
                    color: stat.tone
                }
                Space {}
                Hint {
                    text: stat.idx === 2 ? (root.d.ac_online ? (root.adapterWatts ? root.words.Adapter + " " + root.adapterWatts + " W" : root.words.PluggedIn) : root.words.OnBattery) : ""
                }
                Glyph {
                    kind: "next"
                    tint: root.muted
                    size: 14
                }
            }
            Repeater {
                model: stat.idx === 2 ? 0 : 2
                delegate: RowLayout {
                    required property int index
                    Hint {
                        text: index ? root.words.TemperatureShort : root.words.Power
                        Layout.preferredWidth: 52
                    }
                    Head {
                        text: index ? root.shown(stat.idx ? root.gpu : root.cpu, "°C") : root.shown(root.powers[stat.idx ? 5 : 0], " W")
                    }
                    Space {}
                    Trend {
                        cadence: root.running && root.s.sampled_ms ? 1000 : 2000
                        Layout.preferredWidth: 66
                        Layout.preferredHeight: 26
                        line: stat.tone
                        unit: index ? "°C" : "W"
                        values: root.series(index ? (stat.idx ? "gpu" : "cpu") : stat.idx ? "w5" : "w0")
                    }
                }
            }
            RowLayout {
                visible: stat.idx === 2
                Head {
                    text: root.shown(root.battery.percent, "%")
                    font.pixelSize: 28
                }
                Space {}
                Rectangle {
                    implicitWidth: stat.width * .38
                    implicitHeight: 8
                    radius: 4
                    color: root.edge
                    Rectangle {
                        height: 8
                        radius: 4
                        color: root.green
                        property real percent: Math.min(100, Math.max(0, root.battery.percent || 0))
                        width: parent.width * percent / 100
                        Behavior on percent {
                            enabled: root.motion && root.visible && root.visibility !== Window.Minimized && root.page === 0
                            NumberAnimation {
                                duration: 420
                                easing.type: Easing.OutCubic
                            }
                        }
                    }
                }
            }
            Hint {
                visible: stat.idx === 2
                text: root.shown(root.battery.power_W, " W") + (root.discharging && root.battery.minutes_left > 0 ?
                    "   ·   " + root.words.TimeLeft + root.runtimeText :
                    root.words.HealthSuffix + root.shown(root.battery.health_pct, "%"))
                Layout.fillWidth: true
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.powerIndex = [0, 5, 4][stat.idx];
                root.page = 3;
            }
        }
    }
    component TabLabel: Row {
        required property bool second
        required property var group
        required property color tone
        spacing: 8
        Glyph {
            kind: parent.second ? parent.group.secondIcon : parent.group.firstIcon
            visible: !!kind
            // Software-rendered shapes can escape the selection clip.
            opacity: !parent.parent.clip || (parent.x + width / 2 >= 0 && parent.x + width / 2 < parent.parent.width) ? 1 : 0
            tint: parent.tone
            size: 14
            anchors.verticalCenter: parent.verticalCenter
        }
        Txt {
            text: parent.second ? parent.group.secondText : parent.group.firstText
            color: parent.tone
            font.pixelSize: 13
            font.weight: Font.Medium
            anchors.verticalCenter: parent.verticalCenter
        }
    }
    component ModeTabs: Rectangle {
        id: tabs
        required property bool second
        required property string firstText
        required property string secondText
        property string firstIcon: ""
        property string secondIcon: ""
        property string prefix: ""
        property bool firstEnabled: true
        property bool secondEnabled: true
        signal picked(bool useSecond)
        implicitHeight: 34
        implicitWidth: Math.max(196, 30 + 2 * Math.max(first.implicitWidth, last.implicitWidth))
        radius: 10
        color: root.canvasTone
        Row {
            anchors.fill: parent
            anchors.margins: 3
            Repeater {
                model: 2
                delegate: Button {
                    required property int index
                    width: parent.width / 2
                    height: parent.height
                    padding: 0
                    enabled: index ? tabs.secondEnabled : tabs.firstEnabled
                    Accessible.name: tabs.prefix + (index ? tabs.secondText : tabs.firstText)
                    Accessible.checked: tabs.second === (index === 1)
                    background: Rectangle {
                        radius: 8
                        color: parent.hovered ? root.soft : "transparent"
                        border.color: parent.visualFocus ? root.accent : "transparent"
                    }
                    contentItem: Item {
                        TabLabel {
                            group: tabs
                            second: parent.parent.index === 1
                            anchors.centerIn: parent
                            tone: root.ink
                            opacity: enabled ? 1 : 0.55
                        }
                    }
                    onClicked: tabs.picked(index === 1)
                }
            }
        }
        // Clip the light labels to the moving selection for consistent contrast.
        Rectangle {
            id: marker
            visible: tabs.second ? tabs.secondEnabled : tabs.firstEnabled
            x: 3 + (tabs.second ? width : 0)
            y: 3
            width: (tabs.width - 6) / 2
            height: tabs.height - 6
            radius: 8
            clip: true
            color: "#006bd6"
            Behavior on x {
                enabled: tabs.visible && root.canAnimate
                NumberAnimation {
                    duration: 155
                    easing.type: Easing.OutCubic
                }
            }
            TabLabel {
                id: first
                group: tabs
                second: false
                tone: "white"
                x: 3 - marker.x + (marker.width - width) / 2
                anchors.verticalCenter: parent.verticalCenter
            }
            TabLabel {
                id: last
                group: tabs
                second: true
                tone: "white"
                x: 3 - marker.x + marker.width + (marker.width - width) / 2
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
    component ManualRow: RowLayout {
        id: m
        required property string modelData
        readonly property var tab: root.levels(modelData)
        readonly property var choice: root.manual[modelData]
        readonly property int upper: root.maximum(modelData)
        readonly property bool custom: choice?.mode === 2
        readonly property int speed: custom ? choice.value : 0
        readonly property string fanName: root.words.FanPrefix + modelData.slice(3)
        Layout.fillWidth: true
        spacing: 12
        Txt {
            text: m.fanName
            font.weight: Font.Medium
            font.pixelSize: 13
            Layout.preferredWidth: Math.max(82, implicitWidth)
        }
        ModeTabs {
            firstText: root.words.LevelMode
            secondText: root.words.Custom
            firstIcon: "levels"
            secondIcon: "tune"
            prefix: m.fanName + " "
            second: m.custom
            firstEnabled: m.tab.length >= 2
            secondEnabled: m.tab.length >= 3
            onPicked: useSecond => root.switchTargetMode(m.modelData, useSecond)
        }
        ViewMotion {
            id: targetMotion
            enabled: m.visible && root.canAnimate
            selection: m.custom ? 1 : 0
            duration: 155
        }
        Rectangle {
            implicitWidth: 1
            implicitHeight: 20
            color: root.edge
        }
        Hint {
            Layout.fillWidth: true
            visible: m.tab.length < 2
            text: root.words.NoNominalLevels
        }
        RowLayout {
            visible: !m.custom && m.tab.length >= 2
            opacity: targetMotion.progress
            transform: Translate { x: 10 * targetMotion.offset }
            Layout.fillWidth: true
            spacing: 7
            Btn {
                text: root.words.Hold
                chosen: !m.choice
                implicitHeight: 30
                horizontalPadding: 8
                Accessible.checked: chosen
                ToolTip.visible: hovered
                ToolTip.text: root.words.InitialLevel
                onClicked: root.setTarget(m.modelData, 0, 0)
            }
            Repeater {
                model: m.tab.length
                delegate: Btn {
                    required property int index
                    readonly property string label: root.words.LevelFormat.replace("{0}", index)
                    text: m.tab.length > 4 ? String(index) : label
                    Layout.preferredWidth: m.tab.length > 4 ? 38 : 68
                    horizontalPadding: 4
                    implicitHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.text: index ? m.tab[index] + " RPM" + (index === 3 ? "  " + root.words.LevelThreeHint : "") : root.words.LevelZeroHint
                    chosen: m.choice?.mode === 1 && m.choice.value === index
                    Accessible.name: m.fanName + " " + label
                    Accessible.checked: chosen
                    onClicked: root.setTarget(m.modelData, 1, index)
                }
            }
            Space {}
            Hint {
                text: m.custom ? "" : !m.choice ? root.words.InitialLevel : m.choice.value === 0 ? root.words.LowSpeed : root.words.Nominal.replace("{0}", m.tab[m.choice.value])
            }
        }
        RowLayout {
            visible: m.custom
            opacity: targetMotion.progress
            transform: Translate { x: 10 * targetMotion.offset }
            Layout.fillWidth: true
            spacing: 8
            Hint {
                text: "0"
            }
            TargetSlider {
                id: slider
                track: root.edge
                accent: root.accent
                surface: root.surface
                Layout.fillWidth: true
                to: m.upper
                value: m.speed
                Accessible.name: m.fanName + root.words.SliderSuffix
                ToolTip.visible: hovered
                ToolTip.text: root.words.RpmSliderHint
                enabled: m.custom
                onAdjusted: target => root.setTarget(m.modelData, 2, target)
            }
            Hint {
                text: m.upper
                Layout.preferredWidth: 41
            }
            TextField {
                id: field
                Accessible.name: root.words.FanPrefix + m.modelData.slice(3) + root.words.TargetRpmSuffix
                maximumLength: 5
                Layout.preferredWidth: 103
                implicitHeight: 33
                rightPadding: 38
                horizontalAlignment: TextInput.AlignRight
                enabled: m.custom
                selectByMouse: true
                validator: IntValidator {
                    bottom: 0
                    top: m.upper
                }
                property bool editing: false
                onTextEdited: editing = true
                Binding {
                    target: field
                    property: "text"
                    value: String(m.speed)
                    when: !field.editing
                    restoreMode: Binding.RestoreNone
                }
                background: Rectangle {
                    radius: 7
                    color: root.canvasTone
                    border.color: field.activeFocus ? root.accent : "transparent"
                }
                Hint {
                    text: "RPM"
                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    font.pixelSize: 11
                }
                onEditingFinished: {
                    if (m.custom && editing && acceptableInput && text !== "" && Number(text) <= m.upper)
                        root.setTarget(m.modelData, 2, Number(text));
                    editing = false;
                    focus = false;
                }
            }
        }
    }
    component CurveEditor: ColumnLayout {
        Layout.fillHeight: true
        spacing: 9
        RowLayout {
            Hint {
                text: root.words.SelectFan
                Layout.preferredWidth: 150
            }
            Pager {}
            Hint {
                text: root.words.ActualPrefix + root.shown(root.actual, " RPM")
                color: "#db8100"
            }
            Space {}
            Hint {
                text: root.words.PeakPrefix + root.peak + "°C"
            }
            Hint {
                text: root.peak ? root.words.CurvePrefix + graph.at(root.peak) + " RPM" : root.words.NoCurve
                color: root.accent
            }
        }
        RowLayout {
            ColumnLayout {
                Layout.preferredWidth: 180
                Layout.maximumWidth: 180
                Repeater {
                    model: root.pageFans
                    delegate: Btn {
                        required property string modelData
                        required property int index
                        readonly property var speed: root.s.fans?.[modelData.slice(3)]?.rpm ?? root.d.fans?.[modelData]?.rpm
                        chosen: root.key === modelData
                        text: root.words.FanPrefix + modelData.slice(3)
                        contentItem: Row {
                            spacing: 10
                            Rotor {
                                width: 33
                                height: 33
                                anchors.verticalCenter: parent.verticalCenter
                                rpm: parent.parent.speed ?? 0
                                maximum: root.maximum(modelData)
                                tint: root.key === modelData ? root.accent : root.muted
                            }
                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                Txt {
                                    text: root.words.FanPrefix + modelData.slice(3)
                                    font.weight: Font.DemiBold
                                    color: root.key === modelData ? root.accent : root.ink
                                }
                                Hint {
                                    text: root.shown(parent.parent.parent.speed, " RPM")
                                }
                            }
                        }
                        Layout.fillWidth: true
                        implicitHeight: 52
                        onClicked: {
                            root.selected = root.fans.indexOf(modelData);
                            if (!root.maps[modelData])
                                root.configure(4);
                        }
                    }
                }
                Btn {
                    suffix: "reset"
                    text: root.words.ResetFan
                    link: true
                    Layout.fillWidth: true
                    onClicked: root.setCurve(root.key, root.preset(root.key, root.current.mode))
                }
                Item {
                    Layout.fillHeight: true
                }
            }
            Plot {
                id: graph
                ViewMotion {
                    id: graphMotion
                    enabled: graph.visible && root.canAnimate
                    selection: root.selected * 2 + (root.stepped ? 0 : 1)
                }
                opacity: graphMotion.progress
                transform: Translate { x: 9 * graphMotion.offset }
                Layout.preferredWidth: 540
                Layout.fillHeight: true
                Layout.fillWidth: true
                points: root.current.points
                maximum: Math.max(1, root.maximum(root.key))
                levels: root.levels(root.key)
                stepped: root.stepped
                ink: root.muted
                grid: root.edge
                accent: root.accent
                peak: root.peak
                actual: root.actual ?? -1
                onEdited: nodes => root.setCurve(root.key, {
                        mode: root.current.mode,
                        points: nodes
                    })
            }
        }
        RowLayout {
            Btn {
                glyph: "previous"
                glyphSize: 13
                Accessible.name: root.words.PreviousPoint
                enabled: graph.point > 0
                onClicked: {
                    graph.point--;
                    graph.forceActiveFocus();
                }
            }
            Btn {
                glyph: "next"
                glyphSize: 13
                Accessible.name: root.words.NextPoint
                enabled: graph.point < 6
                onClicked: {
                    graph.point++;
                    graph.forceActiveFocus();
                }
            }
            Txt {
                text: root.words.PointPrefix + (graph.point + 1) + "    " + root.current.points[graph.point][0] + "°C   /   " + graph.speed(graph.point) + " RPM"
            }
            Space {}
            ModeTabs {
                firstText: root.words.Levels
                secondText: "RPM"
                second: !root.stepped
                firstEnabled: root.levels(root.key).length > 1
                secondEnabled: root.levels(root.key).length >= 3
                Layout.preferredWidth: 166
                onPicked: useSecond => root.configure(useSecond ? 4 : 3)
            }
        }
        Rule {}
        RowLayout {
            Hint {
                text: root.words.ThermalMode
                Layout.preferredWidth: 130
            }
            Modes {
                compact: true
            }
        }
    }
    component FanSettings: Card {
        id: settingsCard
        required property real foldedHeight
        ViewMotion {
            id: editorMotion
            enabled: settingsCard.visible && root.canAnimate
            selection: root.curve ? 1 : 0
            duration: 210
        }
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 8
            RowLayout {
                Head {
                    text: root.words.FanSettings
                }
                Btn {
                    suffix: "next"
                    text: root.words.Diagnostics
                    link: true
                    onClicked: root.showDiagnostics()
                }
                Btn {
                    suffix: "copy"
                    text: root.words.CopyReport
                    link: true
                    enabled: !root.backend.busy
                    onClicked: root.s.version >= 3 ? root.backend.diagnostics(true) : root.backend.copy(root.report())
                }
                Space {}
                ModeTabs {
                    firstText: root.words.Manual
                    secondText: root.words.FanCurve
                    second: root.curve
                    Layout.preferredWidth: 236
                    Layout.preferredHeight: 36
                    onPicked: useSecond => {
                        root.curve = useSecond;
                        if (useSecond && !root.maps[root.key])
                            root.configure(4);
                    }
                }
            }
            Rule {}
            ColumnLayout {
                visible: !root.curve
                opacity: editorMotion.progress
                Layout.fillHeight: true
                spacing: 3
                Repeater {
                    model: root.pageFans
                    delegate: ManualRow {}
                }
                Hint {
                    text: root.manualHint()
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                }
            }
            Item {
                visible: root.curve
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: settingsCard.foldedHeight > 0
                opacity: editorMotion.progress
                // Keep the plot at its final size while the panel expands.
                CurveEditor {
                    width: parent.width
                    height: parent.height + settingsCard.foldedHeight
                }
            }
            Hint {
                visible: root.curve
                text: root.words.CurveHint
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
            RowLayout {
                OptionCheck {
                    text: root.words.Timer
                    checked: root.timed
                    enabled: root.modern
                    onToggled: root.timed = checked
                }
                Hint {
                    text: root.timed ? root.words.RestoreOnTimeout : root.words.Continuous
                    Layout.fillWidth: true
                }
                Space {}
                OptionCheck {
                    ToolTip.visible: hovered
                    ToolTip.text: root.words.HeatAlertHint
                    text: root.words.HeatAlert
                    checked: saved.alert
                    onToggled: saved.alert = checked
                }
                Hint {
                    text: root.words.PeakAbove
                }
                AlertNumber {
                    amount: saved.threshold
                    maximum: 88
                    ToolTip.visible: hovered || activeFocus
                    ToolTip.text: root.words.HeatRange
                    Accessible.name: root.words.PeakAbove
                    onCommit: number => saved.threshold = number
                }
                Hint {
                    text: "°C  " + root.words.DurationPrefix
                }
                AlertNumber {
                    amount: saved.delay
                    maximum: 3600
                    Accessible.name: root.words.DurationPrefix
                    onCommit: number => saved.delay = number
                }
                Hint {
                    text: "s"
                }
            }
            RowLayout {
                visible: root.timed
                Repeater {
                    model: [root.words.ThirtySeconds, root.words.OneMinute, root.words.FiveMinutes, root.words.TenMinutes, root.words.ThirtyMinutes, root.words.OneHour]
                    delegate: Btn {
                        required property int index
                        required property string modelData
                        readonly property int duration: [30, 60, 300, 600, 1800, 3600][index]
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 30
                        text: modelData
                        primary: root.seconds === duration
                        onClicked: root.seconds = duration
                    }
                }
            }
            Rule {}
            RowLayout {
                Hint {
                    text: root.backend.trayAvailable ? root.words.TrayHint : root.words.ExitRestoresBios
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                }
                Btn {
                    text: root.words.BiosAuto
                    enabled: root.online && !root.backend.busy && (root.running || root.modern && !!root.d.module)
                    onClicked: root.backend.restore()
                }
                Btn {
                    text: root.words.MaxRpmThirtySeconds
                    visible: !root.running
                    enabled: root.ready && !!root.maxRpmPlan && !root.backend.busy
                    HoverHandler {
                        id: maxRpmHover
                        enabled: root.ready && !root.maxRpmPlan
                    }
                    ToolTip.visible: maxRpmHover.hovered && !root.maxRpmPlan
                    ToolTip.text: root.words.MaxRpmUnavailable
                    onClicked: root.review(true)
                }
                Btn {
                    text: root.running ? root.words.Apply : root.words.Start
                    primary: true
                    enabled: root.ready && !root.backend.busy && (!root.running || root.modern) && Object.keys(root.draft).length > 0
                    onClicked: root.review(false)
                }
            }
        }
    }
    component Choice: ComboBox {
        id: picker
        implicitHeight: 36
        Layout.preferredWidth: 230
        leftPadding: 13
        rightPadding: 30
        background: Rectangle {
            color: root.canvasTone
            radius: 9
            border.color: picker.activeFocus || picker.hovered ? root.accent : root.edge
        }
        contentItem: Txt { textFormat: Text.PlainText; text: picker.displayText }
        indicator: Glyph {
            kind: "next"
            rotation: 90
            x: picker.width - 26
            y: (picker.height - height) / 2
            size: 14
            tint: root.accent
        }
    }
    component UpdateControls: RowLayout {
        id: updates
        Layout.fillWidth: true
        readonly property string status: root.backend.releaseStatus
        OptionCheck {
            objectName: "dailyCheck"
            text: root.words.AutoUpdate
            checked: saved.checkUpdates
            onToggled: saved.checkUpdates = checked
        }
        Hint {
            objectName: "updateStatus"
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
            color: updates.status === "failed" ? root.updateWarning : root.muted
            text: updates.status === "checking" ? root.words.CheckingUpdates :
                  updates.status === "current" ? root.words.CurrentVersion :
                  updates.status === "failed" ? root.words.UpdateFailed : ""
        }
        Btn {
            objectName: "openRelease"
            visible: updates.status.startsWith("v")
            text: updateDialog.downloading ? updateDialog.info.percent + "%" :
                  updateDialog.verifying ? root.words.VerifyingPackage :
                  updateDialog.locked ? root.words.InstallingUpdate :
                  updateDialog.verified ? root.words.InstallUpdate :
                  updateDialog.info.skipped ? root.words.ReleaseSkipped + " " + updates.status :
                  root.words.NewRelease + " " + updates.status
            primary: !updateDialog.info.skipped
            link: !primary
            onClicked: updateDialog.open()
        }
        Btn {
            objectName: "manualCheck"
            enabled: updates.status !== "checking" && !updateDialog.downloading && !updateDialog.verifying && !updateDialog.locked && !updateDialog.visible
            text: root.words.CheckNow
            onClicked: root.backend.checkRelease(false)
        }
    }
    component BiosGroup: Card {
        id: group
        required property bool keyboard
        readonly property var available: (keyboard ? Dell.keyboard : Dell.hardware).filter(k => Dell.available(k, root.entries))
        readonly property bool gated: !keyboard && available.length > 0 && !root.backend.powerConsent
        property bool more: false
        readonly property bool paged: !gated && available.length > 7
        onPagedChanged: if (!paged) more = false
        readonly property var ids: gated ? [] : !paged ? available :
                                   more ? available.slice(5) : available.slice(0, 5)
        readonly property bool hasVideo: !keyboard && !gated &&
                (!!root.entries.graphics || !!root.entries.switchable || !!root.entries.direct)
        readonly property bool compact: ids.length >= 7
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: group.compact ? 5 : 8
            RowLayout {
                spacing: 10
                Glyph {
                    kind: group.keyboard ? "keyboard" : "cpu"
                    size: 21
                    tint: group.keyboard ? root.accent : root.violet
                }
                Head {
                    Layout.fillWidth: true
                    text: group.keyboard ? root.words.KeyControls : root.words.SystemControls
                    font.pixelSize: group.hasVideo ? 17 : 18
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                }
                Btn {
                    objectName: group.keyboard ? "" : "videoGuide"
                    visible: group.hasVideo
                    link: true
                    glyph: "info"
                    implicitHeight: 26
                    horizontalPadding: 3
                    text: root.words.VideoRoutes
                    onClicked: routes.open()
                }
                Btn {
                    objectName: group.keyboard ? "" : "relockPower"
                    visible: !group.keyboard && root.backend.powerConsent && group.ids.length > 0
                    enabled: root.backend.settingsOperation !== "writing"
                    Accessible.name: root.words.RiskLock
                    glyph: "lock"
                    ToolTip.visible: hovered
                    ToolTip.text: root.words.RiskLock
                    implicitHeight: 26
                    horizontalPadding: 6
                    onClicked: root.backend.setPowerConsent(false)
                }
            }
            Rule { Layout.topMargin: 4; Layout.bottomMargin: 2 }
            ColumnLayout {
                visible: group.gated
                Layout.fillHeight: true
                Layout.fillWidth: true
                spacing: 9
                Item { Layout.fillHeight: true }
                RowLayout {
                    spacing: 8
                    Glyph { kind: "warning"; size: 18; tint: root.updateWarning }
                    Txt {
                        Layout.fillWidth: true
                        text: root.words.RiskTitle
                        font.weight: Font.DemiBold
                        color: root.updateWarning
                    }
                }
                Txt {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    lineHeight: 1.15
                    elide: Text.ElideNone
                    text: root.words.RiskNotice
                }
                Hint {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                    text: root.words.RiskSession
                }
                Item { Layout.fillHeight: true }
                RowLayout {
                    spacing: 7
                    Layout.fillWidth: true
                    OptionCheck {
                        id: accepted
                        objectName: group.keyboard ? "" : "riskCheck"
                        text: root.words.RiskAccept
                        checked: false
                        onVisibleChanged: if (!visible) checked = false
                    }
                    Space {}
                    Btn {
                        objectName: group.keyboard ? "" : "riskReveal"
                        primary: true
                        text: root.words.RiskReveal
                        enabled: group.gated && accepted.checked && root.online
                        onClicked: if (enabled) root.backend.setPowerConsent(true)
                    }
                }
            }
            Repeater {
                model: group.ids
                delegate: RowLayout {
                    id: line
                    required property string modelData
                    readonly property var spec: root.entries[modelData] || ({})
                    readonly property var options: spec.options || []
                    readonly property string label: Dell.title(modelData, root.words)
                    readonly property bool writable: root.canEditBios && !spec.locked
                    objectName: "row_" + modelData
                    spacing: 8
                    Layout.fillWidth: true
                    Layout.preferredHeight: group.compact ? 36 : 42
                    Layout.maximumHeight: group.compact ? 44 : 56
                    Layout.fillHeight: true
                    Txt {
                        text: line.label
                        Layout.fillWidth: true
                        Layout.preferredWidth: 195
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                    }
                    Choice {
                        id: select
                        objectName: "select_" + line.modelData
                        Accessible.name: line.label
                        visible: !line.spec.scale && !line.spec.locked
                        enabled: line.writable
                        implicitHeight: group.compact ? 33 : 36
                        opacity: enabled ? 1 : 0.65
                        Layout.preferredWidth: 175
                        Layout.minimumWidth: 145
                        // Keep the model independent of locale changes. ComboBox resets
                        // selection to the first entry when its model is replaced.
                        model: line.options
                        currentIndex: line.options.indexOf(line.spec.current)
                        displayText: Dell.display(line.modelData, line.spec.current, root.words, root.d.model)
                        delegate: ItemDelegate {
                            required property int index
                            required property string modelData
                            width: select.width
                            highlighted: select.highlightedIndex === index
                            text: Dell.display(line.modelData, modelData, root.words, root.d.model)
                            contentItem: Txt { text: parent.text; color: parent.highlighted ? root.accent : root.ink }
                            background: Rectangle { color: parent.highlighted ? root.soft : root.surface }
                        }
                        onActivated: i => {
                            const next = line.options[i];
                            currentIndex = Qt.binding(() => line.options.indexOf(line.spec.current));
                            if (line.writable && next && next !== line.spec.current)
                                biosDialog.review(line.modelData, next);
                        }
                    }
                    Btn {
                        objectName: "watts_" + line.modelData
                        visible: !!line.spec.scale && !line.spec.locked
                        enabled: line.writable
                        implicitHeight: group.compact ? 33 : 36
                        Accessible.name: line.label + "  " + text
                        Layout.preferredWidth: 175
                        text: Dell.watts(line.spec.current, line.spec) + " W"
                        suffix: "next"
                        onClicked: biosDialog.review(line.modelData, "")
                    }
                    ColumnLayout {
                        visible: !!line.spec.locked
                        spacing: 1
                        Txt {
                            Layout.alignment: Qt.AlignRight
                            text: line.spec.scale ? Dell.watts(line.spec.current, line.spec) + " W"
                                 : Dell.display(line.modelData, line.spec.current, root.words, root.d.model)
                        }
                        Hint {
                            Layout.alignment: Qt.AlignRight
                            font.pixelSize: 12
                            text: root.words.DellReadOnly
                        }
                    }
                }
            }
            Item { visible: !group.gated && !group.compact; Layout.fillHeight: true; Layout.preferredHeight: group.ids.length < 5 ? 28 : 0 }
            Hint {
                visible: !group.gated && group.ids.length === 0
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                text: root.words.DellNotExposed
            }
            Item { visible: !group.gated && !group.ids.length; Layout.fillHeight: true }
            Hint {
                visible: !group.keyboard && !group.paged && group.ids.length > 0 && group.ids.length <= 4
                         && (!!root.entries.lid || !!root.entries.open)
                text: root.words.LidHint
                wrapMode: Text.Wrap
                Layout.fillWidth: true
                lineHeight: 1.15
            }
            RowLayout {
                visible: group.paged
                Layout.alignment: Qt.AlignHCenter
                Btn {
                    objectName: group.keyboard ? "" : "powerPrev"
                    enabled: group.more
                    glyph: "previous"
                    implicitHeight: 28
                    Accessible.name: root.words.DellPrevious
                    onClicked: group.more = false
                }
                Hint { text: group.more ? "2 / 2" : "1 / 2" }
                Btn {
                    objectName: group.keyboard ? "" : "powerNext"
                    enabled: !group.more
                    glyph: "next"
                    implicitHeight: 28
                    Accessible.name: root.words.DellNext
                    onClicked: group.more = true
                }
            }
        }
    }
    component DellPage: ColumnLayout {
        id: machine
        readonly property var scan: root.backend.dellUpdates || ({})
        readonly property var drivers: scan.drivers || []
        readonly property bool scanning: scan.status === "checking"
        readonly property bool hasFields: root.online && Object.keys(root.entries).length > 0
        readonly property bool reading: root.backend.settingsOperation === "reading"
        readonly property bool writing: root.backend.settingsOperation === "writing"
        readonly property bool problem: ["failed", "unverified", "stale"].includes(root.dellInfo.status)
        readonly property string stateText: {
            if (!root.online) return root.words.Disconnected;
            if (reading || !root.dellInfo.status) return root.words.BiosReading;
            if (writing) return root.words.ApplyingChanges;
            if (root.dellInfo.status === "failed") return root.words.BiosFailed;
            if (root.dellInfo.status === "unverified") return root.words.BiosUnverified;
            if (root.dellInfo.status === "stale") return root.words.BiosStale;
            if (root.unconfirmed || root.running) return root.words.BiosIdleOnly;
            if (root.dellInfo.pendingReboot) return root.words.BiosRestart;
            if (root.dellInfo.status === "saved") return root.words.BiosVerified;
            return root.words.BiosCapabilities;
        }
        spacing: 14
        RowLayout {
            Layout.fillWidth: true
            Hint {
                objectName: "biosStatus"
                text: machine.stateText
                color: machine.problem && !root.settingsBusy ? root.updateWarning :
                       root.dellInfo.status === "saved" && !root.settingsBusy ? root.green : root.muted
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
            Btn {
                objectName: "refreshDell"
                text: root.words.BiosRefresh
                glyph: "reset"
                link: true
                enabled: root.online && !root.settingsBusy && !root.backend.busy
                         && !root.readingCharge && !root.savingCharge
                onClicked: root.readSettings()
            }
        }
        RowLayout {
            visible: machine.hasFields
            Layout.fillHeight: true
            Layout.fillWidth: true
            Layout.preferredHeight: 372
            spacing: 16
            BiosGroup { keyboard: true }
            BiosGroup { keyboard: false }
        }
        Card {
            visible: !machine.hasFields
            Layout.fillHeight: true
            Layout.preferredHeight: 372
            ColumnLayout {
                spacing: 14
                anchors.centerIn: parent
                width: parent.width * 0.75
                Glyph { kind: "cpu"; tint: root.muted; size: 36; Layout.alignment: Qt.AlignHCenter }
                Head {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: !root.online ? root.words.Disconnected : machine.reading || !root.dellInfo.status
                          ? root.words.BiosReading : machine.problem ? root.words.BiosAccess : root.words.DellNotExposed
                }
                Hint {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: root.windows ? root.words.BiosWindowsSource : root.words.BiosLinuxSource
                }
            }
        }
        Card {
            Layout.preferredHeight: 226
            Layout.fillHeight: true
            Layout.minimumHeight: 209
            Layout.maximumHeight: 270
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 20
                spacing: 10
                RowLayout {
                    spacing: 10
                    Glyph { kind: "shield"; tint: root.green; size: 21 }
                    Head { Layout.fillWidth: true; text: root.words.DellUpdates }
                    Btn {
                        objectName: "scanDell"
                        text: machine.scanning ? root.words.CheckingUpdates : root.words.CheckNow
                        primary: true
                        enabled: !machine.scanning && !updateDialog.locked
                        onClicked: root.backend.checkDellUpdates()
                    }
                }
                RowLayout {
                    Layout.fillHeight: true
                    Txt { text: "BIOS"; font.weight: Font.DemiBold; Layout.preferredWidth: 148 }
                    Txt {
                        objectName: "catalogBios"
                        text: (machine.scan.current || root.d.bios || "—") +
                              (machine.scan.latest && machine.scan.biosState !== "current" ? "   →   " + machine.scan.latest : "")
                        color: machine.scan.biosState === "newer" ? root.accent : root.ink
                    }
                    Hint {
                        Layout.leftMargin: 10
                        Layout.fillWidth: true
                        text: machine.scan.biosState === "newer" ? root.words.BiosAvailable :
                              machine.scan.biosState === "current" ? root.words.BiosCurrent :
                              machine.scan.latest ? root.words.BiosListed :
                              machine.scan.status === "ready" ? root.words.DellNoCatalog : ""
                    }
                    Btn {
                        objectName: "dellBiosLink"
                        link: true
                        suffix: "external"
                        text: root.words.DellReleasePage
                        visible: !!Dell.driverLink(machine.scan.release)
                        onClicked: Qt.openUrlExternally(Dell.driverLink(machine.scan.release))
                    }
                }
                Rule {}
                RowLayout {
                    Layout.fillHeight: true
                    Txt { text: root.words.DellDrivers; font.weight: Font.DemiBold; Layout.preferredWidth: 148 }
                    Hint {
                        objectName: "catalogDrivers"
                        Layout.fillWidth: true
                        color: machine.drivers.length ? root.accent : root.muted
                        text: machine.drivers.length ? root.words.DriverCount.replace("{0}", machine.drivers.length)
                              : machine.scan.source ? root.words.NoDriverMatch :
                              machine.scan.status === "ready" ? root.words.Unavailable : "—"
                    }
                    Btn {
                        objectName: "showDrivers"
                        link: true
                        suffix: "next"
                        text: root.words.DriverDetails
                        visible: machine.drivers.length > 0
                        onClicked: { driverList.number = 0; driverList.open(); }
                    }
                }
                Hint {
                    objectName: "catalogSource"
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    readonly property bool failed: ["offline", "failed"].includes(machine.scan.status)
                    color: failed ? root.updateWarning : root.muted
                    text: failed ? root.words.DellCheckFailed :
                          machine.scan.status === "unavailable" ? root.words.DellNoCatalog :
                          root.windows ? root.words.DellCatalogHint : root.words.LinuxCatalogHint
                }
            }
        }
    }
    component PlansPage: ColumnLayout {
        spacing: 14
        Card {
            Layout.fillHeight: true
            Layout.preferredHeight: 210
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 20
                RowLayout {
                    Head { text: root.words.FanControl }
                    Space {}
                    Btn {
                        text: root.words.SavePreset
                        primary: true
                        enabled: root.ready && Object.keys(root.draft).length > 0
                        onClicked: saveDialog.open()
                    }
                }
                Hint {
                    text: root.words.SaveHint
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                }
                Rule {}
                RowLayout {
                    Choice {
                        model: root.trayPlans
                        Layout.fillWidth: true
                        enabled: count > 0
                        currentIndex: Math.max(0, root.trayPlans.indexOf(root.chosenName))
                        displayText: root.chosenPlan?.name || root.words.NoPlans
                        onActivated: i => root.chosenName = root.trayPlans[i]
                    }
                    Btn {
                        text: root.words.LoadPreset
                        enabled: root.ready && !!root.chosenPlan
                        onClicked: if (root.loadNamed(root.chosenPlan)) root.page = 1
                    }
                    Btn {
                        text: root.words.Apply
                        chosen: true
                        enabled: root.ready && !!root.chosenPlan && !backend.busy
                        onClicked: root.runPlan(root.chosenPlan, false)
                    }
                    Btn {
                        text: root.words.Delete
                        enabled: !!root.chosenPlan
                        onClicked: { removeDialog.item = root.chosenPlan; removeDialog.open(); }
                    }
                }
                Hint {
                    readonly property var plan: root.chosenPlan
                    Layout.fillWidth: true
                    text: !plan ? root.words.FanControl : [(plan.curve ? root.words.FanCurve : root.words.Manual),
                        root.modeNames[root.profiles.indexOf(plan.profile)] || root.words.Unchanged,
                        plan.timed ? plan.seconds + " s" : root.words.Continuous].join("   ·   ")
                }
            }
        }
        Card {
            Layout.fillHeight: true
            Layout.preferredHeight: 185
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 20
                RowLayout {
                    Head { text: root.words.PowerSwitch }
                    Space {}
                    OptionCheck {
                        text: root.words.Automatic
                        checked: saved.automatic && saved.autoLayout === root.layoutKey
                        enabled: checked || (root.ready && saved.autoLayout === root.layoutKey && (!!saved.acPlan || !!saved.dcPlan))
                        nextCheckState: function() { return checkState; }
                        onClicked: {
                            if (checked) saved.automatic = false;
                            else autoDialog.open();
                        }
                    }
                }
                RowLayout {
                    spacing: 22
                    Repeater {
                        model: 2
                        delegate: RowLayout {
                            required property int index
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Glyph {
                                kind: index ? "battery" : "power"
                                tint: root.accent
                                size: 18
                            }
                            Txt { text: index ? root.words.OnBattery : root.words.PluggedIn }
                            Choice {
                                model: [root.words.Unchanged].concat(Array.from(root.trayPlans))
                                Layout.fillWidth: true
                                Layout.preferredWidth: 140
                                enabled: root.ready
                                currentIndex: saved.autoLayout !== root.layoutKey ? 0 :
                                    1 + root.trayPlans.indexOf(index ? saved.dcPlan : saved.acPlan)
                                onActivated: i => {
                                    saved.automatic = false;
                                    if (saved.autoLayout !== root.layoutKey) {
                                        saved.autoLayout = root.layoutKey;
                                        saved.dcPlan = saved.acPlan = "";
                                    }
                                    if (index) saved.dcPlan = root.trayPlans[i - 1] || "";
                                    else saved.acPlan = root.trayPlans[i - 1] || "";
                                }
                            }
                        }
                    }
                }
                Hint {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: root.words.PowerSwitchHint
                }
            }
        }
        Card {
            Layout.fillHeight: true
            Layout.preferredHeight: 126
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 20
                Head { text: root.words.Background }
                RowLayout {
                    OptionCheck {
                        text: root.words.TrayAdapter
                        checked: saved.adapterBadge
                        onToggled: saved.adapterBadge = checked
                    }
                    OptionCheck {
                        text: root.words.AdapterAlert
                        checked: saved.adapterNotice
                        onToggled: saved.adapterNotice = checked
                    }
                }
            }
        }
    }
    component ChargeThumb: Rectangle {
        required property RangeSlider band
        required property real position
        required property bool active
        required property string label
        width: 18
        height: 18
        radius: 9
        x: Math.round(band.leftPadding + position * (band.availableWidth - width))
        y: Math.round((band.height - height) / 2)
        color: active ? root.accent : root.surface
        border.color: root.accent
        border.width: active ? 3 : 2
        Accessible.name: label
        Rectangle {
            anchors.centerIn: parent
            width: 6
            height: 6
            radius: 3
            color: parent.active ? root.surface : root.accent
        }
    }
    component ChargeRange: ColumnLayout {
        id: editor
        spacing: 11
        readonly property var limits: root.charging
        readonly property bool hasSlider: Charging.custom(limits)
        readonly property int low: Math.round(chargeSlider.first.value)
        readonly property int high: Math.round(chargeSlider.second.value)
        readonly property string applied: Charging.active(limits)
        readonly property var modes: Charging.options(limits)
        property string choice: ""
        property int customLow: 50
        property int customHigh: 80
        readonly property var target: Charging.pair(choice, limits, low, high)
        readonly property bool usingRange: choice !== "" && target[0] > 0
        readonly property bool hasChanges: modes.includes(choice) && Charging.changed(limits, target)
        enabled: root.online && !root.running && !root.unconfirmed && !backend.busy &&
                 !root.readingCharge && !root.savingCharge && !root.settingsBusy

        function titleFor(mode) {
            return ({daily: root.words.ChargeDaily, desk: root.words.ChargeDesk, travel: root.words.ChargeTravel,
                     custom: root.words.Custom, express: "ExpressCharge"})[mode] || "";
        }
        function range(a, b) { return a + "% – " + b + "%"; }
        function subtitleFor(mode) {
            if (mode === "express") return root.words.ChargeExpress;
            if (mode === "travel" && limits.standard) return root.words.Standard + " · 100%";
            const pair = Charging.pair(mode, limits, customLow, customHigh);
            return range(pair[0], pair[1]);
        }
        function currentMode() {
            if (limits.mode === "Custom") return titleFor(applied) + "  " + range(limits.start, limits.stop);
            if (applied === "travel") return root.words.Standard;
            if (applied === "express") return "ExpressCharge";
            if (limits.mode === "Adaptive") return root.words.ChargeAdaptive;
            if (["PrimAcUse", "PrimACUse", "Trickle"].includes(limits.mode)) return root.words.ChargeDesk;
            return root.words.BIOSChargeMode;
        }
        function resetValues() {
            // The bridge re-emits the old limits when a write starts. Keep the
            // reviewed preset on screen until firmware verification completes.
            if (root.savingCharge) return;
            choice = applied;
            if (hasSlider) {
                customLow = limits.start;
                customHigh = limits.stop;
                chargeSlider.setValues(customLow, customHigh);
            }
        }
        function choose(id) {
            choice = id;
            const pair = Charging.pair(id, limits, customLow, customHigh);
            if (hasSlider) chargeSlider.setValues(pair[0] > 0 ? pair[0] : customLow, pair[0] > 0 ? pair[1] : customHigh);
        }
        function moved() {
            choice = "custom";
            customLow = low;
            customHigh = high;
        }
        Component.onCompleted: resetValues()
        onLimitsChanged: Qt.callLater(resetValues)
        RowLayout {
            spacing: 12
            Head { text: root.words.ChargingMode }
            Hint {
                Layout.fillWidth: true
                color: editor.limits.status === "failed" ? root.updateWarning : root.muted
                text: root.savingCharge ? root.words.ApplyingChanges :
                      editor.limits.status === "failed" ? root.words.ChargeFailed :
                      root.words.ActiveCharge + " · " + editor.currentMode() +
                      (editor.limits.status === "saved" && !editor.hasChanges ? "   ·   " + root.words.ChargeStatusSaved : "")
            }
            Btn {
                objectName: "applyCharge"
                text: root.words.Apply
                primary: true
                implicitHeight: 32
                enabled: editor.hasChanges
                onClicked: chargeDialog.review(editor.titleFor(editor.choice), editor.target[0], editor.target[1])
            }
        }
        RowLayout {
            spacing: 9
            Repeater {
                model: editor.modes
                delegate: Button {
                    id: preset
                    required property string modelData
                    objectName: "chargePreset_" + modelData
                    readonly property bool picked: editor.choice === modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    implicitHeight: 67
                    padding: 4
                    text: editor.titleFor(modelData)
                    Accessible.name: text + " " + editor.subtitleFor(modelData)
                    Accessible.role: Accessible.RadioButton
                    Accessible.checked: picked
                    onClicked: editor.choose(modelData)
                    background: Rectangle {
                        radius: 12
                        color: preset.picked || preset.down ? root.soft : root.canvasTone
                        border.color: preset.picked || preset.visualFocus ? root.accent :
                                      preset.hovered ? root.muted : "transparent"
                        border.width: preset.visualFocus ? 2 : 1
                        Behavior on color { enabled: root.canAnimate; ColorAnimation { duration: 130 } }
                    }
                    contentItem: Column {
                        spacing: 3
                        topPadding: 7
                        Txt {
                            width: parent.width
                            text: preset.text
                            horizontalAlignment: Text.AlignHCenter
                            font.weight: Font.DemiBold
                            color: preset.picked ? root.accent : root.ink
                        }
                        Hint {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: editor.subtitleFor(preset.modelData)
                            color: preset.picked ? root.accent : root.muted
                        }
                    }
                }
            }
        }
        RowLayout {
            visible: editor.hasSlider
            spacing: 15
            Hint {
                text: root.words.Custom
                color: editor.choice === "custom" ? root.accent : root.muted
                font.weight: Font.DemiBold
            }
            Rectangle {
                implicitWidth: 1
                implicitHeight: 15
                color: root.edge
            }
            Hint {
                id: startLabel
                FontMetrics { id: labelMetrics; font: startLabel.font }
                Layout.preferredWidth: Math.ceil(labelMetrics.advanceWidth(root.words.StartCharge + "  100%"))
                text: root.words.StartCharge + "  " + editor.low + "%"
                font.weight: Font.Medium
                color: editor.usingRange ? root.ink : root.muted
            }
            RangeSlider {
                id: chargeSlider
                objectName: "chargeRange"
                Layout.fillWidth: true
                implicitHeight: 26
                padding: 0
                from: editor.limits.minStart ?? 50
                to: editor.limits.maxStop ?? 100
                stepSize: 1
                snapMode: RangeSlider.SnapAlways
                Accessible.name: root.words.ChargeLimit
                Accessible.description: root.words.ChargeCustomize
                first.onMoved: {
                    first.value = Math.min(first.value, editor.limits.maxStart, second.value - 5);
                    editor.moved();
                }
                second.onMoved: {
                    second.value = Math.max(second.value, editor.limits.minStop, first.value + 5);
                    editor.moved();
                }
                first.handle: ChargeThumb {
                    band: chargeSlider
                    position: chargeSlider.first.visualPosition
                    active: chargeSlider.first.pressed || chargeSlider.first.hovered || activeFocus
                    label: root.words.StartCharge
                }
                second.handle: ChargeThumb {
                    band: chargeSlider
                    position: chargeSlider.second.visualPosition
                    active: chargeSlider.second.pressed || chargeSlider.second.hovered || activeFocus
                    label: root.words.StopCharge
                }
                background: Rectangle {
                    x: 9
                    y: Math.round((chargeSlider.height - height) / 2)
                    width: chargeSlider.width - 18
                    height: 5
                    radius: 3
                    color: root.edge
                    Rectangle {
                        x: chargeSlider.first.visualPosition * parent.width
                        width: (chargeSlider.second.visualPosition - chargeSlider.first.visualPosition) * parent.width
                        height: parent.height
                        radius: 3
                        color: editor.usingRange ? root.accent : root.muted
                    }
                }
            }
            Hint {
                Layout.preferredWidth: Math.ceil(labelMetrics.advanceWidth(root.words.StopCharge + "  100%"))
                horizontalAlignment: Text.AlignRight
                text: root.words.StopCharge + "  " + editor.high + "%"
                font.weight: Font.Medium
                color: editor.usingRange ? root.ink : root.muted
            }
        }
    }
    component BatteryCard: Card {
        objectName: "batteryCard"
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 21
            spacing: 12
            RowLayout {
                spacing: 8
                Glyph { kind: "battery"; size: 22; tint: root.green }
                Head { text: root.words.Battery }
                Space {}
                Btn {
                    objectName: "openBatteryHistory"
                    text: root.words.BatteryHistory
                    link: true
                    suffix: "next"
                    implicitHeight: 30
                    onClicked: historyDialog.open()
                }
            }
            RowLayout {
                spacing: 12
                Txt {
                    text: root.shown(root.battery.percent == null ? null : Math.round(root.battery.percent), "%")
                    font.pixelSize: 41
                    font.weight: Font.DemiBold
                }
                ColumnLayout {
                    spacing: 2
                    Layout.fillWidth: true
                    Hint {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                        text: root.discharging ? root.words.BatteryRuntime : root.batteryState
                    }
                    Txt {
                        objectName: "runtimeValue"
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignRight
                        text: root.discharging ? root.runtimeText : root.shown(root.battery.power_W, " W")
                        font.pixelSize: 18
                        font.weight: Font.DemiBold
                        color: root.green
                        HoverHandler { id: runtimeHover }
                        ToolTip.visible: runtimeHover.hovered && root.discharging
                        ToolTip.text: root.words.RuntimeHint
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 8
                radius: 4
                color: root.edge
                Rectangle {
                    radius: 4
                    color: root.green
                    height: parent.height
                    width: Math.round(parent.width * Math.min(100, Math.max(0, root.battery.percent || 0)) / 100)
                    Behavior on width { enabled: root.canAnimate; NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
                }
            }
            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: 225
                columns: 2
                columnSpacing: 14
                rowSpacing: 6
                Repeater {
                    model: [root.words.BatteryHealth, root.words.Cycles, root.words.FullCharge,
                            root.words.DesignCapacity, root.words.Remaining, root.words.Voltage]
                    delegate: ColumnLayout {
                        required property int index
                        required property string modelData
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 1
                        Layout.minimumHeight: implicitHeight
                        spacing: 2
                        Hint {
                            Layout.fillWidth: true
                            text: modelData
                            Layout.alignment: Qt.AlignBottom
                        }
                        Txt {
                            objectName: "batteryMetric_" + index
                            Layout.fillWidth: true
                            text: [root.shown(root.battery.health_pct, "%"), root.shown(root.battery.cycles, root.words.CyclesSuffix),
                                   root.shown(root.battery.full_Wh, " Wh"), root.shown(root.battery.full_design_Wh, " Wh"),
                                   root.shown(root.battery.now_Wh, " Wh"), root.shown(root.battery.voltage_V, " V")][index]
                            font.pixelSize: 18
                            font.weight: Font.DemiBold
                            color: index === 0 ? root.green : root.ink
                            Layout.alignment: Qt.AlignTop
                            Accessible.name: modelData + " " + text
                        }
                    }
                }
            }
        }
    }
    component PowerCard: Card {
        objectName: "powerCard"
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 21
            spacing: 12
            RowLayout {
                spacing: 8
                Glyph { kind: "power"; size: 20; tint: root.violet }
                Head { Layout.fillWidth: true; text: root.words.PowerTrend }
                Hint {
                    Layout.preferredHeight: 30
                    text: root.adapterWatts ? root.words.Adapter + "  " + root.adapterWatts + " W" :
                          root.d.ac_online ? root.words.PluggedIn : root.discharging ? root.words.OnBattery : ""
                    font.weight: Font.Medium
                }
            }
            Trend {
                id: powerChart
                ViewMotion {
                    id: powerMotion
                    enabled: powerChart.visible && root.canAnimate
                    selection: root.powerIndex
                }
                opacity: powerMotion.progress
                transform: Translate { x: 10 * powerMotion.offset }
                cadence: root.running && root.s.sampled_ms ? 1000 : 2000
                Layout.fillWidth: true
                Layout.fillHeight: true
                axes: true
                samplesLabel: root.words.LastSamples
                nowLabel: root.words.Now
                unit: "W"
                seriesName: "w" + root.powerIndex
                values: root.series(seriesName)
                line: root.violet
                muted: root.muted
                HoverHandler { id: powerInfo }
                ToolTip.visible: powerInfo.hovered
                ToolTip.delay: 700
                ToolTip.text: root.words.PowerHint
            }
            GridLayout {
                Layout.fillWidth: true
                columns: 3
                columnSpacing: 8
                rowSpacing: 8
                Repeater {
                    model: root.powerNames
                    delegate: Button {
                        id: channel
                        required property int index
                        required property string modelData
                        readonly property bool picked: root.powerIndex === index
                        objectName: "powerChannel_" + index
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 55
                        padding: 4
                        text: modelData
                        Accessible.name: text + " " + root.shown(root.powers[index], " W")
                        Accessible.checked: picked
                        onClicked: root.powerIndex = index
                        background: Rectangle {
                            radius: 10
                            color: channel.picked || channel.down ? (root.dark ? "#383150" : "#f0ecff") : root.canvasTone
                            border.color: channel.picked || channel.visualFocus ? root.violet :
                                          channel.hovered ? root.muted : "transparent"
                            border.width: channel.visualFocus ? 2 : 1
                        }
                        contentItem: Column {
                            topPadding: 2
                            spacing: 1
                            Hint {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: channel.text
                                color: channel.picked ? root.violet : root.muted
                            }
                            Txt {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: root.shown(root.powers[channel.index], " W")
                                color: channel.picked ? root.violet : root.ink
                                font.pixelSize: 16
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
            }
        }
    }
    function report() {
        return JSON.stringify({
            system: d,
            session: s,
            nominal: backend.tables,
            trace: backend.trace,
            notice: notice
        }, null, 2);
    }
    Item {
        id: desktop
        opacity: windowMotion.progress
        ViewMotion {
            id: windowMotion
            enabled: root.canAnimate
            selection: 0
        }
        Connections {
            target: root
            function onVisibilityChanged() {
                if (root.canAnimate && (root.visibility === Window.Windowed || root.visibility === Window.Maximized) && desktop.restoring)
                    windowMotion.restart();
                desktop.restoring = !root.visible || root.visibility === Window.Minimized;
            }
        }
        property bool restoring: true
        transformOrigin: Item.TopLeft
        scale: Math.min(1, root.width / 1190, root.height / 790)
        width: root.width / scale
        height: root.height / scale
        Rectangle {
            radius: root.maximized ? 0 : 18
            Rectangle {
                anchors.right: parent.right
                width: 20
                height: parent.height
                color: parent.color
            }
            width: 206
            height: parent.height
            color: root.dark ? "#181e28" : "#eaf0f7"
            Row {
                x: 20
                y: 26
                spacing: 10
                Logo {}
                Head {
                    text: "Dell Control"
                    height: 37
                }
            }
            Repeater {
                model: root.pages
                delegate: Btn {
                    required property int index
                    required property string modelData
                    x: 14
                    y: index === 4 ? desktop.height - 73 : 103 + (index > 4 ? index - 1 : index) * 51
                    width: 178
                    implicitHeight: 43
                    ToolTip.visible: hovered
                    ToolTip.text: modelData + "    Ctrl+" + (index + 1)
                    primary: root.page === index
                    link: !primary
                    background: Rectangle {
                        radius: 9
                        color: parent.primary ? "#006bd6" : parent.hovered ? root.soft : "transparent"
                        border.color: parent.visualFocus ? root.accent : "transparent"
                        Behavior on color {
                            enabled: root.canAnimate
                            ColorAnimation { duration: 125 }
                        }
                    }
                    contentItem: Row {
                        spacing: 10
                        Item {
                            width: 26
                            height: 31
                            property color tone: parent.parent.primary ? "white" : root.muted
                            Behavior on tone {
                                enabled: root.canAnimate
                                ColorAnimation { duration: 125 }
                            }
                            Glyph {
                                anchors.centerIn: parent
                                kind: ["home", "", "temperature", "power", "info", "tune", "cpu"][index]
                                visible: index !== 1
                                tint: parent.tone
                                size: 19
                            }
                            Rotor {
                                anchors.centerIn: parent
                                width: 21
                                height: 21
                                visible: index === 1
                                rpm: 3900
                                maximum: 3900
                                spin: false
                                tint: parent.tone
                            }
                        }
                        Txt {
                            text: modelData
                            height: 31
                            font.weight: Font.Medium
                            color: parent.parent.primary ? "white" : root.ink
                            Behavior on color {
                                enabled: root.canAnimate
                                ColorAnimation { duration: 125 }
                            }
                        }
                    }
                    horizontalPadding: 12
                    onClicked: root.page = index
                }
            }
        }
        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 232
            anchors.rightMargin: 26
            anchors.bottomMargin: 13
            anchors.topMargin: 19
            spacing: 12
            RowLayout {
                Head {
                    text: root.pages[root.page]
                    opacity: pageMotion.progress
                    transform: Translate { y: 6 * pageMotion.offset }
                    font.pixelSize: 25
                }
                Space {}
                Hint {
                    text: root.running ? root.statusText : ""
                    color: root.accent
                }
                Btn {
                    glyph: "reset"
                    text: root.words.RestoreAuto
                    primary: true
                    visible: root.running
                    enabled: !backend.busy
                    onClicked: backend.stop()
                }
                Btn {
                    glyph: "shield"
                    text: root.linuxGuide ? root.words.LinuxHelp : root.words.FullMonitoring
                    visible: root.page === 1 && !root.ready && !root.running && !root.s.restore_failed
                    enabled: !!root.linuxGuide || (root.s.version >= 4 && !!d.module && !backend.busy)
                    primary: true
                    onClicked: root.linuxGuide ? linuxHelp.open() : backend.probe()
                }
                Btn {
                    glyph: "menu"
                    glyphSize: 18
                    horizontalPadding: 0
                    implicitWidth: 42
                    implicitHeight: 38
                    Accessible.name: root.words.Language
                    ToolTip.text: root.words.Language
                    ToolTip.visible: hovered
                    background: Rectangle {
                        color: parent.hovered ? root.soft : root.surface
                        radius: 19
                        border.color: root.edge
                    }
                    onClicked: menu.open()
                    Menu {
                        id: menu
                        transformOrigin: Popup.TopRight
                        enter: PopupEnter {}
                        exit: PopupExit {}
                        x: parent.width - width
                        width: 230
                        padding: 7
                        background: Rectangle {
                            radius: 16
                            color: root.surface
                            border.color: root.edge
                        }
                        MenuItem {
                            enabled: false
                            text: root.words.Language
                            contentItem: Row {
                                spacing: 9
                                Glyph {
                                    kind: "language"
                                    size: 16
                                    tint: root.accent
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Txt {
                                    text: root.words.Language
                                    font.weight: Font.DemiBold
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }
                        }
                        MenuSeparator {}
                        Repeater {
                            model: root.backend.languageNames
                            delegate: MenuItem {
                                id: languageItem
                                required property int index
                                required property string modelData
                                text: index ? modelData : root.words.SystemLanguage
                                indicator: Item {}
                                background: Rectangle {
                                    radius: 8
                                    color: languageItem.checked || languageItem.highlighted ? root.soft : "transparent"
                                }
                                contentItem: Row {
                                    spacing: 10
                                    Glyph {
                                        kind: "check"
                                        size: 14
                                        tint: languageItem.checked ? root.accent : "transparent"
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                    Txt {
                                        text: languageItem.text
                                        color: languageItem.checked ? root.accent : root.ink
                                        font.weight: languageItem.checked ? Font.DemiBold : Font.Normal
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }
                                checkable: true
                                checked: index === root.backend.language
                                onTriggered: root.backend.language = index
                            }
                        }
                        MenuSeparator {}
                        MenuItem {
                            text: root.words.Animations
                            checkable: true
                            checked: saved.animations
                            onTriggered: saved.animations = checked
                        }
                        y: parent.height
                        MenuItem {
                            text: root.words.ReadLevels
                            enabled: root.s.version >= 4 && !!root.d.module && !root.running && !backend.busy
                            onTriggered: backend.probe()
                        }
                        MenuItem {
                            text: root.words.SavePreset
                            enabled: root.ready
                            onTriggered: saveDialog.open()
                        }
                        MenuItem {
                            text: root.words.Plans
                            onTriggered: root.page = 5
                        }
                        MenuItem {
                            objectName: "dbdMenu"
                            visible: !root.windows && !!root.d.dbd?.exclusive
                            height: visible ? implicitHeight : 0
                            text: root.words.DbdTitle
                            onTriggered: dbdDialog.open()
                        }
                        MenuItem {
                            objectName: "linuxInstallMenu"
                            visible: !root.windows
                            height: visible ? implicitHeight : 0
                            text: root.words.LinuxInstall
                            enabled: !!root.d.linux_setup && typeof root.d.module === "boolean"
                            onTriggered: {
                                linuxHelp.full = true;
                                linuxHelp.open();
                            }
                        }
                        MenuItem {
                            text: root.words.Diagnostics
                            onTriggered: root.showDiagnostics()
                        }
                        MenuItem {
                            text: root.words.ExitApp
                            onTriggered: root.exitApp()
                        }
                    }
                }
                Caption {
                    host: root
                }
            }
            StackLayout {
                id: pagesStack
                currentIndex: root.page
                opacity: pageMotion.progress
                transform: Translate { y: 15 * pageMotion.offset }
                ViewMotion {
                    id: pageMotion
                    enabled: root.canAnimate
                    selection: root.page
                    duration: 200
                }
                Layout.fillWidth: true
                Layout.fillHeight: true
                ColumnLayout {
                    spacing: 15
                    Hero {}
                    RowLayout {
                        spacing: 13
                        Repeater {
                            model: 3
                            delegate: Stat {
                                required property int index
                                idx: index
                                Layout.preferredWidth: 1
                                Layout.preferredHeight: 143
                            }
                        }
                    }
                    RowLayout {
                        spacing: 14
                        FanCard {
                            Layout.preferredWidth: 1.14
                            Layout.fillHeight: true
                        }
                        Thermal {
                            Layout.preferredWidth: 1
                            Layout.fillHeight: true
                        }
                    }
                }
                Item {
                    id: fanView
                    property real fold: root.curve ? 0 : 1
                    Behavior on fold {
                        enabled: fanView.visible && root.canAnimate
                        NumberAnimation {
                            duration: 225
                            easing.type: Easing.OutCubic
                        }
                    }
                    RowLayout {
                        visible: fanView.fold > 0
                        enabled: !root.curve
                        opacity: fanView.fold
                        width: parent.width
                        height: 226
                        spacing: 14
                        FanCard {
                            Layout.preferredWidth: 1.14
                            Layout.fillHeight: true
                        }
                        Thermal {
                            Layout.preferredWidth: 1
                            Layout.fillHeight: true
                        }
                    }
                    FanSettings {
                        foldedHeight: Math.round(240 * fanView.fold)
                        y: foldedHeight
                        width: parent.width
                        height: parent.height - foldedHeight
                    }
                }
                ColumnLayout {
                    spacing: 15
                    Card {
                        Layout.preferredHeight: 245
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 20
                            RowLayout {
                                Head {
                                    text: root.sensors[root.sensor] === "temp1" ? root.words.CpuTemperature : root.sensorTitle(root.sensors[root.sensor])
                                }
                                Space {}
                                Txt {
                                    color: root.accent
                                    text: root.words.CurrentValue + root.shown(root.temps[root.sensors[root.sensor]], " °C") + root.words.PeakSensor + root.shown(root.peak, " °C")
                                }
                            }
                            Trend {
                                id: sensorChart
                                ViewMotion {
                                    id: sensorMotion
                                    enabled: sensorChart.visible && root.canAnimate
                                    selection: root.sensor
                                }
                                opacity: sensorMotion.progress
                                transform: Translate { x: 10 * sensorMotion.offset }
                                cadence: root.running && root.s.sampled_ms ? 1000 : 2000
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                axes: true
                                samplesLabel: root.words.LastSamples
                                nowLabel: root.words.Now
                                seriesName: root.sensors[root.sensor] || ""
                                values: root.series(seriesName)
                                line: root.accent
                                muted: root.muted
                            }
                        }
                    }
                    Card {
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 18
                            spacing: 10
                            RowLayout {
                                Head {
                                    text: root.words.TemperatureSensors
                                }
                                Space {}
                                Hint {
                                    text: root.words.SelectSensor
                                }
                            }
                            GridLayout {
                                columns: 2
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                columnSpacing: 12
                                rowSpacing: 7
                                Repeater {
                                    model: root.sensors
                                    delegate: Btn {
                                        required property int index
                                        required property string modelData
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        Layout.fillHeight: true
                                        chosen: root.sensor === index
                                        contentItem: RowLayout {
                                            Txt {
                                                text: root.sensorTitle(modelData)
                                                ToolTip.visible: labelHover.hovered
                                                HoverHandler {
                                                    id: labelHover
                                                }
                                                ToolTip.text: root.d.sensor_labels?.[modelData] || modelData
                                                Layout.fillWidth: true
                                            }
                                            Txt {
                                                text: root.shown(root.temps[modelData], " °C")
                                                color: root.accent
                                                font.weight: Font.DemiBold
                                            }
                                            Trend {
                                                cadence: root.running && root.s.sampled_ms ? 1000 : 2000
                                                Layout.preferredWidth: 115
                                                Layout.fillHeight: true
                                                values: root.series(modelData)
                                                line: root.accent
                                            }
                                        }
                                        onClicked: root.sensor = index
                                    }
                                }
                            }
                        }
                    }
                }
                ColumnLayout {
                    spacing: 14
                    RowLayout {
                        Layout.fillHeight: true
                        spacing: 14
                        BatteryCard {
                            Layout.fillHeight: true
                            Layout.preferredWidth: 405
                        }
                        PowerCard {
                            Layout.fillHeight: true
                            Layout.preferredWidth: 515
                        }
                    }
                    Card {
                        objectName: "chargingCard"
                        Layout.preferredHeight: chargeEditor.active ? (Charging.custom(root.charging) ? 193 : 160) : 108
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 21
                            anchors.rightMargin: 21
                            anchors.topMargin: 17
                            anchors.bottomMargin: 17
                            spacing: 7
                            Loader {
                                id: chargeEditor
                                active: root.online && !root.running && !root.unconfirmed && !!root.charging.mode &&
                                        Charging.options(root.charging).length > 0
                                visible: active
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                sourceComponent: ChargeRange {}
                            }
                            Head { visible: !chargeEditor.active; text: root.words.ChargingMode }
                            Hint {
                                visible: !chargeEditor.active
                                text: root.running || root.unconfirmed ? root.words.ChargeIdle :
                                      root.initializing ? root.words.Sampling :
                                      !root.online ? root.words.Disconnected :
                                      root.readingCharge || !root.charging.status ? root.words.Waiting + "…" :
                                      root.charging.status === "failed" ? root.words.ChargeFailed :
                                      root.words.ChargeUnavailable
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
                ColumnLayout {
                    spacing: 14
                    Hero {}
                    Card {
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 21
                            RowLayout {
                                Head {
                                    text: root.words.WarrantyAndService
                                }
                                Space {}
                                Btn {
                                    text: root.words.Edit
                                    enabled: !backend.syncing
                                    onClicked: {
                                        servicePlan.text = (root.device.plan || saved.plan);
                                        since.text = (root.device.since || saved.since);
                                        until.text = (root.device.until || saved.until);
                                        coverage.open();
                                    }
                                }
                                Btn {
                                    suffix: "external"
                                    text: root.words.OpenDellSupport
                                    onClicked: root.openSupport()
                                }
                                Btn {
                                    text: backend.syncing ? root.words.Syncing : root.words.SyncWithDell
                                    primary: true
                                    enabled: root.modern && !root.running && !backend.busy && !backend.syncing
                                    ToolTip.visible: hovered
                                    ToolTip.text: root.words.SyncPrivacy
                                    onClicked: root.syncWarranty()
                                }
                            }
                            Metric {
                                label: root.words.Device
                                value: root.displayName
                            }
                            Metric {
                                label: root.words.ServicePlan
                                value: (root.device.plan || saved.plan) || root.words.NoRecord
                            }
                            Metric {
                                label: root.words.Coverage
                                value: (root.device.until || saved.until) ? ((root.device.since || saved.since) ? (root.device.since || saved.since) + "   –   " : root.words.Until) + (root.device.until || saved.until) : "—"
                            }
                            Metric {
                                label: root.words.Source
                                value: root.device.plan ? (root.device.source === "Dell Support" ? root.words.DellSupport : root.device.source === "Imported text" ? root.words.ImportedText : root.words.ManuallyVerified) + "  ·  " + root.device.checked : "—"
                            }
                            Rule {}
                            RowLayout {
                                Hint {
                                    text: backend.supportStatus || root.words.SyncPrivacy
                                    Layout.fillWidth: true
                                    wrapMode: Text.Wrap
                                }
                                Btn {
                                    visible: !root.backend.webView2 && root.modern && !root.running
                                    enabled: !backend.syncing && !backend.busy
                                    glyph: "copy"
                                    link: true
                                    text: root.words.ImportBrowser
                                    onClicked: backend.syncDevice("paste")
                                }
                            }
                        }
                    }
                    Card {
                        Layout.preferredHeight: 201
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 20
                            RowLayout {
                                Logo {}
                                Head {
                                    text: root.words.About
                                }
                                Space {}
                                Hint {
                                    text: root.platformName + " " + Qt.application.version +
                                          (updateDialog.info.unsignedBuild ? "  ·  " + root.words.Unsigned : "") +
                                          "    ·    © 2026 Yisheng Liu"
                                }
                            }
                            Rule {}
                            UpdateControls { objectName: "aboutUpdates" }
                            RowLayout {
                                Layout.fillWidth: true
                                Btn {
                                    suffix: "external"
                                    text: root.words.Developer + "    github.com/liuyishengalan"
                                    link: true
                                    onClicked: Qt.openUrlExternally("https://github.com/liuyishengalan")
                                }
                                Space {}
                                OptionCheck {
                                    objectName: "loginOption"
                                    visible: root.windows
                                    enabled: root.windows && !backend.startupBusy && !backend.startupError && !!backend.startupState
                                    checked: root.windows && (backend.startupState === "on" || backend.startupState === "other")
                                    text: root.words.StartInTray
                                    nextCheckState: function() { return checkState; }
                                    onClicked: {
                                        if (checked)
                                            backend.startup("off");
                                        else
                                            startupDialog.open();
                                    }
                                }
                            }
                            Hint {
                                readonly property bool failed: root.windows && !!backend.startupError
                                color: failed ? "#dc6435" : root.muted
                                text: failed ? root.words.StartupFailed :
                                      root.windows && backend.startupState === "other" ? root.words.StartupOther : root.words.Disclaimer
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }
                PlansPage { objectName: "profilesPage" }
                DellPage { objectName: "dellSettingsPage" }
            }
            RowLayout {
                Rectangle {
                    width: 8
                    height: 8
                    radius: 4
                    color: unconfirmed || backend.error || s.error || alertText || root.linuxGuide ? "#dc6435" : online ? root.green : root.muted
                }
                Hint {
                    text: backend.busy ? root.words.Waiting + "…" : root.notice
                    Layout.fillWidth: true
                }
                Btn {
                    objectName: "linuxHelpButton"
                    visible: !!root.linuxGuide
                    text: root.words.LinuxHelp
                    suffix: "next"
                    link: true
                    implicitHeight: 25
                    onClicked: linuxHelp.open()
                }
                Hint {
                    visible: !root.linuxGuide
                    text: root.initializing ? root.words.Sampling : root.online ? root.words.Connected : root.words.Disconnected
                }
            }
        }
    }
    AppDialog {
        id: dbdDialog
        objectName: "dbdDialog"
        anchors.centerIn: parent
        width: Math.min(590, root.width - 48)
        modal: true
        title: root.words.DbdTitle
        header: null
        footer: null
        padding: 22
        background: Rectangle {
            color: root.surface
            border.color: root.edge
            radius: 17
        }
        readonly property var info: root.d.dbd || ({})
        readonly property var boot: root.windows ? ({}) : backend.dbdBoot || ({})
        readonly property var offsets: info.nvpcf || boot.nvpcf || ({})
        readonly property string op: root.windows ? "" : backend.dbdOperation || ""
        readonly property string error: root.windows ? "" : backend.dbdError || ""
        readonly property bool staged: !root.windows && !!backend.dbdStaged
        readonly property string exportState: root.windows ? "" : backend.dbdResult || ""
        readonly property bool working: !!op || exportState === "saving"
        readonly property bool idle: root.online && !!root.s.dbd_export && !root.running && !root.unconfirmed && !backend.busy && !working
        readonly property string target: info.target || ""
        readonly property bool supported: !!target && (!!info.eligible || info.reason === "active")
        readonly property bool hasNvidia: info.has_nvidia === true
        readonly property bool dbdOnly: !hasNvidia || intelSelected
        readonly property var tables: root.s.dbd_tables || boot.verified_tables || ({})
        readonly property bool canExport: supported && !!info.eligible && tables.intel !== false
        readonly property bool canStage: supported && boot.target === target && boot.helper_available !== false && !!boot.available &&
                                         tables.intel !== false && (dbdOnly || (!!boot.nvidia_available && tables.nvidia !== false))
        property bool intelSelected: false
        property bool expanded: false
        function nextBoot() {
            const mode = boot.mode || "";
            if (mode === "stock" || mode === "spent")
                return root.words.DbdStock;
            if (!boot.available || boot.target !== target || !["once", "once-nv", "persistent", "persistent-nv"].includes(mode))
                return op === "status" ? root.words.Waiting : root.words.Unread;
            return target + (mode.endsWith("-nv") ? " + NVIDIA" : "") + "  ·  " +
                   (mode.startsWith("once") ? root.words.DbdOnce : root.words.DbdPersistent);
        }
        function select(mode) {
            backend.selectDbdBoot(mode, dbdOnly, dbdConfirm.checked);
            dbdConfirm.checked = false;
        }
        onAboutToShow: {
            intelSelected = false;
            expanded = false;
            dbdScroll.contentItem.contentY = 0;
            if (!root.windows && info.exclusive)
                backend.selectDbdBoot("status", false, false);
        }
        onClosed: dbdConfirm.checked = false
        onTargetChanged: dbdConfirm.checked = false
        onDbdOnlyChanged: dbdConfirm.checked = false
        onIdleChanged: if (!idle) dbdConfirm.checked = false
        onSupportedChanged: if (!supported) dbdConfirm.checked = false
        contentItem: ScrollView {
            id: dbdScroll
            implicitHeight: Math.min(dbdBody.implicitHeight, root.height - 100)
            contentWidth: availableWidth
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ColumnLayout {
                id: dbdBody
                width: Math.max(0, dbdScroll.availableWidth - (dbdScroll.ScrollBar.vertical.size < 1 ? 12 : 0))
                spacing: 10
                RowLayout {
                    Layout.fillWidth: true
                    Head {
                        Layout.fillWidth: true
                        text: dbdDialog.title
                    }
                    Btn {
                        objectName: "dbdHelp"
                        text: root.words.DbdGuide
                        link: true
                        glyph: "info"
                        onClicked: dbdGuideDialog.open()
                    }
                    Btn {
                        objectName: "dbdClose"
                        glyph: "close"
                        glyphColor: root.muted
                        link: true
                        implicitWidth: 32
                        Accessible.name: root.words.Close
                        ToolTip.visible: hovered
                        ToolTip.text: root.words.Close
                        onClicked: dbdDialog.close()
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: dbdRows.implicitHeight + 28
                    color: root.canvasTone
                    radius: 12
                    ColumnLayout {
                        id: dbdRows
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 10
                        RowLayout {
                            Hint { text: root.words.DbdCurrent }
                            Space {}
                            Txt {
                                visible: dbdDialog.supported
                                text: dbdDialog.info.reason === "active" ? "18 Plus" : root.words.DbdStock
                                font.weight: Font.DemiBold
                            }
                            Txt {
                                objectName: "dbdCurrent"
                                text: /^DBD[0-7]$/.test(dbdDialog.info.current) ? dbdDialog.info.current : "—"
                                color: root.accent
                                font.weight: Font.DemiBold
                            }
                            Hint {
                                objectName: "dbdNvCurrent"
                                visible: !!dbdDialog.boot.nvidia_active || !!dbdDialog.boot.nvidia_requested ||
                                         (dbdDialog.hasNvidia && dbdDialog.info.reason === "active")
                                text: " ·  NVIDIA " + (dbdDialog.boot.nvidia_active ? root.words.DbdNvActive :
                                      dbdDialog.boot.nvidia_requested ? root.words.DbdNvFailed :
                                      dbdDialog.boot.nvidia_active === false ? root.words.DbdStock : "—")
                                color: dbdDialog.boot.nvidia_active ? root.green : root.muted
                            }
                        }
                        Rule {}
                        RowLayout {
                            Hint { text: root.words.DbdNext }
                            Space {}
                            Txt {
                                objectName: "dbdNext"
                                text: dbdDialog.nextBoot()
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Txt {
                        visible: dbdDialog.supported
                        text: root.words.DbdNote
                        font.weight: Font.DemiBold
                    }
                    Hint {
                        objectName: "dbdMapping"
                        visible: dbdDialog.supported
                        text: (dbdDialog.info.stock || "—") + " → " + dbdDialog.target
                    }
                    Space {}
                    Btn {
                        objectName: "dbdDetails"
                        text: dbdDialog.expanded ? root.words.DbdCollapse : root.words.DbdDetails
                        link: true
                        glyph: "levels"
                        implicitHeight: 30
                        onClicked: dbdDialog.expanded = !dbdDialog.expanded
                    }
                }
                Rectangle {
                    objectName: "dbdDiagnostics"
                    visible: dbdDialog.expanded
                    Layout.fillWidth: true
                    implicitHeight: dbdMetrics.implicitHeight + 28
                    color: root.canvasTone
                    radius: 12
                    ColumnLayout {
                        id: dbdMetrics
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 8
                        Txt {
                            text: "MB16250   ·   BIOS " + (dbdDialog.info.bios || "—") +
                                  (dbdDialog.info.gpu ? "   ·   NVIDIA " + dbdDialog.info.gpu : "")
                            font.weight: Font.DemiBold
                        }
                        RowLayout {
                            visible: root.powers[0] != null || (dbdDialog.hasNvidia && root.watts.nvidia != null)
                            Hint {
                                text: root.words.Power + "   ·   " + (root.d.ac_online == null ? root.words.Unread :
                                      root.d.ac_online ? root.words.PluggedIn : root.words.OnBattery)
                            }
                            Space {}
                            Hint {
                                objectName: "dbdPower"
                                text: "CPU  " + root.shown(root.powers[0], " W") +
                                      (dbdDialog.hasNvidia ? "    ·    NVIDIA  " + root.shown(root.watts.nvidia, " W") : "")
                            }
                        }
                        RowLayout {
                            visible: !!dbdDialog.info.limits?.msr_pl1_W || !!dbdDialog.info.limits?.mmio_pl1_W
                            Hint { text: root.modeNames[root.profiles.indexOf(root.d.profile)] || "CPU" }
                            Space {}
                            Hint {
                                text: ["msr", "mmio"].filter(k => dbdDialog.info.limits?.[k + "_pl1_W"])
                                        .map(k => k.toUpperCase() + "  PL1  " + dbdDialog.info.limits[k + "_pl1_W"] + " W").join("    ·    ")
                            }
                        }
                        RowLayout {
                            visible: dbdDialog.hasNvidia && (!!dbdDialog.info.nvidia?.default_W || !!dbdDialog.info.nvidia?.enforced_W)
                            Hint { text: root.words.DbdGpuLimits }
                            Space {}
                            Hint {
                                objectName: "dbdGpuLimits"
                                text: root.words.DbdDefault + "  " + root.shown(dbdDialog.info.nvidia?.default_W, " W") +
                                      "    ·    " + root.words.DbdEnforced + "  " + root.shown(dbdDialog.info.nvidia?.enforced_W, " W")
                            }
                        }
                        RowLayout {
                            visible: dbdDialog.hasNvidia && !!dbdDialog.boot.nvidia_active
                            Hint { text: root.words.DbdLastOffsets }
                            Space {}
                            Hint {
                                objectName: "dbdOffsets"
                                readonly property var v: dbdDialog.offsets
                                color: v.matches_18_plus ? root.green : root.muted
                                function offset(value) {
                                    return (value > 0 ? "+" : "") + value + " W";
                                }
                                text: (v.ctgp_offset_W !== undefined ?
                                      "cTGP  " + offset(v.ctgp_offset_W) + "    ·    TPP  " + offset(v.tpp_offset_W) + "    ·    " : "") +
                                      (v.matches_18_plus ? root.words.DbdMatched : root.words.DbdUnconfirmed)
                            }
                        }
                        RowLayout {
                            visible: !!dbdDialog.boot.thermald || !!dbdDialog.boot["nvidia-powerd"]
                            Repeater {
                                model: dbdDialog.hasNvidia ? ["thermald", "nvidia-powerd"] : ["thermald"]
                                delegate: Hint {
                                    required property string modelData
                                    Layout.fillWidth: true
                                    text: modelData + "   " + (dbdDialog.boot[modelData] === "active" ? root.words.DbdRunning :
                                          dbdDialog.boot[modelData] === "not-found" ? root.words.DbdMissing :
                                          dbdDialog.boot[modelData] === "inactive" ? root.words.DbdStopped : root.words.Unread)
                                    color: dbdDialog.boot[modelData] === "active" ? root.green : root.muted
                                }
                            }
                        }
                    }
                }
                RowLayout {
                    visible: dbdDialog.supported && dbdDialog.hasNvidia
                    spacing: 8
                    Btn {
                        objectName: "dbdCombined"
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Accessible.checked: chosen
                        Accessible.role: Accessible.RadioButton
                        text: "Intel + NVIDIA"
                        glyph: "gpu"
                        chosen: !dbdDialog.dbdOnly
                        enabled: !dbdDialog.working
                        onClicked: dbdDialog.intelSelected = false
                    }
                    Btn {
                        objectName: "dbdOnly"
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Accessible.checked: chosen
                        Accessible.role: Accessible.RadioButton
                        text: root.words.DbdOnly
                        glyph: "cpu"
                        chosen: dbdDialog.dbdOnly
                        enabled: !dbdDialog.working
                        onClicked: dbdDialog.intelSelected = true
                    }
                }
                Hint {
                    visible: !!text
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: dbdDialog.info.reason === "locked" ? root.words.DbdLocked :
                          !dbdDialog.supported ? root.words.DbdUnsupported :
                          dbdDialog.dbdOnly ? (dbdDialog.hasNvidia ? root.words.DbdLimits : root.words.DbdUma) : ""
                }
                RowLayout {
                    visible: dbdDialog.supported
                    Layout.fillWidth: true
                    spacing: 8
                    Glyph {
                        kind: "shield"
                        size: 16
                        tint: root.muted
                        Layout.alignment: Qt.AlignTop
                        Layout.topMargin: 2
                    }
                    Hint {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: root.words.DbdRisk
                    }
                }
                Hint {
                    Layout.fillWidth: true
                    objectName: "dbdStatus"
                    visible: !!text
                    wrapMode: Text.Wrap
                    color: !dbdDialog.error && (dbdDialog.staged || dbdDialog.exportState === "saved") ? root.green : root.muted
                    text: dbdDialog.working ? root.words.Waiting :
                          dbdDialog.error || (dbdDialog.staged ? root.words.DbdStaged :
                          dbdDialog.exportState === "saved" ? root.words.DbdSaved :
                          dbdDialog.exportState === "failed" ? root.words.DbdFailed :
                          !dbdDialog.supported ? "" :
                          root.online && !root.s.dbd_export ? root.words.DbdUpdate :
                          !dbdDialog.idle ? root.words.DbdIdle :
                          dbdDialog.tables.intel === false ? root.words.DbdIntelMismatch :
                          !dbdDialog.dbdOnly && dbdDialog.tables.nvidia === false ? root.words.DbdNvMismatch :
                          !dbdDialog.boot.available ? dbdDialog.boot.detail || root.words.Unread :
                          dbdDialog.boot.target !== dbdDialog.target ? root.words.DbdUpdate :
                          dbdDialog.boot.helper_available === false ? root.words.DbdInstallHelper :
                          !dbdDialog.dbdOnly && !dbdDialog.boot.nvidia_available ? root.words.DbdInstallNv : "")
                }
                RowLayout {
                    visible: dbdDialog.supported || !!dbdDialog.boot.managed
                    OptionCheck {
                        id: dbdConfirm
                        objectName: "dbdConfirm"
                        text: root.words.DbdConfirm
                        visible: dbdDialog.supported
                        enabled: dbdDialog.idle && dbdDialog.supported && (dbdDialog.canStage || dbdDialog.canExport)
                    }
                    Space {}
                    Btn {
                        objectName: "dbdExport"
                        link: true
                        text: root.words.DbdExport + " " + dbdDialog.target
                        visible: dbdDialog.supported && !!dbdDialog.info.eligible
                        enabled: visible && dbdDialog.canExport && dbdConfirm.checked && dbdConfirm.enabled
                        onClicked: {
                            dbdConfirm.checked = false;
                            backend.exportDbd();
                        }
                    }
                    Btn {
                        objectName: "dbdReboot"
                        text: root.words.DbdReboot
                        visible: dbdDialog.staged
                        enabled: dbdDialog.idle
                        glyph: "reset"
                        onClicked: dbdRebootDialog.open()
                    }
                }
                Rule { visible: dbdDialog.supported || !!dbdDialog.boot.managed }
                RowLayout {
                    visible: dbdDialog.supported || !!dbdDialog.boot.managed
                    spacing: 8
                    Btn {
                        objectName: "dbdRestore"
                        text: root.words.DbdRestore
                        visible: !!dbdDialog.boot.managed
                        glyph: "reset"
                        enabled: !!dbdDialog.boot.managed && !backend.busy && !dbdDialog.working
                        onClicked: dbdDialog.select("stock")
                    }
                    Space {}
                    Btn {
                        objectName: "dbdPersistent"
                        visible: dbdDialog.supported
                        text: root.words.DbdPersistent
                        enabled: dbdDialog.canStage && dbdConfirm.enabled && dbdConfirm.checked
                        onClicked: dbdDialog.select("persistent")
                    }
                    Btn {
                        objectName: "dbdOnce"
                        visible: dbdDialog.supported
                        text: root.words.DbdOnce
                        primary: true
                        enabled: dbdDialog.canStage && dbdConfirm.enabled && dbdConfirm.checked
                        onClicked: dbdDialog.select("once")
                    }
                }
            }
        }
    }
    AppDialog {
        id: dbdRebootDialog
        objectName: "dbdRebootDialog"
        anchors.centerIn: parent
        width: Math.min(480, root.width - 48)
        title: root.words.DbdReboot
        modal: true
        standardButtons: Dialog.Ok | Dialog.Cancel
        acceptLabel: root.words.DbdReboot
        contentItem: Txt {
            text: root.words.DbdRebootConfirm
            wrapMode: Text.Wrap
        }
        onAccepted: if (dbdDialog.staged && dbdDialog.idle) backend.rebootAfterDbd()
    }
    AppDialog {
        id: dbdGuideDialog
        objectName: "dbdGuideDialog"
        title: root.words.DbdGuide
        anchors.centerIn: parent
        width: Math.min(810, root.width - 48)
        height: Math.min(640, root.height - 48)
        modal: true
        standardButtons: Dialog.Close
        contentItem: ScrollView {
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            TextArea {
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.MarkdownText
                text: dbdGuideDialog.visible && !root.windows ? backend.dbdGuide() : ""
                color: root.ink
                font.pixelSize: 14
                onLinkActivated: link => Qt.openUrlExternally(link)
            }
        }
    }
    AppDialog {
        id: linuxHelp
        objectName: "linuxHelp"
        anchors.centerIn: parent
        width: Math.min(840, root.width - 48)
        modal: true
        title: full ? root.words.LinuxInstall : root.words.LinuxHelp
        standardButtons: Dialog.Close
        property string copied: ""
        property bool full: false
        property string selected: ""
        readonly property var targets: ["arch", "deb13", "ubuntu26.04", "fc44", "source"]
        readonly property var labels: ["Arch Linux", "Debian 13", "Ubuntu 26.04", "Fedora 44", root.words.LinuxSource]
        readonly property string target: selected || root.d.linux_setup?.target || "source"
        readonly property var guide: root.windows ? null :
            LinuxSetup.guide(root.d, root.s, Qt.application.version, root.unconfirmed, selected, full)
        readonly property var steps: guide?.steps || []
        onTargetChanged: {
            copied = "";
            stepScroll.contentItem.contentY = 0;
        }
        onClosed: {
            copied = "";
            selected = "";
            full = false;
        }
        Timer {
            id: copiedTimer
            interval: 1800
            onTriggered: linuxHelp.copied = ""
        }
        contentItem: ColumnLayout {
            spacing: 10
            RowLayout {
                Head {
                    Layout.fillWidth: true
                    text: linuxHelp.full ? linuxHelp.labels[linuxHelp.targets.indexOf(linuxHelp.target)] + "  ·  " + (root.d.linux_setup?.cpu || "") :
                          linuxHelp.guide ? root.words[linuxHelp.guide.issue] :
                          root.d.module && root.online ? root.words.Connected : root.words.Disconnected
                    color: linuxHelp.guide || !root.d.module || !root.online ? root.ink : root.green
                }
                Btn {
                    visible: !!linuxHelp.guide?.showInstall
                    suffix: "external"
                    objectName: "linuxSetupLink"
                    text: linuxHelp.guide?.packaged ? "GitHub Releases" : "Linux README"
                    link: true
                    onClicked: Qt.openUrlExternally("https://github.com/liuyishengalan/Neo-Dell-Control/" +
                               (linuxHelp.guide.packaged ? "releases/tag/" : "blob/") + Qt.application.version +
                               (linuxHelp.guide.packaged ? "" : "/linux/README.md"))
                }
            }
            Rectangle {
                id: distroTabs
                visible: !!linuxHelp.guide?.showInstall
                Layout.fillWidth: true
                implicitHeight: 40
                radius: 11
                color: root.canvasTone
                readonly property int current: linuxHelp.targets.indexOf(linuxHelp.target)
                Rectangle {
                    width: (parent.width - 6) / linuxHelp.targets.length
                    height: parent.height - 6
                    x: 3 + width * distroTabs.current
                    y: 3
                    radius: 8
                    color: "#006bd6"
                    Behavior on x {
                        enabled: linuxHelp.opened && root.canAnimate
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                }
                Row {
                    anchors.fill: parent
                    anchors.margins: 3
                    Repeater {
                        model: linuxHelp.targets
                        delegate: Button {
                            required property int index
                            required property string modelData
                            objectName: "linuxTab_" + modelData
                            width: parent.width / linuxHelp.targets.length
                            height: parent.height
                            text: linuxHelp.labels[index]
                            checked: index === distroTabs.current
                            Accessible.role: Accessible.PageTab
                            Accessible.checked: checked
                            background: Rectangle {
                                color: parent.hovered && !parent.checked ? root.soft : "transparent"
                                border.color: parent.visualFocus ? root.accent : "transparent"
                                radius: 8
                            }
                            contentItem: Txt {
                                text: parent.text
                                color: parent.checked ? "white" : root.ink
                                font.weight: Font.DemiBold
                                horizontalAlignment: Text.AlignHCenter
                            }
                            onClicked: linuxHelp.selected = modelData
                        }
                    }
                }
            }
            Hint {
                Layout.fillWidth: true
                visible: !!linuxHelp.guide
                text: linuxHelp.guide?.locked ? root.words.LinuxRecovery :
                      linuxHelp.guide?.showInstall ? (linuxHelp.guide.packaged ? root.words.PackageSetup : root.words.SourceSetup) :
                      root.words.LinuxRetry
                wrapMode: Text.Wrap
            }
            ScrollView {
                id: stepScroll
                Layout.fillWidth: true
                implicitHeight: Math.min(stepList.implicitHeight, root.height - 340)
                contentWidth: availableWidth
                clip: true
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ColumnLayout {
                    id: stepList
                    width: Math.max(0, stepScroll.availableWidth - stepScroll.ScrollBar.vertical.width)
                    spacing: 8
                    Repeater {
                        model: linuxHelp.steps.length
                        delegate: Rectangle {
                            id: step
                            required property int index
                            readonly property var entry: linuxHelp.steps[index]
                            Layout.fillWidth: true
                            implicitHeight: stepRow.implicitHeight + 18
                            radius: 10
                            color: root.canvasTone
                            RowLayout {
                                id: stepRow
                                anchors.fill: parent
                                anchors.margins: 9
                                spacing: 10
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 5
                                    spacing: 4
                                    Txt {
                                        Layout.fillWidth: true
                                        text: step.entry ? root.words[step.entry.label] : ""
                                        font.weight: Font.DemiBold
                                        wrapMode: Text.Wrap
                                    }
                                    TextEdit {
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        readOnly: true
                                        selectByMouse: true
                                        wrapMode: TextEdit.Wrap
                                        textFormat: TextEdit.PlainText
                                        font.family: "monospace"
                                        font.pixelSize: 13
                                        text: step.entry?.command || ""
                                        color: root.muted
                                    }
                                }
                                Btn {
                                    objectName: "copyLinux" + step.index
                                    readonly property bool done: !!step.entry && linuxHelp.copied === step.entry.command
                                    glyph: done ? "check" : "copy"
                                    text: done ? root.words.CommandCopied : root.words.CopyCommand
                                    chosen: done
                                    onClicked: {
                                        if (!step.entry) return;
                                        root.backend.copy(step.entry.command);
                                        linuxHelp.copied = step.entry.command;
                                        copiedTimer.restart();
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Hint {
                visible: !!linuxHelp.guide
                Layout.fillWidth: true
                text: root.words.TerminalHint
                wrapMode: Text.Wrap
            }
        }
    }
    AppDialog {
        id: saveDialog
        objectName: "saveDialog"
        anchors.centerIn: parent
        modal: true
        width: 444
        title: root.words.SavePreset
        standardButtons: Dialog.Ok | Dialog.Cancel
        acceptLabel: root.words.Save
        readonly property string label: planInput.text.trim()
        readonly property bool valid: root.ready && !!label && !root.compatible.some(p => p.name === label)
            && Object.keys(root.draft).length > 0
        onOpened: {
            planInput.clear();
            saveMode.currentIndex = Math.max(0, saveMode.options.indexOf(root.d.profile) + 1);
            planInput.forceActiveFocus();
        }
        Binding {
            target: saveDialog.standardButton(Dialog.Ok)
            property: "enabled"
            value: saveDialog.valid
            when: saveDialog.visible
        }
        contentItem: ColumnLayout {
            spacing: 12
            TextField {
                id: planInput
                objectName: "planInput"
                Layout.fillWidth: true
                maximumLength: 24
                placeholderText: root.words.PlanName
                selectByMouse: true
                validator: RegularExpressionValidator { regularExpression: /[^&\x00-\x1F]*/ }
            }
            RowLayout {
                Txt { text: root.words.ThermalMode }
                Space {}
                Choice {
                    id: saveMode
                    readonly property var options: root.profiles.filter(m => (root.d.profiles || []).includes(m))
                    model: [root.words.Unchanged].concat(options.map(m => root.modeNames[root.profiles.indexOf(m)]))
                }
            }
            Hint {
                text: saveDialog.label && !saveDialog.valid ? root.words.PlanUnavailable : root.words.SaveHint
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }
        }
        onAccepted: if (valid) root.saveNamed(label, saveMode.options[saveMode.currentIndex - 1] || "")
    }
    AppDialog {
        id: removeDialog
        property var item
        title: root.words.Delete
        anchors.centerIn: parent
        modal: true
        width: 360
        standardButtons: Dialog.Ok | Dialog.Cancel
        contentItem: Txt { textFormat: Text.PlainText; text: removeDialog.item?.name || "" }
        onAccepted: root.forget(item)
    }
    AppDialog {
        id: autoDialog
        anchors.centerIn: parent
        modal: true
        width: 480
        title: root.words.PowerSwitch
        standardButtons: Dialog.Ok | Dialog.Cancel
        contentItem: Txt {
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: root.words.PluggedIn + "   " + (saved.acPlan || root.words.Unchanged) + "
" +
                  root.words.OnBattery + "   " + (saved.dcPlan || root.words.Unchanged) + "

" +
                  root.words.AutoConfirm
        }
        onAccepted: saved.automatic = root.ready && saved.autoLayout === root.layoutKey
    }
    AppDialog {
        id: historyDialog
        objectName: "batteryHistoryDialog"
        anchors.centerIn: parent
        modal: true
        padding: 24
        width: Math.min(580, root.width - 48)
        property int days: 90
        readonly property var records: {
            const all = root.healthHistory;
            if (!all.length) return [];
            const cutoff = Date.parse(all[all.length - 1].date + "T00:00:00Z") - (days - 1) * 86400000;
            return all.filter(row => Date.parse(row.date + "T00:00:00Z") >= cutoff);
        }
        readonly property real delta: records.length ? records[records.length - 1].wh - records[0].wh : 0
        background: Rectangle {
            radius: 18
            color: root.surface
            border.color: root.edge
        }
        onOpened: capacityGraph.selected = -1
        contentItem: ColumnLayout {
            spacing: 16
            RowLayout {
                spacing: 8
                Glyph { kind: "battery"; size: 22; tint: root.green }
                Head { text: root.words.BatteryHistory; Layout.fillWidth: true }
                Repeater {
                    model: [30, 90, 365]
                    delegate: Btn {
                        required property int modelData
                        objectName: "historyDays" + modelData
                        text: root.words.HistoryPeriod.replace("{0}", modelData)
                        chosen: historyDialog.days === modelData
                        horizontalPadding: 10
                        implicitHeight: 31
                        onClicked: historyDialog.days = modelData
                    }
                }
            }
            Rule {}
            RowLayout {
                visible: historyDialog.records.length > 0
                ColumnLayout {
                    spacing: 3
                    Hint { text: root.words.FullCharge + "  ·  " + (capacityGraph.point.date || "") }
                    Txt {
                        objectName: "historyCapacity"
                        text: root.shown(capacityGraph.point.wh, " Wh")
                        font.pixelSize: 25
                        font.weight: Font.DemiBold
                        color: root.green
                    }
                }
                Space {}
                ColumnLayout {
                    spacing: 3
                    Hint { text: root.words.CapacityChange }
                    Txt {
                        Layout.alignment: Qt.AlignRight
                        objectName: "historyDelta"
                        text: historyDialog.records.length < 2 ? "—" :
                            (historyDialog.delta > 0 ? "+" : "") + historyDialog.delta.toFixed(2) + " Wh"
                        font.pixelSize: 21
                        font.weight: Font.DemiBold
                    }
                }
            }
            BatteryTrend {
                id: capacityGraph
                objectName: "batteryTrend"
                visible: count > 1
                entries: historyDialog.records
                Layout.fillWidth: true
                Layout.preferredHeight: 195
                line: root.green
                muted: root.muted
                grid: root.edge
                surface: root.surface
            }
            Rectangle {
                visible: historyDialog.records.length < 2
                Layout.fillWidth: true
                implicitHeight: 92
                radius: 12
                color: root.canvasTone
                Hint {
                    anchors.fill: parent
                    anchors.margins: 14
                    text: historyDialog.records.length ? root.words.FirstHealthEntry : root.words.BatteryUnavailable
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                }
            }
            RowLayout {
                spacing: 16
                Hint {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: root.words.HealthRecorded
                }
                Btn { text: root.words.Close; onClicked: historyDialog.close() }
            }
        }
    }
    AppDialog {
        id: chargeDialog
        objectName: "chargeDialog"
        property int low: 0
        property int high: 0
        property string presetName: ""
        readonly property bool valid: root.online && !root.running && !root.unconfirmed && !backend.busy &&
                                      !root.readingCharge && !root.savingCharge && !root.settingsBusy && !!root.charging.mode &&
                                      Charging.changed(root.charging, [low, high])
        function review(name, start, stop) {
            presetName = name;
            low = start;
            high = stop;
            open();
        }
        anchors.centerIn: parent
        modal: true
        width: 450
        padding: 22
        background: Rectangle { radius: 18; color: root.surface; border.color: root.edge }
        contentItem: ColumnLayout {
            spacing: 16
            RowLayout {
                spacing: 9
                Glyph { kind: "battery"; size: 22; tint: root.green }
                Head { Layout.fillWidth: true; text: root.words.ChargingMode + "  ·  " + chargeDialog.presetName }
            }
            Txt {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                text: (chargeDialog.high === -2 ? root.words.ExpressReview :
                       chargeDialog.high === 0 ? root.words.StandardReview :
                       root.words.ChargeRangeHint.replace("{0}", chargeDialog.low)
                           .replace("{1}", chargeDialog.high)) + root.words.ConfirmBiosSave
            }
            RowLayout {
                spacing: 9
                Space {}
                Btn { text: root.words.Cancel; onClicked: chargeDialog.reject() }
                Btn {
                    objectName: "confirmCharge"
                    text: root.words.ConfirmAction
                    primary: true
                    enabled: chargeDialog.valid
                    onClicked: chargeDialog.accept()
                }
            }
        }
        onAccepted: if (valid) backend.chargeLimit(low, high)
    }
    AppDialog {
        id: routes
        objectName: "videoRoutes"
        modal: true
        anchors.centerIn: parent
        width: Math.min(604, root.width - 48)
        padding: 22
        readonly property bool allowed: root.online && root.backend.powerConsent
        readonly property bool known: hybrid && Dell.isMB16250(root.d.model)
        readonly property bool hybrid: !!(root.entries.graphics || root.entries.switchable)
        readonly property bool external: Dell.available("direct", root.entries)
        readonly property string mode: allowed ? Dell.routing(root.entries, root.words, root.d.model) : ""
        onAllowedChanged: if (!allowed) close()
        background: Rectangle { radius: 18; color: root.surface; border.color: root.edge }
        contentItem: ColumnLayout {
            spacing: 14
            RowLayout {
                spacing: 10
                Glyph { kind: "gpu"; tint: root.accent; size: 21 }
                Head { text: root.words.DisplayRouting; Layout.fillWidth: true }
                Hint { visible: routes.known; text: "MB16250" }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: currentRoute.implicitHeight + 24
                radius: 10
                color: root.soft
                Txt {
                    id: currentRoute
                    objectName: "currentRoute"
                    anchors.verticalCenter: parent.verticalCenter
                    x: 14
                    width: parent.width - 28
                    text: root.words.VideoConfigured.replace("{0}", routes.mode)
                    color: root.accent
                    font.weight: Font.DemiBold
                    wrapMode: Text.Wrap
                }
            }
            Repeater {
                model: !routes.allowed ? [] : [
                    {show: routes.hybrid, name: root.words.HybridVideo,
                     detail: routes.known ? root.words.RouteHybridPro : root.words.RouteHybrid},
                    {show: routes.external || routes.known, name: routes.hybrid ? root.words.HybridDirect : root.words.ExternalDirect,
                     detail: routes.known ? root.words.RouteDirectPro : root.words.RouteDirect},
                    {show: routes.hybrid, name: routes.known ? root.words.MultiVideo : root.words.HybridOff,
                     detail: routes.known ? root.words.RouteMultiPro : root.words.RouteNonHybrid}
                ].filter(row => row.show)
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 4
                    Txt {
                        text: modelData.name
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                    }
                    Hint {
                        text: modelData.detail
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        lineHeight: 1.1
                    }
                }
            }
            Rule {}
            Hint {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: routes.known ? root.words.RouteFixedPro : root.words.RouteModel
            }
            RowLayout {
                Btn {
                    visible: routes.known
                    link: true
                    text: root.words.DellReleasePage
                    suffix: "external"
                    onClicked: Qt.openUrlExternally("https://www.dell.com/support/manuals/en-bo/dell-pro-max-mb16250-laptop/dell-pro-max-16-plus-mb16250-edg/external-display-connection-mode?guid=guid-344c59dd-2d9c-4d7c-89bd-11fb2b02b2ad&lang=en-us")
                }
                Space {}
                Btn { text: root.words.Close; onClicked: routes.close() }
            }
        }
    }
    AppDialog {
        id: biosDialog
        objectName: "biosReview"
        modal: true
        anchors.centerIn: parent
        width: Math.min(486, root.width - 44)
        padding: 23
        background: Rectangle { radius: 18; color: root.surface; border.color: root.edge }
        property string name: ""
        property string expected: ""
        property string choice: ""
        readonly property var spec: root.entries[name] || ({})
        readonly property bool limit: name === "pl1" || name === "pl2"
        readonly property bool graphics: ["graphics", "switchable", "direct", "dock", "optimus"].includes(name)
        readonly property bool needsConsent: Dell.hardware.includes(name)
        readonly property bool accessible: !needsConsent || (root.online && root.backend.powerConsent)
        onAccessibleChanged: if (!accessible && visible) reject()
        readonly property var bounds: limit ? Dell.range(root.entries, name) : []
        readonly property string nextValue: limit ? Dell.rawWatts(wattInput.text, root.entries, name) : choice
        readonly property bool valid: root.canEditBios && Dell.canReview(name, root.backend.powerConsent, root.entries) &&
                                      spec.current === expected && !spec.locked &&
                                      !!nextValue && nextValue !== expected &&
                                      (limit || !!spec.options?.includes(nextValue))
        function review(key, value) {
            if (!Dell.canReview(key, root.backend.powerConsent, root.entries) ||
                !root.canEditBios || root.entries[key].locked) return;
            name = key;
            expected = String(spec.current);
            choice = value;
            wattInput.text = limit ? Dell.watts(expected, spec) : "";
            open();
        }
        onOpened: if (limit) {
            wattInput.forceActiveFocus();
            wattInput.selectAll();
        }
        onAccepted: if (valid) root.backend.configureDell(name, nextValue, expected)
        contentItem: ColumnLayout {
            spacing: 16
            RowLayout {
                spacing: 10
                Glyph { kind: biosDialog.graphics ? "gpu" : biosDialog.limit ? "cpu" : "shield"; tint: root.accent; size: 22 }
                Head {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: Dell.title(biosDialog.name, root.words)
                }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 58
                radius: 10
                color: root.canvasTone
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 13
                    Txt {
                        text: biosDialog.limit ? Dell.watts(biosDialog.expected, biosDialog.spec) + " W" :
                            Dell.display(biosDialog.name, biosDialog.expected, root.words, root.d.model)
                        color: root.muted
                        Layout.fillWidth: true
                    }
                    Glyph { kind: "next"; tint: root.muted; size: 15 }
                    Txt {
                        visible: !biosDialog.limit
                        text: Dell.display(biosDialog.name, biosDialog.choice, root.words, root.d.model)
                        color: root.accent
                        font.weight: Font.DemiBold
                        horizontalAlignment: Text.AlignRight
                        Layout.fillWidth: true
                    }
                    TextField {
                        id: wattInput
                        objectName: "wattInput"
                        visible: biosDialog.limit
                        Accessible.name: Dell.title(biosDialog.name, root.words)
                        Layout.preferredWidth: 115
                        implicitHeight: 35
                        color: root.ink
                        font.pixelSize: 15
                        inputMethodHints: Qt.ImhFormattedNumbersOnly
                        maximumLength: 11
                        selectByMouse: true
                        horizontalAlignment: Text.AlignRight
                        background: Rectangle {
                            color: root.surface
                            radius: 8
                            border.color: !biosDialog.nextValue ? root.updateWarning : root.accent
                        }
                    }
                    Txt { text: "W"; visible: biosDialog.limit }
                }
            }
            Hint {
                Layout.fillWidth: true
                visible: biosDialog.limit
                wrapMode: Text.Wrap
                text: biosDialog.bounds.length ? root.words.PowerBounds
                    .replace("{0}", Dell.watts(biosDialog.bounds[0], biosDialog.spec))
                    .replace("{1}", Dell.watts(biosDialog.bounds[1], biosDialog.spec))
                    .replace("{2}", Dell.watts(biosDialog.spec.step, biosDialog.spec)) : ""
            }
            Txt {
                objectName: "displayChange"
                Layout.fillWidth: true
                visible: text.length > 0
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                lineHeight: 1.15
                color: root.accent
                text: biosDialog.graphics && biosDialog.accessible ?
                      Dell.displayChange(biosDialog.name, biosDialog.choice, root.entries, root.words, root.d.model) : ""
            }
            Txt {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                lineHeight: 1.15
                text: biosDialog.limit ? (root.windows ? root.words.PowerBiosReview : root.words.PowerRuntimeReview) :
                      biosDialog.name === "direct" ? root.words.DirectReview :
                      biosDialog.name === "dock" ? root.words.DockReview :
                      biosDialog.name === "optimus" ? root.words.OptimusReview :
                      biosDialog.graphics ? root.words.GraphicsReview :
                      biosDialog.name === "lid" ? root.words.LidReview :
                      biosDialog.name === "usb" ? root.words.PowerShareReview : root.words.SaveDellSetting
            }
            RowLayout {
                spacing: 9
                Space {}
                Btn { text: root.words.Cancel; onClicked: biosDialog.reject() }
                Btn {
                    objectName: "applyBios"
                    text: root.words.Apply
                    primary: true
                    enabled: biosDialog.valid
                    onClicked: biosDialog.accept()
                }
            }
        }
    }
    AppDialog {
        id: driverList
        objectName: "driverList"
        modal: true
        anchors.centerIn: parent
        width: Math.min(685, root.width - 50)
        padding: 23
        property int number: 0
        readonly property var entries: root.backend.dellUpdates?.drivers || []
        readonly property int pages: Math.ceil(entries.length / 5)
        background: Rectangle { radius: 18; color: root.surface; border.color: root.edge }
        contentItem: ColumnLayout {
            spacing: 14
            RowLayout {
                spacing: 10
                Glyph { kind: "cpu"; tint: root.accent; size: 20 }
                Head { text: root.words.DellDrivers; Layout.fillWidth: true }
                Hint { text: root.backend.dellUpdates?.source || "" }
            }
            Hint {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: root.windows ? root.words.DriverHint : root.words.LinuxDriverHint
            }
            Repeater {
                model: driverList.entries.slice(driverList.number * 5, driverList.number * 5 + 5)
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 5
                    Rule { Layout.bottomMargin: 6 }
                    RowLayout {
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Txt {
                                text: modelData.name || ""
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                font.weight: Font.DemiBold
                            }
                            Hint {
                                Layout.fillWidth: true
                                text: (modelData.current ? modelData.current + "   →   " : "") + modelData.latest
                            }
                        }
                        Btn {
                            visible: !!Dell.driverLink(modelData.release)
                            text: root.words.DellReleasePage
                            suffix: "external"
                            link: true
                            onClicked: Qt.openUrlExternally(Dell.driverLink(modelData.release))
                        }
                    }
                }
            }
            RowLayout {
                Btn {
                    objectName: "driverPrev"
                    visible: driverList.pages > 1
                    enabled: driverList.number > 0
                    glyph: "previous"
                    Accessible.name: root.words.DellPrevious
                    onClicked: --driverList.number
                }
                Hint {
                    visible: driverList.pages > 1
                    text: (driverList.number + 1) + " / " + driverList.pages
                }
                Btn {
                    objectName: "driverNext"
                    visible: driverList.pages > 1
                    enabled: driverList.number + 1 < driverList.pages
                    glyph: "next"
                    Accessible.name: root.words.DellNext
                    onClicked: ++driverList.number
                }
                Space {}
                Btn { text: root.words.Close; onClicked: driverList.close() }
            }
        }
    }
    AppDialog {
        id: armNotice
        objectName: "armNotice"
        title: root.words.ArmBetaTitle
        modal: true
        anchors.centerIn: parent
        width: Math.min(460, root.width - 48)
        standardButtons: Dialog.Ok
        acceptLabel: root.words.ArmBetaAccept
        contentItem: Txt {
            text: root.words.ArmBetaMessage
            wrapMode: Text.Wrap
            elide: Text.ElideNone
        }
        // Defer a tray launch until the first real window presentation.
        property bool shown: false
        function present() {
            if (!shown && root.armBeta && root.visible && root.visibility !== Window.Minimized) {
                shown = true;
                open();
            }
        }
        Component.onCompleted: Qt.callLater(present)
        Connections {
            target: root
            function onVisibilityChanged() { Qt.callLater(armNotice.present); }
        }
    }
    component UpdatePanel: AppDialog {
        id: panel
        modal: true
        anchors.centerIn: parent
        padding: 22
        topPadding: 10
        spacing: 0
        background: Rectangle {
            radius: 18
            color: root.surface
            border.color: root.edge
        }
        header: Item {
            implicitHeight: 60
            RowLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: panel.padding
                anchors.rightMargin: panel.padding
                spacing: 12
                Rotor {
                    implicitWidth: 36
                    implicitHeight: 36
                    tint: root.accent
                    spin: false
                }
                Head {
                    Layout.fillWidth: true
                    text: panel.title
                    font.pixelSize: 20
                }
            }
        }
    }
    UpdatePanel {
        id: updateDialog
        objectName: "updateDialog"
        readonly property var info: root.backend.updateInfo || ({})
        readonly property string phase: info.phase || ""
        readonly property bool downloading: phase === "downloading"
        readonly property bool verifying: phase === "verifying"
        readonly property bool verified: ["ready", "blocked", "installFailed"].includes(phase)
        readonly property bool locked: phase === "restoring" || phase === "installing" || phase === "recovering"
        readonly property bool blocked: !root.online || root.unconfirmed || root.backend.busy ||
                                        root.readingCharge || root.settingsBusy || root.backend.syncing || root.quitting
        function openRelease() {
            Qt.openUrlExternally("https://github.com/liuyishengalan/Neo-Dell-Control/releases/tag/" + root.backend.releaseStatus);
        }
        title: root.words.NewRelease + "  " + root.backend.releaseStatus
        width: Math.min(570, root.width - 48)
        onAboutToShow: notesView.contentY = 0
        closePolicy: locked ? Popup.NoAutoClose : Popup.CloseOnEscape
        contentItem: ColumnLayout {
            spacing: 10
            RowLayout {
                Head { text: root.words.ReleaseNotes; font.pixelSize: 15 }
                Space {}
                Btn {
                    objectName: "skipRelease"
                    link: true
                    enabled: !updateDialog.locked && !updateDialog.downloading && !updateDialog.verifying
                    text: updateDialog.info.skipped ? root.words.UndoSkip : root.words.SkipRelease
                    onClicked: {
                        const skip = !updateDialog.info.skipped;
                        root.backend.skipRelease(skip);
                        if (skip)
                            updateDialog.close();
                    }
                }
            }
            Rectangle {
                color: root.canvasTone
                radius: 12
                border.color: notesView.activeFocus ? root.accent : "transparent"
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(Math.max(68, notesText.implicitHeight + 24), Math.min(210, root.height * .27))
                Flickable {
                    id: notesView
                    objectName: "notesView"
                    activeFocusOnTab: contentHeight > height
                    Accessible.name: root.words.ReleaseNotes
                    Accessible.role: Accessible.StaticText
                    Keys.onPressed: event => {
                        const end = Math.max(0, contentHeight - height);
                        let next = contentY;
                        switch (event.key) {
                        case Qt.Key_Up: next -= 24; break;
                        case Qt.Key_Down: next += 24; break;
                        case Qt.Key_PageUp: next -= height - 24; break;
                        case Qt.Key_PageDown: next += height - 24; break;
                        case Qt.Key_Home: next = 0; break;
                        case Qt.Key_End: next = end; break;
                        default: return;
                        }
                        contentY = Math.max(0, Math.min(next, end));
                        event.accepted = true;
                    }
                    anchors.fill: parent
                    anchors.margins: 12
                    clip: true
                    contentHeight: notesText.implicitHeight
                    contentWidth: width
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollIndicator.vertical: ScrollIndicator { active: notesView.contentHeight > notesView.height }
                    Txt {
                        id: notesText
                        objectName: "releaseNotes"
                        width: notesView.width - 6
                        text: updateDialog.info.notes || root.words.NoReleaseNotes
                        textFormat: Text.PlainText
                        elide: Text.ElideNone
                        wrapMode: Text.Wrap
                        lineHeight: 1.2
                    }
                }
            }
            Hint {
                visible: !!updateDialog.info.name
                text: (updateDialog.info.name || "") + "   ·   " +
                      ((updateDialog.info.size || 0) / 1048576).toFixed(1) + " MiB"
                Layout.fillWidth: true
                wrapMode: Text.WrapAnywhere
                elide: Text.ElideNone
            }
            ProgressBar {
                visible: updateDialog.downloading || updateDialog.verifying
                indeterminate: updateDialog.verifying
                Layout.fillWidth: true
                value: (updateDialog.info.percent || 0) / 100
            }
            RowLayout {
                visible: updateDialog.verified
                spacing: 6
                Glyph { kind: "check"; tint: root.green; size: 15 }
                Hint {
                    color: root.green
                    text: "SHA-256  ·  " + root.words.VerifiedUpdate
                }
            }
            Hint {
                objectName: "updateSignature"
                visible: !!updateDialog.info.signature
                Layout.fillWidth: true
                color: updateDialog.info.signature === "signed" ? root.green : root.updateWarning
                text: updateDialog.info.signature === "signed" ?
                      root.words.SignedBy.replace("{0}", updateDialog.info.publisher || "") : root.words.UnsignedUpdate
                wrapMode: Text.Wrap
                elide: Text.ElideNone
            }
            Hint {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                text: !updateDialog.phase ? root.words.NoPackage :
                      updateDialog.info.portable ? root.words.PortableUpdateHint :
                      root.windows ? root.words.WindowsUpdateHint : root.words.LinuxUpdateHint
            }
            Txt {
                objectName: "updateMessage"
                Layout.fillWidth: true
                visible: !!text
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                color: updateDialog.locked ? root.accent : root.updateWarning
                text: updateDialog.phase === "recovering" ? root.words.RecoveringUpdate :
                      updateDialog.phase === "rolledBack" ? root.words.RolledBack :
                      updateDialog.phase === "rollbackFailed" ? root.words.RollbackFailed :
                      updateDialog.phase === "signatureFailed" ? root.words.SignatureFailed :
                      updateDialog.locked ? root.words.InstallingUpdate :
                      updateDialog.phase === "failed" ? root.words.DownloadFailed :
                      updateDialog.phase === "invalid" ? root.words.InvalidUpdate :
                      updateDialog.phase === "installFailed" ? root.words.InstallFailed :
                      updateDialog.verified && (updateDialog.blocked || updateDialog.phase === "blocked") ?
                          root.words.UpdateBlocked : ""
            }
            RowLayout {
                Layout.fillWidth: true
                Btn {
                    text: "GitHub"
                    suffix: "external"
                    link: true
                    onClicked: updateDialog.openRelease()
                }
                Space {}
                Btn {
                    enabled: !updateDialog.locked
                    text: updateDialog.downloading ? root.words.Cancel : root.words.Close
                    onClicked: {
                        if (updateDialog.downloading)
                            root.backend.cancelDownload();
                        updateDialog.close();
                    }
                }
                Btn {
                    objectName: "updateAction"
                    primary: true
                    visible: !!updateDialog.phase && updateDialog.phase !== "rollbackFailed"
                    enabled: !updateDialog.downloading && !updateDialog.verifying && !updateDialog.locked &&
                             (!updateDialog.verified || !updateDialog.blocked)
                    text: updateDialog.downloading ? updateDialog.info.percent + "%" :
                          updateDialog.verifying ? root.words.VerifyingPackage :
                          updateDialog.verified || updateDialog.locked ? root.words.InstallUpdate : root.words.DownloadUpdate
                    onClicked: {
                        if (updateDialog.verified)
                            confirmUpdate.open();
                        else
                            root.backend.downloadUpdate();
                    }
                }
            }
        }
    }
    UpdatePanel {
        id: confirmUpdate
        objectName: "confirmUpdate"
        width: Math.min(430, root.width - 48)
        title: root.words.InstallUpdate
        contentItem: ColumnLayout {
            spacing: 14
            Txt {
                Layout.fillWidth: true
                text: root.words.ConfirmUpdate.replace("{0}", root.backend.releaseStatus)
                wrapMode: Text.Wrap
                elide: Text.ElideNone
                lineHeight: 1.2
            }
            Hint {
                visible: updateDialog.info.signature === "unsigned"
                Layout.fillWidth: true
                text: root.words.UnsignedUpdate
                color: root.updateWarning
                wrapMode: Text.Wrap
                elide: Text.ElideNone
            }
            RowLayout {
                Layout.fillWidth: true
                Space {}
                Btn {
                    text: root.words.Cancel
                    onClicked: confirmUpdate.reject()
                }
                Btn {
                    primary: true
                    objectName: "confirmInstall"
                    text: root.words.InstallUpdate
                    enabled: updateDialog.verified && !updateDialog.blocked
                    onClicked: confirmUpdate.accept()
                }
            }
        }
        onAccepted: if (updateDialog.verified && !updateDialog.blocked) root.backend.installUpdate()
    }
    AppDialog {
        id: startupDialog
        objectName: "startupDialog"
        title: root.words.StartInTray
        modal: true
        anchors.centerIn: parent
        width: 480
        standardButtons: Dialog.Ok | Dialog.Cancel
        contentItem: Txt {
            text: root.words.StartupConfirm + "\n\n" + (root.windows ? backend.startupPath : "")
            wrapMode: Text.Wrap
            elide: Text.ElideNone
        }
        onAccepted: if (root.windows) backend.startup("on")
    }
    AppDialog {
        id: exitWarning
        title: root.words.RestoreUnconfirmed
        modal: true
        anchors.centerIn: parent
        width: 480
        standardButtons: Dialog.Ok | Dialog.Cancel
        contentItem: Txt {
            wrapMode: Text.Wrap
            text: root.words.ConfirmExit
        }
        onAccepted: Qt.quit()
    }
    AppDialog {
        id: levelRefusal
        property int fan: 0
        readonly property string explanation: root.words.LevelThreeRefused.replace("{0}", fan)
        title: root.words.FanControl
        anchors.centerIn: parent
        modal: true
        width: 440
        footer: DialogButtonBox {
            Btn {
                text: root.words.Close
                primary: true
                DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole
            }
        }
        contentItem: Txt {
            text: levelRefusal.explanation
            elide: Text.ElideNone
            wrapMode: Text.Wrap
        }
    }
    AppDialog {
        id: confirm
        acceptLabel: root.running ? root.words.Apply : root.words.Start
        property var preset: null
        property bool updateOnly: false
        property string reviewedLayout: ""
        readonly property bool valid: root.ready && reviewedLayout === root.layoutKey && updateOnly === root.running
        onValidChanged: if (visible && !valid)
            reject()
        anchors.centerIn: parent
        width: 610
        modal: true
        title: root.running ? (root.s.duration_s === root.submitted.seconds ? root.words.KeepTimer : root.words.ChangeTimer) : root.words.StartControl
        standardButtons: Dialog.Ok | Dialog.Cancel
        contentItem: ScrollView {
            id: reviewScroll
            implicitHeight: Math.min(450, reviewLabel.implicitHeight + 8)
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            Txt {
                id: reviewLabel
                width: Math.max(0, reviewScroll.availableWidth - reviewScroll.ScrollBar.vertical.width)
                elide: Text.ElideNone
                wrapMode: Text.Wrap
                text: root.reviewText()
            }
        }
        onAccepted: if (confirm.valid && !root.backend.busy) {
            if (preset) root.loadNamed(preset);
            root.execute(root.submitted, root.reviewProfile);
        }
    }
    AppDialog {
        id: profileDialog
        property int index: 0
        anchors.centerIn: parent
        modal: true
        width: 470
        title: root.words.ThermalMode
        standardButtons: Dialog.Ok | Dialog.Cancel
        contentItem: Txt {
            wrapMode: Text.Wrap
            text: root.words.SwitchProfilePrefix + root.modeNames[profileDialog.index] + root.words.SwitchProfileSuffix
        }
        onAccepted: root.backend.profile(root.profiles[index])
    }
    AppDialog {
        id: diagnostics
        anchors.centerIn: parent
        modal: true
        title: root.words.DiagnosticsTitle
        width: 650
        height: 520
        standardButtons: Dialog.Close
        onOpened: {
            reportBody.text = root.report();
            backend.diagnostics();
        }
        Connections {
            target: backend
            function onTraceChanged() {
                reportBody.text = root.report();
            }
        }
        footer: DialogButtonBox {
            Button {
                text: root.words.CopyReport
                onClicked: backend.copy(reportBody.text)
            }
            Button {
                text: root.words.SaveAsText
                onClicked: backend.saveReport(reportBody.text)
            }
            standardButtons: Dialog.Close
        }
        contentItem: ScrollView {
            TextArea {
                id: reportBody
                readOnly: true
                selectByMouse: true
                font.family: "monospace"
            }
        }
    }
    AppDialog {
        id: importDialog
        title: root.words.ImportBrowser
        anchors.centerIn: parent
        width: 555
        modal: true
        property var preview: ({})
        property bool openFailed: false
        readonly property bool ready: !!preview.until || !!preview.thumbnail
        function paste() {
            preview = root.backend.pasteCoverage();
        }
        onClosed: {
            root.backend.discardCoverage();
            preview = ({});
            openFailed = false;
        }
        Shortcut {
            sequences: [StandardKey.Paste]
            enabled: importDialog.visible && root.active
            onActivated: importDialog.paste()
        }
        contentItem: ColumnLayout {
            spacing: 12
            Txt {
                visible: importDialog.openFailed
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: root.words.BrowserFailed
            }
            Txt {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: root.words.BrowserSteps
            }
            Hint {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: importDialog.preview.thumbnail ? root.words.ImportPhoto
                      : importDialog.preview.hasImage ? root.words.ImportDownload
                      : importDialog.preview.until ? root.words.ImportKeepImage
                      : root.words.ImportReview
            }
            Rule {}
            Metric {
                label: root.words.Device
                value: root.displayName
            }
            Image {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 160
                Layout.preferredHeight: 96
                visible: !!importDialog.preview.thumbnail
                source: importDialog.preview.thumbnail || ""
                fillMode: Image.PreserveAspectFit
                cache: false
            }
            Metric {
                visible: !importDialog.preview.thumbnail
                label: root.words.ServicePlan
                value: importDialog.preview.plan || "—"
            }
            Metric {
                visible: !importDialog.preview.thumbnail
                label: root.words.Coverage
                value: importDialog.preview.until ? (importDialog.preview.since ? importDialog.preview.since + "  –  " : root.words.Until) + importDialog.preview.until : "—"
            }
            Hint {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: !!text
                text: importDialog.preview.error || ""
            }
            RowLayout {
                Btn {
                    suffix: "external"
                    text: root.words.OpenDellSupport
                    onClicked: importDialog.openFailed = !root.openSupport()
                }
                Btn {
                    glyph: "copy"
                    text: root.words.PasteBrowser
                    primary: !importDialog.ready
                    onClicked: importDialog.paste()
                }
                Space {}
                Btn {
                    text: root.words.Cancel
                    onClicked: importDialog.close()
                }
                Btn {
                    text: root.words.Save
                    primary: importDialog.ready
                    enabled: importDialog.ready && !root.backend.syncing
                    onClicked: {
                        if (root.backend.importCoverage())
                            importDialog.close();
                        else
                            importDialog.preview = ({
                                    error: root.words.DeviceMismatch
                                });
                    }
                }
            }
        }
    }
    AppDialog {
        id: coverage
        anchors.centerIn: parent
        width: 390
        title: root.words.EditWarranty
        modal: true
        standardButtons: Dialog.Save | Dialog.Cancel
        contentItem: ColumnLayout {
            TextField {
                id: servicePlan
                placeholderText: root.words.ServicePlan
                Layout.fillWidth: true
            }
            TextField {
                id: since
                placeholderText: root.words.StartDateFormat
                Layout.fillWidth: true
            }
            TextField {
                id: until
                placeholderText: root.words.EndDateFormat
                Layout.fillWidth: true
            }
        }
        onAccepted: backend.coverage(servicePlan.text, since.text, until.text)
        readonly property bool valid: !!servicePlan.text.trim() && backend.validDate(since.text) && backend.validDate(until.text) && (!until.text || since.text <= until.text)
        onValidChanged: if (visible)
            standardButton(Dialog.Save).enabled = valid
        onOpened: standardButton(Dialog.Save).enabled = valid
    }
}
