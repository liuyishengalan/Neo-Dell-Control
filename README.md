# Dell Control

The [Windows Qt build](windows/README.md) and [Linux desktop and CLI](linux/README.md) share one [Qt 6 and QML interface](gui/). Windows uses the original WebView2 support window for warranty lookup. The Windows Qt build is available for testing. The existing Windows release and screenshots below describe the WPF version.

Dell Control is an independent Windows desktop app for monitoring and adjusting cooling on compatible Dell laptops. It shows measured fan speeds alongside your targets, so you can see how the firmware responds as temperatures change.

![Dell Pro Max 16 Plus overview with CPU and GPU readings, battery health, three fan speeds and the active thermal profile](docs/DellControlProMax16Plus.png)

## What you can do

- **Monitor temperatures and power.** Track CPU and GPU readings, fan speeds, battery health and charge or discharge power. The adapter value is its detected wattage rating. A dash indicates an unavailable reading.
- **Tune each fan.** Choose a firmware level or, on supported configurations, set a target RPM. Edit a seven-point curve by dragging its points or using the arrow keys. Curves follow the hottest detected Dell temperature channel and use 3 °C of cooling hysteresis.
- **Adjust a running session.** Apply new targets or change the timer without stopping control. Dell thermal profiles are separate and persist in the BIOS.
- **Work in the background.** Check readings from the system tray and optionally receive a Windows notification when a temperature stays above your threshold.

The app follows the Windows theme and display language. Use the **☰** menu to switch between English, French, Spanish, Simplified Chinese and Traditional Chinese. Other system languages default to English.

## Dell Pro Max 16 Plus

Select a screenshot to view it at full size.

| Manual fan control | Fan curve editor |
| --- | --- |
| [![Firmware levels and individual RPM sliders for three fans](docs/DellControlProMax16Plus_2.png)](docs/DellControlProMax16Plus_2.png) | [![Seven-point fan curve with measured and target speeds at the current temperature](docs/DellControlProMax16Plus_5.png)](docs/DellControlProMax16Plus_5.png) |
| **Power & battery** | **Device & support** |
| [![CPU package power history, adapter rating and battery health](docs/DellControlProMax16Plus_3.png)](docs/DellControlProMax16Plus_3.png) | [![Device specifications, masked Service Tag and warranty coverage](docs/DellControlProMax16Plus_4.png)](docs/DellControlProMax16Plus_4.png) |

## Getting started

You need 64-bit Windows, .NET Framework 4.8 and administrator access. The optional Dell Support lookup also requires the Microsoft Edge WebView2 Runtime. Local monitoring works offline and installs no additional driver.

1. Extract the entire **Dell-Control-Windows-x64.zip** archive. Keep the **Support** folder next to **Dell Control.exe**.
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

## Device information and privacy

Dell Control hides the last four characters of the Service Tag by default. Click the tag to reveal it. The copy button copies the complete value.

**Device & support → Sync with Dell** sends the Service Tag to Dell Support to look up the model, product image and warranty. The app updates the warranty only when it can verify an explicit expiration date. Results are stored under `%LOCALAPPDATA%\DellControl\Devices`. Sync is optional.

## Building from source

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
