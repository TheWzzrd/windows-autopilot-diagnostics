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
| `-TimeoutMs` | 3000 | TCP connection wait per endpoint. The DNS lookup before it is not time-limited. |
| `-Skip` | none | Step names to skip |
| `-Redact` | off | Replace identifiers with stable tokens such as `[IPV4-1]` in files, notes, warnings and errors. Can't be combined with the two binary options below. |
| `-RedactTerm` | none | Extra values to redact, such as server or tenant names |
| `-RedactionMapPath` | none | Saves the token-to-value map. Must be outside the output folder, and an existing file is never overwritten. |
| `-IncludeRawEventLogs` | off | Also exports raw `.evtx` files. They are binary, so this is refused with `-Redact`. |
| `-IncludeMdmDiagnosticsCab` | off | Also runs `MdmDiagnosticsTool`. The cab is binary, so this is refused with `-Redact`. |
| `-Compress` | off | Zips the run folder |
| `-PassThru` | off | Also returns the full result object for scripting |

## What each step collects

| Step | What it captures | Origin |
|---|---|---|
| `EventLogs` | Autopilot, MDM, device registration and Entra event logs, exported as CSV | Original |
| `DomainJoinLogs` | The client's `NetSetup.LOG`. Server-side connector logs are not collected. | Original |
| `JoinState` | `dsregcmd /status` and a computer system summary | Original |
| `Tpm` | TPM readiness (owner authorization values are never collected) | Original |
| `EndpointReachability` | DNS resolution and a TCP 443 connection to Microsoft endpoints. It doesn't test TLS, proxy authentication or enrollment health. | Original |
| `DomainControllerDiscovery` | DNS servers, DC SRV lookups and `nltest /dsgetdc` | Original |
| `UpdateState` | OS build, a partial hotfix inventory (`Win32_QuickFixEngineering`) and the Hotpatch workaround value | Enhancement |
| `ImeState` | Intune Management Extension service (found, not found, or unknown if the lookup failed) and logs | Enhancement |
| `MdmDiagnosticsCab` | Microsoft's built-in `MdmDiagnosticsTool` cab (opt-in) | Enhancement |

Each step's status is **collection status**: whether the evidence was gathered, not whether the device is healthy. See [provenance.md](provenance.md) for what was in the original incident script and how this code was built.

## Redaction limits

Redaction is best effort. It covers UPNs, GUIDs, certificate thumbprints, MAC and IPv4 addresses, the computer name, user and domain names, the BIOS serial, and any terms you add.

It doesn't cover:
- IPv6 addresses
- Names it doesn't know about

It can also over-redact. A four-part version number that looks like an IPv4 address is replaced too.

Binary files (raw `.evtx` and the MDM cab) can't be redacted, so `-Redact` refuses to run with them. Collect them in a separate, unredacted run if you need them.

Local paths may remain visible in console output and transcripts. The output folder, the zip path and the redaction map's location are printed as given, so use neutral paths (such as a USB drive root) for demos and screenshots.

Read the output before you share it.

Keep all output outside this repository. The `.gitignore` rules are a safety net, not a guarantee.

## Testing

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser
Invoke-Pester ./tests
```

CI runs PSScriptAnalyzer and the Pester suite on Windows PowerShell 5.1 and PowerShell 7.
