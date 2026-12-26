using System;
using System.IO;
using System.Linq;
using System.Management;
using System.Threading;
using Map = System.Collections.Generic.Dictionary<string, object>;

namespace DellControl {
sealed class Charge {
    const string Mode = "PrimaryBattChargeCfg", Start = "CustomChargeStart", Stop = "CustomChargeStop";
    string mode;
    int start, stop, minStart, maxStart, minStop, maxStop;
    bool standard;

#if CHECK
    string fakeMode = "Standard";
    int fakeStart = 75, fakeStop = 90;
    void Read() {
        mode = fakeMode; start = fakeStart; stop = fakeStop;
        standard = true; minStart = 50; maxStart = 95; minStop = 55; maxStop = 100;
    }
    void SetAttribute(string key, string value) {
        if (key == Mode) fakeMode = value;
        if (key == Start && int.Parse(value) > fakeStop - 5) throw new IOException();
        if (key == Stop && int.Parse(value) < fakeStart + 5) throw new IOException();
        if (key == Start) fakeStart = int.Parse(value);
        if (key == Stop) {
            if (Environment.GetEnvironmentVariable("TEST_CHARGE_FAIL") == "1" && value == "60")
                throw new IOException();
            fakeStop = int.Parse(value);
        }
    }
#else
    void Bounds(ManagementObject attr, out int current, out int low, out int high) {
        if (mode == "Custom" && Convert.ToBoolean(attr["ReadOnly"])) throw new IOException();
        current = Convert.ToInt32(attr["CurrentValue"]);
        low = Convert.ToInt32(attr["LowerBound"]);
        high = Convert.ToInt32(attr["UpperBound"]);
        if (current < low || current > high) throw new IOException();
    }
    // Each BIOS provider enumeration can take seconds. Fetch related attributes
    // together, falling back to single-key queries on older providers.
    bool singleKeys;
    void Pair(string cls, string a, string b, Action<ManagementObject> consume) {
        if (!singleKeys) {
            bool first = false, second = false;
            try {
                using (var q = new ManagementObjectSearcher(Wmi.Bios, "SELECT * FROM " + cls +
                       " WHERE AttributeName='" + a + "' OR AttributeName='" + b + "'"))
                using (var rows = q.Get())
                    foreach (ManagementObject row in rows) using (row) {
                        string key = (string)row["AttributeName"];
                        if (key != a && key != b) continue;
                        consume(row);
                        first |= key == a;
                        second |= key == b;
                    }
                if (first && second) return;
            } catch (ManagementException) { }
            singleKeys = true;
        }
        foreach (string name in new[] {a, b}) {
            using (var q = new ManagementObjectSearcher(Wmi.Bios, "SELECT * FROM " + cls +
                   " WHERE AttributeName='" + name + "'"))
            using (var rows = q.Get()) {
                bool found = false;
                foreach (ManagementObject row in rows) using (row) {
                    if ((string)row["AttributeName"] != name) continue;
                    consume(row);
                    found = true;
                }
                if (!found && name != "AdvBatteryChargeCfg") throw new IOException();
            }
        }
    }
    void Read() {
        if (!Wmi.Target || !Wmi.Admin) throw new IOException();
        Pair("EnumerationAttribute", Mode, "AdvBatteryChargeCfg", attr => {
            if ((string)attr["AttributeName"] != Mode) {
                if (Convert.ToString(attr["CurrentValue"]).Trim() == "Enabled") throw new IOException();
                return;
            }
            var options = (string[])attr["PossibleValue"];
            mode = (string)attr["CurrentValue"];
            if (Convert.ToBoolean(attr["ReadOnly"]) || !options.Contains("Custom") || !options.Contains(mode))
                throw new IOException();
            standard = options.Contains("Standard");
        });
        Pair("IntegerAttribute", Start, Stop, attr => {
            if ((string)attr["AttributeName"] == Start) Bounds(attr, out start, out minStart, out maxStart);
            else Bounds(attr, out stop, out minStop, out maxStop);
        });
    }
    ManagementObject api;
    void SetAttribute(string key, string value) {
        if (api == null) api = Wmi.First("BIOSAttributeInterface", Wmi.Bios);
        using (var args = api.GetMethodParameters("SetAttribute")) {
            args["AttributeName"] = key; args["AttributeValue"] = value;
            args["SecType"] = 0u; args["SecHndCount"] = 0u; args["SecHandle"] = new byte[0];
            using (var r = api.InvokeMethod("SetAttribute", args, null))
                if (r == null || r["Status"] == null || Convert.ToUInt32(r["Status"]) != 0)
                    throw new IOException();
        }
    }
#endif
    void Write(string key, string value) {
        SetAttribute(key, value);
        // Most machines return the committed values immediately. Give slow
        // firmware a bounded second read without ever replaying the write.
        for (int attempt = 0; attempt < 2; ++attempt) {
            if (attempt != 0) Thread.Sleep(300);
            try {
                ReadBounds();
                if ((key == Mode ? mode : (key == Start ? start : stop).ToString()) == value) return;
            } catch (IOException) {
                if (attempt != 0) throw;
            }
        }
        throw new IOException();
    }

    void ReadBounds() {
        Read();
        minStart = Math.Max(50, minStart);
        maxStop = Math.Min(100, maxStop);
        maxStart = Math.Min(maxStart, maxStop - 5);
        minStop = Math.Max(minStop, minStart + 5);
        if (minStart > maxStart || minStop > maxStop || !Allowed(start, stop))
            throw new IOException();
    }
    bool Allowed(int begin, int end) {
        return begin >= minStart && begin <= maxStart && end >= minStop && end <= maxStop &&
               end - begin >= 5;
    }
    void Set(string target, int begin, int end) {
        if (mode != "Custom" && (target == "Custom" || begin != start || end != stop))
            Write(Mode, "Custom");
        if (!Allowed(begin, end)) throw new IOException();
        // Keep the five-point gap valid at each intermediate write in either direction.
        if (end > stop) Write(Stop, end.ToString());
        if (begin != start) Write(Start, begin.ToString());
        if (end != stop) Write(Stop, end.ToString());
        if (mode != target) Write(Mode, target);
        if (mode != target || (target == "Custom" && (start != begin || stop != end)))
            throw new IOException();
    }
    public Map Request(int low, int high) {
        bool query = low == -1 && high == -1;
        bool reset = low == 0 && high == 0;
#if CHECK
        int delay;
        if (int.TryParse(Environment.GetEnvironmentVariable("TEST_CHARGE_DELAY_MS"), out delay))
            Thread.Sleep(delay);
#endif
        try { ReadBounds(); } catch { return new Map {{"status", query ? "unsupported" : "failed"}}; }
        string status = "ready";
        if (!query) {
            if (reset ? !standard : !Allowed(low, high)) throw new IOException(L.Get("InvalidSettings"));
            string previous = mode;
            int begin = start, end = stop;
            try {
                if (reset) Set("Standard", start, stop);
                else Set("Custom", low, high);
                status = "saved";
            } catch {
                status = "failed";
                try { ReadBounds(); Set(previous, begin, end); }
                catch { return new Map {{"status", "failed"}}; }
            }
#if !CHECK
            finally {
                if (api != null) api.Dispose();
                api = null;
            }
#endif
        }
        return new Map {{"mode", mode}, {"start", start}, {"stop", stop}, {"status", status},
                        {"standard", standard}, {"minStart", minStart}, {"maxStart", maxStart},
                        {"minStop", minStop}, {"maxStop", maxStop}};
    }
}
}
