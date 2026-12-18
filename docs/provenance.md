# Provenance: how this was built

Two separate things are described here: **the incident** (what the original collector did) and **this repository's code** (who wrote it and how).

## The incident

During the incident, I built a diagnostic collector with help from an AI assistant at work. That script was written on the job and stays with my employer. None of its code is in this repository.

It collected:

| Evidence | Notes |
|---|---|
| Autopilot, MDM and device registration event logs | |
| The client's domain join log (`NetSetup.LOG`) | Client-side only. The Intune connector's server-side logs were checked separately and are not collected. |
| Join state (`dsregcmd /status`) | |
| TPM state | Confirmed from the original script's contents |
| Endpoint reachability | |
| DNS and domain controller discovery | |

It ran at OOBE from a USB drive in Windows PowerShell 5.1. The first version of that script failed to parse on 5.1, so nothing was collected until it was fixed.

## This repository's code

The code in this repository was **written by Claude, an AI assistant, as a clean-room rebuild**, working only from my description of the incident collector's scope. No code was copied from the original.

My part:
- defining the scope and requirements
- testing it on real Windows devices
- reviewing it, with an independent review by a second AI assistant
- deciding what was published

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
