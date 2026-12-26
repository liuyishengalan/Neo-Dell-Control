# Dell Control - Cross-Platform Control Panel for Windows and Linux

Dell Control is an independent Qt desktop app for monitoring hardware, controlling fans and managing battery charging on compatible Dell laptops running Windows or Linux. Both platforms support **x86-64** and offer **ARM64** builds in beta.

![Dell Pro Max 16 Plus overview with CPU and GPU readings, battery health, three fan speeds and the active thermal profile](docs/DellControlProMax16Plus.png)

## What you can do

- **Monitor temperatures and power.** Track CPU and GPU readings, fan speeds, battery health and charge or discharge power. The adapter value is its detected wattage rating. A dash indicates an unavailable reading.
- **Check battery condition.** Compare design and full charge capacities, see the cycle count and track how much energy the battery can hold over time. Select a charging preset or adjust both thresholds on supported laptops.
- **Tune each fan.** Choose a firmware level or, on supported configurations, set a target RPM. Edit a seven-point curve by dragging its points or using the arrow keys. Curves follow the hottest detected Dell temperature channel and use 3 °C of cooling hysteresis.
- **Adjust a running session.** Apply new targets or change the timer without stopping control. Dell thermal profiles are separate and persist in the BIOS.
- **Work in the background.** Check readings from the system tray and optionally receive a Windows notification when a temperature stays above your threshold. On Windows, enable **Start in tray at sign-in** in **Device & support** to start monitoring in the background. [Sign-in and sleep settings](windows/README.md#sign-in-and-sleep)
- **Configure Dell firmware.** Open **Advanced Menu** with **Ctrl+7** to see the keyboard, lid, power and graphics settings exposed by this laptop. The same page checks for BIOS and driver updates on request. [Supported settings and display connections](docs/dell-settings.md)

## Profiles and power changes

1. Set fan targets or curves in **Fan control**. Open **Profiles** to save the settings, including the timer. Choose a thermal mode or keep the current mode. A profile is available only for the same model, BIOS version and fan tables.
2. Load a profile to edit it, or apply it to start or update a session. The tray menu applies saved profiles and thermal modes directly. If a thermal mode succeeds and a fan command fails, the new thermal mode can remain in effect.
3. Choose a profile for each power source and enable automatic switching. Signing in or reconnecting the monitor sets the initial power source without starting a fan session. A later power change can start or replace a session without another prompt. Changing an assignment turns off switching until you confirm again.

Use **Profiles → Tray** to control the charger wattage badge and connection notifications. Charger notifications show the wattage reported by firmware when available.

## Power & battery

While discharging, the app estimates runtime from remaining energy and the time-weighted average battery draw over the last two minutes. It needs at least ten seconds of continuous readings. Connecting power or losing the sensor clears the estimate.

**Health history** shows the first valid full charge capacity recorded each day. Select 30, 90 or 365 days and move the pointer or use the arrow keys to inspect a reading. Capacity change compares the first and last readings in that period. The chart needs readings on two different days.

| Charging mode | Behavior |
| --- | --- |
| Daily | Start below 60% and stop at 80%. |
| Plugged in | Start below 50% and stop at 60%. |
| Travel | Use Standard charging to 100%. If only thresholds are available, use 90–100%. |
| Custom | Drag the start and stop handles, keeping at least five percentage points between them. |
| ExpressCharge | Request Dell fast charging on systems that explicitly report support. |

The app only lists modes supported by the device. While the BIOS controls the fans, choose a mode, select **Apply** and confirm. Settings persist after exit. See the [Windows](windows/README.md#battery-charging) and [Linux](linux/README.md#set-battery-charging-thresholds) requirements.

The app follows the Windows theme and display language. Use the **☰** menu to switch between English, French, Spanish, Simplified Chinese and Traditional Chinese. Other system languages default to English.

## Dell Pro Max 16 Plus

**Experimental power policy on Linux.** On a supported MB16250 with Arch Linux and UEFI GRUB, use **Menu → 16 Plus power policy (beta)** to try the matching 18 Plus policy for one boot. The original boot entry stays available for recovery. Review the [requirements and recovery steps](linux/DBD.md) first. Windows keeps the factory power policy.

Select a screenshot to view it at full size.

| Manual fan control | Fan curve editor |
| --- | --- |
| [![Firmware levels and individual RPM sliders for three fans](docs/DellControlProMax16Plus_2.png)](docs/DellControlProMax16Plus_2.png) | [![Seven-point fan curve with measured and target speeds at the current temperature](docs/DellControlProMax16Plus_5.png)](docs/DellControlProMax16Plus_5.png) |
| **Power & battery** | **Device & support** |
| [![CPU package power history, adapter rating and battery health](docs/DellControlProMax16Plus_3.png)](docs/DellControlProMax16Plus_3.png) | [![Device specifications, masked Service Tag and warranty coverage](docs/DellControlProMax16Plus_4.png)](docs/DellControlProMax16Plus_4.png) |

## Getting started

Choose your platform under [Releases](https://github.com/liuyishengalan/Neo-Dell-Control/releases). See [what changed in v1.5.1](docs/releases/v1.5.1.md). The following names illustrate version 1.5.1, packaging revision 1.

**ARM64 beta** is available as a [Windows cross-build](windows/README.md#arm64-beta) or a [native Linux build](linux/README.md#arm64-beta). The desktop displays a beta notice once per launch when the window first appears. Firmware support varies by model. On XPS 16 DX16263 BIOS 1.4.1, offline analysis found no nominal fan table and no forwarding of target RPM values. Expect monitoring only on this firmware. Physical ARM hardware has not been verified.

| Platform | Desktop download |
| --- | --- |
| Windows x64 | `dell-control-1.5.1-1-windows-x86_64.msi` or `dell-control-1.5.1-1-windows-x86_64.zip` |
| Windows ARM64 (beta) | `dell-control-1.5.1-1-windows-aarch64.msi` or `dell-control-1.5.1-1-windows-aarch64.zip` |
| Arch Linux | `dell-control-1.5.1-1-x86_64.pkg.tar.zst` |
| Arch Linux ARM64 (beta) | `dell-control-1.5.1-1-aarch64.pkg.tar.zst` |
| Debian 13 | `dell-control_1.5.1-1.deb13_amd64.deb` |
| Debian 13 ARM64 (beta) | `dell-control_1.5.1-1.deb13_arm64.deb` |
| Ubuntu 26.04 | `dell-control_1.5.1-1.ubuntu26.04_amd64.deb` |
| Ubuntu 26.04 ARM64 (beta) | `dell-control_1.5.1-1.ubuntu26.04_arm64.deb` |
| Fedora 44 | `dell-control-1.5.1-1.fc44.x86_64.rpm` |
| Fedora 44 ARM64 (beta) | `dell-control-1.5.1-1.fc44.aarch64.rpm` |

On Linux, install the desktop package for monitoring. Manual fan control also requires the matching `dell-control-dkms` package or a compatible module already loaded. [Linux installation and service setup](linux/README.md#install-release-packages). Each release includes `SHA256SUMS.txt` for verifying the downloads.

### Windows

The x64 edition requires Windows 10 version 1809 or later and .NET Framework 4.8. The ARM64 beta requires Windows 11 and .NET Framework 4.8.1. Both require administrator access. The optional Dell Support lookup also requires the Microsoft Edge WebView2 Runtime. Local monitoring works offline and installs no additional driver.

1. Run the [MSI installer](windows/README.md#windows-installer) for your architecture, or extract the portable ZIP and keep the **Support** folder next to **Dell Control.exe**.
2. Launch **Dell Control.exe** and approve the Windows elevation prompt. Startup leaves fan control with the BIOS.
3. Check the readings in **Overview**. Before starting manual control, exit other fan control utilities.
4. Open **Fan control**, select **Manual** or **Fan curve**, and review all fans. For a first run, enable **Timer** and choose **30 s**. Select **Start** and confirm. Leaving the timer unchecked runs the session continuously.
5. Select **BIOS auto** to end the session. **Closing the window keeps the session running in the tray.** Right-click the tray icon and choose **Exit Dell Control** to quit and request automatic control.

**Monitor temperatures during manual control.** Heat alerts only send notifications. A fixed low speed or stop request stays in effect as temperatures rise. If the app cannot confirm that the BIOS accepted control, stop demanding workloads, retry **BIOS auto** and restart the computer if necessary.

## Hardware compatibility

Fan control depends on the Dell firmware interfaces exposed by each machine. Reading a fan's nominal levels does not guarantee that the BIOS will accept every level. Sensor availability also varies with the hardware and drivers.

| Device | Target RPM testing |
| --- | --- |
| XPS 16 DA16260 | Functional. |
| Dell Pro Max 16 Plus | Functional. |
| Other Dell systems | Experimental. Manual RPM and continuous curves are available on eligible fans. Firmware acceptance varies by fan. |

Dell Control checks each fan independently of the model and BIOS version. The RPM editor requires a valid sensor layout and at least two nonzero levels with increasing rated speeds. Unverified configurations default to firmware levels.

The target command (`0x01A3 / BH=0x83`) changes fan speed, so startup never uses it to probe support. When you start or apply an RPM setting, Dell Control requires a zero firmware reply (`EAX = 0`) and then monitors actual speed. A slider alone cannot confirm support. A rejected request ends the session and triggers an attempt to restore BIOS control.

**Level 0** selects the firmware's low-speed policy. **0 RPM** requests a stop through a separate command. The fan may continue spinning at its minimum speed or the firmware may reject the request. Always check the measured RPM.

If a command is rejected, Dell Control ends the session and attempts to return control to the BIOS. Open **Fan control → Diagnostics** to inspect the result or save a report. Reports exclude the Service Tag.

## Desktop updates

Open **Device & support → About Dell Control → Check for updates**. Select a new version to read its GitHub release notes before downloading. **Skip this version** silences automatic reminders for that tag. A manual check still shows it and lets you resume reminders. Daily checks are optional and send no Service Tag, profile or sensor data.

**Download** selects the matching platform, architecture and installation type. Dell Control checks the size and SHA-256 against GitHub release metadata. If no matching package has a digest, you can still read the notes and open GitHub. Windows packages for v1.5.1 are **unsigned**. The checksum verifies the downloaded bytes against GitHub. Publisher identity remains unverified.

**Install** requires confirmation, a connected fan service or Windows bridge, and a successful handoff to BIOS control. After a successful update, the app restarts with manual fan control off.

- **Windows MSI** upgrades the installed copy through Windows Installer. If installation fails, Windows Installer can roll back the transaction. Dell Control checks for the old executable before reopening it.
- **Windows portable** uses the matching ZIP and replaces only files tracked by the portable manifest. If replacement or startup fails, the updater attempts to restore the backup. Keep the entire ZIP together in a dedicated local folder. Updates stop if managed files have changed or new files conflict with yours.
- **Linux** uses `pkexec` and the distribution's package manager. If an upgrade leaves the app missing, incomplete or replaced after a failure, Dell Control can request authorization to reinstall the exact previous release from GitHub. Recovery requires a matching package, network access and a working package manager. The optional DKMS driver is updated separately.

**Coming from v1.3.0 portable?** Its updater installs an MSI. To stay portable, exit from the tray and extract the complete v1.5.1 ZIP into a new folder once. Update the launch-at-sign-in setting if the path changed. Later ZIP updates use that folder. Versions through v1.2.0 require a manual upgrade.

## Device information and privacy

The desktop app stores daily capacity measurements locally in your user settings. It keeps up to 365 days per battery and uses a hashed identifier when available. A replacement battery with the same design capacity may share history if the system provides no unique battery ID.

Dell Control hides the last four characters of the Service Tag by default. Click the tag to reveal it. The copy button copies the complete value.

**Advanced Menu → Check for updates** uses Dell’s public PC catalog. The app selects a catalog by system SKU and compares versions locally. It sends neither the Service Tag nor device hardware IDs. Windows matches installed drivers against Dell packages. Linux checks the local distribution package cache. This check never installs firmware or drivers.

**Device & support → Sync with Dell** sends the Service Tag to Dell Support to look up the model, product image and warranty. The app updates the warranty only when it can verify an explicit expiration date. Results are stored under `%LOCALAPPDATA%\DellControl\Devices`. Sync is optional.

## Building from source

See the [Windows Qt build](windows/README.md#build-and-test) and [Linux Qt build](linux/README.md#run-the-desktop-application) instructions for the current desktop app. Pushing a new `vMAJOR.MINOR.PATCH` tag builds and tests all targets before publishing the release. Branch builds and manual workflow runs produce test artifacts only.

### Legacy Windows WPF build

Run these commands in PowerShell from the project directory. The build uses the 64-bit .NET Framework C# compiler and the WebView2 libraries in `Support`. Exit any running copy before replacing its executable.

```powershell
.\src\build.ps1
.\src\test.ps1
.\src\package.ps1
```

- `build.ps1` compiles the WPF app and the Dell Support helper.
- `test.ps1` checks the five languages, renders both themes and simulates fan control and recovery. It also reads available local sensors. Test output goes to `checks\`.
- `package.ps1` creates `Dell-Control-Windows-x64.zip` in the parent directory and verifies each archived file against its source.

UI translations live in `src/Resources` and are embedded at build time. Keep the same text IDs across the five language files. Dell Support page patterns and test data are stored separately.

## License and credits

[Neo-Dell-Control](https://github.com/liuyishengalan/Neo-Dell-Control) is licensed under the [GNU General Public License v3.0](LICENSE). Third-party components and assets retain their respective licenses.

Developed by [Yisheng Liu](https://github.com/liuyishengalan). Dell Control is an independent project with no affiliation with Dell Technologies. Dell names, logos and product images belong to their respective owners.

[WebView2 license](Support/LICENSE.txt) · [Third-party notices](Support/NOTICE.txt)
