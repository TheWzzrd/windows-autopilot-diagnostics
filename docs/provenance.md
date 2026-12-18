# How I built the Autopilot collector

I needed a way to capture evidence from a stalled enrollment before resetting the device.

## Evidence collected during the incident

| Evidence | Notes |
|---|---|
| Autopilot, MDM and device registration event logs | |
| The client's domain join log (`NetSetup.LOG`) | Client-side only. The Intune connector's server-side logs were checked separately and are not collected. |
| Join state (`dsregcmd /status`) | |
| TPM state |  |
| Endpoint reachability | |
| DNS and domain controller discovery | |

It ran at OOBE from a USB drive in Windows PowerShell 5.1. The first version of that script failed to parse on 5.1, so nothing was collected until it was fixed.

That script was written on the job and stays with my employer. None of its code is in this repository.

## Development and testing

I used the incident to define what the collector needed to capture. I tested the collector on a Windows device, reviewed the code, and decided what to publish.

I worked with Claude to implement the collector from those requirements and used ChatGPT for a second code review.

Each collection step is tagged in the code and in every run's `manifest.json` and `summary.md`:
- **Original:** evidence that the incident collector also gathered
- **Enhancement:** added for this version

## Added for this version

| Enhancement | Why |
|---|---|
| Parameters for output path, domain, endpoints, event count, timeout and skipped steps | The original had fixed values for one environment |
| Each step runs on its own, with results in `manifest.json` and `summary.md` | So a single failure never costs all the evidence, unlike the original's first version |
| Optional redaction with stable tokens, covering files, notes, warnings and errors | So output can be reviewed and shared with fewer identifiers. This is best effort. |
| `-Redact` refuses to run with raw `.evtx` or MDM cab collection | Binary files can't be redacted |
| No overwriting of an existing redaction map or zip | Safety |
| `UpdateState` step: OS build, a partial hotfix inventory, and the Hotpatch workaround value | The root cause turned out to be a Hotpatch known issue |
| `ImeState` step: IME service and logs, separating "not found" from "lookup failed" | In the incident, the IME never installed |
| Opt-in wrapper for the built-in `MdmDiagnosticsTool` | One run captures both |
| Pester tests, PSScriptAnalyzer and CI on Windows PowerShell 5.1 and PowerShell 7 | Catches the kind of 5.1 parse failure that broke the original's first version |
| Synthetic sample output, troubleshooting guide and case study | Documentation |
