#Requires -Version 5.1
<#
    AutopilotDiagnostics module
    Collects read-only diagnostics for Windows Autopilot hybrid join failures.

    Each collection step is tagged with its origin:
      Original    - capability that existed in the collector used during the original incident
      Enhancement - added afterward for this portfolio version

    The tool only reads. It does not change device, registry, or service state.
    Written for Windows PowerShell 5.1 (the shell available at OOBE via Shift+F10).
    Keep this file ASCII-only: Windows PowerShell 5.1 reads BOM-less files as ANSI.
#>

$script:ToolVersion = '0.1.0'
$script:Utf8NoBom = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false

$script:EventLogNames = @(
    'Microsoft-Windows-ModernDeployment-Diagnostics-Provider/Autopilot'
    'Microsoft-Windows-ModernDeployment-Diagnostics-Provider/ManagementService'
    'Microsoft-Windows-DeviceManagement-Enterprise-Diagnostics-Provider/Admin'
    'Microsoft-Windows-User Device Registration/Admin'
    'Microsoft-Windows-AAD/Operational'
    'Microsoft-Windows-Provisioning-Diagnostics-Provider/Admin'
)

# Applied in this order. Literal terms (computer name, domain, serial, extra terms) run last.
$script:RedactionRules = @(
    @{ Kind = 'UPN'; Pattern = '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' }
    @{ Kind = 'GUID'; Pattern = '\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b' }
    @{ Kind = 'THUMBPRINT'; Pattern = '\b[0-9A-Fa-f]{40}\b' }
    @{ Kind = 'MAC'; Pattern = '\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b' }
    @{ Kind = 'IPV4'; Pattern = '\b(?:(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\b' }
)

# Values that are never treated as sensitive literal terms.
$script:NonSensitiveTerms = @('SYSTEM', 'WORKGROUP', 'Administrator', 'defaultuser0', 'defaultuser1')

#region Helpers

function Test-IsWindowsPlatform {
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    return ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT)
}

function Test-IsElevated {
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object -TypeName System.Security.Principal.WindowsPrincipal -ArgumentList $identity
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-NativeCommand {
    <#
        Runs an executable and returns its exit code and combined output as text.
        Windows PowerShell 5.1 turns native stderr into error records when redirected,
        which becomes a terminating error under ErrorActionPreference 'Stop'.
        This helper relaxes the preference only for the native call.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @()
    )
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $lines = & $FilePath @ArgumentList 2>&1 | ForEach-Object { [string]$_ }
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
    return [pscustomobject]@{
        ExitCode = $exitCode
        Output   = (@($lines) -join [System.Environment]::NewLine)
    }
}

function Write-DiagnosticFile {
    <#
        Writes text into the run folder as UTF-8 without a BOM.
        When redaction is on, the text is redacted before it reaches disk.
        Returns the path relative to the run folder.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][hashtable]$Context,
        [Parameter(Mandatory)][string]$RelativePath,
        [AllowEmptyString()][AllowNull()][string]$Content = ''
    )
    $fullPath = Join-Path -Path $Context.RunRoot -ChildPath $RelativePath
    $directory = Split-Path -Path $fullPath -Parent
    if (-not (Test-Path -LiteralPath $directory)) {
        $null = New-Item -ItemType Directory -Path $directory -Force
    }
    $text = [string]$Content
    if ($Context.Redact -and $null -ne $Context.RedactionState) {
        $text = ConvertTo-RedactedText -Text $text -State $Context.RedactionState
    }
    [System.IO.File]::WriteAllText($fullPath, $text, $script:Utf8NoBom)
    return $RelativePath
}

function Test-PathInsideFolder {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Folder
    )
    $separators = [char[]]@('\', '/')
    $folderWithSeparator = $Folder.TrimEnd($separators) + [System.IO.Path]::DirectorySeparatorChar
    $normalizedPath = $Path.Replace('/', [System.IO.Path]::DirectorySeparatorChar).Replace('\', [System.IO.Path]::DirectorySeparatorChar)
    $normalizedFolder = $folderWithSeparator.Replace('/', [System.IO.Path]::DirectorySeparatorChar).Replace('\', [System.IO.Path]::DirectorySeparatorChar)
    return $normalizedPath.StartsWith($normalizedFolder, [System.StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-CsvText {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][object[]]$InputObject,
        [Parameter(Mandatory)][string]$Header
    )
    $rows = @($InputObject | Where-Object { $null -ne $_ })
    if ($rows.Count -eq 0) {
        return $Header
    }
    return (($rows | ConvertTo-Csv -NoTypeInformation) -join [System.Environment]::NewLine)
}

#endregion

#region Redaction

function Initialize-RedactionState {
    <#
        Creates the state used by ConvertTo-RedactedText. The same state should be
        reused for a whole run so a value gets the same token in every file.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [AllowEmptyCollection()][AllowNull()][string[]]$Term = @()
    )
    $seen = @{}
    $list = New-Object -TypeName System.Collections.Generic.List[string]
    foreach ($candidate in @($Term)) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        $value = $candidate.Trim()
        if ($value.Length -lt 3) { continue }
        if ($script:NonSensitiveTerms -contains $value) { continue }
        if ($seen.ContainsKey($value)) { continue }
        $seen[$value] = $true
        $list.Add($value)
    }

    $termPattern = $null
    if ($list.Count -gt 0) {
        $escaped = @($list | Sort-Object -Property Length -Descending | ForEach-Object { [regex]::Escape($_) })
        $termPattern = '(?<![A-Za-z0-9])(?:' + ($escaped -join '|') + ')(?![A-Za-z0-9])'
    }

    return @{
        Tokens      = @{}
        Counters    = @{}
        Originals   = [ordered]@{}
        TermPattern = $termPattern
    }
}

function Get-RedactionToken {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Value,
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][hashtable]$State
    )
    $normalized = $Value
    if ($Kind -eq 'MAC') {
        $normalized = $Value.ToUpperInvariant().Replace('-', ':')
    }
    # PowerShell hashtables compare string keys case-insensitively.
    $key = '{0}|{1}' -f $Kind, $normalized
    if (-not $State.Tokens.ContainsKey($key)) {
        $State.Counters[$Kind] = 1 + [int]$State.Counters[$Kind]
        $token = '[{0}-{1}]' -f $Kind, $State.Counters[$Kind]
        $State.Tokens[$key] = $token
        $State.Originals[$token] = $Value
    }
    return $State.Tokens[$key]
}

function ConvertTo-RedactedText {
    <#
        .SYNOPSIS
        Replaces UPNs, GUIDs, certificate thumbprints, MAC addresses, IPv4 addresses
        and known literal terms with stable tokens such as [IPV4-1].
        .NOTES
        Best effort. Review output before sharing it. IPv6 addresses, free-text names
        and binary files are not covered.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][AllowEmptyString()][AllowNull()][string]$Text,
        [Parameter(Mandatory)][hashtable]$State
    )
    process {
        if ([string]::IsNullOrEmpty($Text)) {
            return $Text
        }
        $rules = New-Object -TypeName System.Collections.Generic.List[hashtable]
        foreach ($rule in $script:RedactionRules) { $rules.Add($rule) }
        if ($State.TermPattern) {
            $rules.Add(@{ Kind = 'TERM'; Pattern = $State.TermPattern })
        }

        $result = $Text
        $options = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        foreach ($rule in $rules) {
            $found = [regex]::Matches($result, $rule.Pattern, $options)
            if ($found.Count -eq 0) { continue }
            $builder = New-Object -TypeName System.Text.StringBuilder
            $position = 0
            foreach ($match in $found) {
                $null = $builder.Append($result, $position, $match.Index - $position)
                $null = $builder.Append((Get-RedactionToken -Value $match.Value -Kind $rule.Kind -State $State))
                $position = $match.Index + $match.Length
            }
            $null = $builder.Append($result, $position, $result.Length - $position)
            $result = $builder.ToString()
        }
        return $result
    }
}

function Get-LocalRedactionTerm {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [string]$Domain
    )
    $terms = New-Object -TypeName System.Collections.Generic.List[string]
    foreach ($value in @($env:COMPUTERNAME, $env:USERNAME, $env:USERDOMAIN, $env:USERDNSDOMAIN, $Domain)) {
        if (-not [string]::IsNullOrWhiteSpace($value)) { $terms.Add($value) }
    }
    try {
        $bios = Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop
        if (-not [string]::IsNullOrWhiteSpace($bios.SerialNumber)) {
            $terms.Add([string]$bios.SerialNumber)
        }
    }
    catch {
        Write-Verbose 'Could not read the BIOS serial number for redaction.'
    }
    return $terms.ToArray()
}

#endregion

#region Step runner

function Invoke-CollectionStep {
    <#
        Runs one collection step. A failure is recorded in the result instead of
        stopping the run, so one broken step never costs the rest of the evidence.
        The script block may return objects with Files, Warnings and Notes properties.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name,
        [Parameter(Mandatory)][ValidateSet('Original', 'Enhancement')][string]$Origin,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock,
        [string]$SkipReason
    )
    $result = [pscustomobject]@{
        Name       = $Name
        Origin     = $Origin
        Status     = 'Skipped'
        DurationMs = 0
        Files      = @()
        Warnings   = @()
        Note       = $null
        Error      = $null
    }
    if (-not [string]::IsNullOrEmpty($SkipReason)) {
        $result.Note = $SkipReason
        return $result
    }

    $ErrorActionPreference = 'Stop'
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $output = @(& $ScriptBlock)
        $files = @()
        $warnings = @()
        $notes = @()
        foreach ($item in $output) {
            if ($null -eq $item) { continue }
            if ($item.PSObject.Properties['Files']) { $files += @($item.Files | Where-Object { $_ }) }
            if ($item.PSObject.Properties['Warnings']) { $warnings += @($item.Warnings | Where-Object { $_ }) }
            if ($item.PSObject.Properties['Notes']) { $notes += @($item.Notes | Where-Object { $_ }) }
        }
        $result.Files = $files
        $result.Warnings = $warnings
        if ($notes.Count -gt 0) { $result.Note = ($notes -join '; ') }
        if ($warnings.Count -gt 0) { $result.Status = 'Partial' } else { $result.Status = 'Succeeded' }
    }
    catch {
        $result.Status = 'Failed'
        $result.Error = $_.Exception.Message
    }
    finally {
        $timer.Stop()
        $result.DurationMs = [int]$timer.ElapsedMilliseconds
    }
    return $result
}

#endregion

#region Collectors (Original scope)

function Export-DiagnosticEventLog {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $files = New-Object -TypeName System.Collections.Generic.List[string]
    $warnings = New-Object -TypeName System.Collections.Generic.List[string]
    $notes = New-Object -TypeName System.Collections.Generic.List[string]
    $header = '"TimeCreated","Id","Level","Provider","Message"'

    foreach ($logName in $script:EventLogNames) {
        $safeName = $logName -replace '[\\/:*?"<>| ]', '_'
        $relative = Join-Path -Path 'events' -ChildPath ($safeName + '.csv')
        try {
            $events = @(Get-WinEvent -LogName $logName -MaxEvents $Context.MaxEvents -ErrorAction Stop)
            $rows = foreach ($logEvent in $events) {
                $time = ''
                if ($logEvent.TimeCreated) { $time = $logEvent.TimeCreated.ToUniversalTime().ToString('o') }
                [pscustomobject]@{
                    TimeCreated = $time
                    Id          = $logEvent.Id
                    Level       = $logEvent.LevelDisplayName
                    Provider    = $logEvent.ProviderName
                    Message     = ([string]$logEvent.Message) -replace '\r?\n', ' | '
                }
            }
            $files.Add((Write-DiagnosticFile -Context $Context -RelativePath $relative -Content (ConvertTo-CsvText -InputObject $rows -Header $header)))
        }
        catch {
            if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') {
                $files.Add((Write-DiagnosticFile -Context $Context -RelativePath $relative -Content $header))
                $notes.Add(('{0}: no events' -f $logName))
            }
            else {
                $warnings.Add(('{0}: {1}' -f $logName, $_.Exception.Message))
            }
        }

        if ($Context.IncludeRawEventLogs) {
            $rawRelative = Join-Path -Path 'events-raw' -ChildPath ($safeName + '.evtx')
            $rawFull = Join-Path -Path $Context.RunRoot -ChildPath $rawRelative
            $rawDirectory = Split-Path -Path $rawFull -Parent
            if (-not (Test-Path -LiteralPath $rawDirectory)) {
                $null = New-Item -ItemType Directory -Path $rawDirectory -Force
            }
            $export = Invoke-NativeCommand -FilePath 'wevtutil.exe' -ArgumentList @('epl', $logName, $rawFull, '/ow:true')
            if ($export.ExitCode -eq 0) { $files.Add($rawRelative) }
            else { $warnings.Add(('{0}: raw export failed with exit code {1}' -f $logName, $export.ExitCode)) }
        }
    }

    if ($Context.IncludeRawEventLogs -and $Context.Redact) {
        $notes.Add('Raw .evtx files are binary and were NOT redacted')
    }
    return [pscustomobject]@{ Files = $files.ToArray(); Warnings = $warnings.ToArray(); Notes = $notes.ToArray() }
}

function Copy-DomainJoinLog {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $files = @()
    $warnings = @()
    $source = Join-Path -Path $env:windir -ChildPath 'debug\NetSetup.LOG'
    if (Test-Path -LiteralPath $source) {
        $text = Get-Content -LiteralPath $source -Raw -ErrorAction Stop
        $files += Write-DiagnosticFile -Context $Context -RelativePath 'join\NetSetup.log' -Content $text
    }
    else {
        $warnings += 'NetSetup.LOG not found. The offline domain join may not have started.'
    }
    return [pscustomobject]@{ Files = $files; Warnings = $warnings; Notes = @() }
}

function Get-JoinState {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $files = @()
    $warnings = @()
    $notes = @()

    $dsregPath = Join-Path -Path $env:windir -ChildPath 'System32\dsregcmd.exe'
    $dsreg = Invoke-NativeCommand -FilePath $dsregPath -ArgumentList @('/status')
    $files += Write-DiagnosticFile -Context $Context -RelativePath 'join\dsregcmd-status.txt' -Content $dsreg.Output
    if ($dsreg.ExitCode -ne 0) { $warnings += ('dsregcmd exited with code {0}' -f $dsreg.ExitCode) }

    $states = [regex]::Matches($dsreg.Output, '(?m)^\s*(AzureAdJoined|DomainJoined|EnterpriseJoined)\s*:\s*(\S+)')
    foreach ($state in $states) {
        $notes += ('{0}={1}' -f $state.Groups[1].Value, $state.Groups[2].Value)
    }

    $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
    $summary = [ordered]@{
        PartOfDomain = [bool]$computer.PartOfDomain
        Domain       = [string]$computer.Domain
        Workgroup    = [string]$computer.Workgroup
        Manufacturer = [string]$computer.Manufacturer
        Model        = [string]$computer.Model
    }
    $files += Write-DiagnosticFile -Context $Context -RelativePath 'join\computer-system.json' -Content ($summary | ConvertTo-Json)
    return [pscustomobject]@{ Files = $files; Warnings = $warnings; Notes = $notes }
}

function Get-TpmState {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    # Explicit property list: never collect owner authorization values.
    $tpm = Get-Tpm -ErrorAction Stop |
        Select-Object -Property TpmPresent, TpmReady, TpmEnabled, TpmActivated, TpmOwned, RestartPending, ManufacturerIdTxt, ManufacturerVersion
    $file = Write-DiagnosticFile -Context $Context -RelativePath 'system\tpm.json' -Content ($tpm | ConvertTo-Json)
    $warnings = @()
    # Without elevation Get-Tpm returns an object with empty values instead of an error.
    if ($null -eq $tpm -or $null -eq $tpm.TpmPresent) {
        $warnings += 'Get-Tpm returned no values. Run from an elevated prompt.'
    }
    $note = 'TpmPresent={0}; TpmReady={1}' -f $tpm.TpmPresent, $tpm.TpmReady
    return [pscustomobject]@{ Files = @($file); Warnings = $warnings; Notes = @($note) }
}

function Get-DefaultEndpoint {
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    # Public Microsoft endpoints used during Entra registration, Intune enrollment
    # and Autopilot. Check Microsoft's current endpoint documentation before relying
    # on this list; it is a starting point, not a complete allow list.
    return @(
        'login.microsoftonline.com'
        'device.login.microsoftonline.com'
        'enterpriseregistration.windows.net'
        'enrollment.manage.microsoft.com'
        'ztd.dds.microsoft.com'
        'cs.dds.microsoft.com'
    )
}

function Test-TcpEndpoint {
    <#
        .SYNOPSIS
        Resolves a host name and tests a TCP connection with a timeout.
        .NOTES
        Proves DNS resolution and a TCP connection only. It does not prove TLS, proxy
        authentication or enrollment health. TimeoutMs bounds the TCP connection wait
        only; the DNS lookup before it is not time-limited.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$HostName,
        [ValidateRange(1, 65535)][int]$Port = 443,
        [ValidateRange(100, 60000)][int]$TimeoutMs = 3000
    )
    $result = [ordered]@{
        HostName     = $HostName
        Port         = $Port
        DnsResolved  = $false
        Addresses    = ''
        TcpConnected = $false
        LatencyMs    = $null
        Error        = $null
    }

    try {
        $addresses = [System.Net.Dns]::GetHostAddresses($HostName)
        $result.DnsResolved = $true
        $result.Addresses = (@($addresses | ForEach-Object { $_.IPAddressToString }) -join ';')
    }
    catch {
        $result.Error = 'DNS: ' + $_.Exception.GetBaseException().Message
        return [pscustomobject]$result
    }

    $client = New-Object -TypeName System.Net.Sockets.TcpClient
    try {
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $task = $client.ConnectAsync($HostName, $Port)
        if ($task.Wait($TimeoutMs)) {
            $result.TcpConnected = $client.Connected
            $result.LatencyMs = [int]$timer.ElapsedMilliseconds
        }
        else {
            $result.Error = 'TCP: timed out after {0} ms' -f $TimeoutMs
        }
    }
    catch {
        $result.Error = 'TCP: ' + $_.Exception.GetBaseException().Message
    }
    finally {
        $client.Close()
    }
    return [pscustomobject]$result
}

function Test-EndpointReachability {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $rows = @(foreach ($endpointName in $Context.Endpoint) {
            Test-TcpEndpoint -HostName $endpointName -Port 443 -TimeoutMs $Context.TimeoutMs
        })
    $header = '"HostName","Port","DnsResolved","Addresses","TcpConnected","LatencyMs","Error"'
    $file = Write-DiagnosticFile -Context $Context -RelativePath 'network\endpoint-reachability.csv' -Content (ConvertTo-CsvText -InputObject $rows -Header $header)
    $reachable = @($rows | Where-Object { $_.TcpConnected }).Count
    $note = '{0} of {1} endpoints reachable on TCP 443' -f $reachable, $rows.Count
    return [pscustomobject]@{ Files = @($file); Warnings = @(); Notes = @($note) }
}

function Get-DomainControllerDiscovery {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $domain = $Context.Domain
    $notes = @()
    $lines = New-Object -TypeName System.Collections.Generic.List[string]

    $lines.Add('== DNS servers in use (IPv4) ==')
    try {
        $dnsServers = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop |
            Where-Object { $_.ServerAddresses } |
            Select-Object -Property InterfaceAlias, @{ Name = 'ServerAddresses'; Expression = { $_.ServerAddresses -join ', ' } }
        $lines.Add(($dnsServers | Format-Table -AutoSize | Out-String -Width 4096).Trim())
    }
    catch {
        $lines.Add('FAILED: ' + $_.Exception.Message)
    }

    foreach ($recordName in @(('_ldap._tcp.dc._msdcs.{0}' -f $domain), ('_kerberos._tcp.{0}' -f $domain))) {
        $lines.Add('')
        $lines.Add(('== SRV lookup: {0} ==' -f $recordName))
        try {
            $records = @(Resolve-DnsName -Name $recordName -Type SRV -DnsOnly -ErrorAction Stop |
                    Where-Object { $_.Type -eq 'SRV' } |
                    Select-Object -Property NameTarget, Port, Priority, Weight)
            if ($records.Count -gt 0) {
                $lines.Add(($records | Format-Table -AutoSize | Out-String -Width 4096).Trim())
            }
            else {
                $lines.Add('No SRV records returned.')
                $notes += ('No SRV records for {0}' -f $recordName)
            }
        }
        catch {
            $lines.Add('FAILED: ' + $_.Exception.Message)
            $notes += ('SRV lookup failed for {0}' -f $recordName)
        }
    }

    $lines.Add('')
    $lines.Add(('== nltest /dsgetdc:{0} ==' -f $domain))
    $nltest = Invoke-NativeCommand -FilePath 'nltest.exe' -ArgumentList @(('/dsgetdc:{0}' -f $domain))
    $lines.Add($nltest.Output)
    $lines.Add(('Exit code: {0}' -f $nltest.ExitCode))
    if ($nltest.ExitCode -ne 0) { $notes += 'nltest could not locate a domain controller' }

    $file = Write-DiagnosticFile -Context $Context -RelativePath 'network\dc-discovery.txt' -Content ($lines -join [System.Environment]::NewLine)
    return [pscustomobject]@{ Files = @($file); Warnings = @(); Notes = $notes }
}

#endregion

#region Collectors (Enhancements)

function Get-UpdateState {
    <#
        Enhancement added after the incident: the root cause was a known issue in a
        Windows Hotpatch update, so the build, update history and the presence of
        the documented registry workaround value are now captured. Read-only.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $currentVersion = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    $memoryManagement = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -ErrorAction Stop

    $displayVersion = $null
    if ($currentVersion.PSObject.Properties['DisplayVersion']) { $displayVersion = $currentVersion.DisplayVersion }
    $hotPatchTableSize = $null
    if ($memoryManagement.PSObject.Properties['HotPatchTableSize']) { $hotPatchTableSize = $memoryManagement.HotPatchTableSize }

    $state = [ordered]@{
        DisplayVersion    = $displayVersion
        CurrentBuild      = [string]$currentVersion.CurrentBuild
        Ubr               = $currentVersion.UBR
        OsBuild           = ('{0}.{1}' -f $currentVersion.CurrentBuild, $currentVersion.UBR)
        HotPatchTableSize = $hotPatchTableSize
    }
    $files = @()
    $files += Write-DiagnosticFile -Context $Context -RelativePath 'system\update-state.json' -Content ($state | ConvertTo-Json)

    # Win32_QuickFixEngineering is a partial hotfix inventory: an update missing from it
    # does not prove the update is not installed.
    # InstalledOn is a computed property that parses a stored date string. It throws
    # for some entries, so it is read per update and an unreadable date never fails the step.
    $warnings = @()
    try {
        $hotfixes = @(Get-CimInstance -ClassName Win32_QuickFixEngineering -ErrorAction Stop | ForEach-Object {
                $update = $_
                $installedOn = $null
                # A date that can't be read is left blank (or marked unreadable if the
                # getter throws). Either way the update is still listed.
                $property = $update.PSObject.Properties['InstalledOn']
                if ($null -ne $property) {
                    try { $installedOn = $property.Value } catch { $installedOn = 'unreadable' }
                }
                [pscustomobject]@{ HotFixID = $update.HotFixID; Description = $update.Description; InstalledOn = $installedOn }
            })
        $files += Write-DiagnosticFile -Context $Context -RelativePath 'system\installed-updates.csv' -Content (ConvertTo-CsvText -InputObject $hotfixes -Header '"HotFixID","Description","InstalledOn"')
    }
    catch {
        $warnings += ('Installed updates could not be listed: {0}' -f $_.Exception.Message)
    }

    $tableNote = 'HotPatchTableSize not set'
    if ($null -ne $hotPatchTableSize) { $tableNote = 'HotPatchTableSize={0}' -f $hotPatchTableSize }
    $note = 'OS build {0}; {1}' -f $state.OsBuild, $tableNote
    return [pscustomobject]@{ Files = $files; Warnings = $warnings; Notes = @($note) }
}

function Get-ImeState {
    <#
        Enhancement added after the incident: in the original case the Intune
        Management Extension never installed, so its service state and logs are captured.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $files = @()
    $warnings = @()
    $logDirectory = Join-Path -Path $env:ProgramData -ChildPath 'Microsoft\IntuneManagementExtension\Logs'
    $state = [ordered]@{
        ServicePresent   = $null
        ServiceStatus    = $null
        ServiceStartType = $null
        LogFolderPresent = (Test-Path -LiteralPath $logDirectory)
    }

    # Tell "service does not exist" apart from "the lookup failed". Only the first
    # proves absence. Neither one explains why an install did not happen.
    try {
        $service = Get-Service -Name 'IntuneManagementExtension' -ErrorAction Stop
        $state.ServicePresent = $true
        $state.ServiceStatus = [string]$service.Status
        $state.ServiceStartType = [string]$service.StartType
    }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoServiceFoundForGivenName*') {
            $state.ServicePresent = $false
        }
        else {
            $warnings += 'IME service state unknown: the service lookup failed.'
        }
    }
    $files += Write-DiagnosticFile -Context $Context -RelativePath 'ime\ime-state.json' -Content ($state | ConvertTo-Json)

    foreach ($logName in @('IntuneManagementExtension.log', 'AgentExecutor.log')) {
        $source = Join-Path -Path $logDirectory -ChildPath $logName
        if (Test-Path -LiteralPath $source) {
            $text = Get-Content -LiteralPath $source -Raw -ErrorAction Stop
            $files += Write-DiagnosticFile -Context $Context -RelativePath (Join-Path -Path 'ime' -ChildPath $logName) -Content $text
        }
    }

    $note = 'IME service state unknown'
    if ($state.ServicePresent -eq $true) { $note = 'IME service {0}' -f $state.ServiceStatus }
    elseif ($state.ServicePresent -eq $false) { $note = 'IME service not found' }
    return [pscustomobject]@{ Files = $files; Warnings = $warnings; Notes = @($note) }
}

function Invoke-MdmDiagnosticsTool {
    <#
        Enhancement (opt-in): wraps the built-in MdmDiagnosticsTool so its cab can be
        captured in the same run. The cab is binary and is not redacted.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory)][hashtable]$Context)

    $relative = 'mdm\mdm-diagnostics.cab'
    $cabPath = Join-Path -Path $Context.RunRoot -ChildPath $relative
    $directory = Split-Path -Path $cabPath -Parent
    if (-not (Test-Path -LiteralPath $directory)) {
        $null = New-Item -ItemType Directory -Path $directory -Force
    }
    $toolPath = Join-Path -Path $env:windir -ChildPath 'System32\MdmDiagnosticsTool.exe'
    $run = Invoke-NativeCommand -FilePath $toolPath -ArgumentList @('-area', 'Autopilot;DeviceEnrollment;DeviceProvisioning;TPM', '-cab', $cabPath)
    if ($run.ExitCode -ne 0) {
        throw ('MdmDiagnosticsTool exited with code {0}' -f $run.ExitCode)
    }
    $notes = @()
    if ($Context.Redact) { $notes += 'The MDM diagnostics cab is binary and was NOT redacted' }
    return [pscustomobject]@{ Files = @($relative); Warnings = @(); Notes = $notes }
}

#endregion

#region Output

function ConvertTo-SummaryMarkdown {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Manifest)

    $lines = New-Object -TypeName System.Collections.Generic.List[string]
    $lines.Add('# Autopilot diagnostics summary')
    $lines.Add('')
    $lines.Add(('- Tool version: {0}' -f $Manifest.Version))
    $lines.Add(('- Started (UTC): {0}' -f $Manifest.StartedUtc))
    $lines.Add(('- PowerShell: {0} ({1})' -f $Manifest.PowerShellVersion, $Manifest.PowerShellEdition))
    $lines.Add(('- Elevated: {0}' -f $Manifest.Elevated))
    $lines.Add(('- Redacted: {0}' -f $Manifest.Redacted))
    $lines.Add('')
    $lines.Add('Collection status shows whether evidence was collected. It does not say whether the device is healthy.')
    $lines.Add('')
    $lines.Add('| Step | Origin | Collection status | Duration (ms) | Notes |')
    $lines.Add('|---|---|---|---|---|')
    foreach ($step in $Manifest.Steps) {
        $parts = @()
        if ($step.Note) { $parts += $step.Note }
        if ($step.Error) { $parts += ('Error: {0}' -f $step.Error) }
        $parts += @($step.Warnings | Where-Object { $_ })
        $text = ($parts -join '; ') -replace '\r?\n', ' ' -replace '\|', '\|'
        $lines.Add(('| {0} | {1} | {2} | {3} | {4} |' -f $step.Name, $step.Origin, $step.Status, $step.DurationMs, $text))
    }
    $lines.Add('')
    $lines.Add('Origin: Original = in the collector used during the original incident. Enhancement = added later.')
    return ($lines -join [System.Environment]::NewLine)
}

#endregion

#region Entry point

function Invoke-AutopilotDiagnostics {
    <#
        .SYNOPSIS
        Collects Windows Autopilot hybrid join diagnostics into one folder.

        .DESCRIPTION
        Runs each collection step independently, records success or failure for each
        in manifest.json and summary.md, and optionally redacts identifiers and
        compresses the result. Read-only: nothing on the device is changed.

        .EXAMPLE
        Invoke-AutopilotDiagnostics -OutputPath D:\ -Domain corp.example.com -Compress

        .EXAMPLE
        Invoke-AutopilotDiagnostics -OutputPath D:\ -Redact -RedactTerm 'fileserver01','ExampleTenant'
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Diagnostics is the product name, not a plural.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$OutputPath = (Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'AutopilotDiagnostics'),

        [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9.-]*$')]
        [string]$Domain,

        [ValidateNotNullOrEmpty()]
        [string[]]$Endpoint = (Get-DefaultEndpoint),

        [ValidateRange(1, 100000)]
        [int]$MaxEvents = 500,

        [ValidateRange(100, 60000)]
        [int]$TimeoutMs = 3000,

        [ValidateSet('EventLogs', 'DomainJoinLogs', 'JoinState', 'Tpm', 'EndpointReachability', 'DomainControllerDiscovery', 'UpdateState', 'ImeState')]
        [string[]]$Skip = @(),

        [switch]$Redact,

        [string[]]$RedactTerm = @(),

        [string]$RedactionMapPath,

        [switch]$IncludeRawEventLogs,

        [switch]$IncludeMdmDiagnosticsCab,

        [switch]$Compress
    )

    # Binary files cannot be redacted, so they are never mixed into a redacted run.
    if ($Redact -and ($IncludeRawEventLogs -or $IncludeMdmDiagnosticsCab)) {
        throw '-Redact cannot be combined with -IncludeRawEventLogs or -IncludeMdmDiagnosticsCab, because those files are binary and cannot be redacted. Collect them in a separate run without -Redact.'
    }
    if (-not (Test-IsWindowsPlatform)) {
        throw 'This tool collects Windows diagnostics and must run on Windows.'
    }
    $elevated = Test-IsElevated
    if (-not $elevated) {
        Write-Warning 'Not running as administrator. Some steps (TPM, some event logs) will likely fail and be recorded as Failed.'
    }

    $resolvedOutput = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    $baseName = 'AutopilotDiagnostics-{0}' -f (Get-Date -Format 'yyyyMMdd-HHmmss')
    $runRoot = Join-Path -Path $resolvedOutput -ChildPath $baseName
    $suffix = 1
    # Never reuse an existing folder or overwrite an existing zip.
    while ((Test-Path -LiteralPath $runRoot) -or (Test-Path -LiteralPath ($runRoot + '.zip'))) {
        $suffix++
        $runRoot = Join-Path -Path $resolvedOutput -ChildPath ('{0}-{1}' -f $baseName, $suffix)
    }
    $null = New-Item -ItemType Directory -Path $runRoot -Force

    $redactionState = $null
    if ($Redact) {
        # The -Domain value is always a redaction term, whatever the local lookup returns.
        $terms = @(Get-LocalRedactionTerm -Domain $Domain) + @($Domain) + @($RedactTerm)
        $redactionState = Initialize-RedactionState -Term $terms
    }

    $context = @{
        RunRoot             = $runRoot
        Redact              = [bool]$Redact
        RedactionState      = $redactionState
        Domain              = $Domain
        Endpoint            = $Endpoint
        MaxEvents           = $MaxEvents
        TimeoutMs           = $TimeoutMs
        IncludeRawEventLogs = [bool]$IncludeRawEventLogs
    }

    $skipReasons = @{}
    foreach ($name in $Skip) { $skipReasons[$name] = 'Skipped by -Skip' }
    if ([string]::IsNullOrEmpty($Domain) -and -not $skipReasons.ContainsKey('DomainControllerDiscovery')) {
        $skipReasons['DomainControllerDiscovery'] = 'No -Domain given'
    }
    if (-not $IncludeMdmDiagnosticsCab) {
        $skipReasons['MdmDiagnosticsCab'] = 'Opt-in: use -IncludeMdmDiagnosticsCab'
    }

    $steps = @(
        @{ Name = 'EventLogs'; Origin = 'Original'; Action = { Export-DiagnosticEventLog -Context $context } }
        @{ Name = 'DomainJoinLogs'; Origin = 'Original'; Action = { Copy-DomainJoinLog -Context $context } }
        @{ Name = 'JoinState'; Origin = 'Original'; Action = { Get-JoinState -Context $context } }
        @{ Name = 'Tpm'; Origin = 'Original'; Action = { Get-TpmState -Context $context } }
        @{ Name = 'EndpointReachability'; Origin = 'Original'; Action = { Test-EndpointReachability -Context $context } }
        @{ Name = 'DomainControllerDiscovery'; Origin = 'Original'; Action = { Get-DomainControllerDiscovery -Context $context } }
        @{ Name = 'UpdateState'; Origin = 'Enhancement'; Action = { Get-UpdateState -Context $context } }
        @{ Name = 'ImeState'; Origin = 'Enhancement'; Action = { Get-ImeState -Context $context } }
        @{ Name = 'MdmDiagnosticsCab'; Origin = 'Enhancement'; Action = { Invoke-MdmDiagnosticsTool -Context $context } }
    )

    $started = (Get-Date).ToUniversalTime()
    $results = @(foreach ($step in $steps) {
            Write-Verbose ('Running step {0}' -f $step.Name)
            $stepResult = Invoke-CollectionStep -Name $step.Name -Origin $step.Origin -ScriptBlock $step.Action -SkipReason $skipReasons[$step.Name]
            if ($Redact) {
                # Notes, warnings and errors are returned and printed, not just saved, so
                # they are redacted here before anything leaves this function.
                if ($stepResult.Note) { $stepResult.Note = ConvertTo-RedactedText -Text $stepResult.Note -State $redactionState }
                if ($stepResult.Error) { $stepResult.Error = ConvertTo-RedactedText -Text $stepResult.Error -State $redactionState }
                $stepResult.Warnings = @($stepResult.Warnings | ForEach-Object { ConvertTo-RedactedText -Text $_ -State $redactionState })
            }
            if ($stepResult.Status -eq 'Failed') {
                Write-Warning ('Step {0} failed: {1}' -f $stepResult.Name, $stepResult.Error)
            }
            $stepResult
        })
    $finished = (Get-Date).ToUniversalTime()

    $manifest = [ordered]@{
        Tool              = 'windows-autopilot-diagnostics'
        Version           = $script:ToolVersion
        StartedUtc        = $started.ToString('o')
        FinishedUtc       = $finished.ToString('o')
        PowerShellVersion = $PSVersionTable.PSVersion.ToString()
        PowerShellEdition = [string]$PSVersionTable.PSEdition
        Elevated          = [bool]$elevated
        Redacted          = [bool]$Redact
        RedactionScope    = $(if ($Redact) { 'Text files, notes, warnings and errors. Best effort: review before sharing.' } else { 'None' })
        Options           = [ordered]@{
            DomainProvided           = -not [string]::IsNullOrEmpty($Domain)
            EndpointCount            = @($Endpoint).Count
            MaxEvents                = $MaxEvents
            TimeoutMs                = $TimeoutMs
            Skip                     = @($Skip)
            IncludeRawEventLogs      = [bool]$IncludeRawEventLogs
            IncludeMdmDiagnosticsCab = [bool]$IncludeMdmDiagnosticsCab
            Compress                 = [bool]$Compress
        }
        Steps             = $results
    }
    $null = Write-DiagnosticFile -Context $context -RelativePath 'manifest.json' -Content ($manifest | ConvertTo-Json -Depth 6)
    $null = Write-DiagnosticFile -Context $context -RelativePath 'summary.md' -Content (ConvertTo-SummaryMarkdown -Manifest $manifest)

    if ($Redact -and -not [string]::IsNullOrEmpty($RedactionMapPath)) {
        $mapPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RedactionMapPath)
        if (Test-PathInsideFolder -Path $mapPath -Folder $runRoot) {
            Write-Warning 'The redaction map must be saved outside the output folder. It was not written.'
        }
        else {
            $mapRows = @(foreach ($token in $redactionState.Originals.Keys) {
                    [pscustomobject]@{ Token = $token; Value = $redactionState.Originals[$token] }
                })
            if (Test-Path -LiteralPath $mapPath) {
                Write-Warning 'A file already exists at the redaction map path. It was left unchanged and no map was written.'
            }
            else {
                $stream = $null
                $writer = $null
                try {
                    # CreateNew fails instead of replacing a file that appeared in the meantime.
                    $stream = New-Object -TypeName System.IO.FileStream -ArgumentList $mapPath, ([System.IO.FileMode]::CreateNew), ([System.IO.FileAccess]::Write)
                    $writer = New-Object -TypeName System.IO.StreamWriter -ArgumentList $stream, $script:Utf8NoBom
                    $writer.Write((ConvertTo-CsvText -InputObject $mapRows -Header '"Token","Value"'))
                    $writer.Flush()
                    Write-Warning ('Redaction map written to {0}. It contains the original values: keep it private.' -f $mapPath)
                }
                catch {
                    Write-Warning 'The redaction map could not be written. No existing file was changed.'
                }
                finally {
                    if ($null -ne $writer) { $writer.Dispose() }
                    elseif ($null -ne $stream) { $stream.Dispose() }
                }
            }
        }
    }

    $archive = $null
    if ($Compress) {
        $archive = $runRoot + '.zip'
        try {
            Compress-Archive -Path (Join-Path -Path $runRoot -ChildPath '*') -DestinationPath $archive -ErrorAction Stop
        }
        catch {
            $message = $_.Exception.Message
            if ($Redact) { $message = ConvertTo-RedactedText -Text $message -State $redactionState }
            Write-Warning ('Could not create the zip file: {0}' -f $message)
            $archive = $null
        }
    }

    return [pscustomobject]@{
        OutputFolder = $runRoot
        Archive      = $archive
        Succeeded    = @($results | Where-Object { $_.Status -eq 'Succeeded' }).Count
        Partial      = @($results | Where-Object { $_.Status -eq 'Partial' }).Count
        Failed       = @($results | Where-Object { $_.Status -eq 'Failed' }).Count
        Skipped      = @($results | Where-Object { $_.Status -eq 'Skipped' }).Count
        Steps        = $results
    }
}

#endregion

Export-ModuleMember -Function Invoke-AutopilotDiagnostics, ConvertTo-RedactedText, Initialize-RedactionState, Test-TcpEndpoint
