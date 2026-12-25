#if CHECK && QT_BRIDGE
using System;
using System.Linq;
namespace DellControl {
// Linked into the test executable only. Neither process accesses Dell firmware.
sealed class TestPort : IDisposable {
    public Layout layout = new Layout {probes = new[] {0, 2}};
    public bool verified { get { return true; } }
    public string Trace = "";
    int[] levels = {1, 2};
    int[] rpm = {4300, 3700};
    public TestPort() {
        Wmi.Maker = "Dell";
        Wmi.Model = "Dell Pro Max 16 Plus MB16250";
        layout.tables.Add(0, new[] {0, 4300, 5600});
        layout.tables.Add(1, new[] {0, 2400, 3700, 5400});
        if (Environment.GetEnvironmentVariable("TEST_THREE") == "1") {
            layout.tables.Add(2, new[] {0, 2300, 3100, 4100});
            levels = new[] {1, 2, 1};
            rpm = new[] {4300, 3700, 2300};
        }
    }
    public int[] Sample() {
        var sample = Enumerable.Repeat(-1, 42).ToArray();
        sample[0] = Environment.GetEnvironmentVariable("TEST_HOT") == "1" ? 91 : 50;
        sample[2] = 39;
        levels.CopyTo(sample, 26);
        rpm.CopyTo(sample, 10);
        return sample;
    }
    public AdapterPower ReadAdapter() {
        return Trace.Contains("take") ? new AdapterPower(130, 130, 3) : new AdapterPower(65, 65, 3);
    }
    public void Take() { Trace += "take "; }
    public void Set(int id, int level) { levels[id] = level; rpm[id] = layout.tables[id][level]; }
    public void SetTarget(int id, int target) { rpm[id] = target; }
    public void ChangeProfile(int mode) { Trace += "profile " + mode + " "; }
    public bool Restore() {
        Trace += "restore";
        return Environment.GetEnvironmentVariable("TEST_FAIL_RESTORE") != "1";
    }
    public void Dispose() {}
}
}
#endif
