using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Map = System.Collections.Generic.Dictionary<string, object>;
#if CHECK
using Port = DellControl.TestPort;
#else
using Port = DellControl.Dell;
#endif

namespace DellControl {
// The Qt process owns stdin. Only a live UI poll advances the guard heartbeat.
sealed class Bridge : IDisposable {
    static readonly string[] profiles = {"balanced", "cool", "quiet", "performance"};
    static readonly JavaScriptSerializer json = new JavaScriptSerializer();
    readonly Stopwatch clock = Stopwatch.StartNew();
    readonly Charge charge = new Charge();
    readonly DellSettings settings = new DellSettings();
    Task<Map> biosJob;
    string resultKey;
    bool writingBios;
    int lastSource = -1;
    readonly Map machine = new Map();
    readonly Power power = new Power();
#if !CHECK
    readonly BackgroundSensor<Dictionary<string, double>> energy;
    readonly BackgroundSensor<Battery.Reading> pack;
    readonly BackgroundSensor<GpuReading> graphics;
    GpuMonitor gpu;
    volatile string gpuModels;
#endif
    long nextPoll, nextProfile, nextAdapter, lastFrame;
    string profile = "", trace = "", failure = "";
    int adapter;
    Port port;
    Process guard;
    Task<string> line;
    bool restoreFailed, curveActive;
    int[] initial, readings;
    Map active = new Map();
    Map sample;
    int duration;

    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern IntPtr GetStdHandle(int handle);

    // Qt uses named pipes on Windows. The .NET Framework Console streams can
    // stall after the first reply. Read and flush frames directly on the
    // inherited handles, which remain owned by the process.
    static Stream StandardPipe(FileAccess access) {
        bool input = access == FileAccess.Read;
        if (Environment.OSVersion.Platform != PlatformID.Win32NT)
            return input ? Console.OpenStandardInput() : Console.OpenStandardOutput();
        const int StdInputHandle = -10, StdOutputHandle = -11;
        var handle = GetStdHandle(input ? StdInputHandle : StdOutputHandle);
        return new FileStream(new Microsoft.Win32.SafeHandles.SafeFileHandle(handle, false),
                              access, 4096, false);
    }

    public static int Main(string[] args) {
        try {
            bool recovery = args.Length == 1 && args[0] == "--recovery";
            if (args.Length > 0 && !recovery) {
                if (args[0] != "--guard-v2" || !Console.IsInputRedirected || !Console.IsOutputRedirected)
                    return 4;
                // Process.StandardInput can prefix the first heartbeat with a BOM.
                // Read the protocol independently of the Windows console code page.
                Console.SetIn(new StreamReader(StandardPipe(FileAccess.Read), Encoding.UTF8, true));
                return Guard.Run(args);
            }
            if (!Console.IsInputRedirected || !Console.IsOutputRedirected) return 4;
            using (var reader = new StreamReader(StandardPipe(FileAccess.Read), Encoding.UTF8))
            using (var writer = new StreamWriter(StandardPipe(FileAccess.Write), new UTF8Encoding(false)) {AutoFlush = true})
            using (var bridge = new Bridge {restoreFailed = recovery}) {
                string input;
                while ((input = reader.ReadLine()) != null) {
                    if (input.Length > 65536) return 4;
                    var request = json.Deserialize<Map>(input);
                    var method = (string)request["method"];
                    var response = new Map {{"method", method}};
                    bridge.sample = null;
                    try {
                        response["result"] = bridge.Dispatch(method, (Map)request["plan"]);
                    } catch (Exception ex) {
                        response["error"] = ex.Message;
                    }
                    if (bridge.sample != null) response["sample"] = bridge.sample;
                    writer.WriteLine(json.Serialize(response));
                }
            }
            return 0;
        } catch (Exception ex) {
            Console.Error.WriteLine(ex.Message);
            return 3;
        }
    }

    public Bridge() {
#if CHECK
        Wmi.Maker = "Dell";
        Wmi.Model = "Dell Pro Max 16 Plus MB16250";
        Wmi.Version = "Test";
        Wmi.Tag = "ABC1234";
#else
        // Driver initialization and cold performance counters can take seconds.
        // Keep both off the synchronous Dell/guard command path.
        energy = new BackgroundSensor<Dictionary<string, double>>(power.ReadCpu);
        pack = new BackgroundSensor<Battery.Reading>(new Battery(power).Read);
        graphics = new BackgroundSensor<GpuReading>(() => {
            if (gpu == null) {
                gpu = new GpuMonitor();
                gpuModels = gpu.Models;
            }
            return gpu.Read();
        });
        string cpu = "";
        try {
            cpu = Convert.ToString(Microsoft.Win32.Registry.GetValue(
                @"HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\CentralProcessor\0",
                "ProcessorNameString", "")).Trim();
        } catch { }
        machine["cpu"] = cpu.Length > 0 ? cpu : Wmi.Read("Win32_Processor", "Name");
        double bytes;
        if (Double.TryParse(Wmi.InstalledMemory(), out bytes))
            machine["memory_GiB"] = Math.Round(bytes / 1073741824.0, 1);
#endif
    }

    // Translate the same one-based per-fan arrays the Linux GUI sends.
    // Guard validates the serialized plan again against a fresh firmware layout.
    internal static Plan BuildPlan(Layout layout, Map input, int[] held) {
        var ids = layout.fans;
        var result = new Plan(layout) {seconds = (int)input["seconds"]};
        var seen = new HashSet<int>();
        var speeds = Enumerable.Repeat(Plan.ByStage, ids.Length).ToArray();
        var curves = new FanCurve[ids.Length];
        foreach (string kind in new[] {"level", "rpm", "curve", "level_curve"}) {
            foreach (string spec in (IEnumerable)input[kind]) {
                var pair = spec.Split('=');
                int id = Int32.Parse(pair[0], NumberStyles.None, CultureInfo.InvariantCulture) - 1;
                int index = Array.IndexOf(ids, id);
                if (pair.Length != 2 || index < 0 || !seen.Add(id))
                    throw new InvalidDataException("Unknown or duplicate fan.");
                if (kind == "level" || kind == "rpm") {
                    int value = Int32.Parse(pair[1], NumberStyles.None, CultureInfo.InvariantCulture);
                    if (kind == "rpm") speeds[index] = value;
                    else result.levels[index] = value;
                } else {
                    var curve = FanCurve.Decode((kind == "curve" ? "r" : "s") + pair[1]);
                    if (!curve.continuous) {
                        for (int point = 0; point < FanCurve.Count; point++) {
                            int level = curve.rpm[point];
                            if (level < 1 || !layout.Allowed(id, level))
                                throw new InvalidDataException("Invalid curve level.");
                            curve.rpm[point] = layout.tables[id][level];
                        }
                    }
                    curves[index] = curve;
                }
            }
        }
        if (seen.Count == 0) throw new InvalidDataException("Select a fan target.");
        for (int i = 0; i < ids.Length; i++)
            if (!seen.Contains(ids[i])) result.levels[i] = held[26 + ids[i]];
        if (speeds.Any(v => v != Plan.ByStage)) result.targets = speeds;
        if (curves.Any(c => c != null)) {
            result.curve = true;
            result.curves = curves;
        }
        if (!result.Valid()) throw new InvalidDataException(L.Get("InvalidSettings"));
        return result;
    }

    Map Tables() {
        var tables = new Map();
        if (port != null && port.verified)
            foreach (int id in port.layout.fans) tables[(id + 1).ToString()] = port.layout.tables[id];
        return tables;
    }

    static void CopyNumber(Dictionary<string, double> values, string source, Map target, string key) {
        double n;
        if (values.TryGetValue(source, out n) && !Double.IsNaN(n) && !Double.IsInfinity(n))
            target[key] = Math.Round(n, 2);
    }

#if !CHECK
    // One outstanding read per source. Only the bridge thread publishes results.
    sealed class BackgroundSensor<T> where T : class {
        readonly Func<T> read;
        readonly Stopwatch age = Stopwatch.StartNew();
        Task<T> pending;
        T latest;
        long started, captured = -1;
        public BackgroundSensor(Func<T> read) {
            this.read = read;
            pending = Task.Run(read);
        }
        public bool Initializing { get { return captured < 0; } }
        public T Sample(int interval) {
            long now = age.ElapsedMilliseconds;
            if (pending != null && pending.IsCompleted) {
                try { latest = pending.GetAwaiter().GetResult(); } catch { latest = null; }
                captured = started;
                pending = null;
            }
            if (pending == null && now - started >= interval) {
                started = now;
                pending = Task.Run(read);
            }
            return now - captured <= 6500 ? latest : null;
        }
        public void OnStopped(Action release) {
            if (pending == null || pending.IsCompleted) release();
            else pending.ContinueWith(t => release());
        }
    }

    void PowerSample(Map temperatures) {
        var values = energy.Sample(1800);
        var batteryReading = pack.Sample(1800);
        var reading = graphics.Sample(gpuModels == null ? 4000 : gpu.Interval);
        if (temperatures == null) return;
        if (values == null) values = new Dictionary<string, double>();
        var watts = new Map();
        CopyNumber(values, "pkg", watts, "package-0");
        CopyNumber(values, "pp0", watts, "core");
        CopyNumber(values, "pp1", watts, "uncore");
        CopyNumber(values, "dram", watts, "dram");
        if (gpuModels != null) machine["graphics"] = new[] {gpuModels};
        if (reading != null) {
            if (!Double.IsNaN(reading.Watts)) watts["gpu"] = Math.Round(reading.Watts, 2);
            if (!Double.IsNaN(reading.Temperature)) temperatures["gpu"] = reading.Temperature;
        }
        sample["power_W"] = watts;
        BatterySample(batteryReading);
    }
#endif
    void BatterySample(Battery.Reading batteryReading) {
        if (batteryReading == null) return;
        var values = batteryReading.Values;
        if (values.ContainsKey("ac")) sample["ac_online"] = values["ac"] == 1;
        if (!values.ContainsKey("flow")) return;
        var battery = new Map {{"status", values["flow"] < 0 ? "Discharging" :
            values["flow"] > 0 ? "Charging" : "Not charging"}};
        if (!String.IsNullOrEmpty(batteryReading.Key)) battery["pack_id"] = batteryReading.Key;
        CopyNumber(values, "design", battery, "full_design_Wh");
        CopyNumber(values, "cap", battery, "full_Wh");
        CopyNumber(values, "rem", battery, "now_Wh");
        CopyNumber(values, "health", battery, "health_pct");
        CopyNumber(values, "cycles", battery, "cycles");
        CopyNumber(values, "volts", battery, "voltage_V");
        CopyNumber(values, "pct", battery, "percent");
        CopyNumber(values, "watts", battery, "power_W");
        sample["batteries"] = new Map {{"BAT0", battery}};
    }

    Map Fans(int[] values, string[] targets) {
        var fans = new Map();
        var ids = port.layout.fans;
        for (int i = 0; i < ids.Length; i++) {
            int id = ids[i];
            var item = new Map();
            if (values[10 + id] >= 0) item["rpm"] = values[10 + id];
            if (values[26 + id] >= 0) item["level"] = values[26 + id];
            if (targets != null) {
                item["limited"] = (values[44] & (1 << id)) != 0;
                item[targets[i][0] == 'r' ? "target_rpm" : "target_level"] = Int32.Parse(targets[i].Substring(1));
            }
            fans[(id + 1).ToString()] = item;
        }
        return fans;
    }

    Map Temperatures() {
        var temps = new Map();
        if (port != null && readings != null)
            foreach (int id in port.layout.probes)
                if (readings[id] > 0) temps["temp" + (id + 1)] = readings[id];
        return temps;
    }

    void Poll() {
        long now = clock.ElapsedMilliseconds;
        if (now < nextPoll) {
#if !CHECK
            // Collect completed work between firmware polls. A slow or
            // unavailable Dell port must not stall the other sources.
            PowerSample(null);
#endif
            return;
        }
        nextPoll = now + 1800;
        int source = AdapterPower.Source();
        if (source != lastSource) {
            lastSource = source;
            nextAdapter = 0;
            adapter = 0;
        }
        if (guard == null) {
            try {
#if !CHECK
                // WMI may still be starting at sign-in or just after resume.
                if (String.IsNullOrEmpty(Wmi.Maker))
                    Wmi.Maker = Wmi.Read("Win32_ComputerSystem", "Manufacturer");
                if (String.IsNullOrEmpty(Wmi.Model))
                    Wmi.Model = Wmi.Read("Win32_ComputerSystem", "Model");
                if (String.IsNullOrEmpty(Wmi.Version))
                    Wmi.Version = Wmi.Read("Win32_BIOS", "SMBIOSBIOSVersion");
                if (!Wmi.Admin || !Wmi.Target) throw new IOException(L.Get("WriteUnsupported"));
#endif
                if (port == null) port = new Port();
                readings = port.Sample();
                // Avoid a synchronous query to the same BIOS attribute provider
                // while it is processing another BIOS attribute operation.
                if (now >= nextProfile && biosJob == null) {
                    nextProfile = now + 30000;
#if CHECK
                    profile = "balanced";
#else
                    int mode = Array.IndexOf(Wmi.Modes, Wmi.Profile());
                    profile = mode < 0 ? "" : profiles[mode];
#endif
                }
                if (now >= nextAdapter) {
                    adapter = port.ReadAdapter().Watts;
                    nextAdapter = now + (source == 1 && adapter == 0 ? 2000 : 10000);
                }
            } catch (Exception ex) {
                if (port != null) port.Dispose();
                port = null;
                readings = null;
                adapter = 0;
                profile = "";
                trace = ex.Message;
                nextPoll = now + 5000;
            }
        }
        var temps = Temperatures();
        var fans = new Map();
        if (port != null && readings != null)
            foreach (var item in Fans(readings, null)) fans["fan" + item.Key] = item.Value;
        sample = new Map {
            {"model", Wmi.Model}, {"bios", Wmi.Version}, {"machine", machine},
            {"module", port != null && port.verified}, {"profile", profile},
            {"profiles", profile == "" || port == null || !port.verified ? new string[0] : profiles},
            {"fans", fans}, {"temperatures_C", temps}
        };
#if !CHECK
        PowerSample(temps);
        if (source >= 0) sample["ac_online"] = source == 1;
        if (now < 4000 && (energy.Initializing || graphics.Initializing || pack.Initializing))
            nextPoll = Math.Min(nextPoll, now + 800);
#else
        BatterySample(TestPort.BatteryFixture());
#endif
    }

    static string Decode(string value) {
        return Encoding.UTF8.GetString(Convert.FromBase64String(value));
    }
    void Frame(string value) {
        var parts = value.Split('|');
        var data = parts[0].Split(',').Select(Int32.Parse).ToArray();
        if (data.Length != 46 || parts.Length != 2) throw new InvalidDataException("Invalid guard sample.");
        readings = data;
        adapter = data[43];
        lastFrame = clock.ElapsedMilliseconds;
        active = new Map {
            {"sampled_ms", lastFrame}, {"full", data[45] != 0}, {"temperatures_C", Temperatures()},
            {"peak_C", data.Take(10).Max()}, {"fans", Fans(data, parts[1].Split(','))},
            {"remaining_s", data[42] < 0 ? null : (object)data[42]}
        };
    }

    // Read an acknowledgement and its sample together. A guard exit is
    // confirmed only after its final restore attempt and process exit.
    void Drain(bool waitForSample, bool stopping) {
        var timer = Stopwatch.StartNew();
        string response = "";
        while (guard != null) {
            if (!line.IsCompleted && !waitForSample && !stopping) return;
            if (!line.Wait(Math.Max(0, 8500 - (int)timer.ElapsedMilliseconds))) {
                guard.StandardInput.Close();
                throw new IOException("Fan guard timed out. Waiting for BIOS recovery.");
            }
            var value = line.Result;
            if (value == null) {
                guard.WaitForExit();
                int code = guard.ExitCode;
                guard.Dispose();
                guard = null;
                restoreFailed = code != 0 && code != 4;
                if (code != 0 && failure == "")
                    failure = L.Get(restoreFailed ? "RestoreUnconfirmed" : "ControlFailed");
                active.Clear();
                nextPoll = nextAdapter = 0;
                adapter = 0;
                return;
            }
            line = guard.StandardOutput.ReadLineAsync();
            if (value.StartsWith("#")) trace = Decode(value.Substring(1));
            else if (value.StartsWith("!")) failure = Decode(value.Substring(1));
            else if (value.StartsWith("@")) response = value;
            else {
                Frame(value);
                if (response == "@invalid") throw new IOException(L.Get("InvalidSettings"));
                if (response.StartsWith("@modeError ")) throw new IOException(Decode(response.Substring(11)));
                if (response.StartsWith("@mode ")) profile = profiles[Int32.Parse(response.Substring(6))];
                if (waitForSample && (response != "" || duration < 0)) return;
            }
        }
    }

    void Start(Plan plan) {
        var info = new ProcessStartInfo(Assembly.GetExecutingAssembly().Location, "--guard-v2 " + plan) {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true
        };
        failure = trace = "";
        duration = -1;
        guard = Process.Start(info);
        line = guard.StandardOutput.ReadLineAsync();
        guard.StandardInput.AutoFlush = true;
        guard.StandardInput.WriteLine("beat");
        Drain(true, false);
        duration = plan.seconds;
        curveActive = plan.curve;
    }

    void Stop() {
        if (guard == null) return;
        guard.StandardInput.Close();
        Drain(false, true);
    }

    Map WithIdleGate(Func<Map> command) {
#if CHECK
        using (var gate = new Mutex(false, @"Local\Dell_Control_SimulatedSession_v1")) {
#else
        using (var gate = new Mutex(false, @"Global\Dell_Control_FanSession_v1")) {
#endif
            try {
                if (!gate.WaitOne(0)) throw new IOException("Another fan session is active.");
            } catch (AbandonedMutexException) { }
            try { return command(); } finally { gate.ReleaseMutex(); }
        }
    }

    void IdleCommand(int mode) {
        WithIdleGate(() => {
            if (mode < 0) {
                restoreFailed = true;
                if (!port.Restore()) throw new IOException(L.Get("RestoreUnconfirmed"));
                restoreFailed = false;
                failure = "";
            } else {
                port.ChangeProfile(mode);
                profile = profiles[mode];
            }
            return null;
        });
    }

    Map Dispatch(string method, Map plan) {
        // A suspended UI may return after the guard has already restored BIOS
        // control. Consume every buffered line, including EOF, before replying.
        Drain(false, guard != null && guard.HasExited);
        if (writingBios && method != "State" && method != "Diagnostics" && method != "ServiceTag")
            throw new IOException(L.Get("InvalidSettings"));
        if (method == "State") {
            if (guard != null) {
                if (clock.ElapsedMilliseconds - lastFrame > 7500) Stop();
                else if (!guard.HasExited) guard.StandardInput.WriteLine("beat");
            }
            Poll();
        } else if (method == "DellSettings") {
            bool query = plan.Count == 0;
            if (biosJob != null || (!query && (guard != null || restoreFailed)))
                throw new IOException(L.Get("InvalidSettings"));
            resultKey = "dell_settings";
            biosJob = Task.Run(() => query ? settings.Request(plan) :
                WithIdleGate(() => settings.Request(plan)));
            writingBios = !query;
            return new Map {{"status", "pending"}};
        } else if (method == "Charge") {
            if (guard != null || restoreFailed || biosJob != null)
                throw new IOException(L.Get("InvalidSettings"));
            int low = (int)plan["start"], high = (int)plan["stop"];
            bool query = low == -1 && high == -1;
            // Only read-only discovery can overlap fan commands. All writes
            // hold the same cross-process gate as the fan guard, on one thread.
            resultKey = "charge";
            biosJob = Task.Run(() => query ? charge.Request(low, high) :
                WithIdleGate(() => charge.Request(low, high)));
            writingBios = !query;
            return new Map {{"status", "pending"}};
        } else if (method == "ServiceTag") {
            if (String.IsNullOrEmpty(Wmi.Tag))
                Wmi.Tag = Wmi.Read("Win32_BIOS", "SerialNumber").ToUpperInvariant();
            if (!Wmi.Target || !System.Text.RegularExpressions.Regex.IsMatch(Wmi.Tag, "^[A-Z0-9]{7}$"))
                throw new IOException(L.Get("TagUnavailable"));
            return new Map {{"tag", Wmi.Tag}};
        } else if (method == "Diagnostics") {
            return new Map {{"guard", trace}, {"power", power.source}, {"details", power.details}};
        } else if (method == "Stop") {
            Stop();
        } else if (method == "Probe") {
            if (guard != null || restoreFailed) throw new IOException("Cannot probe during control or recovery.");
            if (port != null) port.Dispose();
            port = null;
            nextPoll = 0;
            Poll();
            if (port == null || !port.verified) throw new IOException(L.Get("IncompleteFanData"));
            return Tables();
        } else {
            if (port == null || !port.verified || (restoreFailed && method != "Auto"))
                throw new IOException(L.Get("WriteUnsupported"));
            if (method == "Start" && guard == null) {
                initial = port.Sample();
                if (!port.layout.Complete(initial)) throw new IOException(L.Get("IncompleteSensors"));
                Start(BuildPlan(port.layout, plan, initial));
            } else if (method == "Apply" && guard != null) {
                var update = BuildPlan(port.layout, plan, initial);
                guard.StandardInput.WriteLine("plan " + update);
                Drain(true, false);
                duration = update.seconds;
                curveActive = update.curve;
            } else if (method == "Profile") {
                int mode = Array.IndexOf(profiles, (string)plan["mode"]);
                if (mode < 0) throw new IOException(L.Get("ProfileDisallowed"));
                if (guard == null) IdleCommand(mode);
                else {
                    guard.StandardInput.WriteLine("mode " + mode);
                    Drain(true, false);
                }
                nextPoll = 0;
            } else if (method == "Auto" && guard == null) {
                IdleCommand(-1);
                nextPoll = 0;
            } else throw new IOException("Invalid request for current session.");
        }
        var state = new Map(active) {
            {"active", guard != null}, {"version", 4}, {"restore_failed", restoreFailed},
            {"duration_s", duration}, {"tables", Tables()}, {"error", failure != ""}, {"message", failure}
        };
        if (guard != null && !curveActive && active.ContainsKey("full"))
            state["fixed_max"] = active["full"];
        if (guard == null && readings != null) state["passive"] = Fans(readings, null);
        if (adapter > 0) state["adapter_W"] = adapter;
        // Keep the pipe ordered. Only the main thread publishes a completed
        // operation, exactly once, without holding up samples or heartbeats.
        if (method == "State" && biosJob != null && biosJob.IsCompleted) {
            try { state[resultKey] = biosJob.GetAwaiter().GetResult(); }
            catch (Exception ex) {
                state[resultKey] = new Map {{"status", "failed"}, {"error", ex.Message}};
            }
            biosJob = null;
            writingBios = false;
        }
        return state;
    }
    public void Dispose() {
        try {
            Stop();
            if (writingBios) {
                try { biosJob.GetAwaiter().GetResult(); } catch { }
            }
        } finally {
            if (port != null) port.Dispose();
#if !CHECK
            graphics.OnStopped(() => { if (gpu != null) gpu.Dispose(); });
#endif
        }
    }
}
}
