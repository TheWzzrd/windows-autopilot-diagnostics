# Reading the results

This guide walks through one run's output for a hybrid Autopilot device that is stuck at, or has failed, the Enrollment Status Page (ESP). Work through it from top to bottom. Each step rules out one layer before the next.

The file paths below are relative to the run folder. See [`samples/example-run`](../samples/example-run) for a synthetic example.

## 1. Did the collection itself work?

**File:** `summary.md`

Every step shows one of four **collection statuses**. They say whether the evidence was gathered, not whether the device is healthy:

| Status | Meaning |
|---|---|
| Succeeded | Collected everything |
| Partial | Collected some files, with warnings (for example, one event log missing) |
| Failed | The step stopped with an error. The other steps still ran. |
| Skipped | Skipped on purpose. The Notes column says why. |

If several steps failed with access errors, rerun from an elevated prompt.

## 2. Can the device reach Microsoft?

**File:** `network/endpoint-reachability.csv`

| What you see | Likely layer |
|---|---|
| `DnsResolved` is False | DNS, or no network at all |
| `DnsResolved` is True and `TcpConnected` is False | Firewall or proxy blocking TCP 443 |
| Everything True | Basic reachability is fine. Go to step 3. |

This check proves DNS resolution and a TCP connection only. It **does not** test TLS, proxy authentication or enrollment health, and any of those can still break enrollment. The timeout applies to the TCP connection only.

## 3. Can the device find a domain controller?

**File:** `network/dc-discovery.txt` (only when `-Domain` was given)

- **DNS servers in use.** These should be your internal DNS servers. A public resolver here means domain controller discovery will fail.
- **SRV lookups.** `_ldap._tcp.dc._msdcs.<domain>` should return your domain controllers.
- **`nltest /dsgetdc`.** Exit code 0 means a domain controller was found.

## 4. Did the offline domain join happen?

**Files:** `join/NetSetup.log`, `join/dsregcmd-status.txt`, `join/computer-system.json`

- `DomainJoined : YES` in `dsregcmd`, and `PartOfDomain: true`, mean the join blob was applied.
- If `NetSetup.LOG` is missing, the offline domain join probably never started. Check the Intune connector for Active Directory and the Autopilot hybrid domain join profile.

## 5. Is the device registered with Entra ID?

**File:** `join/dsregcmd-status.txt`

In hybrid join, `AzureAdJoined` often stays **NO** during the ESP. The device registers only after its computer object syncs to Entra ID. On its own, that is not the failure.

## 6. Did MDM enrollment succeed?

**File:** `events/Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider_Admin.csv`

Look for enrollment errors and app install failures around the time the ESP stalled.

## 7. Did the Intune Management Extension install?

**File:** `ime/ime-state.json`

- `ServicePresent: true`: the service exists, and its status is recorded.
- `ServicePresent: false`: Windows reports no such service.
- `ServicePresent: null`: the lookup failed, so the state is **unknown**. The step shows Partial. Don't read this as "not installed".

None of these explains *why* an install didn't happen. If the service is missing while MDM enrollment succeeded and the ESP is waiting on apps:

1. Check `system/update-state.json` for the OS build and `system/installed-updates.csv` for listed hotfixes. That list is a partial inventory, so a missing entry doesn't prove an update isn't installed.
2. Compare them against the Windows release health known issues for that build. See the [case study](case-study-hotpatch.md) for a real example.

## 8. Anything else?

- **TPM:** `system/tpm.json` should show `TpmReady: true` for self-deploying and pre-provisioned scenarios.
- **Built-in collector:** rerun with `-IncludeMdmDiagnosticsCab` to add Microsoft's own diagnostics cab to the same folder.

## Common mistakes

- **Resetting the device before collecting.** The logs that explain the failure are gone after a reset.
- **Running without elevation.** TPM and some event logs need an administrator prompt. Without it, the TPM step shows Partial. The Shift+F10 prompt at OOBE is already elevated.
- **Execution policy at OOBE.** Start the script with `powershell.exe -ExecutionPolicy Bypass -File ...`.
- **Blocked files.** Files downloaded from the internet may be blocked. Run `Unblock-File` on the scripts first.
- **Sharing unredacted output.** Use `-Redact` and still read the files before you send them. Raw `.evtx` and `.cab` files can't be redacted, so `-Redact` refuses to collect them.
- **Saving output inside a Git checkout.** Keep collection output outside any repository.
