# Case study: a Hotpatch update that broke Autopilot provisioning

All identifying details are removed. The organization, people, device, support case and environment are not named, and any example values are fictional.

## Situation

Three new Windows laptops were being provisioned with Windows Autopilot in hybrid mode, where each device joins on-premises Active Directory and registers with Microsoft Entra ID. On each one, the Enrollment Status Page (ESP) timed out at **"Preparing your device for mobile management."**

The first checks looked fine. The network, MDM registration and the domain join all showed as complete, so nothing pointed to an obvious cause.

## Investigation

1. **Kept the devices in their failed state.** A reset would have erased the evidence.
2. **Built a PowerShell collector** to capture everything in one pass from the OOBE command prompt: Autopilot and MDM event logs, the offline domain join log, `dsregcmd` join state, TPM state, endpoint reachability, and DNS and domain controller discovery.
3. **Ruled out causes one at a time:** the network, the Intune connector for Active Directory, directory sync, and the ESP configuration. An early theory, a leftover device identity from an earlier provisioning attempt, turned out not to be the cause.
4. **Escalated to Microsoft support** with the complete evidence package.

## Root cause

Microsoft support identified a **known issue in the November 10, 2026 Windows Hotpatch update, KB5132043**. The issue affects 32-bit app deployments that use Windows Installer, and support confirmed that it can block the **Intune Management Extension (IME)** from installing during Autopilot provisioning. Without the IME, the ESP never finishes.

The public KB article documents the Windows Installer issue and a registry-based workaround in its Known issues section. When this was written, the article itself did not mention the IME or Autopilot. That link came from Microsoft support.

Source: [November 10, 2026 - Hotpatch KB5132043](https://support.microsoft.com/help/5132043)

## Fix

Microsoft support provided the workaround, which is the registry change documented in the KB article's Known issues section. It was applied to all three laptops. Each one then finished enrollment, and all three were handed to staff. Follow Microsoft's article for the current workaround and its status rather than copying values from here.

## What changed afterward

The collector in this repository adds two steps based on this case:

- **`UpdateState`** records the OS build, the installed updates, and whether the registry value used by the documented workaround is present.
- **`ImeState`** records whether the IME service exists and copies its logs if they do.

## Takeaways

1. **When the ESP times out at the MDM preparation step, check recent OS updates against Windows release health known issues** before tearing down device records.
2. **A repeatable collector pays for itself.** Clean evidence turned a vague timeout into a specific answer from support.
3. **Collect before you reset.** A reset erases the logs that explain the failure.
