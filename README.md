# Windows Autopilot Diagnostics

A read-only PowerShell collector that captures the evidence needed to troubleshoot Windows Autopilot hybrid join failures in one pass, from the OOBE command prompt.

## Use case

A new device stalls or times out on the **Enrollment Status Page (ESP)** during hybrid Autopilot provisioning. Hybrid join has many moving parts: network reachability, domain controller discovery, the offline domain join, Entra ID registration, MDM enrollment, and the Intune Management Extension. Any one of them can be the problem.

## The problem

The evidence is spread across event logs, text logs, command output and registry values. If you collect it by hand at OOBE, you will miss something. If you reset the device to "try again," the evidence is gone.

## What it collects

| Step | What it captures | Origin |
|---|---|---|
| `EventLogs` | Autopilot, MDM, device registration and Entra event logs, exported to CSV | Original |
| `DomainJoinLogs` | `NetSetup.LOG` from the offline domain join | Original |
| `JoinState` | `dsregcmd /status` and a computer system summary | Original |
| `Tpm` | TPM readiness, with no owner authorization values | Original |
| `EndpointReachability` | DNS and TCP 443 checks against Microsoft endpoints | Original |
| `DomainControllerDiscovery` | DNS servers, DC SRV lookups and `nltest /dsgetdc` | Original |
| `UpdateState` | OS build, installed updates, and Hotpatch workaround value | Enhancement |
| `ImeState` | Intune Management Extension service and logs | Enhancement |
| `MdmDiagnosticsCab` | Microsoft's built-in `MdmDiagnosticsTool` cab (opt-in) | Enhancement |

**Original** means the capability existed in the collector used during the real incident. **Enhancement** means it was added for this version. See [docs/provenance.md](docs/provenance.md).

## How it works

- **Each step runs on its own.** A failed step is recorded and the rest still run. One error never costs you the whole collection.
- **Every run writes `manifest.json` and `summary.md`.** You can see at a glance what was collected, what failed, and why.
- **Read-only.** Nothing on the device is changed.
- **Built for Windows PowerShell 5.1**, the version available at OOBE. It also runs on PowerShell 7.

## How to use it

### At OOBE, from a USB drive

1. Copy the `scripts` folder to a USB drive.
2. On the stuck device, press **Shift+F10** to open a command prompt, then insert the drive.
3. Run (replace `D:` with the drive letter):

   ```cmd
   powershell.exe -ExecutionPolicy Bypass -File D:\scripts\Invoke-AutopilotDiagnostics.ps1 -OutputPath D:\ -Domain corp.example.com -Compress
   ```

4. Results land in `D:\AutopilotDiagnostics-<timestamp>\`, plus a `.zip` with `-Compress`.

### On a running device

```powershell
.\scripts\Invoke-AutopilotDiagnostics.ps1 -OutputPath C:\Temp -Domain corp.example.com
```

Run it from an elevated prompt. Some steps need administrator rights.

## Parameters

| Parameter | Default | Purpose |
|---|---|---|
| `-OutputPath` | Temp folder | Where the timestamped run folder is created |
| `-Domain` | none | AD domain for DC discovery. That step is skipped without it. |
| `-Endpoint` | Starter Microsoft list | Host names to test on TCP 443 |
| `-MaxEvents` | 500 | Newest events exported per log |
| `-TimeoutMs` | 3000 | TCP connect timeout per endpoint |
| `-Skip` | none | Step names to skip |
| `-Redact` | off | Replace identifiers with stable tokens such as `[IPV4-1]` |
| `-RedactTerm` | none | Extra values to redact, such as server or tenant names |
| `-RedactionMapPath` | none | Save the token-to-value map. It must be outside the output folder. |
| `-IncludeRawEventLogs` | off | Also export raw `.evtx` files, which are never redacted |
| `-IncludeMdmDiagnosticsCab` | off | Also run `MdmDiagnosticsTool`. The cab is never redacted. |
| `-Compress` | off | Zip the run folder |

## Reading the results

Start with `summary.md`, then follow [docs/troubleshooting.md](docs/troubleshooting.md). It walks through each layer in order and says which file answers which question. [`samples/example-run`](samples/example-run) shows the output of a synthetic run.

For a real-world example, see the [Hotpatch case study](docs/case-study-hotpatch.md).

## Good to know

- **Redaction is best effort.** It covers UPNs, GUIDs, certificate thumbprints, MAC and IPv4 addresses, the computer name, user and domain names, the BIOS serial, and any terms you add. It does not cover IPv6 addresses or names it doesn't know about. It can also over-redact: any four-part version number that looks like an IPv4 address (for example, a firmware version like `7.2.1.0`) is replaced too. Read the files before you share them.
- **Binary files are never redacted.** That means raw `.evtx` files and the MDM cab.
- **The endpoint list is a starting point.** Check Microsoft's current network endpoint documentation for your scenario.
- **Endpoint checks prove DNS and TCP only.** They don't detect TLS inspection or proxy authentication.

## Testing

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser
Invoke-Pester ./tests
```

CI runs PSScriptAnalyzer and the Pester suite on Windows PowerShell 5.1 and PowerShell 7.

## Disclaimer

This repository contains generalized technical examples. All device, domain, user and network values are fictional. It does not describe any specific organization's environment.
