import QtQuick
import QtTest
import "../gui"
import "../gui/LinuxSetup.js" as LinuxSetup

TestCase {
    name: "Desktop"
    QtObject {
        id: mock
        // Return the key itself for labels. No embedded resources or firmware required.
        property var strings: new Proxy({}, { get: (target, key) => String(key) })
        property bool animations: false
        property var device: ({})
        property var data: ({})
        property var session: ({})
        property var tables: ({})
        property var trace: ({})
        property bool busy: false
        property bool webView2: true
        property bool trayAvailable: true
        property string releaseStatus: ""
        property var updateInfo: ({})
        function downloadUpdate() { requests.push("download"); }
        function cancelDownload() { requests.push("cancel"); }
        function installUpdate() { requests.push("install"); }
        function skipRelease(skip) {
            requests.push(skip ? "skip" : "resume");
            updateInfo = Object.assign({}, updateInfo, {skipped: skip});
        }
        property var charge: ({})
        property var batteryHistory: []
        property string chargeOperation: ""
        property bool powerConsent: false
        function setPowerConsent(accept) { powerConsent = accept; }
        property string settingsOperation: ""
        property var dellSettings: ({})
        property var dellUpdates: ({})
        function configureDell(key, value, expected) { requests.push(["config", key, value, expected]); }
        function checkDellUpdates() { requests.push("dellUpdates"); }
        property string dbdResult: ""
        property var dbdBoot: ({})
        property string dbdOperation: ""
        property string dbdError: ""
        property bool dbdStaged: false
        function selectDbdBoot(mode, only, accepted) {
            if (mode !== "status")
                requests.push([mode, only, accepted]);
        }
        function rebootAfterDbd() { requests.push("reboot"); }
        function dbdGuide() { return "# One-boot test"; }
        function exportDbd() { requests.push("dbd"); }
        signal quickPlan(string name)
        signal profileFinished(bool ok)
        property var requests: []
        function profile(mode) { requests.push(mode); }
        function start(plan) { requests.push(["start", plan]); }
        function apply(plan) { requests.push(["apply", plan]); }
        function checkRelease(automatic) {
            requests.push(automatic);
            releaseStatus = "checking";
        }
        function chargeLimit(low, high) { if (low !== -1) requests.push([low, high]); }
        function notifyInfo(text) { notification = text; }
        function copy(text) { requests.push(text); }
        property string startupState: "off"
        property bool startupBusy: false
        property bool startupError: false
        property string startupPath: "Test"
        property string startupRequest: ""
        function startup(mode) { startupRequest = mode; }
        property bool syncing: false
        property string serviceTag: "ABC1234"
        property string supportStatus: ""
        property string logo: ""
        property string error: ""
        property int language: 1
        property var languageNames: ["System", "English"]
        signal sampled()
        signal updated()
        signal discovered()
        signal copyReady()
        signal browserImportRequested(bool openBrowser)
        property string notification: ""
        property string syncMode: ""
        function syncDevice(mode) { syncMode = mode; }
        function alert(text) { notification = text; }
        function validDate(d) { return false; }
    }
    Component {
        id: desktop
        Main { backend: mock; visible: false }
    }
    property var win
    function initTestCase() {
        Qt.application.organization = "DellControlQtTests";
    }
    function init() {
        mock.busy = false;
        mock.releaseStatus = "";
        mock.updateInfo = {};
        mock.charge = {};
        mock.batteryHistory = [];
        mock.chargeOperation = "";
        mock.settingsOperation = "";
        mock.powerConsent = false;
        mock.dellSettings = {};
        mock.dellUpdates = {};
        mock.dbdBoot = {target: "DBD7", mode: "stock", available: true, nvidia_available: true};
        mock.dbdOperation = "";
        mock.dbdStaged = false;
        mock.dbdError = "";
        mock.requests = [];
        mock.notification = "";
        mock.data = {model: "Test", bios: "1", module: true, ac_online: true,
                     fans: {fan1: {rpm: 2600}, fan2: {rpm: 2400}, fan3: {rpm: 2200}},
                     temperatures_C: {temp1: 50, gpu: 45}};
        mock.session = {active: false, version: 4, adapter_W: 130};
        mock.tables = {"1": [0, 4300, 5600], "2": [0, 2400, 3700, 5400], "3": [0, 2300, 3100, 4100]};
        win = createTemporaryObject(desktop, this);
        verify(win);
        let settings = findChild(win, "preferences");
        settings.checkUpdates = true;
        settings.plans = "[]";
        settings.automatic = false;
        settings.adapterNotice = true;
        mock.sampled();
        mock.discovered();
        mock.updated();
        verify(win.ready);
    }
    function sample(changes) {
        mock.data = Object.assign({}, mock.data, changes);
        mock.sampled();
    }
    function biosFields(full) {
        const binary = () => ({current:"Enabled", options:["Disabled", "Enabled"]});
        const timeout = () => ({current:"1m", options:["5s","10s","15s","30s","1m","5m","15m","Never"]});
        const fields = {light:{current:"Auto",options:["Disabled","Dim","Bright","Auto"]},
            timeoutAc:timeout(), timeoutBattery:timeout(), fnLock:binary(),
            fnMode:{current:"EnableSecondary",options:["DisableStandard","EnableSecondary"]},
            lid:binary(), open:binary()};
        if (full) {
            fields.usb = binary();
            fields.graphics = binary();
            fields.direct = binary();
            fields.pl1 = {current:"35000",scale:1000,min:10000,max:95000,step:125};
            fields.pl2 = {current:"65000",scale:1000,min:10000,max:95000,step:125};
        }
        return {items:fields, status:"ready"};
    }
    function test_biosReview() {
        mock.dellSettings = biosFields(false);
        win.page = 6;
        win.show();
        const page = findChild(win, "dellSettingsPage");
        tryVerify(() => page.visible);
        compare(mock.requests, [["config", "", "", ""]]);
        verify(!findChild(page, "select_graphics"));
        verify(!findChild(page, "select_usb"));
        const light = findChild(page, "select_light");
        const dialog = findChild(win, "biosReview");
        compare(light.currentIndex, 3);
        const original = mock.strings;
        mock.strings = new Proxy({}, { get: (target, key) => "Test " + String(key) });
        compare(light.currentIndex, 3);
        compare(light.displayText, "Test DellAuto");
        mock.strings = original;
        light.activated(1);
        tryVerify(() => dialog.opened);
        compare(light.currentIndex, 3);
        dialog.reject();
        tryVerify(() => !dialog.visible);
        compare(mock.requests.length, 1);
        light.activated(2);
        tryVerify(() => dialog.opened);
        verify(dialog.valid);
        dialog.accept();
        compare(mock.requests[1], ["config","light","Bright","Auto"]);
        tryVerify(() => !dialog.visible);
        mock.session = {active:true, version:4};
        verify(!light.enabled);
        mock.session = {active:false, version:4};
        verify(light.enabled);
        mock.powerConsent = true;
        mock.dellSettings = biosFields(true);
        const graphics = findChild(page, "select_graphics");
        verify(graphics && graphics.enabled);
        graphics.activated(0);
        tryVerify(() => dialog.opened);
        verify(dialog.graphics && dialog.valid);
        mock.dellSettings = {status:"ready", items:{graphics:{current:"Enabled", options:["Disabled","Enabled"], locked:true}}};
        verify(!dialog.valid);
        dialog.accept();
        compare(mock.requests.length, 2);
    }
    function test_biosLimits() {
        mock.powerConsent = true;
        mock.dellSettings = biosFields(true);
        win.page = 6;
        win.show();
        const dialog = findChild(win, "biosReview");
        const action = findChild(win.contentItem, "watts_pl1");
        tryVerify(() => action.visible && action.parent.y > 0 &&
                        action.parent.y < findChild(win.contentItem, "watts_pl2").parent.y);
        mouseClick(action);
        tryVerify(() => dialog.opened);
        compare(dialog.name, "pl1");
        const editor = findChild(dialog, "wattInput");
        compare(editor.text, "35");
        for (const value of ["", "9", "75", "34.01", "35", "0.0", "3e1", "35a"]) {
            editor.text = value;
            verify(!dialog.valid, value);
        }
        editor.text = "44,125";
        verify(dialog.valid);
        dialog.accept();
        compare(mock.requests[1], ["config","pl1","44125","35000"]);
        tryVerify(() => !dialog.visible);
        dialog.review("pl2", "");
        tryVerify(() => dialog.opened);
        editor.text = "32";
        verify(!dialog.valid);
        editor.text = "55.5";
        verify(dialog.valid);
        mock.settingsOperation = "writing";
        verify(!dialog.valid);
        dialog.accept();
        compare(mock.requests.length, 2);
        mock.settingsOperation = "";
    }
    function test_dellCatalog() {
        mock.dellSettings = {status:"unsupported"};
        win.page = 6;
        win.show();
        const scan = findChild(win, "scanDell");
        mouseClick(scan);
        compare(mock.requests[1], "dellUpdates");
        mock.dellUpdates = {status:"checking"};
        verify(!scan.enabled);
        const rows = [];
        for (let i = 0; i < 6; ++i) rows.push({name:"Driver " + i, current:"2", latest:"3", release:"ABCDE"});
        mock.dellUpdates = {status:"ready",current:"1.2.0",latest:"1.3.0",source:"Dell",
            release:"ABCDE",biosState:"newer",drivers:rows};
        verify(scan.enabled);
        verify(findChild(win,"dellBiosLink").visible);
        verify(findChild(win,"catalogBios").text.includes("1.3.0"));
        mouseClick(findChild(win,"showDrivers"));
        const dialog = findChild(win,"driverList");
        tryVerify(() => dialog.opened);
        compare(dialog.pages, 2);
        const next = findChild(dialog,"driverNext");
        mouseClick(next);
        compare(dialog.number, 1);
        verify(!next.enabled);
        dialog.close();
        mock.dellUpdates = {status:"failed", release:"../invalid"};
        verify(!findChild(win,"dellBiosLink").visible);
        verify(!findChild(win,"showDrivers").visible);
    }
    function test_riskAndRoutes() {
        mock.dellSettings = biosFields(true);
        sample({model:"Dell Pro Max 16 Plus MB16250"});
        const labels = mock.strings;
        mock.strings = new Proxy({VideoConfigured: "{0}"}, {get: (target,key) => target[key] || String(key)});
        win.page = 6;
        win.show();
        const page = findChild(win, "dellSettingsPage");
        const check = findChild(page,"riskCheck");
        const show = findChild(page,"riskReveal");
        const hide = findChild(page,"relockPower");
        const review = findChild(win,"biosReview");
        tryVerify(() => check.visible && check.width > 0 && check.y >= 0 && show.x > 0);
        verify(!check.checked && !show.enabled);
        verify(!findChild(page,"select_direct"));
        verify(!findChild(page,"select_graphics"));
        verify(!findChild(page,"select_lid"));
        verify(!findChild(page,"watts_pl1"));
        verify(findChild(page,"select_light").enabled);
        review.review("direct", "Disabled");
        verify(!review.visible);
        mouseClick(check);
        verify(show.enabled && !mock.powerConsent);
        mouseClick(show);
        tryVerify(() => mock.powerConsent && findChild(page,"select_direct") !== null);
        verify(!check.visible && !check.checked);
        verify(findChild(page,"select_direct").enabled);
        const guide = findChild(win,"videoRoutes");
        const info = findChild(page,"videoGuide");
        tryVerify(() => info.visible && info.x > 0);
        mouseClick(info);
        tryVerify(() => guide.opened);
        compare(guide.mode, "HybridDirect");
        verify(guide.known);
        guide.close();
        tryVerify(() => !guide.visible);
        findChild(page,"select_direct").activated(0);
        tryVerify(() => review.opened);
        compare(review.name, "direct");
        const effect = findChild(win,"displayChange");
        compare(effect.text, "DisableDirectPro");
        review.accept();
        compare(mock.requests[mock.requests.length-1], ["config","direct","Disabled","Enabled"]);
        tryVerify(() => !review.visible);
        const update = biosFields(true);
        update.items.direct.current = "Disabled";
        mock.dellSettings = update;
        compare(guide.mode, "HybridVideo");
        const off = biosFields(true);
        off.items.graphics.current = "Disabled";
        // Even if a provider retains the stored direct setting, it cannot
        // be changed while the main hybrid switch is disabled.
        mock.dellSettings = off;
        compare(guide.mode, "MultiVideo");
        tryVerify(() => !findChild(page,"select_direct"));
        review.review("direct","Disabled");
        verify(!review.visible);
        review.review("graphics","Enabled");
        tryVerify(() => review.opened);
        compare(effect.text, "RestoreHybridPro");
        review.reject();
        tryVerify(() => !review.visible);
        sample({model:"Another Dell"});
        compare(guide.mode, "HybridOff");
        mouseClick(hide);
        tryVerify(() => check.visible && !check.checked && !show.enabled && !mock.powerConsent);
        verify(!findChild(page,"select_graphics"));
        mock.strings = labels;
    }
    function test_legacyGraphicsAndRelock() {
        const state = biosFields(true);
        state.items.optimus = {current:"Enabled",options:["Disabled","Enabled"]};
        state.items.dock = {current:"Disabled",options:["Disabled","Enabled"]};
        mock.dellSettings = state;
        win.page = 6;
        win.show();
        const page = findChild(win,"dellSettingsPage");
        const review = findChild(win,"biosReview");
        const next = findChild(page,"powerNext");
        verify(!findChild(page,"select_optimus") && !next.visible);
        mock.powerConsent = true;
        tryVerify(() => next.visible && next.x > 0 && next.width > 0);
        mouseClick(next);
        tryVerify(() => !!findChild(page,"select_dock"));
        verify(!findChild(page,"select_graphics") && !!findChild(page,"select_optimus"));
        findChild(page,"select_dock").activated(1);
        tryVerify(() => review.opened);
        compare(review.name, "dock");
        verify(review.valid);
        mock.powerConsent = false;
        tryVerify(() => !review.visible && !review.valid && !next.visible);
        verify(!findChild(page,"select_dock") && !findChild(page,"watts_pl2"));
        mock.powerConsent = true;
        tryVerify(() => !!findChild(page,"select_graphics"));
        verify(!findChild(page,"select_dock"));
    }
    function test_armNotice() {
        let normal = findChild(win, "armNotice");
        win.show();
        wait(40);
        verify(!normal.shown);
        win.hide();
        let arm = createTemporaryObject(desktop, this, {armBeta: true});
        let notice = findChild(arm, "armNotice");
        verify(!notice.shown);
        arm.show();
        tryVerify(() => notice.opened);
        compare(notice.title, "ArmBetaTitle");
        notice.accept();
        tryVerify(() => !notice.visible);
        arm.hide();
        arm.show();
        wait(40);
        verify(!notice.visible);
        let launch = createTemporaryObject(desktop, this, {armBeta: true, visible: true});
        tryVerify(() => findChild(launch, "armNotice").opened);
    }
    function test_profileEditor() {
        win.page = 5;
        let box = findChild(win, "saveDialog");
        box.open();
        tryVerify(() => box.opened);
        let field = findChild(win, "planInput");
        field.text = "Desk";
        verify(box.valid);
        box.accept();
        compare(win.trayPlans.length, 1);
        win.saveNamed("Desk", "");
        compare(win.trayPlans.length, 1);
        win.configure(4);
        win.saveNamed("Curve", "");
        compare(win.trayPlans.length, 2);
        verify(win.planPayload(win.chosenPlan).curve.length > 0);
        verify(win.loadNamed(win.compatible[0]));
        verify(!win.curve);
        compare(mock.requests.length, 0);
        win.forget(win.chosenPlan);
        compare(win.trayPlans.length, 1);
        sample({bios: "2"});
        compare(win.trayPlans.length, 0);
    }
    function test_traySwitch() {
        sample({profile: "balanced", profiles: ["balanced", "cool"]});
        win.setTarget("fan1", 2, 2700);
        win.timed = true;
        win.seconds = 300;
        win.saveNamed("Desk", "cool");
        win.setTarget("fan1", 2, 3400);
        mock.quickPlan("Desk");
        compare(mock.requests, ["cool"]);
        mock.profileFinished(false);
        compare(mock.requests.length, 1);
        mock.quickPlan("Desk");
        mock.profileFinished(true);
        compare(mock.requests[2][0], "start");
        compare(mock.requests[2][1].rpm, ["1=2700"]);
        compare(mock.requests[2][1].seconds, 300);
        mock.session = {active: true, version: 4};
        sample({profile: "cool"});
        mock.quickPlan("Desk");
        compare(mock.requests[3][0], "apply");
        mock.session = {active: false, version: 4, restore_failed: true};
        mock.quickPlan("Desk");
        compare(mock.requests.length, 4);
    }
    function test_hotplug() {
        let settings = findChild(win, "preferences");
        win.saveNamed("Travel", "");
        settings.dcPlan = "Travel";
        settings.acPlan = "";
        settings.autoLayout = win.layoutKey;
        settings.automatic = true;
        win.powerSample();
        compare(win.nextPower, -1);
        compare(mock.notification, "");
        sample({ac_online: false});
        win.powerSample();
        tryVerify(() => mock.requests.length === 1, 4000);
        compare(mock.requests[0][0], "start");
        sample({ac_online: true});
        win.powerSample();
        compare(mock.notification, "");
        mock.session = {active: false, version: 4, adapter_W: 65};
        win.powerSample();
        verify(mock.notification.includes("65 W"));
        mock.notification = "";
        win.powerSample();
        compare(mock.notification, "");
        mock.session = {};
        verify(!win.online);
        mock.session = {active: false, version: 4};
        sample({ac_online: false});
        win.powerSample();
        compare(win.nextPower, -1);
        win.forget(win.chosenPlan);
        verify(!settings.automatic);
        compare(settings.dcPlan, "");
    }
    function test_startup() {
        mock.session = {};
        mock.tables = {};
        mock.data = {initializing: true, model: "Test", machine: {cpu: "CPU", memory_GiB: 64}};
        mock.updated();
        verify(!win.ready && !win.online);
        compare(win.statusText, "Sampling");
        compare(win.notice, "Waiting…");
        compare(win.d.machine.memory_GiB, 64);
        verify(win.cpu === undefined);
        sample({initializing: false});
        compare(win.statusText, "Disconnected");
    }
    function test_updateControls() {
        win.page = 4;
        win.show();
        let about = findChild(win, "aboutUpdates");
        let profiles = findChild(win, "profilesPage");
        verify(profiles);
        verify(!findChild(profiles, "dailyCheck"));
        verify(!findChild(profiles, "manualCheck"));
        let daily = findChild(about, "dailyCheck");
        let check = findChild(about, "manualCheck");
        let status = findChild(about, "updateStatus");
        let initial = findChild(win, "startupUpdateTimer");
        let periodic = findChild(win, "periodicUpdateTimer");
        verify(waitForRendering(about));
        verify(daily.checked && initial.running && periodic.running);
        mouseClick(daily);
        verify(!daily.checked && !initial.running && !periodic.running);
        mouseClick(check);
        compare(mock.requests, [false]);
        compare(status.text, "CheckingUpdates");
        verify(!check.enabled);
        mock.releaseStatus = "failed";
        compare(status.text, "UpdateFailed");
        verify(check.enabled);
        mock.releaseStatus = "current";
        compare(status.text, "CurrentVersion");
        mock.releaseStatus = "v2.0.0";
        verify(findChild(about, "openRelease").visible);
        win.page = 5;
        verify(waitForRendering(profiles));
        verify(!daily.visible && !check.visible);
        win.page = 4;
        verify(waitForRendering(about));
        verify(!daily.checked);
        mouseClick(daily);
        verify(daily.checked && initial.running && periodic.running);
        periodic.triggered();
        compare(mock.requests, [false, true]);
        win.hide();
    }
    function test_releaseDetails() {
        win.page = 4;
        win.show();
        mock.releaseStatus = "v2.0.0";
        const notes = "<b>Details</b>\n" + "Release note\n".repeat(125);
        mock.updateInfo = {notes: notes};
        const link = findChild(win, "openRelease");
        const dialog = findChild(win, "updateDialog");
        const skip = findChild(win, "skipRelease");
        const label = findChild(win, "releaseNotes");
        verify(waitForRendering(link));
        mouseClick(link);
        tryVerify(() => dialog.opened);
        compare(label.textFormat, Text.PlainText);
        compare(label.text, notes);
        verify(dialog.height < win.height);
        const view = findChild(win, "notesView");
        verify(view.contentHeight > view.height);
        view.forceActiveFocus();
        keyClick(Qt.Key_PageDown);
        verify(view.contentY > 0);
        keyClick(Qt.Key_Home);
        compare(view.contentY, 0);
        verify(!findChild(win, "updateAction").visible);
        mouseClick(skip);
        tryVerify(() => !dialog.visible);
        compare(mock.requests, ["skip"]);
        verify(link.text.includes("ReleaseSkipped"));
        mouseClick(link);
        tryVerify(() => dialog.opened);
        compare(skip.text, "UndoSkip");
        mouseClick(skip);
        compare(mock.requests, ["skip", "resume"]);
        compare(skip.text, "SkipRelease");
        dialog.close();
    }
    function test_installUpdate() {
        win.page = 4;
        win.show();
        mock.releaseStatus = "v2.0.0";
        function phase(value) {
            mock.updateInfo = {phase:value, name:"package.msi", size:1234, percent:50};
        }
        phase("available");
        const link = findChild(win, "openRelease");
        const box = findChild(win, "updateDialog");
        const confirm = findChild(win, "confirmUpdate");
        const action = findChild(win, "updateAction");
        verify(waitForRendering(link));
        mouseClick(link);
        tryVerify(() => box.opened);
        mouseClick(action);
        compare(mock.requests, ["download"]);
        phase("downloading");
        verify(!action.enabled);
        phase("invalid");
        compare(action.text, "DownloadUpdate");
        phase("verifying");
        verify(!action.enabled && !findChild(win, "skipRelease").enabled);
        phase("signatureFailed");
        compare(findChild(win, "updateMessage").text, "SignatureFailed");
        mock.updateInfo = {phase:"ready", signature:"unsigned", portable:true, name:"test.zip"};
        compare(findChild(win, "updateSignature").text, "UnsignedUpdate");
        compare(action.text, "InstallUpdate");
        compare(mock.requests, ["download"]);
        mock.session = {active:false, restore_failed:true};
        verify(!action.enabled);
        mock.session = {active:true, version:4};
        verify(action.enabled);
        mouseClick(action);
        tryVerify(() => confirm.opened);
        confirm.reject();
        tryVerify(() => !confirm.visible);
        compare(mock.requests, ["download"]);
        mouseClick(action);
        tryVerify(() => confirm.opened);
        const install = findChild(win, "confirmInstall");
        mock.session = {active:false, restore_failed:true};
        verify(!install.enabled);
        mock.session = {active:true, version:4};
        verify(install.enabled);
        mouseClick(install);
        compare(mock.requests, ["download", "install"]);
        phase("installing");
        verify(!action.enabled);
        phase("recovering");
        verify(!action.enabled);
        compare(findChild(win, "updateMessage").text, "RecoveringUpdate");
        phase("rolledBack");
        compare(findChild(win, "updateMessage").text, "RolledBack");
        phase("rollbackFailed");
        verify(!action.visible);
    }
    function test_setupCommands() {
        const online = {active: false, version: 4};
        const offline = {service_unavailable: true};
        const data = {module: false, linux_setup: {target: "arch", pkgrel: "2", unit: false, loaded: false}};
        const guide = (session, locked = false) => LinuxSetup.guide(data, session, "v1.2.3", locked);
        compare(LinuxSetup.guide({}, offline, "v1.2.3", false), null);
        compare(guide(online).steps.length, 3);
        const both = guide(offline);
        compare(both.steps.length, 6);
        compare(both.steps[0].command, "sudo modprobe dell_fan");
        compare(both.steps[2].command, "sudo pacman -U ./dell-control-dkms-1.2.3-2-x86_64.pkg.tar.zst && sudo modprobe dell_fan");
        compare(both.steps[3].command, "sudo pacman -U ./dell-control-1.2.3-2-x86_64.pkg.tar.zst");
        verify(guide(offline, true).steps.every(x => !x.command.includes("sudo")));
        verify(guide({active: true, version: 4}).steps.every(x => !x.command.includes("sudo")));
        for (const target of ["deb13", "ubuntu26.04", "fc44"]) {
            data.linux_setup.target = target;
            const plans = guide(offline).steps;
            const command = name => target === "fc44"
                ? "sudo dnf install ./" + name + "-1.2.3-2.fc44.x86_64.rpm"
                : "sudo apt install ./" + name + "_1.2.3-2." + target + "_amd64.deb";
            compare(plans[2].command, command("dell-control-dkms") + " && sudo modprobe dell_fan");
            compare(plans[3].command, command("dell-control"));
        }
        data.linux_setup.cpu = "arm64";
        for (let [target, suffix] of [["arch", "-aarch64.pkg.tar.zst"], ["deb13", "_arm64.deb"],
                                      ["ubuntu26.04", "_arm64.deb"], ["fc44", ".aarch64.rpm"]]) {
            data.linux_setup.target = target;
            const plans = guide(offline).steps;
            verify(plans[2].command.includes(suffix + " && sudo modprobe"));
            verify(plans[3].command.endsWith(suffix));
        }
        verify(!LinuxSetup.guide(data, offline, "bad-tag", false).packaged);
        data.linux_setup.target = "unsupported";
        verify(guide(online).steps[1].command.includes("insmod ./dell_fan.ko"));
        data.linux_setup.loaded = true;
        compare(guide(online).issue, "DeviceMissing");
        verify(guide(online).steps.every(x => !x.command.includes("modprobe")));
        data.module = true;
        data.linux_setup.unit = true;
        compare(guide(offline).steps[0].label, "StartService");
        verify(guide(offline).steps.every(x => !x.command.includes("install")));
        compare(guide({active: false, version: 3}).steps[1].label, "RestartService");
        compare(guide(online), null);
    }
    function test_linuxDbd() {
        if (win.windows) return;
        win.height = win.minimumHeight;
        win.show();
        const menu = findChild(win, "dbdMenu");
        verify(!menu.visible);
        sample({dbd: {current: "DBD7", stock: "DBD3", target: "DBD7", has_nvidia: true, exclusive: false}});
        verify(!menu.visible);
        const info = {current: "DBD3", stock: "DBD3", target: "DBD7", has_nvidia: true, exclusive: true, eligible: true, reason: "ready", bios: "3.3.2", gpu: "2C39"};
        sample({dbd: info});
        menu.triggered();
        const dialog = findChild(win, "dbdDialog");
        tryVerify(() => dialog.opened);
        const check = findChild(dialog.contentItem, "dbdConfirm");
        const button = findChild(dialog.contentItem, "dbdExport");
        verify(waitForRendering(check));
        verify(!check.enabled);
        verify(dialog.height < win.minimumHeight * 0.75);
        const details = findChild(dialog.contentItem, "dbdDetails");
        const diagnostics = findChild(dialog.contentItem, "dbdDiagnostics");
        verify(!diagnostics.visible);
        mouseClick(details);
        verify(diagnostics.visible);
        wait(40);
        mouseClick(details);
        verify(!diagnostics.visible);
        wait(40);
        mouseClick(findChild(dialog.contentItem, "dbdHelp"));
        const guide = findChild(win, "dbdGuideDialog");
        tryVerify(() => guide.opened);
        guide.close();
        tryVerify(() => !guide.visible);
        mock.session = {active: false, version: 4, dbd_export: true};
        mock.updated();
        compare(findChild(dialog.contentItem, "dbdCurrent").text, "DBD3");
        verify(!button.enabled);
        mouseClick(check);
        verify(button.enabled);
        mock.session = {active: true, version: 4, dbd_export: true};
        mock.updated();
        verify(!button.enabled && !check.checked);
        mock.session = {active: false, version: 4, dbd_export: true};
        mock.updated();
        mouseClick(check);
        mouseClick(button);
        compare(mock.requests, ["dbd"]);
        verify(!button.enabled);
        sample({dbd: {current: "DBD7", stock: "DBD3", target: "DBD7", has_nvidia: true, exclusive: true, eligible: false, reason: "active"}});
        compare(findChild(dialog.contentItem, "dbdCurrent").text, "DBD7");
        verify(!button.visible && !button.enabled);
        dialog.close();
    }
    function test_linuxPowerGroups() {
        if (win.windows) return;
        win.height = win.minimumHeight;
        win.show();
        mock.session = {active: false, version: 4, dbd_export: true};
        mock.updated();
        const dialog = findChild(win, "dbdDialog");
        const find = name => findChild(dialog.contentItem, name);
        for (let group = 0; group < 4; ++group) {
            const stock = "DBD" + group;
            const target = "DBD" + (group + 4);
            const nv = group !== 0;
            mock.dbdBoot = {target: target, mode: nv ? "once-nv" : "once",
                            available: true, nvidia_available: nv, managed: true};
            sample({dbd: {current: stock, stock: stock, target: target, eligible: true,
                          exclusive: true, reason: "ready", has_nvidia: nv}});
            findChild(win, "dbdMenu").triggered();
            tryVerify(() => dialog.opened);
            verify(waitForRendering(find("dbdOnce")));
            compare(find("dbdMapping").text, stock + " → " + target);
            compare(find("dbdCurrent").text, stock);
            verify(find("dbdNext").text.includes(target));
            verify(find("dbdExport").text.includes(target));
            compare(find("dbdCombined").visible, nv);
            compare(find("dbdOnly").visible, nv);
            compare(find("dbdNext").text.includes("NVIDIA"), nv);
            verify(!find("dbdDiagnostics").visible && !find("dbdConfirm").checked);
            mouseClick(find("dbdConfirm"));
            mouseClick(find("dbdOnce"));
            compare(mock.requests[group], ["once", !nv, true]);
            mouseClick(find("dbdClose"));
            tryVerify(() => !dialog.visible);
        }
    }
    function test_linuxPowerPolicy() {
        if (win.windows) return;
        win.height = win.minimumHeight;
        win.show();
        sample({dbd: {current: "DBD3", stock: "DBD3", target: "DBD7", has_nvidia: true, eligible: true, exclusive: true, reason: "ready",
                      limits: {msr_pl1_W: 98, mmio_pl1_W: 98}}});
        mock.session = {active: false, version: 4, dbd_export: true};
        mock.updated();
        findChild(win, "dbdMenu").triggered();
        const dialog = findChild(win, "dbdDialog");
        tryVerify(() => dialog.opened);
        const find = name => findChild(dialog.contentItem, name);
        const check = find("dbdConfirm");
        const once = find("dbdOnce");
        const persist = find("dbdPersistent");
        const restore = find("dbdRestore");
        verify(waitForRendering(once));
        verify(!once.enabled && !persist.enabled && !restore.enabled);
        mock.session = {active: false, version: 4, dbd_export: true, dbd_tables: {intel: false, nvidia: true}};
        mock.updated();
        verify(!check.enabled && !find("dbdExport").enabled);
        compare(find("dbdStatus").text, "DbdIntelMismatch");
        mock.session = {active: false, version: 4, dbd_export: true, dbd_tables: {intel: true, nvidia: false}};
        mock.updated();
        compare(find("dbdStatus").text, "DbdNvMismatch");
        mouseClick(check);
        verify(!once.enabled && !persist.enabled && find("dbdExport").enabled);
        mouseClick(check);
        mock.session = {active: false, version: 4, dbd_export: true, dbd_tables: {intel: true, nvidia: true}};
        mock.updated();
        mouseClick(check);
        mouseClick(once);
        compare(mock.requests, [["once", false, true]]);
        verify(!check.checked && !once.enabled);
        mock.dbdBoot = {target: "DBD7", mode: "once-nv", managed: true, available: true, nvidia_available: false};
        verify(find("dbdNext").text.includes("NVIDIA"));
        mouseClick(check);
        verify(!once.enabled && !persist.enabled);
        mouseClick(find("dbdOnly"));
        verify(!check.checked);
        mouseClick(check);
        mouseClick(persist);
        compare(mock.requests[1], ["persistent", true, true]);
        mock.dbdOperation = "persistent";
        verify(!restore.enabled && !check.enabled);
        mock.dbdOperation = "";
        mock.dbdBoot = {target: "DBD7", mode: "spent", managed: true, available: true, nvidia_active: true};
        sample({dbd: {current: "DBD7", stock: "DBD3", target: "DBD7", has_nvidia: true, exclusive: true, eligible: false, reason: "active"}});
        compare(find("dbdCurrent").text, "DBD7");
        verify(find("dbdNvCurrent").text.includes("DbdNvActive"));
        verify(find("dbdOffsets").text.includes("DbdUnconfirmed"));
        sample({dbd: {current: "DBD7", stock: "DBD3", target: "DBD7", has_nvidia: true, exclusive: true, eligible: false, reason: "active",
                      nvidia: {default_W: 115, enforced_W: 150},
                      nvpcf: {ctgp_offset_W: 35, tpp_offset_W: 58, matches_18_plus: true}},
                power_W: {"package-0": 48, nvidia: 120}});
        verify(find("dbdOffsets").text.includes("DbdMatched"));
        verify(find("dbdOffsets").text.includes("+58 W"));
        verify(find("dbdPower").text.includes("48 W") && find("dbdPower").text.includes("120 W"));
        verify(find("dbdGpuLimits").text.includes("115 W") && find("dbdGpuLimits").text.includes("150 W"));
        sample({power_W: {"package-0": 18}});
        verify(!find("dbdPower").text.includes("120 W"));
        compare(find("dbdNext").text, "DbdStock");
        mock.dbdStaged = true;
        wait(30);
        mouseClick(find("dbdReboot"));
        const reboot = findChild(win, "dbdRebootDialog");
        tryVerify(() => reboot.opened);
        reboot.reject();
        compare(mock.requests.length, 2);
        tryVerify(() => !reboot.visible);
        mock.dbdStaged = false;
        mock.dbdBoot = {target: "DBD7", mode: "persistent-nv", managed: true, available: false, nvidia_requested: true};
        verify(find("dbdNvCurrent").text.includes("DbdNvFailed"));
        compare(find("dbdNext").text, "Unread");
        sample({dbd: {current: "unknown", exclusive: true, eligible: false, reason: "unsupported"}});
        mock.session = {};
        mock.updated();
        verify(restore.enabled);
        wait(30);
        mouseClick(restore);
        compare(mock.requests[2], ["stock", true, false]);
        dialog.close();
    }
    function test_linuxInstallTabs() {
        if (win.windows) return;
        const previousVersion = Qt.application.version;
        try {
            Qt.application.version = "v1.2.3";
            win.height = win.minimumHeight;
            win.show();
            sample({module: true, linux_setup: {target: "arch", cpu: "aarch64", pkgrel: "2", unit: true, loaded: true}});
            const help = findChild(win, "linuxHelp");
            findChild(win, "linuxInstallMenu").triggered();
            tryVerify(() => help.opened);
            compare(help.target, "arch");
            verify(help.steps[0].command.endsWith("-aarch64.pkg.tar.zst"));
            for (const [target, file, header] of [
                ["deb13", ".deb13_arm64.deb", "linux-headers"],
                ["ubuntu26.04", ".ubuntu26.04_arm64.deb", "linux-headers"],
                ["fc44", ".fc44.aarch64.rpm", "kernel-devel"],
                ["source", "sudo make install", "insmod"],
                ["arch", "-aarch64.pkg.tar.zst", "linux-headers"]
            ]) {
                const tab = findChild(help.contentItem, "linuxTab_" + target);
                verify(tab.visible);
                verify(waitForRendering(tab));
                mouseClick(tab);
                tryCompare(help, "target", target);
                verify(tab.checked);
                verify(help.steps[0].command.endsWith(file));
                verify(help.steps[1].command.includes(header));
                verify(help.height <= win.height);
                verify(waitForRendering(help.contentItem));
                mouseClick(findChild(help.contentItem, "copyLinux0"));
                compare(mock.requests[mock.requests.length - 1], help.steps[0].command);
                sample({ac_online: true});
                compare(help.target, target);
            }
            mock.session = {active: true, version: 4};
            mock.updated();
            verify(help.steps.every(x => !x.command.includes("sudo")));
            verify(!findChild(help.contentItem, "linuxTab_arch").visible);
            help.close();
            win.hide();
        } finally {
            Qt.application.version = previousVersion;
        }
    }
    function test_linuxHelp() {
        win.show();
        mock.session = {service_unavailable: true};
        sample({module: false, linux_setup: {target: "", unit: false, loaded: false}});
        let action = findChild(win, "linuxHelpButton");
        if (win.windows) {
            verify(!action.visible);
            return;
        }
        tryVerify(() => action.visible);
        verify(waitForRendering(action));
        mouseClick(action);
        let help = findChild(win, "linuxHelp");
        tryVerify(() => help.opened);
        compare(help.steps.length, 5);
        let link = findChild(help.contentItem, "linuxSetupLink");
        compare(link.text, "Linux README");
        const previousVersion = Qt.application.version;
        try {
            Qt.application.version = "v1.2.3";
            sample({module: false, linux_setup: {target: "fc44", pkgrel: "1", unit: false}});
            compare(link.text, "GitHub Releases");
            verify(help.steps[2].command.endsWith(".rpm && sudo modprobe dell_fan"));
        } finally {
            Qt.application.version = previousVersion;
        }
        verify(waitForRendering(help.contentItem));
        verify(help.height <= win.height);
        let copy = findChild(help.contentItem, "copyLinux0");
        verify(copy.visible);
        mouseClick(copy);
        compare(mock.requests, ["sudo modprobe dell_fan"]);
        compare(copy.text, "CommandCopied");
        sample({module: true, linux_setup: {unit: true}});
        compare(help.steps[0].label, "StartService");
        mock.session = {active: false, version: 4};
        mock.updated();
        compare(help.steps.length, 0);
        verify(!action.visible);
        help.close();
        win.hide();
    }
    function test_signIn() {
        mock.startupRequest = "";
        mock.startupState = "off";
        win.page = 4;
        compare(mock.startupRequest, win.windows ? "status" : "");
        let box = findChild(win, "loginOption");
        verify(box && !box.checked);
        if (!win.windows)
            return;
        let dialog = findChild(win, "startupDialog");
        box.clicked();
        compare(mock.startupRequest, "status");
        dialog.accepted();
        compare(mock.startupRequest, "on");
        verify(!box.checked);
        mock.startupState = "on";
        verify(box.checked);
        box.clicked();
        compare(mock.startupRequest, "off");
        mock.startupState = "off";
    }
    function test_timer() {
        compare(win.payload(false).seconds, win.windows ? 0 : 30);
        win.timed = false;
        compare(win.payload(true).seconds, 30);
        compare(win.payload(false).seconds, 0);
    }
    function test_warrantySync() {
        for (const webView2 of [false, true]) {
            mock.webView2 = webView2;
            mock.syncMode = "";
            win.syncWarranty();
            compare(mock.syncMode, "embedded");
        }
    }
    function test_controlNotices() {
        mock.session = {active: true, version: 4, full: true, fixed_max: true};
        mock.updated();
        compare(win.notice, win.windows ? "MaximumActive" : "MaximumActive CutoffHint");
        mock.session = {active: true, version: 4, full: true, fixed_max: false};
        mock.updated();
        compare(win.notice, "CutoffHint");
        mock.session = {active: false, version: 4, error: true, message: "Temperature reached 90 C"};
        mock.updated();
        compare(win.notice, "ThermalCutoff");
        compare(mock.notification, "ThermalCutoff");
    }
    function test_missingFan() {
        const all = mock.data.fans;
        sample({fans: {fan1: all.fan1, fan2: all.fan2}});
        verify(!win.ready);
        compare(win.fans.length, 3);
        sample({fans: {fan1: all.fan1, fan2: all.fan2, fan3: {}}});
        verify(!win.ready);
        sample({fans: all});
        verify(win.ready);
    }
    function test_partialProbe() {
        const tables = mock.tables;
        const all = mock.data.fans;
        win.setTarget("fan1", 2, 3500);
        sample({fans: {fan1: all.fan1, fan2: all.fan2}});
        mock.tables = {"1": tables["1"], "2": tables["2"]};
        mock.discovered();
        verify(!win.ready);
        compare(win.fans.length, 3);
        mock.tables = tables;
        mock.discovered();
        sample({fans: all});
        verify(win.ready);
        compare(win.payload(false).rpm, ["1=3500"]);
    }
    function test_reconnect() {
        const tables = mock.tables;
        win.setTarget("fan1", 2, 3500);
        win.setTarget("fan2", 0, 0);
        win.setTarget("fan3", 2, 0);
        const expected = win.payload(false);
        mock.session = {active: true, version: 4};
        mock.updated();
        mock.session = {};
        mock.tables = {};
        mock.discovered();
        mock.updated();
        verify(!win.ready && win.unconfirmed);
        compare(win.statusText, "RestoreUnconfirmed");
        compare(mock.notification, "ControllerDisconnected");
        mock.tables = tables;
        mock.discovered();
        mock.session = {active: false, version: 4};
        mock.updated();
        verify(win.ready && !win.unconfirmed);
        compare(win.payload(false), expected);
    }
    function test_failedRestore() {
        mock.session = {active: false, version: 4, restore_failed: true};
        mock.updated();
        mock.session = {};
        mock.updated();
        verify(win.unconfirmed);
        verify(!win.ready);
    }
    function test_channelChange() {
        win.sensor = 1;
        sample({temperatures_C: {temp1: 50, temp2: 40, gpu: 45}});
        compare(win.sensors[win.sensor], "gpu");
        sample({temperatures_C: {temp1: 50}});
        compare(win.sensor, 0);
    }
    function test_chargeRange() {
        mock.charge = {mode: "Standard", standard: true, start: 75, stop: 90,
                       minStart: 50, maxStart: 95, minStop: 55, maxStop: 100};
        win.page = 3;
        win.show();
        let band = findChild(win, "chargeRange");
        verify(band);
        tryVerify(() => band.width > 250 && band.visible);
        verify(waitForRendering(band));
        compare(band.first.value, 75);
        compare(band.second.value, 90);
        function drag(handle, target) {
            let x = handle.x + handle.width / 2;
            let end = 9 + (band.width - 18) * (target - 50) / 50;
            mouseDrag(band, x, 13, end - x, 0, Qt.LeftButton);
        }
        drag(band.first.handle, 55);
        compare(band.first.value, 55);
        drag(band.second.handle, 51);
        compare(band.second.value, 60);
        drag(band.second.handle, 80);
        compare(band.second.value, 80);
        drag(band.first.handle, 94);
        compare(band.first.value, 75);
        mock.updated();
        compare(mock.requests.length, 0);
        let apply = findChild(win, "applyCharge");
        verify(apply.enabled);
        apply.clicked();
        let dialog = findChild(win, "chargeDialog");
        tryVerify(() => dialog.opened);
        compare(mock.requests.length, 0);
        dialog.accept();
        compare(mock.requests, [[75, 80]]);
        mock.chargeOperation = "writing";
        mock.busy = true;
        // Both properties share the same change signal in the native backend.
        mock.charge = Object.assign({}, mock.charge);
        wait(40);
        verify(!apply.enabled && !band.enabled);
        sample({temperatures_C: {temp1: 61}});
        verify(win.online);
        compare(win.cpu, 61);
        compare(band.second.value, 80);
        mock.charge = Object.assign({}, mock.charge, {mode: "Custom", stop: 80, status: "saved"});
        mock.busy = false;
        mock.chargeOperation = "";
        tryVerify(() => band.enabled && !apply.enabled);
        compare(band.second.value, 80);
        win.hide();
    }
    function test_chargePresets() {
        const limits = {mode: "Custom", standard: true, custom: true, express: true,
                        start: 70, stop: 90, minStart: 50, maxStart: 95, minStop: 55, maxStop: 100};
        mock.charge = limits;
        win.page = 3;
        win.show();
        const band = findChild(win, "chargeRange");
        verify(waitForRendering(band));
        const apply = findChild(win, "applyCharge");
        const dialog = findChild(win, "chargeDialog");
        function preset(id) { return findChild(win.contentItem, "chargePreset_" + id); }
        const width = band.width;
        verify(preset("custom").picked && !apply.enabled);
        for (const [id, pair] of [["daily", [60, 80]], ["desk", [50, 60]],
                                  ["travel", [0, 0]], ["express", [-2, -2]]]) {
            mouseClick(preset(id));
            verify(preset(id).picked && apply.enabled);
            if (pair[0] > 0) compare([band.first.value, band.second.value], pair);
            compare(band.width, width);
            mouseClick(apply);
            tryVerify(() => dialog.opened);
            compare([dialog.low, dialog.high], pair);
            verify(dialog.valid);
            compare(mock.requests.length, 0);
            dialog.reject();
            tryVerify(() => !dialog.visible);
        }
        mouseClick(preset("custom"));
        compare([band.first.value, band.second.value], [70, 90]);
        verify(!apply.enabled);
        mouseClick(preset("express"));
        mouseClick(apply);
        tryVerify(() => dialog.opened);
        mock.session = Object.assign({}, mock.session, {active: true});
        mock.updated();
        verify(!dialog.valid);
        dialog.accept();
        compare(mock.requests.length, 0);
        tryVerify(() => !dialog.visible);
        mock.session = Object.assign({}, mock.session, {active: false});
        mock.updated();
        mock.charge = {mode: "Standard", standard: true, express: true, custom: false};
        tryVerify(() => !!preset("express") && preset("express").width > 0 && !preset("custom"));
        verify(waitForRendering(preset("express")));
        verify(!findChild(win, "chargeRange").visible);
        mouseClick(preset("express"));
        mouseClick(findChild(win, "applyCharge"));
        tryVerify(() => dialog.opened);
        mouseClick(findChild(dialog.contentItem, "confirmCharge"));
        compare(mock.requests, [[-2, -2]]);
        mock.charge = {mode: "Fast", standard: true, express: true, custom: false};
        tryVerify(() => preset("express").picked && !findChild(win, "applyCharge").enabled);
        mock.charge = Object.assign({}, limits, {minStart: 55, standard: false, express: false});
        tryVerify(() => !preset("express") && !preset("desk") && !!preset("travel"));
        verify(waitForRendering(preset("travel")));
        mouseClick(preset("travel"));
        const fallback = findChild(win, "chargeRange");
        compare([fallback.first.value, fallback.second.value], [90, 100]);
        mock.charge = {status: "unsupported"};
        tryVerify(() => !preset("travel"));
        win.hide();
    }
    function test_batteryReadings() {
        win.page = 3;
        win.show();
        const runtime = findChild(win, "runtimeValue");
        function metric(i) { return findChild(win.contentItem, "batteryMetric_" + i).text; }
        compare(metric(1), "—");
        const row = {cycles: 32, now_Wh: 39, full_Wh: 65, full_design_Wh: 70, power_W: -15,
                     status: "Discharging", percent: 60};
        sample({ac_online: false, batteries: {BAT0: row}});
        compare(metric(1), "32CyclesSuffix");
        compare(metric(2), "65 Wh");
        compare(metric(3), "70 Wh");
        compare(runtime.text, "EstimatingRuntime");
        for (const [minutes, expected] of [[59, "RuntimeMinutes"], [60, "RuntimeHours"]]) {
            sample({batteries: {BAT0: Object.assign({}, row, {minutes_left: minutes})}});
            compare(runtime.text, expected);
        }
        sample({ac_online: true, batteries: {BAT0: {status: "Charging", power_W: 30}}});
        compare(runtime.text, "30 W");
        compare(metric(1), "—");
        const batteryChannel = findChild(win.contentItem, "powerChannel_4");
        verify(waitForRendering(batteryChannel));
        mouseClick(batteryChannel);
        compare(win.powerIndex, 4);
        compare(win.powers[win.powerIndex], 30);
        win.hide();
    }
    function test_healthHistory() {
        win.page = 3;
        win.show();
        const dialog = findChild(win, "batteryHistoryDialog");
        const trend = findChild(win, "batteryTrend");
        const delta = findChild(win, "historyDelta");
        const open = findChild(win, "openBatteryHistory");
        verify(waitForRendering(open));
        mouseClick(open);
        tryVerify(() => dialog.opened);
        verify(!trend.visible);
        const entries = [{date: "2026-01-01", wh: 82}, {date: "2026-06-01", wh: 81},
                         {date: "2026-07-01", wh: 79}, {date: "2026-07-30", wh: 78.5}];
        mock.batteryHistory = [entries[0]];
        verify(!trend.visible);
        compare(delta.text, "—");
        mock.batteryHistory = entries;
        compare(trend.count, 3);
        compare(delta.text, "-2.50 Wh");
        verify(waitForRendering(trend));
        for (const [days, total] of [[30, 2], [365, 4], [90, 3]]) {
            mouseClick(findChild(dialog.contentItem, "historyDays" + days));
            compare(trend.count, total);
            compare(trend.point.wh, 78.5);
        }
        mouseClick(trend, trend.plotLeft, 20);
        compare(trend.point.wh, 81);
        keyClick(Qt.Key_Right);
        compare(trend.point.wh, 79);
        keyClick(Qt.Key_End);
        compare(trend.point.wh, 78.5);
        keyClick(Qt.Key_Home);
        compare(trend.point.wh, 81);
        mock.batteryHistory = [];
        verify(!trend.visible);
        dialog.close();
        win.hide();
    }
    function test_adapterUnplugged() {
        compare(win.adapterWatts, 130);
        sample({ac_online: false});
        compare(win.adapterWatts, undefined);
        // Linux reports the numeric sysfs value.
        sample({ac_online: 1});
        compare(win.adapterWatts, 130);
        sample({ac_online: 0});
        compare(win.adapterWatts, undefined);
    }
}
