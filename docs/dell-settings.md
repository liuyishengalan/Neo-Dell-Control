# Advanced Menu

Open **Advanced Menu** with **Ctrl+7**. **Refresh** reads the settings on this computer. **Check for updates** separately queries the public Dell catalog. Neither action changes firmware.

## Before making a change

**Power & graphics** is locked on launch. Review the warning, select the risk acknowledgment and choose **Agree and show**. Use the lock icon to hide the controls again. Permission ends on exit or loss of the hardware connection. Hiding the window in the tray keeps the session open. The app never saves acceptance in a profile.

Changing power or graphics settings can cause a blank screen, excessive heat, hardware failure or a system that cannot boot. Changes stored in the BIOS can survive an application restart or removal. Locking the card does not undo them.

Return fan control to the BIOS before changing settings. Each confirmation applies one value. The backend checks the current setting and the available choices again, writes once and reads back the result. If the value changed elsewhere, refresh and review the new value. If verification fails, inspect the setting in BIOS Setup before retrying. Some changes only take effect after a restart.

## What appears

Windows queries Dell's `EnumerationAttribute` and `IntegerAttribute` classes in `root\dcim\sysman\biosattributes`. Linux uses the system service and [firmware attributes exported by the kernel](https://www.kernel.org/doc/html/v6.15/admin-guide/abi-testing.html). The app does not enter a BIOS password or override firmware locks. Features and available choices can vary with BIOS revision and installed hardware.

| Setting | Source and behavior |
| --- | --- |
| Keyboard backlight | `KeyboardIlluminationExt` or `KeyboardIllumination`. Only the reported brightness levels appear. |
| Backlight timeout | `KbdBacklightTimeoutAc` and `KbdBacklightTimeoutBatt` are independent. The controls become read-only when the light is disabled. |
| Fn keys | `FnLock`, `FnLockMode` or `FunctionKeyBehavior`. Disabling Fn lock hides its mode. |
| Lid | `LidSwitch` controls lid detection. `PowerOnLidOpen` controls startup when opening the lid. Sleep on lid close is an operating system policy. |
| USB PowerShare | `UsbPowerShare` controls supported charging ports. USB-C video and power-only mode is a different setting. |
| Graphics | `HybridGraphics` or `SwitchableGraphics` selects the main mode. `GraphicSpecMode` controls direct output on compatible external ports. |
| Other graphics options | Some older machines expose `Optimus` or `DockDisplayThruIntGfx`. The latter concerns DVI 1 or DisplayPort 1 on compatible docks. See [Dell's video attribute reference](https://dl.dell.com/topicspdf/command-powershell-provider_reference-guide4_en-us.pdf#page=57). |

## Pro Max 16 Plus MB16250 display connections

The **Routing** dialog shows the BIOS selection and explains the three configurations in [Dell's external display guide](https://www.dell.com/support/manuals/en-bo/dell-pro-max-mb16250-laptop/dell-pro-max-16-plus-mb16250-edg/external-display-connection-mode?guid=guid-344c59dd-2d9c-4d7c-89bd-11fb2b02b2ad&lang=en-us). The actual renderer for a particular application can differ from the GPU driving its physical display.

| Mode | Hybrid graphics | External direct output | Built-in display | Both Thunderbolt 5 ports | Thunderbolt 4 | HDMI |
| --- | --- | --- | --- | --- | --- | --- |
| Hybrid | On | Off | Hybrid | Integrated | Integrated | Discrete |
| Hybrid with direct output | On | On | Hybrid | Discrete | Integrated | Discrete |
| Multi-adapter | Off | Unavailable | Discrete | Discrete | Integrated | Discrete |

Turning off hybrid mode hides the dependent external option and leaves its stored value untouched. Re-enable hybrid mode and check the current value before changing it. If firmware exposes [external direct output](https://www.dell.com/support/manuals/en-to/command-configure/dcc_5.x_ref_guide/-graphicspecmode?guid=guid-e6d5d127-6b72-4a1f-ad0e-1abef94c10d7&lang=en-us) independently, the app can present that switch alone. Other models may have different display connections. A disabled hybrid switch alone does not establish that all outputs use the discrete GPU.

## CPU package limits

PL1 is the sustained limit and PL2 is the short-term limit. Both must be identifiable and PL1 must stay at or below PL2. The app does not create a writable control from a processor model, a nominal TDP or a setup menu string.

- **Windows** requires a matching pair of explicit CPU or package integer attributes with unambiguous W or mW units, bounds and increments. A general Turbo setting is insufficient.
- **Linux** reads package 0's named `long_term` and `short_term` [powercap constraints](https://docs.kernel.org/power/powercap/powercap.html). Limits without a usable maximum remain read-only. The app displays watts and sends microwatts. These runtime settings may be reset by the kernel, firmware or a restart.

The app does not patch firmware or write raw UEFI variables, embedded controller registers or CPU registers.

## Update detection

The app selects the latest matching manifest from [Dell's public PC catalog](https://www.dell.com/support/kbdoc/en-in/000453493/dell-client-commercial-pcs-update-catalog-cadences) using the system SKU. It checks the model archive size and SHA-256 against the index before parsing it. The model archive URL identifies a product family. Neither the Service Tag nor installed hardware IDs are sent to Dell.

- **BIOS** compares numeric versions for the matching system ID. A version that cannot be compared is shown as a catalog entry only.
- **Windows drivers** match present hardware, Windows version, architecture and eligible base INF versions. A package can contain many driver versions. One matching component is shown per release. Coverage depends on the catalog and is not exhaustive.
- **Linux drivers** come from installed driver and firmware packages with updates in the local apt, pacman or DNF cache. The check does not refresh repositories.

Use **Dell details** to review compatibility before installing anything. Checking does not download executable packages, run installers or flash the BIOS.

## Verification notes

| Device and BIOS | Evidence |
| --- | --- |
| XPS 16 DA16260, 1.13.0 | A read-only Windows query returned seven settings covering the backlight, timeouts, Fn and lid. It did not expose PowerShare, graphics routing or CPU package limits. |
| Pro Max 16 Plus MB16250, 3.7.0 | The local Non-PQC and PQC images both contain PowerShare, hybrid and external output setup entries. In each extracted `DellSetupFormSets` image, offsets `0x99D2B`, `0xA38B1` and `0xA397B` identify the corresponding questions. A second external output question at `0xA3A3E` is independent. These are file offsets for this firmware revision only. Runtime availability and writes still require confirmation on the target computer. |
| XPS 16 DX16263, 1.4.1 | The ARM setup utility includes keyboard, PowerShare and lid strings. ARM64 remains a beta target. |

The shared setup forms also contain hidden options on the XPS. The app therefore uses firmware-reported capabilities at runtime. The reviewed Pro Max firmware includes Intel power-limit setup text, but no confirmed Dell WMI pair for PL1 and PL2. The power editor and display changes were tested with simulated providers.
