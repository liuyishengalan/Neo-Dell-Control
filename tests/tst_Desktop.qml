import QtQuick
import QtTest
import "../gui"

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
        mock.notification = "";
        mock.data = {model: "Test", bios: "1", module: true, ac_online: true,
                     fans: {fan1: {rpm: 2600}, fan2: {rpm: 2400}, fan3: {rpm: 2200}},
                     temperatures_C: {temp1: 50, gpu: 45}};
        mock.session = {active: false, version: 4, adapter_W: 130};
        mock.tables = {"1": [0, 4300, 5600], "2": [0, 2400, 3700, 5400], "3": [0, 2300, 3100, 4100]};
        win = createTemporaryObject(desktop, this);
        verify(win);
        mock.sampled();
        mock.discovered();
        mock.updated();
        verify(win.ready);
    }
    function sample(changes) {
        mock.data = Object.assign({}, mock.data, changes);
        mock.sampled();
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
