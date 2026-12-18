# Autopilot diagnostics summary

- Tool version: 0.1.0
- Started (UTC): 2026-12-03T15:20:04.1180000Z
- PowerShell: 5.1.26100.9911 (Desktop)
- Elevated: True
- Redacted: False

Collection status shows whether evidence was collected. It does not say whether the device is healthy.

| Step | Origin | Collection status | Duration (ms) | Notes |
|---|---|---|---|---|
| EventLogs | Original | Succeeded | 2841 | Microsoft-Windows-Provisioning-Diagnostics-Provider/Admin: no events |
| DomainJoinLogs | Original | Succeeded | 37 |  |
| JoinState | Original | Succeeded | 912 | AzureAdJoined=NO; EnterpriseJoined=NO; DomainJoined=YES |
| Tpm | Original | Succeeded | 604 | TpmPresent=True; TpmReady=True |
| EndpointReachability | Original | Succeeded | 1388 | 6 of 6 endpoints reachable on TCP 443 |
| DomainControllerDiscovery | Original | Succeeded | 466 |  |
| UpdateState | Enhancement | Succeeded | 1730 | OS build 26100.9911; HotPatchTableSize not set |
| ImeState | Enhancement | Succeeded | 58 | IME service not found |
| MdmDiagnosticsCab | Enhancement | Skipped | 0 | Opt-in: use -IncludeMdmDiagnosticsCab |

Origin: Original = in the collector used during the original incident. Enhancement = added later.
