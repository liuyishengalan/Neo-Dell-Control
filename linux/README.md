# Dell Control for Linux

This tool supports x86-64 Linux laptops and experimental AArch64 builds with the Dell LegacyDiags WMI interface. The desktop application uses C++17, Qt 6 Quick, QML and Qt D-Bus. Direct CLI commands use the Python 3 standard library. Background sessions use python-dbus and PyGObject. Monitoring and thermal profiles use native Linux interfaces. Fan control requires the experimental kernel module in this directory.

## ARM64 beta

Build on an AArch64 Linux host using the desktop instructions below. Native package builds use `arm64` for Debian and Ubuntu, and `aarch64` for Fedora and Arch. The package scripts require the corresponding distribution and its native Qt dependencies. The release workflow builds both desktop and DKMS packages on native x86-64 and ARM64 runners. For ARM64, replace `amd64` with `arm64` in the Debian and Ubuntu examples and `x86_64` with `aarch64` in the Fedora and Arch Linux ARM examples. Older releases may only include x86-64 builds.

The desktop reports beta status when first shown. Monitoring depends on available kernel sensors. The optional DKMS module additionally requires kernel support for ACPI WMI and the firmware transport. On systems without a verified nominal fan table, leave control with the BIOS.

## Run the desktop application

The Qt 6 desktop shares [its QML and C++ sources](../gui/) with the [Windows Qt build](../windows/README.md). Keep the complete checkout when building. From `DellControl/linux`, build with CMake, a C++17 compiler, Qt 6.5+ with Declarative, XML and Concurrent, and the libarchive development files. Install `libarchive-dev` on Debian or Ubuntu and `libarchive-devel` on Fedora. On Arch the relevant packages are `libarchive`, `qt6-base` and `qt6-declarative`. Use `qt6-wayland` where required by your desktop. Install `qt6-webengine` before building for the optional Dell Support helper. See the [Windows feature comparison](PARITY.md).

```sh
make gui
./build/dell-control-gui
```

Run the GUI as your normal user. Keep the CLI and its Python modules together. The GUI starts the read-only CLI monitor as a child process and samples every two seconds. Charts show 60 samples. During control, the service provides fresh fan and temperature readings about once per second. Use Ctrl+1 through Ctrl+7 to switch pages. The menu offers languages and an animation toggle. Without the service you can monitor hardware and preview RPM curves using the driver's advertised range.

## Experimental 16 Plus power policy

On the Pro Max 16 Plus MB16250, open **16 Plus power policy (beta)** or run `dell-control dbd --boot status --json`. Supported Arch Linux GRUB systems can try the matched 18 Plus policy for one boot. Dell Control automatically pairs DBD0–3 with DBD4–7 by onboard graphics. Integrated systems use Intel only. Supported discrete GPUs can also use the matching NVIDIA offsets. Read the [compatibility and recovery guide](DBD.md) first. The 18 Plus settings can exceed the cooling capacity of the smaller chassis.

## Optional GPU load test

From the `linux/` source directory, run `./gpu-stress.py 60` for a 60-second CUDA FP32 load. The first argument is the duration in whole seconds. Add `--gpu 0 --csv gpu-60s.csv` to select a CUDA device and save 5 Hz samples to a new file. This standalone tool needs Python 3, CUDA runtime, cuBLAS and NVML. Press Ctrl+C to stop. It leaves fan and power settings unchanged.

The CSV records utilization, draw, enforced limit, temperature, clock and NVML clock event reasons. Multiple events can overlap. `sw_thermal` and `hw_thermal` indicate thermal limits. `sw_power_cap` indicates power capping. `hw_power_brake` indicates external hardware braking without identifying its source. Missing telemetry is marked unavailable. See [NVIDIA clock event reasons](https://docs.nvidia.com/deploy/nvml-api/620/api/group__nvmlClocksEventReasons.html).

## Connection help

Open **Linux installation** from the main menu to see the complete guide, even when the service is connected. The guide selects your distribution when detected. Switch between **Arch Linux**, **Debian 13**, **Ubuntu 26.04**, **Fedora 44** and **From source** to see the relevant commands. Check the package names against the files you downloaded. On Arch, choose the headers for your kernel variant.

When the fan device or service is unavailable, open **Connection help** in the status bar or on the **Fan control** page. The guide checks the module, the device node and the D-Bus service separately. It offers matching package commands for the releases below and source build steps for other distributions. Run source commands from the `linux/` directory of a trusted checkout.

Use **Copy** beside a command, paste it into a terminal with Ctrl+Shift+V and review it before pressing Enter. Dell Control never executes these commands. The list updates as the connection recovers. During fan control or while BIOS recovery is unconfirmed, the guide offers diagnostic commands only.

## Install release packages

Download the desktop package for your distribution from [Releases](https://github.com/liuyishengalan/Neo-Dell-Control/releases). For manual control, also download the matching `dell-control-dkms` package and install the development files for your running kernel. On Debian and Ubuntu these are usually `linux-headers-$(uname -r)`, on Fedora `kernel-devel-$(uname -r)`. On Arch choose the headers that match your kernel. End any active fan session before updating.

Run commands from the download folder. Replace the sample version and revision with those you downloaded. The second command in each pair installs the optional driver. Skip it for monitoring only.

### Debian 13

```sh
sudo apt install ./dell-control_1.5.1-1.deb13_amd64.deb
sudo apt install ./dell-control-dkms_1.5.1-1.deb13_amd64.deb
```

### Ubuntu 26.04

```sh
sudo apt install ./dell-control_1.5.1-1.ubuntu26.04_amd64.deb
sudo apt install ./dell-control-dkms_1.5.1-1.ubuntu26.04_amd64.deb
```

### Fedora 44

```sh
sudo dnf install ./dell-control-1.5.1-1.fc44.x86_64.rpm
sudo dnf install ./dell-control-dkms-1.5.1-1.fc44.x86_64.rpm
```

### Arch Linux

To build both packages locally, run `makepkg -s` as your normal user in the `linux/` directory. To use downloaded packages, run the install commands directly.

```sh
sudo pacman -U ./dell-control-1.5.1-1-x86_64.pkg.tar.zst
sudo pacman -U ./dell-control-dkms-1.5.1-1-x86_64.pkg.tar.zst
```

### Start the service

For fan control, load the module and start the service. If the module is already loaded, a reboot may be needed to activate a newly built version. To start the service at boot, run `sudo systemctl enable dell-control.service`. This does not start a fan session.

```sh
sudo modprobe dell_fan
sudo systemctl daemon-reload
sudo systemctl restart dell-control.service
dell-control-gui
```

Run the GUI as your regular desktop user. For monitoring only, launch `dell-control-gui` directly. If the connection is unavailable, open **Connection help** for diagnostic commands.

## Advanced Menu

Open **Advanced Menu** with **Ctrl+7**. After upgrading, return fan control to the BIOS, reload the systemd unit and restart `dell-control.service`. The service reads supported Dell settings through `dell-wmi-sysman` and can also read the Intel package limits exposed by powercap. These features do not require the optional fan module. The active user can read available settings. Polkit checks administrator authorization before any write, including for members of the fan group.

The [settings reference](../docs/dell-settings.md) explains firmware dependencies, display connections and CPU power limits. **Check for updates** looks up BIOS versions in Dell’s public catalog. Driver results come from the local apt, DNF or pacman cache, which may be stale. Refresh it through your distribution’s normal update process.

## Set battery charging thresholds

The [battery panel](../README.md#power--battery) reads cycle count, capacity and discharge power from the [Linux power supply interface](https://docs.kernel.org/power/power_supply_class.html). When only charge is available, Dell Control uses the design voltage to estimate energy. A dash indicates missing data. The optional fan module is unnecessary for charging or battery monitoring.

To change charging, start the system service and return fan control to the BIOS. The service reads `BAT0/charge_types` and, where available, `charge_control_start_threshold` and `charge_control_end_threshold`. Custom limits allow a start of 50–95% and a stop of 55–100% with a gap of at least five percentage points. **Travel** uses Standard charging where supported. On Dell systems, **ExpressCharge** appears when the kernel exposes `Fast`, which the [dell-laptop driver](https://github.com/torvalds/linux/blob/master/drivers/platform/x86/dell/dell-laptop.c) maps to Dell ExpressCharge.

Select **Apply**, confirm and authorize the change through Polkit. The service checks the result and attempts to restore the previous settings if verification fails. After upgrading from an older build, restart the service to pick up the new modes.

## Control fans in the GUI

1. Open **Fan control**. With service version 4 or newer and the module loaded, the GUI automatically reads the fan levels once. Use **Read firmware levels** in the menu to retry. The probe initializes the draft with the highest reported levels. Reading the levels does not change any targets. Review every fan before starting. If firmware rejects level 3, the dialog identifies the fan. In **Manual**, select **Custom** for that fan and drag the slider to choose an RPM.
2. In **Manual**, choose **Levels** or **Custom** independently for each fan. **Levels** shows firmware buttons and the rated speed. **Hold** keeps the initial level during takeover. **Custom** shows the RPM slider and input field when at least two positive levels are available. Switching back restores the previous value for that mode, including an explicit 0 RPM. Only the visible mode is submitted. **Fan curve** stores a separate seven-point curve for each fan. Select and drag a node or use the arrow keys. The orange marker shows the measured speed on the RPM chart.
3. Leave **Timer** enabled for the first run. Unchecking it enables continuous control. **Max RPM** requests each fan’s highest nominal RPM for 30 seconds, independent of the current plan and timer. It requires RPM support on every fan. A firmware refusal ends the session. Use **Profiles** to save and load presets for this firmware layout, pair them with platform modes, and opt into switching when the power source changes. Polkit authorization still applies.
4. Select **Start**, review the targets and confirm. **Apply** updates the plan and restarts the timer only if the duration changes. **BIOS auto** requests automatic control. The four thermal profile buttons act independently of the fan plan.
5. Closing the window hides it when a system tray is available. **Exit** requests BIOS control during an active session. Without a tray, closing the window exits. The service ends a GUI session on disconnect or after a 7.5-second heartbeat gap. A timed CLI background session can continue after the CLI exits.

Use **Animations** in the main menu to toggle page and dialog transitions, sliding mode selectors, fan rotation and chart motion. The GUI also respects the Qt style animation preference. Mode changes update the selected targets immediately, even during a transition.

The heat alert counts fresh samples strictly above the threshold during control below full speed. A gap over 2.5 seconds resets the count. It also operates in the tray. The diagnostics dialog displays the last 60 controlled samples and separate passive observations of level 3. Copy or export the report as text. At 90 C, curves and plans below fixed maximum return control to the BIOS; fixed maximum targets continue, matching Windows Qt. The temperature and power pages show the last 60 samples. When available, the service reports Intel RAPL power and the dynamic adapter rating after a firmware probe. The monitor can read an already active NVIDIA GPU using nvidia-smi. Battery energy values derived from charge use the design voltage.

In **Device & support**, select **Sync with Dell**. The app reads the Service Tag through the local service (polkit may ask for authorization) and opens [Dell Support](https://www.dell.com/support/home/en-us) in Qt WebEngine. It fills the dedicated Service Tag field under **Find Products** if the field is empty and has no focus. Check the tag and click the search arrow or press Enter to submit it to Dell. The helper never clicks Search.

The 45-second result timer pauses while the recognized search form waits for input. After submission, Dell Control checks the model and tag, expands warranty details and looks for an explicit end date. If the form stays open without a result for eight seconds, the helper offers **Retry** while continuing to check for delayed results. It can show the HTTP status of a failed background Dell Support request, which may be unrelated to the lookup. A missing product photo does not block a verified warranty update.

If Dell asks for human verification, complete it on the page and select **Proceed**. The helper pauses its timer when it detects the prompt and resumes reading the page when the prompt disappears. It does not resubmit the search. If Dell asks, click the search arrow again. If the verification never appears in Qt, use **Import from browser**.

If the result appears after the timeout, choose **Check this page** to read it without resubmitting the tag. **Retry** reopens the support homepage without submitting the tag.

The helper keeps its own WebEngine site data under `$XDG_DATA_HOME/dell-control-support/QtWebEngine/DellSupport` (normally `~/.local/share/dell-control-support/QtWebEngine/DellSupport`). Persistent cookies and site storage can survive a restart. The HTTP cache stays in memory. The helper uses the app language and never reads credentials or cookies from another browser. If the warranty page fails or displays an access denial, the helper stops without retrying.

If Dell denies access or the lookup times out, the window stays open. Select **Retry** or **Import from browser**. Without Qt WebEngine (`qt6-webengine` on Arch), use **Import from browser** directly. Opening Dell Support in your regular browser may leave the Service Tag in browser history.

1. Expand warranty details. Copy the page with Ctrl+A and Ctrl+C. Include the product name, Service Tag and an explicit end date.
2. Return to Dell Control and press Ctrl+V or click **Paste from browser**. The app reads the clipboard only on paste and checks the text locally. The copied page may remain in your clipboard manager.
3. Review the dates and image status, then select **Save**. Conflicting device tags or end dates block the import. Cancellation leaves the current record unchanged.

When the clipboard includes HTML with one recognized Dell product image, **Save** downloads it from `i.dell.com` using the product path and fixed PNG settings. The original query string and page text stay local. A missing or failed image leaves the current picture in place and does not block warranty updates.

To replace only the image, right-click the product photo in your browser, select **Copy image**, open **Import from browser**, press Ctrl+V and verify the thumbnail before saving. This uses the local clipboard image without any download or change to coverage.

Use **Edit** to enter coverage manually.

## Optional password-free fan control

The Arch package creates an empty `dell-control` group. After installing the package and restarting the service, run the following command once from your regular desktop account. On a manual installation, first run `sudo systemd-sysusers dell-control.conf` to create the group.

```sh
sudo gpasswd -a "$(id -un)" dell-control
```

Sign out and sign back in. Run `id -nG` to check membership. Any program running as this user in an active local session can now start, adjust and stop fan sessions or restore BIOS fan control through the service. Only grant membership to trusted users. To revoke this access, run `sudo gpasswd -d "$(id -un)" dell-control` and sign out of all sessions for this account.

The system service owns `org.dellcontrol.Fans`. The service checks the caller's D-Bus identity with Polkit. The installed policy permits noninteractive, read-only firmware discovery for active local users. The `org.dellcontrol.fans` rule covers the GUI and background CLI fan commands. Other active local users still need administrator authentication for fan changes. Profile changes, charging changes and Service Tag access use a separate administrator action for everyone. The kernel module remains restricted to privileged callers. End any active session before probing. You can query or stop the same session from the CLI. The following start command changes fan targets after authorization. Adjust the example for your firmware.

```sh
dell-control probe --json
dell-control set --background --rpm 1=3500 --seconds 30
dell-control session --json
dell-control stop
```

A background start acknowledges the request before asynchronous hardware checks finish. Check the session status for errors. Foreground CLI sessions bypass the daemon and hold the device exclusively. Stop those in the originating terminal.

## Monitor your laptop

Run these commands from `DellControl/linux`. They work without the extra module.

```sh
./dell-control status
./dell-control status --watch 2 --json
./dell-control profile
```

Press Ctrl+C to stop monitoring. JSON mode prints one object per sample. The CLI reads fan speeds and temperatures from `dell_smm` and `dell_ddv`. The driver reports raw `pwm` values and a `max_rpm` limit. Use `probe` to check the firmware's nominal speed table.

Battery power is negative during discharge and positive during charging. Check the battery's `status` field for the current state. CPU package power requires readable Intel RAPL counters. GPU power and temperature depend on hwmon support. Empty fields indicate unavailable readings.

Choose a profile listed by `profile`. The following command changes the system profile and verifies the result. Desktop power management may override it later.

```sh
sudo ./dell-control profile balanced
```

## Build and check the module

Install build tools and kernel headers matching `uname -r`. The kernel must support WMI. On Arch Linux, use `linux-headers` for the stock `linux` kernel and install `pahole` for BTF generation. Rebuild after kernel updates. If your system enforces module signatures, sign the module according to your local policy.

```sh
make
modinfo ./dell_fan.ko
sudo modprobe wmi
sudo insmod ./dell_fan.ko
sudo ./dell-control probe
sudo ./dell-control set --rpm 1=3500 --seconds 30 --dry-run
```

If you already have a trusted build for the running kernel, start with `modinfo`. The module stays loaded until reboot or until you end all sessions and run `sudo rmmod dell_fan`. Leave the native `dell_smm_hwmon` driver loaded.

The read-only `probe` command checks the firmware signature, fan readings, nominal speeds, temperatures and detected adapter wattage rating. Actual power consumption can differ from that rating. Fan IDs start at 1 and indices in `nominal` start at 0. Use `--dry-run` to validate the plan against the tables and readings without taking control or writing targets. The firmware may still reject a write.

## Timed fan control

Fan sessions run independently of desktop power profiles. Neither `set` nor `auto` writes the ACPI platform profile or calls the desktop power service. Use the separate `profile MODE` command or the GUI thermal mode buttons to change the platform profile.

Close other fan control utilities, keep the workload light and monitor temperatures and actual RPM. Adjust each example to match your probe results. Sessions default to 30 seconds and allow 1 to 3600 seconds. The firmware transfers control of all fans together. The CLI holds unspecified fans at their initial levels. You can mix modes across fans and specify each fan once.

```sh
sudo ./dell-control set --rpm 1=3500 --seconds 30
sudo ./dell-control set --level 1=2 --rpm 2=3000 --level 3=1
sudo ./dell-control set --curve 1=25:1500,40:1800,50:2200,60:2600,70:3000,78:3300,85:max
sudo ./dell-control set --level-curve 1=25:1,40:1,50:1,60:2,70:2,78:2,85:max
```

- **Levels and RPM.** Level 0 selects the firmware's low-speed policy. A target of 0 RPM requests a stop. The firmware may maintain a minimum speed or reject the request. RPM mode requires two positive levels with increasing nominal speeds.
- **Level 3.** Both manual levels and stepped curves use the native level command. A refusal ends the session and triggers a BIOS recovery attempt. The controller never substitutes an RPM target. Restart the service after upgrading from 0.4.6-4 to load this behavior.
- **Curves.** The hottest Dell sensor drives the curve with 3 C of cooling hysteresis. Use seven points between 20 and 90 C, at least 3 C apart. Targets must stay constant or increase and end at the fan's maximum. Use `max` for that limit. RPM curves interpolate linearly. Level curves hold each level until the next point.
- **Exit.** The CLI requests BIOS control on Ctrl+C, timeout, a reading of 90 C or higher unless every fan has a fixed maximum target, invalid readings, failed writes or persistent feedback errors. Curves always retain the 90 C cutoff. The first RPM sample precedes takeover. Short sessions may end before feedback checks finish.
- **Recovery.** The module allows one session at a time. Stop the active command first. If recovery is unconfirmed, stop heavy workloads, run `sudo ./dell-control auto`, check the fans and reboot if necessary. A successful reply confirms that the firmware accepted the request.
- **Watchdog.** The module attempts to return control to the BIOS on file close, after six seconds without a heartbeat or before suspend. Firmware hangs, kernel failures or rejected commands can prevent recovery. Keep sessions supervised.

## Implementation and verification

The module calls LegacyDiags through method 1 of WMI GUID `F1DDEE52-063C-4784-A11E-8A06684B9B01`. It exposes a fixed set of operations, sets device permissions to 0600 and requires CAP_SYS_ADMIN. See the Windows [hardware interface](../src/Hardware.cs) and [fan curves](../src/FanCurve.cs).

| Operation | Firmware command |
| --- | --- |
| Signature | FEA3 or FFA3, verify DIAG / DELL |
| Level, actual RPM, nominal RPM, temperature | 00A3, 02A3, 04A3, 10A3 |
| Take control and restore | 30A3 / 31A3, fallback 34A3 / 35A3 |
| Set level | 01A3, BL = zero-based fan ID, BH = level |
| Set RPM | 01A3, BH = 83h, BL = zero-based fan ID, ECX = RPM, require EAX = 0 |
| Dynamic adapter rating | 24A3, EBX = 0300h |

Run `ctest --test-dir build --output-on-failure` after building for the Qt motion and offline support checks. Run `/usr/bin/python3 check_bus.py` for the private D-Bus integration test with mocked authorization and firmware. Run `make test` with Python 3.11 or later for simulated tests. Native read-only monitoring, profile enumeration and module compilation passed on a Dell Pro Max 16 Plus MB16250 with BIOS 3.3.2 and Arch Linux 7.3.8-arch1-1. Module loading, firmware calls, fan control, BIOS recovery and profile writes remain unverified on Linux hardware.
