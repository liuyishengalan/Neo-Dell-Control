# Dell Control for Windows with Qt 6

The Windows and Linux desktop builds use the same QML, Qt Quick components, translations, assets, tray menu, settings and fan editor. The CMake build selects the transport for the current platform.

## Build and test

Use Windows x64, Visual Studio 2022 with Desktop development with C++, CMake 3.21 or newer, .NET Framework 4.8 and an MSVC x64 Qt 6.5+ kit with Qt Quick, Quick Controls and Qt Tools. The optional tests also use Python 3. Run this from the repository root with the path to your Qt kit.

```powershell
.\windows\build.ps1 -QtDir C:\Qt\6.8.3\msvc2022_64 -Test
```

The portable archive is written to `build/windows/Dell-Control-Qt-Windows-x64.zip`. Extract the entire archive. Keep the bridge, Qt libraries and Support directory together. New version tags (for example `v1.2.3`) publish this archive alongside the original WPF ZIP and the Arch Linux desktop and DKMS packages in one GitHub Release.

The Qt application retains the original administrator requirement for Dell LegacyDiags. The GUI starts DellControlBridge.exe with private inherited input and output pipes. Qt polls the bridge for readings. Explicit control sessions launch a separate Guard process with a firmware layout check and a heartbeat. The guard requests BIOS control when the timer expires, the UI stops responding or a required sample fails. At 90 °C the guard ends curve control and any fixed plan below maximum. A fixed plan that sets every fan to its highest firmware level or maximum nominal RPM can continue. Sensor, speed feedback, timer and heartbeat checks still apply. Starting the app only monitors hardware.

The Windows timer is off by default. **Max RPM** always uses 30 seconds. The optional heat alert accepts thresholds of 1–88 °C and counts samples strictly above the threshold during control below maximum. If the monitor loses a fan, the editor retains its settings and disables Start and Apply until the readings match the firmware tables. A lost connection during control requires recovery confirmation.

The simulated bridge tests compile a separate executable using a test port. They cover direct RPM, initial levels, curves, live updates, explicit profile changes, watchdog expiry, thermal cutoff and failed recovery. They do not validate WMI on a physical laptop. Before replacing WPF, check monitoring, tray behavior, suspend/resume and BIOS recovery on the target Windows computer.

## Warranty

Select **Device & support** and then **Sync with Dell**. The existing Support/DellSupportView.exe opens WebView2, reads the service tag locally, loads the Dell page and parses it with SupportData.cs. This requires the Microsoft Edge WebView2 Runtime. The Qt application validates the returned tag hash and model before storing the result. An unverified page or missing end date leaves previous coverage intact. Windows uses neither Qt WebEngine nor the Linux clipboard import dialog for this flow.

The Qt build uses its own local records. Existing WPF files are left untouched. Use **Sync with Dell** or **Edit** to populate the Qt record.
