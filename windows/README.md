# Dell Control for Windows with Qt 6

The Windows and Linux desktop builds use the same QML, Qt Quick components, translations, assets, tray menu, settings and fan editor. The CMake build selects the transport for the current platform.

## Build and test

Use Windows x64, Visual Studio 2022 with Desktop development with C++, CMake 3.21 or newer, .NET Framework 4.8 and an MSVC x64 Qt 6.5+ kit with Qt Quick, Quick Controls and Qt Tools. The optional tests also use Python 3. Run this from the repository root with the path to your Qt kit.

```powershell
.\windows\build.ps1 -QtDir C:\Qt\6.8.3\msvc2022_64 -Test
```

Portable archives are written to `build/windows/`. For example, tag `v1.2.3` with packaging revision 1 produces `dell-control-1.2.3-1-windows-x86_64.zip`. Extract the entire archive and keep the bridge, Qt libraries and Support directory together. Each new version tag publishes both MSI and ZIP packages for x64 and ARM64 (beta), Linux desktop and DKMS packages, and a SHA-256 checksum list.

## Windows installer

Use the `.msi` for your Windows architecture. It contains the same files as the portable ZIP and opens directly in Windows Installer. If an older `-setup.exe` fails to create an `is-*.tmp` directory, use the MSI without changing your Temp permissions. If the EXE edition was successfully installed, uninstall it first.

The MSI installs under Program Files for all users and adds a Start menu entry. Exit Dell Control from the tray before upgrading or uninstalling to return fan control to the BIOS. Before uninstalling, disable launch at sign-in in the app if enabled. The MSI leaves user preferences and scheduled tasks intact. Uninstall from Windows Settings → Apps → Installed apps.

Building an MSI requires a .NET 8 or 10 runtime on the build machine and the target Visual C++ redistributable files in the payload. The packaging script caches hash-verified WiX 4.0.6 tools from NuGet in `build/wix`. Add `-Installer` to a build command or package an existing trusted ZIP.

```powershell
.\windows\build.ps1 -QtDir C:\Qt\6.10.2\msvc2022_64 -Installer
.\windows\installer.ps1 -Archive .\build\windows\dell-control-1.1.2-1-windows-x86_64.zip
```

The `.msi` is saved alongside the ZIP. The setup wizard is in English. App language selection is unchanged. To build the experimental EXE instead, pass `-ISCC` with the path to the Inno Setup 6.7.4 compiler. The Windows packages are unsigned.

## ARM64 beta

On a Windows x64 build host, install the Visual Studio 2022 ARM64 C++ tools and matching x64 and ARM64 Qt kits. Run the desktop tests with the x64 kit first. Then cross-compile from the repository root.

```powershell
.\windows\build.ps1 -Architecture ARM64 -QtDir C:\Qt\6.10.2\msvc2022_arm64 -QtHostDir C:\Qt\6.10.2\msvc2022_64 -Installer
```

Use `-Ninja` in an x64-to-ARM64 developer shell for the Ninja generator. If automatic runtime detection fails, pass `-RedistDir` pointing to the versioned Visual C++ redist directory containing `arm64\Microsoft.VC143.CRT`.

The packages in `build/windows-arm64/` target Windows 11 on ARM with .NET Framework 4.8.1. The Qt executable and plugins are ARM64. The managed bridge and support application use AnyCPU. The first build downloads the pinned WebView2 SDK from NuGet, verifies its SHA-256 and extracts the ARM64 loader. Windows checks the native host architecture even when running the x64 application under emulation. A tray launch defers the notice until the window is shown.

## Hardware access

The Qt application retains the original administrator requirement for Dell LegacyDiags. The GUI starts DellControlBridge.exe with private inherited input and output pipes. Qt polls the bridge for readings. Explicit control sessions launch a separate Guard process with a firmware layout check and a heartbeat. The guard requests BIOS control when the timer expires, the UI stops responding or a required sample fails. At 90 °C the guard ends curve control and any fixed plan below maximum. A fixed plan that sets every fan to its highest firmware level or maximum nominal RPM can continue. Sensor, speed feedback, timer and heartbeat checks still apply. Starting the app only monitors hardware.

The Windows timer is off by default. **Max RPM** always uses 30 seconds. The optional heat alert accepts thresholds of 1–88 °C and counts samples strictly above the threshold during control below maximum. If the monitor loses a fan, the editor retains its settings and disables Start and Apply until the readings match the firmware tables. A lost connection during control requires recovery confirmation.

The simulated bridge tests compile a separate executable using a test port. They cover direct RPM, initial levels, curves, live updates, explicit profile changes, watchdog expiry, thermal cutoff and failed recovery. They do not validate WMI on a physical laptop. Before replacing WPF, check monitoring, tray behavior, suspend/resume and BIOS recovery on the target Windows computer.

## Sign-in and sleep

In **Device & support**, enable **Start in tray at sign-in** to register a Windows Task Scheduler task for your account. The option is off by default. The task runs the current executable with elevated permissions and the `--tray` argument, including on battery power. Keep the extracted folder in a protected location such as Program Files. After moving the app, turn the option off and back on in the new copy. Turn it off before deleting the folder.

Signing in starts monitoring only. Launch the app manually or use the tray icon to show the window. If no tray is available, the window opens normally.

On sleep, Dell Control requests that the guard return fan control to the BIOS. After wake, the app reopens the hardware monitor and retries failed connections with delays of up to 30 seconds. It never reapplies old commands. If recovery is unconfirmed, choose **BIOS auto** in **Fan control** before starting a new session.

## Battery charging

The Windows bridge reads charging thresholds in the background once monitoring starts. Reopening **Power & battery** within one minute reuses the last result. Each change still starts with a fresh firmware read. Monitoring continues during the write, while other hardware changes wait for verification.

Open **Power & battery** while BIOS fan control is active. Drag the two handles to set the start and stop thresholds. For example, with 55% and 80%, charging starts below 55% and stops at 80%. Dell Control uses the limits reported by the firmware within Dell's [custom charging ranges](https://dl.dell.com/topicspdf/command-powershell-provider_reference-guide4_en-us.pdf#page=24). The handles stay at least five percentage points apart.

Dragging only previews values. Choose **Apply** and confirm to set both thresholds in Custom mode. Dell Control reads back the settings after writing and attempts to restore the previous values on failure. Check the BIOS if verification fails. Charging settings persist after exit. Choose **Standard** to switch to standard charging where supported. Advanced charging, missing firmware attributes or BIOS locks can prevent changes.

## Tray icon

The original icon carries a wattage badge when the system reports both an AC connection and an adapter rating. Disable the badge in **Profiles** to keep the plain icon. Hover over the icon to see CPU temperature and other live measurements.

## Warranty

Select **Device & support** and then **Sync with Dell**. The existing Support/DellSupportView.exe opens WebView2, reads the service tag locally, loads the Dell page and parses it with SupportData.cs. This requires the Microsoft Edge WebView2 Runtime. The Qt application validates the returned tag hash and model before storing the result. An unverified page or missing end date leaves previous coverage intact. Windows uses neither Qt WebEngine nor the Linux clipboard import dialog for this flow.

The Qt build uses its own local records. Existing WPF files are left untouched. Use **Sync with Dell** or **Edit** to populate the Qt record.
