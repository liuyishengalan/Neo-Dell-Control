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
    public static Battery.Reading BatteryFixture() {
        string kind = Environment.GetEnvironmentVariable("TEST_BATTERY");
        if (String.IsNullOrEmpty(kind)) return null;
        var reading = new Battery.Reading();
        var info = new byte[36];
        var status = new byte[16];
        BitConverter.GetBytes(kind == "relative" ? 0xC0000000u : 0x80000000u).CopyTo(info, 0);
        BitConverter.GetBytes(80000).CopyTo(info, 12);
        BitConverter.GetBytes(72000).CopyTo(info, 16);
        BitConverter.GetBytes(kind == "relative" ? 0 : 42).CopyTo(info, 32);
        BitConverter.GetBytes(2).CopyTo(status, 0);
        BitConverter.GetBytes(36000).CopyTo(status, 4);
        BitConverter.GetBytes(12030).CopyTo(status, 8);
        BitConverter.GetBytes(kind == "unknown" ? int.MinValue : -12500).CopyTo(status, 12);
        if (kind == "partial") {
            reading.Values["cycles"] = 48;
            reading.Values["flow"] = -1;
            reading.Values["watts"] = double.NaN;
            reading.Values["rem"] = 36;
        }
        Battery.Supplement(reading.Values, info, Battery.NeedsStatus(reading.Values) ? status : null);
        return reading;
    }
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
