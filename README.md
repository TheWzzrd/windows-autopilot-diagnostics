# Windows Autopilot Diagnostics

A PowerShell script that collects every log you need to troubleshoot a stuck hybrid Autopilot device, in one pass, from the OOBE command prompt.

## Use case

New Windows laptops fail **hybrid Autopilot** at the Enrollment Status Page (ESP).

## The problem

The ESP sits on **"Preparing your device for mobile management"** until it times out.

The network is fine, the domain join completed and MDM enrollment succeeded, so nothing obvious is wrong. If you reset the device to try again, you lose the evidence.

## Why it happened

In my case, three laptops hit a **known issue in the November 2026 Windows Hotpatch update ([KB5132043](https://support.microsoft.com/help/5132043))**. Microsoft support confirmed that it can block the **Intune Management Extension** from installing during Autopilot. Without the extension, the ESP never finishes.

The public KB article documents the underlying Windows Installer issue and a registry workaround. It doesn't mention Autopilot, so the timeout looked unrelated until support connected the two.

## How to troubleshoot it

The script saves each piece of evidence to its own file:

| Question | File |
|---|---|
| Did each collection step work? | `summary.md` |
| Can the device reach Microsoft? | `network/endpoint-reachability.csv` |
| Can it find a domain controller? | `network/dc-discovery.txt` |
| Did the domain join happen? | `join/NetSetup.log`, `join/dsregcmd-status.txt` |
| Did MDM enrollment succeed? | `events/...DeviceManagement-Enterprise-Diagnostics-Provider_Admin.csv` |
| Did the Intune Management Extension install? | `ime/ime-state.json` |
| Which updates are installed? | `system/update-state.json`, `system/installed-updates.csv` |

The full walkthrough is in [docs/troubleshooting.md](docs/troubleshooting.md).

## The fix

Microsoft support provided the registry workaround from the KB article's Known issues section. After it was applied, all three laptops finished enrollment. Follow Microsoft's article for the current workaround rather than copying values from here.

The script ([`scripts/Invoke-AutopilotDiagnostics.ps1`](scripts/Invoke-AutopilotDiagnostics.ps1)) is what got me there quickly:

- Runs at OOBE in Windows PowerShell 5.1, from a USB drive
- Runs each check on its own, so one failure doesn't stop the rest
- Optionally redacts identifiers so the output is safe to send to a vendor
- Is read-only and changes nothing on the device

## How to use it

Press **Shift+F10** on the stuck device, then run:

```cmd
powershell.exe -ExecutionPolicy Bypass -File D:\scripts\Invoke-AutopilotDiagnostics.ps1 -OutputPath D:\ -Domain corp.example.com -Redact -Compress
```

You'll see a one-line status for each step, and the results land in a timestamped folder. Parameters and details are in [docs/usage.md](docs/usage.md). A sample of the output is in [`samples/example-run`](samples/example-run).

## Good to know

- **Collect before you reset.** A reset erases the logs that explain the failure.
- **Redaction is best effort.** Read the output before sharing it. Binary files are never redacted.
- **When the ESP times out at the MDM step, check recent OS updates** against Windows release health known issues before you start deleting device records.

More: [case study](docs/case-study-hotpatch.md) · [what was original and what was added](docs/provenance.md)

## Disclaimer

This repository contains generalized technical examples. All device, domain, user and network values are fictional. It does not describe any specific organization's environment.
