#Requires -Version 5.1
<#
    .SYNOPSIS
    Collects Windows Autopilot hybrid join diagnostics into one folder.

    .DESCRIPTION
    Thin wrapper around the AutopilotDiagnostics module so the tool can run from a
    USB drive at OOBE (Shift+F10) with Windows PowerShell 5.1. Read-only: nothing on
    the device is changed.

    Each step runs on its own. A step that fails is recorded in manifest.json and
    summary.md, and the remaining steps still run.

    .PARAMETER OutputPath
    Folder to write results to. A timestamped subfolder is created inside it.
    Defaults to the temp folder. At OOBE, point this at a USB drive.

    .PARAMETER Domain
    Active Directory DNS domain to test domain controller discovery against.
    DC discovery is skipped when this is not given.

    .PARAMETER Endpoint
    Host names to test on TCP 443. Defaults to a starter list of public Microsoft
    endpoints used by Entra registration, Intune enrollment and Autopilot.

    .PARAMETER MaxEvents
    Newest events to export from each event log. Default 500.

    .PARAMETER TimeoutMs
    TCP connect timeout per endpoint, in milliseconds. Default 3000.

    .PARAMETER Skip
    Steps to skip, by name.

    .PARAMETER Redact
    Replace UPNs, GUIDs, thumbprints, MAC and IPv4 addresses, the computer name,
    user and domain names and the BIOS serial with stable tokens before writing.

    .PARAMETER RedactTerm
    Extra literal values to redact, such as a server name or tenant name.

    .PARAMETER RedactionMapPath
    Optional file for the token-to-value map. Must be outside the output folder.

    .PARAMETER IncludeRawEventLogs
    Also export raw .evtx files. These are binary and are never redacted.

    .PARAMETER IncludeMdmDiagnosticsCab
    Also run the built-in MdmDiagnosticsTool. The cab is binary and is never redacted.

    .PARAMETER Compress
    Zip the output folder when the run finishes.

    .PARAMETER PassThru
    Also return the full result object, for use in other scripts.

    .EXAMPLE
    powershell.exe -ExecutionPolicy Bypass -File D:\scripts\Invoke-AutopilotDiagnostics.ps1 -OutputPath D:\ -Domain corp.example.com -Compress

    Run at OOBE from a USB drive and zip the results.

    .EXAMPLE
    .\Invoke-AutopilotDiagnostics.ps1 -OutputPath D:\ -Redact -RedactTerm 'fileserver01','ExampleTenant'

    Redact identifiers so the output can be shared with a vendor.

    .NOTES
    All names in these examples are fictional.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,
    [string]$Domain,
    [string[]]$Endpoint,
    [int]$MaxEvents,
    [int]$TimeoutMs,
    [string[]]$Skip,
    [switch]$Redact,
    [string[]]$RedactTerm,
    [string]$RedactionMapPath,
    [switch]$IncludeRawEventLogs,
    [switch]$IncludeMdmDiagnosticsCab,
    [switch]$Compress,
    [switch]$PassThru
)

$modulePath = Join-Path -Path $PSScriptRoot -ChildPath 'AutopilotDiagnostics.psm1'
Import-Module -Name $modulePath -Force -ErrorAction Stop

# Only parameters the caller actually passed are forwarded, so the module's
# defaults and validation apply to everything else.
$forward = @{}
foreach ($key in $PSBoundParameters.Keys) {
    if ($key -ne 'PassThru') { $forward[$key] = $PSBoundParameters[$key] }
}
$result = Invoke-AutopilotDiagnostics @forward

# Readable console summary: one line per step. Status describes evidence
# collection, not device health.
$result.Steps |
    Select-Object -Property Name, @{ Name = 'Collection status'; Expression = { $_.Status } }, @{ Name = 'Notes'; Expression = {
            if ($_.Error) { 'Error: ' + $_.Error } elseif ($_.Warnings) { @($_.Warnings) -join '; ' } else { $_.Note }
        }
    } |
    Format-Table -AutoSize -Wrap |
    Out-Host
('{0} succeeded, {1} partial, {2} failed, {3} skipped' -f $result.Succeeded, $result.Partial, $result.Failed, $result.Skipped) | Out-Host
('Results: {0}' -f $result.OutputFolder) | Out-Host
if ($result.Archive) { ('Zip:     {0}' -f $result.Archive) | Out-Host }

# -PassThru returns the full result object for scripting.
if ($PassThru) { $result }
