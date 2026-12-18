# Windows Autopilot Diagnostics

Collect common client-side evidence for hybrid Windows Autopilot troubleshooting from OOBE.

It covers the device only. Server-side evidence, such as the Intune connector's logs and tenant settings, has to be checked separately.

## Use case

New Windows laptops stall in **hybrid Autopilot** at the Enrollment Status Page (ESP).

## The problem

The ESP sits on **"Preparing your device for mobile management"** until it times out.

Checks of the network, the domain join and MDM enrollment show no obvious problem. If you reset the device to try again, you can lose local evidence.

## Why it happened

In my case, new laptops stalled this way. Microsoft Support linked the stall to a **known issue in the November 2026 Windows Hotpatch update ([KB5132043](https://support.microsoft.com/help/5132043))**. In this deployment, Support linked it to the **Intune Management Extension (IME)** failing to install.

The public KB article describes problems with apps that load the 32-bit Windows Installer DLL, and a registry workaround. It doesn't mention Autopilot, so the connection came from Support, not from the article.

## How to troubleshoot it

The script saves each piece of evidence to its own file:

| Question | File |
|---|---|
| Was each piece of evidence collected? | `summary.md` |
| Can the device resolve and reach Microsoft endpoints over TCP? | `network/endpoint-reachability.csv` |
| Can it find a domain controller? | `network/dc-discovery.txt` |
| Did the client-side domain join happen? | `join/NetSetup.log`, `join/dsregcmd-status.txt` |
| What do the MDM enrollment events show? | `events/...DeviceManagement-Enterprise-Diagnostics-Provider_Admin.csv` |
| Is the IME service present? | `ime/ime-state.json` |
| Which hotfixes are listed? (partial inventory) | `system/update-state.json`, `system/installed-updates.csv` |

The full walkthrough is in [docs/troubleshooting.md](docs/troubleshooting.md).

## The fix

Microsoft Support provided the registry workaround from the KB article's Known issues section. After it was applied, the affected laptops completed setup. Follow Microsoft's article for the current workaround rather than copying values from here.

The script ([`scripts/Invoke-AutopilotDiagnostics.ps1`](scripts/Invoke-AutopilotDiagnostics.ps1)) is how I gathered the evidence for that escalation:

- Runs at OOBE in Windows PowerShell 5.1, from a USB drive
- Runs each check on its own, so one failure doesn't stop the rest
- Can optionally redact common identifiers. This is best effort, so review the output before sharing.
- Writes diagnostic files and runs network probes without applying any fix

## How to use it

Press **Shift+F10** on the stuck device, then run:

```cmd
powershell.exe -ExecutionPolicy Bypass -File D:\scripts\Invoke-AutopilotDiagnostics.ps1 -OutputPath D:\ -Domain corp.example.com -Redact -Compress
```

You'll see a one-line collection status for each step, and the results go to a timestamped folder. Keep that folder outside this repository. Parameters and details are in [docs/usage.md](docs/usage.md), and a synthetic example is in [`samples/example-run`](samples/example-run).

## Good to know

- **Collect before you reset.** A reset can remove local evidence.
- **Collection status is not device health.** "Succeeded" means the evidence was gathered, not that nothing is wrong.
- **When the ESP stalls at the MDM step, check recent OS updates** against Windows release health known issues before you start deleting device records.

More: [case study](docs/case-study-hotpatch.md) · [how this was built](docs/provenance.md)

## Disclaimer

This repository contains generalized technical examples. All device, domain, user and network values are fictional. It does not describe any specific organization's environment.
