using System;
using System.IO;
using System.Linq;
using System.Management;
using System.Globalization;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using Map = System.Collections.Generic.Dictionary<string, object>;

namespace DellControl {
// One operation at a time on the same worker as battery configuration.
// UI keys are private identifiers, never WQL fragments or arbitrary BIOS names.
sealed class DellSettings {
    sealed class Setting {
        public string Name, Current;
        public string[] Options;
        public bool Locked;
        public int Minimum, Maximum, Step, Scale;
        public Map View() {
            var item = new Map {{"current", Current}, {"locked", Locked}};
            if (Options != null) item["options"] = Options;
            else {
                item["min"] = Minimum;
                item["max"] = Maximum;
                item["step"] = Step;
                item["scale"] = Scale;
            }
            return item;
        }
    }
    static readonly Dictionary<string, string> Names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) {
        {"KeyboardIllumination", "light"}, {"KeyboardIlluminationExt", "lightExt"},
        {"KbdBacklightTimeoutAc", "timeoutAc"}, {"KbdBacklightTimeoutBatt", "timeoutBattery"},
        {"FnLock", "fnLock"}, {"FnLockMode", "fnMode"}, {"FunctionKeyBehavior", "fnBehavior"},
        {"LidSwitch", "lid"}, {"PowerOnLidOpen", "open"}, {"UsbPowerShare", "usb"},
        {"HybridGraphics", "graphics"}, {"SwitchableGraphics", "switchable"},
        {"GraphicSpecMode", "direct"}, {"Optimus", "optimus"}, {"DockDisplayThruIntGfx", "dock"}
    };
    static readonly string[] PowerNames = {
        "CpuPowerLimit1", "CpuPowerLimit2", "PackagePowerLimit1", "PackagePowerLimit2",
        "PowerLimit1", "PowerLimit2", "PL1", "PL2"
    };
    static bool Token(string value) {
        return value != null && Regex.IsMatch(value, @"\A[A-Za-z0-9][A-Za-z0-9_% .+-]{0,47}\z");
    }
    static Setting Choice(string name, string current, string[] values, bool locked) {
        if (values == null || values.Length < 2 || values.Length > 32 || !values.All(Token)
            || values.Distinct(StringComparer.OrdinalIgnoreCase).Count() != values.Length
            || !values.Contains(current)) return null;
        return new Setting {Name=name, Current=current, Options=values, Locked=locked};
    }

    // A setup form mentioning PL1 is not a writable attribute. Require a
    // package-specific OEM integer with explicit units and a usable range.
    static Setting Limit(string name, string label, int value, int low, int high, int step, bool locked) {
        if (!Regex.IsMatch(name + " " + label, @"cpu|package", RegexOptions.IgnoreCase)
            || Regex.IsMatch(label, @"platform|override|enable|window|percent|%", RegexOptions.IgnoreCase))
            return null;
        int scale = Regex.IsMatch(label, @"\b(mW|milli\s*watts?)\b", RegexOptions.IgnoreCase) ? 1000 :
                    Regex.IsMatch(label, @"\b(W|watts?)\b", RegexOptions.IgnoreCase) ? 1 : 0;
        if (scale == 0 || low < 0 || value <= 0 || value < low || value > high || low >= high
            || high > 1000 * scale || step < 1 || step > high - low || (value-low) % step != 0) return null;
        // Some providers reserve 0 for automatic mode. It is not a wattage.
        return new Setting {Name=name, Current=value.ToString(CultureInfo.InvariantCulture),
            Minimum=low == 0 ? step : low, Maximum=high, Step=step, Scale=scale, Locked=locked};
    }
    static bool Active(Dictionary<string, Setting> items, string key, string disabled) {
        return !items.ContainsKey(key) || !String.Equals(items[key].Current, disabled, StringComparison.OrdinalIgnoreCase);
    }
    static void Prepare(Dictionary<string, Setting> items) {
        if (items.ContainsKey("lightExt")) items.Remove("light");
        if (items.ContainsKey("graphics")) items.Remove("switchable");
        if (items.ContainsKey("fnMode")) items.Remove("fnBehavior");
        // On models with both controls, direct external output is an option
        // under hybrid graphics. Some firmware exports only GraphicSpecMode.
        Setting video;
        if ((items.TryGetValue("graphics", out video) || items.TryGetValue("switchable", out video)) &&
            !String.Equals(video.Current, "Enabled", StringComparison.OrdinalIgnoreCase) &&
            !String.Equals(video.Current, "Hybrid", StringComparison.OrdinalIgnoreCase)) {
            items.Remove("direct");
            items.Remove("dock");
        }
        if (!Active(items, "fnLock", "Disabled")) items.Remove("fnMode");
        if (!Active(items, "lid", "Disabled") && items.ContainsKey("open")) items["open"].Locked = true;
        if (!Active(items, "light", "Disabled") || !Active(items, "lightExt", "Disabled")) {
            foreach (var key in new[]{"timeoutAc","timeoutBattery"})
                if (items.ContainsKey(key)) items[key].Locked = true;
        }
        if (!items.ContainsKey("pl1") || !items.ContainsKey("pl2") || items["pl1"].Scale != items["pl2"].Scale
            || items["pl1"].Name.TrimEnd('1') != items["pl2"].Name.TrimEnd('2')
            || Int32.Parse(items["pl1"].Current) > Int32.Parse(items["pl2"].Current)) {
            items.Remove("pl1"); items.Remove("pl2");
        }
    }
#if CHECK
    readonly Dictionary<string,string> fake = new Dictionary<string,string>();
    Dictionary<string, Setting> Read() {
        int delay;
        if (Int32.TryParse(Environment.GetEnvironmentVariable("TEST_SETTINGS_DELAY_MS"), out delay))
            System.Threading.Thread.Sleep(delay);
        var items = new Dictionary<string, Setting>();
        bool basic = Environment.GetEnvironmentVariable("TEST_BASIC_BIOS") == "1";
        bool legacy = Environment.GetEnvironmentVariable("TEST_LEGACY_GRAPHICS") == "1";
        foreach (var pair in Names) {
            string key = pair.Value;
            if (key == "lightExt" || key == "fnBehavior"
                || (legacy ? (key == "graphics" || key == "direct") :
                    (key == "switchable" || key == "optimus" || key == "dock"))
                || (basic && (key == "usb" || key == "graphics" || key == "direct"))
                || (key == "graphics" && Environment.GetEnvironmentVariable("TEST_DIRECT_ONLY") == "1")) continue;
            string[] options = key == "light" ? new[]{"Auto","Dim","Bright","Disabled"} :
                key.StartsWith("timeout") ? new[]{"1m","5s","30s","Never"} :
                key == "fnMode" ? new[]{"EnableSecondary","DisableStandard"} : new[]{"Enabled","Disabled"};
            string current;
            if (!fake.TryGetValue(pair.Key, out current)) current = options[0];
            items[key] = Choice(pair.Key, current, options, key == "usb" && Environment.GetEnvironmentVariable("TEST_LOCKED_USB")=="1");
        }
        if (!basic) foreach (string key in new[] {"pl1","pl2"}) {
            string name = "CpuPowerLimit" + key[2];
            string current;
            int value = fake.TryGetValue(name, out current) ? Int32.Parse(current) : key=="pl1" ? 35000 : 65000;
            var attr = Limit(name, Environment.GetEnvironmentVariable("TEST_PL_LABEL") ?? "CPU Power (mW)",
                             value, 10000, 95000, 125, false);
            if (attr != null) items[key] = attr;
        }
        return items;
    }
    void Set(string name, string value) {
        if (Environment.GetEnvironmentVariable("TEST_REJECT_SETTING") != "1") fake[name] = value;
    }
#else
    static Dictionary<string, Setting> Read() {
        if (!Wmi.Target || !Wmi.Admin) throw new IOException();
        var items = new Dictionary<string, Setting>();
        bool reportedSwitch = false;
        using (var query = new ManagementObjectSearcher(Wmi.Bios, "SELECT * FROM EnumerationAttribute"))
        using (var rows = query.Get())
            foreach (ManagementObject row in rows) using (row) {
                string name = Convert.ToString(row["AttributeName"]), key;
                if (!Names.TryGetValue(name, out key)) continue;
                if (key == "graphics" || key == "switchable") reportedSwitch = true;
                var item = Choice(name, row["CurrentValue"] as string, row["PossibleValue"] as string[],
                                  row["ReadOnly"] == null || Convert.ToBoolean(row["ReadOnly"]));
                if (item != null) items[key] = item;
            }
        // Do not treat an unreadable switch as an independent direct-output mode.
        if (reportedSwitch && !items.ContainsKey("graphics") && !items.ContainsKey("switchable")) {
            items.Remove("direct");
            items.Remove("dock");
        }
        // Older providers can lack IntegerAttribute altogether.
        try {
            using (var query = new ManagementObjectSearcher(Wmi.Bios, "SELECT * FROM IntegerAttribute"))
            using (var rows = query.Get())
                foreach (ManagementObject row in rows) using (row) {
                    string name = Convert.ToString(row["AttributeName"]);
                    if (!PowerNames.Contains(name, StringComparer.OrdinalIgnoreCase)) continue;
                    var item = Limit(name, Convert.ToString(row["DisplayName"]), Convert.ToInt32(row["CurrentValue"]),
                                     Convert.ToInt32(row["LowerBound"]), Convert.ToInt32(row["UpperBound"]),
                                     Convert.ToInt32(row["ScalarIncrement"]),
                                     row["ReadOnly"] == null || Convert.ToBoolean(row["ReadOnly"]));
                    if (item != null) items["pl" + name.Last()] = item;
                }
        } catch (ManagementException) { }
          catch (OverflowException) { }
        return items;
    }
    static void Set(string name, string value) {
        using (var api = Wmi.First("BIOSAttributeInterface", Wmi.Bios))
        using (var args = api.GetMethodParameters("SetAttribute")) {
            args["AttributeName"] = name;
            args["AttributeValue"] = value;
            args["SecType"] = 0u;
            args["SecHndCount"] = 0u;
            args["SecHandle"] = new byte[0];
            using (var result = api.InvokeMethod("SetAttribute", args, null))
                if (result == null || result["Status"] == null || Convert.ToUInt32(result["Status"]) != 0)
                    throw new IOException();
        }
    }
#endif

    static bool Valid(Dictionary<string, Setting> items, string key, string value) {
        var item = items[key];
        if (item.Locked || !Token(value)) return false;
        if (item.Options != null) return item.Options.Contains(value);
        int limit;
        if (!Int32.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out limit)
            || value != limit.ToString(CultureInfo.InvariantCulture)
            || limit < item.Minimum || limit > item.Maximum || (limit-item.Minimum) % item.Step != 0) return false;
        return key == "pl1" ? limit <= Int32.Parse(items["pl2"].Current) : limit >= Int32.Parse(items["pl1"].Current);
    }
    public Map Request(Map plan) {
        var items = Read();
        Prepare(items);
        string status = items.Count > 0 ? "ready" : "unsupported";
        if (plan.Count != 0) {
            string key = plan["key"] as string, value = plan["value"] as string, expected = plan["expected"] as string;
            if (plan.Count != 3 || key == null || !items.ContainsKey(key) || !Valid(items, key, value))
                throw new InvalidDataException(L.Get("InvalidSettings"));
            var before = items[key];
            if (before.Current != expected) status = "stale";
            else if (before.Current != value) {
                status = "unverified";
                try {
                    Set(before.Name, value);
                    // A delayed readback is safe. Never repeat the write.
                    for (int retry = 0; retry < 2; ++retry) {
                        if (retry != 0) System.Threading.Thread.Sleep(350);
                        items = Read();
                        Prepare(items);
                        if (items.ContainsKey(key) && items[key].Name == before.Name && items[key].Current == value) {
                            status = "saved";
                            break;
                        }
                    }
                } catch { return new Map {{"status", "failed"}}; }
            }
        }
        var result = new Map();
        foreach (var pair in items) result[pair.Key] = pair.Value.View();
        return new Map {{"status", status}, {"items", result}};
    }
}
}
