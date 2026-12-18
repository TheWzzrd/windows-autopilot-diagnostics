# Case study: hybrid Autopilot stalls traced to a Hotpatch known issue

Identifying details are removed. The organization, people, devices, support case and environment are not named, and any example values are fictional.

## What we observed

Three new Windows laptops were being provisioned with Windows Autopilot in hybrid mode, where each device joins on-premises Active Directory and registers with Microsoft Entra ID. On each one, the Enrollment Status Page (ESP) stalled at **"Preparing your device for mobile management"** until it timed out.

Our checks of the network, the domain join and MDM enrollment found no obvious problem.

## What we did

1. **Kept the devices in their failed state.** A reset can remove local evidence.
2. **Built a PowerShell collector** to capture client-side evidence in one pass from the OOBE command prompt: Autopilot and MDM event logs, the client's domain join log, `dsregcmd` join state, TPM state, endpoint reachability, and DNS and domain controller discovery.
3. **Checked the likely causes:** the network, the Intune connector for Active Directory, directory sync, and the ESP configuration. None showed an obvious problem. An early theory, a leftover device identity from an earlier provisioning attempt, did not hold up.
4. **Escalated to Microsoft Support** with the evidence package.

## What Microsoft Support concluded

Support linked the stall to a **known issue in the November 10, 2026 Windows Hotpatch update, [KB5132043](https://support.microsoft.com/help/5132043)**. In this deployment, Support linked the ESP stall to the **Intune Management Extension (IME)** failing to install.

Keep the two sources separate:
- **The public KB article** describes problems with apps that load the 32-bit Windows Installer DLL, and documents a registry workaround in its Known issues section. When this was written, the article did not mention the IME or Autopilot.
- **The link to Autopilot and the IME** came from Microsoft Support, for this deployment. The public article alone does not establish that diagnosis.

## Fix

Support provided the registry workaround from the KB article's Known issues section. After it was applied, all three laptops completed setup. Follow Microsoft's article for the current workaround and its status rather than copying values from here.

## What changed afterward

The collector in this repository adds two steps based on this case:

- **`UpdateState`** records the OS build, a hotfix inventory, and whether the registry value used by the documented workaround is present. The inventory is partial, so an update missing from it doesn't prove the update isn't installed.
- **`ImeState`** records whether the IME service exists. It separates "service not found" from "lookup failed", and copies the IME logs if they are present. Neither result explains *why* an install did not happen.

## Takeaways

1. **When the ESP stalls at the MDM preparation step, check recent OS updates against Windows release health known issues** before tearing down device records.
2. **A repeatable collector pays for itself.** Consistent evidence made the escalation faster to act on.
3. **Collect before you reset.** A reset can remove the local evidence that explains the failure.
