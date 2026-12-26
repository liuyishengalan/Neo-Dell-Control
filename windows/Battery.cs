using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;

namespace DellControl {
// Keep slow battery providers independent of the CPU counters and the fan guard.
sealed class Battery {
    internal sealed class Reading {
        internal readonly Dictionary<string, double> Values = new Dictionary<string, double>();
        internal string Key;
    }

    readonly Power power;
    int tick;
    byte[] info;
    string key;
    public Battery(Power source) { power = source; }

    [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode)]
    static extern int CM_Get_Device_Interface_List_SizeW(out uint size, ref Guid id, string device, uint flags);
    [DllImport("cfgmgr32.dll", CharSet=CharSet.Unicode)]
    static extern int CM_Get_Device_Interface_ListW(ref Guid id, string device, [Out]char[] paths, uint size, uint flags);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security,
                                             uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll")]
    static extern bool DeviceIoControl(SafeFileHandle device, uint code, [In]uint[] input, int bytes,
                                       [Out]byte[] output, int size, out int used, IntPtr asyncState);

    // Read-only queries from the Windows SDK's poclass.h. Never combine two packs.
    static byte[] Query(SafeFileHandle h, uint code, int length, params uint[] args) {
        int used;
        var data = new byte[length];
        if (!DeviceIoControl(h, code, args, args.Length * 4, data, data.Length, out used, IntPtr.Zero) ||
            used < 1 || used > length) return null;
        Array.Resize(ref data, used);
        return data;
    }
    const uint QueryTag = 0x294040, QueryInfo = 0x294044, QueryStatus = 0x29404C;
    void Refresh(bool needStatus, out byte[] status) {
        status = null;
        info = null;
        key = null;
        Guid id = new Guid("72631e54-78a4-11d0-bcf7-00aa00b7b32a");
        uint size;
        if (CM_Get_Device_Interface_List_SizeW(out size, ref id, null, 0) != 0 || size < 2 || size > 65536)
            return;
        var paths = new char[size];
        if (CM_Get_Device_Interface_ListW(ref id, null, paths, size, 0) != 0) return;
        foreach (string path in new string(paths).Split(new[]{'\0'}, StringSplitOptions.RemoveEmptyEntries)) {
            using (var h = CreateFile(path, 0x80000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
                if (h.IsInvalid) continue;
                var result = Query(h, QueryTag, 4, 0);
                if (result == null || result.Length != 4) continue;
                var tag = BitConverter.ToUInt32(result, 0);
                if (tag == 0) continue;
                var data = Query(h, QueryInfo, 36, tag, 0, 0);
                if (data == null || data.Length != 36 || (BitConverter.ToUInt32(data, 0) & 0xA0000000) != 0x80000000)
                    continue;
                if (info != null) {
                    info = status = null;
                    key = null;
                    return;
                }
                info = data;
                // Only a hash of BatteryUniqueID may cross the bridge.
                var identity = Query(h, QueryInfo, 256, tag, 7, 0);
                if (identity != null && identity.Length > 2) {
                    using (var sha = SHA256.Create()) key = Convert.ToBase64String(sha.ComputeHash(identity));
                }
                if (needStatus) status = Query(h, QueryStatus, 16, tag, 0, 0, 0, 0);
            }
        }
    }

    static bool Positive(Dictionary<string, double> v, string name) {
        double value;
        return v.TryGetValue(name, out value) && value > 0 && value < 0x7FFFFFFF;
    }
    internal static bool NeedsStatus(Dictionary<string, double> values) {
        double flow, watts, remaining;
        if (!values.TryGetValue("flow", out flow)) return true;
        if (!values.TryGetValue("rem", out remaining) || Double.IsNaN(remaining)) return true;
        return flow != 0 && (!values.TryGetValue("watts", out watts) || !(flow * watts > 0));
    }
    internal static void Supplement(Dictionary<string, double> v, byte[] data, byte[] status) {
        if (!Positive(v, "cycles")) v.Remove("cycles");
        if (!Positive(v, "design")) v.Remove("design");
        if (!Positive(v, "cap")) v.Remove("cap");
        if (data == null || data.Length != 36) return;
        uint cycle = BitConverter.ToUInt32(data, 32);
        if (!v.ContainsKey("cycles") && cycle > 0 && cycle < 0x7FFFFFFF) v["cycles"] = cycle;
        bool relative = (BitConverter.ToUInt32(data, 0) & 0x40000000) != 0;
        uint design = BitConverter.ToUInt32(data, 12), full = BitConverter.ToUInt32(data, 16);
        if (relative) {
            foreach (var name in new[]{"design", "cap", "rem", "watts"}) v.Remove(name);
            if (design > 0 && design < int.MaxValue && full > 0 && full < int.MaxValue)
                v["health"] = Power.Health(full, design);
        } else {
            if (!v.ContainsKey("design") && design > 0 && design <= 1000000) v["design"] = design / 1000.0;
            if (!v.ContainsKey("cap") && full > 0 && full <= 1000000) v["cap"] = full / 1000.0;
        }
        if (status != null && status.Length == 16) {
            uint flags = BitConverter.ToUInt32(status, 0);
            uint capacity = BitConverter.ToUInt32(status, 4), mv = BitConverter.ToUInt32(status, 8);
            int rate = BitConverter.ToInt32(status, 12);
            v["ac"] = (flags & 1) != 0 ? 1 : 0;
            v["flow"] = (flags & 2) != 0 ? -1 : (flags & 4) != 0 ? 1 : 0;
            if (relative) {
                if (full > 0 && full < int.MaxValue && capacity < int.MaxValue)
                    v["pct"] = Math.Min(100, 100.0 * capacity / full);
            } else {
                if (rate != int.MinValue) v["watts"] = rate / 1000.0;
                if (capacity <= 1000000) v["rem"] = capacity / 1000.0;
            }
            if (mv > 0 && mv < 1000000) v["volts"] = mv / 1000.0;
        }
        if (Positive(v, "cap")) {
            if (Positive(v, "design")) v["health"] = Power.Health(v["cap"], v["design"]);
            if (v.ContainsKey("rem")) v["pct"] = Math.Min(100, 100 * v["rem"] / v["cap"]);
        }
    }
    public Reading Read() {
        var result = new Reading();
        power.ReadBattery(result.Values);
        bool needStatus = NeedsStatus(result.Values);
        // Relative packs only provide ratios. A new native query cannot supply watts.
        if (info != null && (BitConverter.ToUInt32(info, 0) & 0x40000000) != 0 &&
            result.Values.ContainsKey("flow") && Positive(result.Values, "pct")) needStatus = false;
        byte[] status = null;
        try {
            if (tick++ % 30 == 0 || needStatus) Refresh(needStatus, out status);
        } catch { info = null; key = null; }
        Supplement(result.Values, info, status);
        result.Key = key;
        return result;
    }
}
}
