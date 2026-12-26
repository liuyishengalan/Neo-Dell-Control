# 16 Plus power policy

**Experimental. Linux only.** Dell Control can select the corresponding Pro Max 18 Plus power settings for a verified Pro Max 16 Plus MB16250. This changes the Intel DPTF data vault and, on supported discrete GPUs, the NVIDIA NVPCF AC offsets. The computer keeps its 16 Plus identity, embedded controller (EC), GPU firmware and fan control. Actual wattage and sustained performance can differ.

**Keep the original Arch Linux boot entry.** The 18 Plus settings may exceed the cooling or electrical capacity of the smaller chassis. Use automatic fan control and keep local access to GRUB. If cooling or stability changes unexpectedly, stop the workload and boot the original entry.

## Try once

1. Install matching desktop and DKMS packages and headers for the running kernel. Wait for DKMS to finish. End any fan session and restart `dell-control.service` if it was running. Launch the GUI as your normal user.
2. Open **Menu → 16 Plus power policy (beta)**. Check **Current policy** and **Next boot**. The arrow shows the factory vault and its matching 18 Plus vault. The application chooses the pair automatically.
3. Select **Intel + NVIDIA** or **Intel only**. Integrated graphics systems always use Intel only. Read the warning, confirm the risk, choose **Try once** and approve the boot change. Save your work before restarting.
4. After restarting, check **Power details**. Confirm the target DBD. For combined mode, also check that the module loaded and the last AC offsets match. A driver query may be needed after switching profiles before the cached values change.
5. GRUB consumes the trial when processing the menu, even if you select another entry. The next normal boot returns to factory settings. **Restore factory** removes the managed files. **Every boot** makes the selection persistent until you restore it.

## Which policy applies?

The non-PQC BIOS packages for 3.3.2, 3.5.2 and 3.7.0 contain matching tables. Dell Control requires Dell Inc., model MB16250, SKU 0D12, verified data vault and the matching onboard graphics. Unknown combinations and the unrelated DBD8 branch are excluded. There is no manual cross-tier selection.

| Graphics or NVIDIA PCI device ID | Intel vault | Performance PL1 action | NVIDIA cTGP / TPP in performance | NVIDIA cTGP / TPP in other profiles |
| --- | --- | --- | --- | --- |
| Intel integrated only | DBD0 → DBD4 | 72 → 93 W | — | — |
| 2DB8, 2D39, 2D2C | DBD1 → DBD5 | 91 → 98 W | +5 / +68 W | 0 / +58 W |
| 2F38 | DBD2 → DBD6 | 91 → 98 W | +5 / +65 W | 0 / +50 W |
| 2C39, 2C38, 2C2C | DBD3 → DBD7 | 91 → 98 W | +35 / +58 W | +30 / +30 W |

These are AC policy values. PL1 actions are conditional. NVIDIA values are offsets in the 18 Plus response. They do not guarantee a minimum CPU power or a particular GPU draw. NVIDIA battery settings stay unchanged. On the DBD3 → DBD7 pair, performance TPP changes from +30 W to +58 W. The GPU temperature rule in the corresponding Intel performance policy changes its PL1 minimum from 30 W to 58 W. Other active limits can still reduce power.

The onboard NVIDIA device must match subsystem 1028:0D12 at `\_SB_.PC00.RP09.PXSX`. Integrated-only detection requires the Dell Intel display device at `\_SB_.PC00.GFX0` and the correct vault. A missing NVIDIA device alone is insufficient. A successful switch requires exact table checks. No Dell firmware files are bundled.

## CLI

Inspect the running system and boot choice without making changes.

```sh
dell-control dbd --boot status --json
```

| Action | Command |
| --- | --- |
| Try the matching policy for one boot | `dell-control dbd --boot once --accept-risk` |
| Try Intel only for one boot | `dell-control dbd --boot once --dbd-only --accept-risk` |
| Persist the matching policy | `dell-control dbd --boot persistent --accept-risk` |
| Remove the managed boot files | `dell-control dbd --boot stock` |
| Export the Intel archive from a verified factory boot | `dell-control dbd --export "$HOME/dell-policy.cpio"` |

These commands do not restart the computer. Export creates a new file containing only `kernel/firmware/acpi/PDatTabl.aml`. It leaves boot settings unchanged. The fan service can read the protected table for an active local session. It takes no file path or AML from the caller. For offline comparison on eligible hardware, use `--table PDatTabl.aml` with `--export`. Never reuse an archive on another configuration or after a BIOS change.

## Interpreting status

- `stock`, `target` and `current` identify the factory, matched and running vaults. `mode` describes the GRUB selection. A value of `spent` means a trial was consumed.
- `available` checks the boot layout. `helper_available` and `nvidia_available` check the installed helper and companion module. Version 2 of the module is required to stage combined mode. A previously loaded module can still report its current values.
- `verified_tables` reports the service checks. The helper independently verifies the tables before writing. `nvidia_requested` reports the boot flag. `nvidia_active` confirms method installation. If the module failed, Intel may still be active alone. Check `journalctl -b -u dell-control-nvpcf.service`.
- `nvpcf.matches_18_plus` checks the last cached AC offsets, range and enable flag against the detected GPU and profile. It does not wake a sleeping GPU. `thermald` and `nvidia-powerd` are reported separately. Their presence alone cannot confirm that a policy was applied.
- `limits` reports CPU MSR and MMIO limits. `nvidia.default_W` and `nvidia.enforced_W` report GPU limits. `cpu_package_W` and `nvidia.draw_W` report sampled consumption. Readings can have different sampling windows. A gap between the power limit and the draw does not identify the limiting controller.

## Boot compatibility and recovery

Switching supports x86-64 Arch Linux with UEFI GRUB, a writable root-owned FAT partition mounted at `/boot`, a visible menu, the default first **Arch Linux** entry, a working `custom.cfg` hook, matching kernel, external initramfs and `CONFIG_ACPI_TABLE_UPGRADE=y`. Intel microcode is optional. Secure Boot, kernel lockdown, an existing user menu or a conflicting one-time selection block installation. Keep existing boot protections enabled.

The helper adds a separate menu entry under `/boot/grub/` using `custom.cfg`, a single matching `dell-control-dbdN.cpio` (N = 4, 5, 6 or 7), `dell-control.sha256` and `dell-control.env`. It leaves the original GRUB entry, grub.cfg, grubenv, microcode, initramfs, Windows and firmware unchanged.

If boot fails, choose the original **Arch Linux** entry in GRUB. Run `dell-control dbd --boot stock`, reboot normally, and check that `current` equals `stock` and `nvidia_active` is false. Restore factory boot before changing the BIOS, kernel or packages. A changed BIOS, model, SKU, kernel or GRUB configuration prevents automatic selection. If a partial or edited installation blocks removal, back up and review the files. Never delete a user-owned menu.

## Verification

The archive changes one explicit DBD return, the OEM revision and the ACPI checksum. Unrecognized GPU fallbacks are preserved. Input, output and archive hashes are pinned in `dbd.py`. The NVIDIA module checks the matching vault, GPU and table before installing its ACPI method for that boot.

With the reviewed `PDatTabl.aml` and `NvdTable.aml` files, run this optional test from `linux/` with ACPICA tools on PATH.

```sh
DELL_CONTROL_ACPI_FIXTURES=/path/to/tables python3 -m unittest -v test_power_aml
```

Tests covered all three BIOS releases. QEMU boot tests exercised the integrated configuration and seven discrete PCI IDs, including mismatched vault rejection. An isolated thermald test compared 96 policy combinations across power sources and profiles. These checks verify policy selection. Physical behavior on other configurations remains unverified.

The original images came from [Dell 3.3.2 on LVFS](https://cdn.fwupd.org/downloads/dbe4299fa9e8c3eb11d822010ac54ae95831068a3039ac3f01a6e959c5c7ca42-KingdaKaArl_19.0.11.2289_CORP_firmware.lvfs.cab), [Dell 3.5.2 on LVFS](https://cdn.fwupd.org/downloads/12cd2398d5110ea040e65cf488ac1ca3fd50353311fcc125105c633d01b30593-KingdaKaArl_19.0.11.2289_CORP_firmware.lvfs.cab) and the local Dell 3.7.0 combined updater.

See [Linux ACPI initrd upgrades](https://docs.kernel.org/admin-guide/acpi/initrd_table_override.html), the [Intel data vault driver](https://github.com/torvalds/linux/blob/master/drivers/thermal/intel/int340x_thermal/int3400_thermal.c) and [thermald GDDV parser](https://github.com/intel/thermal_daemon/blob/master/src/thd_gddv.cpp). The [NVIDIA driver](https://github.com/NVIDIA/open-gpu-kernel-modules/blob/620.85.02/src/nvidia/src/kernel/rmapi/client_resource.c#L3595-L3610) decodes the [125 mW offset fields](https://github.com/NVIDIA/open-gpu-kernel-modules/blob/620.85.02/src/nvidia/inc/kernel/platform/nvpcf.h#L579). [Dynamic Boost](https://download.nvidia.com/XFree86/Linux-x86_64/580.82.07/README/dynamicboost.html) describes NVIDIA's separate Linux service.
