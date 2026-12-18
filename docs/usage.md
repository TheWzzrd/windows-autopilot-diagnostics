# Usage and reference

## Running at OOBE from a USB drive

1. Copy the `scripts` folder to a USB drive.
2. On the stuck device, press **Shift+F10** to open a command prompt, then insert the drive.
3. Run this, replacing `D:` with the drive letter:

   ```cmd
   powershell.exe -ExecutionPolicy Bypass -File D:\scripts\Invoke-AutopilotDiagnostics.ps1 -OutputPath D:\ -Domain corp.example.com -Compress
   ```

4. Results go to `D:\AutopilotDiagnostics-<timestamp>\`. With `-Compress`, you also get a `.zip`.

On a running device, use an elevated PowerShell prompt. If you downloaded the scripts, unblock them first with `Get-ChildItem -Recurse | Unblock-File`.

## Parameters

| Parameter | Default | Purpose |
|---|---|---|
| `-OutputPath` | Temp folder | Where the timestamped run folder is created |
| `-Domain` | none | AD domain for DC discovery. Without it, that step is skipped. |
| `-Endpoint` | Starter Microsoft list | Host names to test on TCP 443 |
| `-MaxEvents` | 500 | Newest events exported from each log |
| `-TimeoutMs` | 3000 | TCP connect timeout per endpoint |
| `-Skip` | none | Step names to skip |
| `-Redact` | off | Replace identifiers with stable tokens such as `[IPV4-1]` |
| `-RedactTerm` | none | Extra values to redact, such as server or tenant names |
| `-RedactionMapPath` | none | Saves the token-to-value map. Must be outside the output folder. |
| `-IncludeRawEventLogs` | off | Also exports raw `.evtx` files. These are never redacted. |
| `-IncludeMdmDiagnosticsCab` | off | Also runs `MdmDiagnosticsTool`. The cab is never redacted. |
| `-Compress` | off | Zips the run folder |
| `-PassThru` | off | Also returns the full result object for scripting |

## What each step collects

| Step | What it captures | Origin |
|---|---|---|
| `EventLogs` | Autopilot, MDM, device registration and Entra event logs, exported as CSV | Original |
| `DomainJoinLogs` | `NetSetup.LOG` from the offline domain join | Original |
| `JoinState` | `dsregcmd /status` and a computer system summary | Original |
| `Tpm` | TPM readiness (owner authorization values are never collected) | Original |
| `EndpointReachability` | DNS and TCP 443 checks against Microsoft endpoints | Original |
| `DomainControllerDiscovery` | DNS servers, DC SRV lookups and `nltest /dsgetdc` | Original |
| `UpdateState` | OS build, installed updates and the Hotpatch workaround value | Enhancement |
| `ImeState` | Intune Management Extension service and logs | Enhancement |
| `MdmDiagnosticsCab` | Microsoft's built-in `MdmDiagnosticsTool` cab (opt-in) | Enhancement |

See [provenance.md](provenance.md) for what was in the original incident script and what was added later.

## Redaction limits

Redaction is best effort. It covers UPNs, GUIDs, certificate thumbprints, MAC and IPv4 addresses, the computer name, user and domain names, the BIOS serial, and any terms you add.

It doesn't cover:
- IPv6 addresses
- Names it doesn't know about

It can also over-redact. A four-part version number that looks like an IPv4 address is replaced too.

Binary files (raw `.evtx` and the MDM cab) are never redacted. Read the output before you share it.

## Testing

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser
Invoke-Pester ./tests
```

CI runs PSScriptAnalyzer and the Pester suite on Windows PowerShell 5.1 and PowerShell 7.
