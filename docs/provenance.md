# Provenance: what was original and what was added

This repository is a **clean-room rebuild**. No code was copied from the script used during the original incident. That script was written on the job and stays with the employer. The original scope below was rebuilt from the author's own description of what the incident collector did.

## Original scope (used during the incident)

| Capability | In this repo | Notes |
|---|---|---|
| Autopilot, MDM and device registration event logs | `EventLogs` step | Log list rebuilt from the author's description |
| Offline domain join log (`NetSetup.LOG`) | `DomainJoinLogs` step | |
| Join state (`dsregcmd /status`) | `JoinState` step | Computer system summary added alongside it |
| TPM state | `Tpm` step | Explicit property list so owner authorization values are never collected |
| Endpoint reachability | `EndpointReachability` step | Reimplemented with a TCP connect timeout |
| DNS and domain controller discovery | `DomainControllerDiscovery` step | SRV lookups plus `nltest /dsgetdc` |
| Ran at OOBE from a USB drive in Windows PowerShell 5.1 | Entry script | Usage documented in the README |

## Added for the portfolio version

| Enhancement | Why |
|---|---|
| Parameters for output path, domain, endpoints, event count, timeout and skipped steps | The original had fixed values for one environment |
| Each step runs on its own, and results go to `manifest.json` and `summary.md` | The first version of the original script failed to parse on Windows PowerShell 5.1, so nothing was collected. A single failure should never cost all the evidence. |
| Optional redaction with stable tokens | Output can be shared with a vendor or posted without identifiers |
| `UpdateState` step: OS build, installed updates, and whether the documented Hotpatch workaround value is present | The root cause turned out to be a known issue in a Hotpatch update |
| `ImeState` step: Intune Management Extension service and logs | In the incident, the IME never installed |
| Opt-in wrapper for the built-in `MdmDiagnosticsTool` | One run captures both this tool's output and Microsoft's own cab |
| Optional zip of the output | Easier handoff from a USB drive |
| Pester tests, PSScriptAnalyzer linting, and CI on Windows PowerShell 5.1 and PowerShell 7 | Catches the kind of 5.1 parse failure that broke the first version of the original |
| Synthetic sample output, troubleshooting guide and case study | Documentation |

Every step is also tagged `Original` or `Enhancement` in the code, and in each run's `manifest.json` and `summary.md`.
