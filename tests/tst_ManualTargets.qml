import QtTest
import "../gui/ManualTargets.js" as Targets

TestCase {
    name: "ManualTargets"
    readonly property var levels: [0, 2800, 5600]
    readonly property var full: ({mode: 1, value: 2})
    readonly property var low: ({mode: 1, value: 0})
    readonly property var stop: ({mode: 2, value: 0})
    readonly property var hold: ({mode: 0, value: 0})

    function test_level3Refusal() {
        let fans = ["fan1", "fan2", "fan3"];
        let hint = "Fan {0} level {1} rejected.";
        let state = {error: true, message: "[Errno 5] level fan=2 value=3 Input/output error"};
        function rejected() { return Targets.rejectedLevelThree(state, fans, hint); }
        compare(rejected(), 2);
        state.restore_failed = true;
        compare(rejected(), 0);
        state.restore_failed = false;
        for (let message of ["[Errno 5] level fan=2 value=2 Input/output error",
                             "[Errno 5] rpm fan=2 value=3 Input/output error",
                             "[Errno 13] level fan=2 value=3 Permission denied",
                             "level fan=2 value=30", "Authorization denied"]) {
            state.message = message;
            compare(rejected(), 0);
        }
        state.message = "Fan 3 requested level 3, reported level 2 at 3600 RPM";
        compare(rejected(), 3);
        state.message = "Fan 2 level 3 rejected.";
        compare(rejected(), 2);
        state.error = false;
        compare(rejected(), 0);
    }
    function test_maxRpmPlan() {
        let fans = ["fan1", "fan2", "fan3"];
        let tables = {1: levels, 2: [0, 2350, 3820, 5400], 3: [0, 2100, 3100, 4100]};
        compare(Targets.maxRpmPlan(fans, tables), {
            level: [], rpm: ["1=5600", "2=5400", "3=4100"],
            level_curve: [], curve: [], seconds: 30
        });
        compare(Targets.maxRpmPlan(["fan1"], tables), null);
        tables[2] = [0, 3300];
        compare(Targets.maxRpmPlan(fans, tables), null);
        compare(Targets.maxRpmPlan([], {}), null);
    }
    function test_switchAtMaximum() {
        let rpm = Targets.targetForMode(levels, 3000, full, null, true);
        compare(rpm, {mode: 2, value: 5600});
        compare(Targets.targetForMode(levels, 3000, rpm, full, false), full);
        compare(Targets.targetForMode(levels, 3000, rpm, full, true), null);
    }
    function test_holdAndLevelZero() {
        compare(Targets.targetForMode(levels, 0, low, null, true), {mode: 2, value: 2800});
        compare(Targets.targetForMode(levels, 3000, hold, null, true), {mode: 2, value: 3000});
        compare(Targets.targetForMode(levels, 0, stop, hold, false), hold);
        compare(Targets.targetForMode(levels, 0, low, stop, true), stop);
        compare(Targets.targetForMode(levels, 0, stop, low, false), low);
    }
    function test_levelOnly() {
        compare(Targets.targetForMode([], 0, hold, null, true), null);
        compare(Targets.targetForMode([0, 3300], 2000, low, stop, true), null);
    }
    function test_legacyPreset() {
        let rpm = {mode: 2, value: 3200};
        compare(Targets.targetForMode(levels, 2000, rpm, undefined, false), full);
        compare(Targets.targetForMode(levels, 2000, full, rpm, true), rpm);
    }
}
