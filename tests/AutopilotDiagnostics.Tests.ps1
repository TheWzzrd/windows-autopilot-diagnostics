#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Pester 5 tests. Run from the repository root with: Invoke-Pester ./tests
# Designed to run on Windows in both Windows PowerShell 5.1 and PowerShell 7.

BeforeDiscovery {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $scriptFiles = @(Get-ChildItem -Path (Join-Path -Path $repoRoot -ChildPath 'scripts') -Recurse -Include '*.ps1', '*.psm1' |
            ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } })
}

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $modulePath = Join-Path -Path (Join-Path -Path $repoRoot -ChildPath 'scripts') -ChildPath 'AutopilotDiagnostics.psm1'
    Import-Module -Name $modulePath -Force
}

AfterAll {
    Remove-Module -Name AutopilotDiagnostics -ErrorAction SilentlyContinue
}

Describe 'Script files' {
    # Regression guard: the first version of the original collector failed to parse
    # on Windows PowerShell 5.1, so nothing was collected. Under the 5.1 CI job this
    # test uses the 5.1 parser.
    It '<Name> parses without errors' -ForEach $scriptFiles {
        $tokens = $null
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0
    }

    It '<Name> is ASCII-only so Windows PowerShell 5.1 reads it correctly' -ForEach $scriptFiles {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }
}

Describe 'ConvertTo-RedactedText' {
    BeforeEach {
        $state = Initialize-RedactionState -Term @('DESKTOP-EXAMPLE01', 'corp.example.com')
    }

    It 'replaces an IPv4 address with a token' {
        ConvertTo-RedactedText -Text 'DNS server 192.0.2.10' -State $state | Should -Be 'DNS server [IPV4-1]'
    }

    It 'gives the same value the same token across calls' {
        $null = ConvertTo-RedactedText -Text 'first 192.0.2.10' -State $state
        ConvertTo-RedactedText -Text 'then 192.0.2.10 and 192.0.2.11' -State $state | Should -Be 'then [IPV4-1] and [IPV4-2]'
    }

    It 'treats upper- and lower-case GUIDs as the same value' {
        $text = 'a1b2c3d4-0000-4000-8000-000000000001 / A1B2C3D4-0000-4000-8000-000000000001'
        ConvertTo-RedactedText -Text $text -State $state | Should -Be '[GUID-1] / [GUID-1]'
    }

    It 'redacts a whole UPN so the user name is not left behind' {
        ConvertTo-RedactedText -Text 'user: jdoe@corp.example.com' -State $state | Should -Be 'user: [UPN-1]'
    }

    It 'redacts literal terms regardless of case' {
        ConvertTo-RedactedText -Text 'desktop-example01 joined CORP.EXAMPLE.COM' -State $state | Should -Be '[TERM-1] joined [TERM-2]'
    }

    It 'treats regex characters in terms literally' {
        ConvertTo-RedactedText -Text 'corpXexampleYcom' -State $state | Should -Be 'corpXexampleYcom'
    }

    It 'does not match a term inside a longer word' {
        $labState = Initialize-RedactionState -Term @('lab')
        ConvertTo-RedactedText -Text 'lab label' -State $labState | Should -Be '[TERM-1] label'
    }

    It 'ignores terms shorter than three characters and well-known account names' {
        $shortState = Initialize-RedactionState -Term @('ab', 'SYSTEM')
        ConvertTo-RedactedText -Text 'ab ran as SYSTEM' -State $shortState | Should -Be 'ab ran as SYSTEM'
    }

    It 'treats MAC addresses with different separators as the same value' {
        ConvertTo-RedactedText -Text 'AA-BB-CC-DD-EE-01 and aa:bb:cc:dd:ee:01' -State $state | Should -Be '[MAC-1] and [MAC-1]'
    }

    It 'redacts a certificate thumbprint' {
        $thumbprint = '0123456789ABCDEF0123456789ABCDEF01234567'
        ConvertTo-RedactedText -Text "Thumbprint : $thumbprint" -State $state | Should -Be 'Thumbprint : [THUMBPRINT-1]'
    }

    It 'leaves text without sensitive values unchanged' {
        ConvertTo-RedactedText -Text 'Enrollment Status Page timed out' -State $state | Should -Be 'Enrollment Status Page timed out'
    }

    It 'returns an empty string unchanged' {
        ConvertTo-RedactedText -Text '' -State $state | Should -Be ''
    }
}

Describe 'Invoke-CollectionStep' {
    It 'records a successful step and its files' {
        InModuleScope AutopilotDiagnostics {
            $result = Invoke-CollectionStep -Name 'Demo' -Origin 'Original' -ScriptBlock {
                [pscustomobject]@{ Files = @('demo\a.txt'); Warnings = @(); Notes = @('all good') }
            }
            $result.Status | Should -Be 'Succeeded'
            $result.Files | Should -Be @('demo\a.txt')
            $result.Note | Should -Be 'all good'
        }
    }

    It 'marks a step Partial when it returns warnings' {
        InModuleScope AutopilotDiagnostics {
            $result = Invoke-CollectionStep -Name 'Demo' -Origin 'Enhancement' -ScriptBlock {
                [pscustomobject]@{ Files = @(); Warnings = @('one log missing'); Notes = @() }
            }
            $result.Status | Should -Be 'Partial'
            $result.Warnings | Should -Be @('one log missing')
        }
    }

    It 'records a failure instead of throwing' {
        InModuleScope AutopilotDiagnostics {
            { Invoke-CollectionStep -Name 'Demo' -Origin 'Original' -ScriptBlock { throw 'simulated failure' } } | Should -Not -Throw
            $result = Invoke-CollectionStep -Name 'Demo' -Origin 'Original' -ScriptBlock { throw 'simulated failure' }
            $result.Status | Should -Be 'Failed'
            $result.Error | Should -Be 'simulated failure'
        }
    }

    It 'skips a step and records why' {
        InModuleScope AutopilotDiagnostics {
            $result = Invoke-CollectionStep -Name 'Demo' -Origin 'Original' -SkipReason 'No -Domain given' -ScriptBlock { throw 'should not run' }
            $result.Status | Should -Be 'Skipped'
            $result.Note | Should -Be 'No -Domain given'
        }
    }

    It 'rejects an unknown origin' {
        InModuleScope AutopilotDiagnostics {
            { Invoke-CollectionStep -Name 'Demo' -Origin 'Other' -ScriptBlock { } } | Should -Throw
        }
    }
}

Describe 'Write-DiagnosticFile' {
    It 'writes UTF-8 without a byte order mark and returns the relative path' {
        InModuleScope AutopilotDiagnostics {
            $root = (Get-PSDrive -Name TestDrive).Root
            $context = @{ RunRoot = $root; Redact = $false; RedactionState = $null }
            $relative = Write-DiagnosticFile -Context $context -RelativePath (Join-Path -Path 'sub' -ChildPath 'plain.txt') -Content 'hello'
            $bytes = [System.IO.File]::ReadAllBytes((Join-Path -Path $root -ChildPath $relative))
            $bytes[0] | Should -Not -Be 0xEF
            [System.Text.Encoding]::UTF8.GetString($bytes) | Should -Be 'hello'
        }
    }

    It 'redacts content before it reaches disk when redaction is on' {
        InModuleScope AutopilotDiagnostics {
            $root = (Get-PSDrive -Name TestDrive).Root
            $context = @{ RunRoot = $root; Redact = $true; RedactionState = (Initialize-RedactionState -Term @('DESKTOP-EXAMPLE01')) }
            $relative = Write-DiagnosticFile -Context $context -RelativePath 'redacted.txt' -Content 'DESKTOP-EXAMPLE01 at 192.0.2.10'
            Get-Content -LiteralPath (Join-Path -Path $root -ChildPath $relative) -Raw | Should -Be '[TERM-1] at [IPV4-1]'
        }
    }
}

Describe 'Collectors found by the first real-device run' {
    BeforeAll {
        # Get-Tpm may not exist on every runner. Pester can only mock commands that exist.
        if (-not (Get-Command -Name Get-Tpm -ErrorAction SilentlyContinue)) {
            function global:Get-Tpm { }
        }
    }

    It 'marks the TPM step Partial when Get-Tpm returns empty values (not elevated)' {
        InModuleScope AutopilotDiagnostics {
            Mock Get-Tpm { [pscustomobject]@{ TpmPresent = $null; TpmReady = $null } }
            $context = @{ RunRoot = (Get-PSDrive -Name TestDrive).Root; Redact = $false; RedactionState = $null }
            $result = Invoke-CollectionStep -Name 'Tpm' -Origin 'Original' -ScriptBlock { Get-TpmState -Context $context }
            $result.Status | Should -Be 'Partial'
            $result.Warnings | Should -Match 'elevated'
        }
    }

    It 'keeps UpdateState working when an update has an unreadable install date' {
        InModuleScope AutopilotDiagnostics {
            Mock Get-ItemProperty -ParameterFilter { $Path -like '*CurrentVersion' } -MockWith {
                [pscustomobject]@{ DisplayVersion = '24H2'; CurrentBuild = '26100'; UBR = 9911 }
            }
            Mock Get-ItemProperty -ParameterFilter { $Path -like '*Memory Management' } -MockWith {
                [pscustomobject]@{ PagingFiles = 'example' }
            }
            Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_QuickFixEngineering' } -MockWith {
                $good = [pscustomobject]@{ HotFixID = 'KB0000001'; Description = 'Update'; InstalledOn = '12/01/2026' }
                $bad = [pscustomobject]@{ HotFixID = 'KB0000002'; Description = 'Update' }
                $bad | Add-Member -MemberType ScriptProperty -Name InstalledOn -Value { throw 'String was not recognized as a valid DateTime.' }
                $good, $bad
            }
            $root = (Get-PSDrive -Name TestDrive).Root
            $context = @{ RunRoot = $root; Redact = $false; RedactionState = $null }
            $result = Invoke-CollectionStep -Name 'UpdateState' -Origin 'Enhancement' -ScriptBlock { Get-UpdateState -Context $context }
            $result.Status | Should -Be 'Succeeded'
            $result.Note | Should -Be 'OS build 26100.9911; HotPatchTableSize not set'
            $csv = Get-Content -LiteralPath (Join-Path -Path $root -ChildPath 'system\installed-updates.csv') -Raw
            $csv | Should -Match '"KB0000001","Update","12/01/2026"'
            $csv | Should -Match '"KB0000002","Update"'
        }
    }
}

Describe 'Test-TcpEndpoint' {
    It 'reports a DNS failure for a name that cannot resolve' {
        $result = Test-TcpEndpoint -HostName 'does-not-exist.invalid' -Port 443 -TimeoutMs 1000
        $result.DnsResolved | Should -BeFalse
        $result.TcpConnected | Should -BeFalse
        $result.Error | Should -Match '^DNS:'
    }

    It 'connects to a local listener' {
        $listener = New-Object -TypeName System.Net.Sockets.TcpListener -ArgumentList ([System.Net.IPAddress]::Loopback), 0
        $listener.Start()
        try {
            $port = $listener.LocalEndpoint.Port
            $result = Test-TcpEndpoint -HostName '127.0.0.1' -Port $port -TimeoutMs 2000
            $result.TcpConnected | Should -BeTrue
            $result.Error | Should -BeNullOrEmpty
        }
        finally {
            $listener.Stop()
        }
    }

    It 'reports a closed port' {
        $listener = New-Object -TypeName System.Net.Sockets.TcpListener -ArgumentList ([System.Net.IPAddress]::Loopback), 0
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
        $listener.Stop()
        $result = Test-TcpEndpoint -HostName '127.0.0.1' -Port $port -TimeoutMs 2000
        $result.TcpConnected | Should -BeFalse
        $result.Error | Should -Match '^TCP:'
    }
}

Describe 'Invoke-AutopilotDiagnostics' {
    BeforeEach {
        $okResult = { [pscustomobject]@{ Files = @(); Warnings = @(); Notes = @() } }
        Mock -ModuleName AutopilotDiagnostics -CommandName Test-IsWindowsPlatform -MockWith { $true }
        Mock -ModuleName AutopilotDiagnostics -CommandName Test-IsElevated -MockWith { $true }
        Mock -ModuleName AutopilotDiagnostics -CommandName Export-DiagnosticEventLog -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Copy-DomainJoinLog -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Get-TpmState -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Test-EndpointReachability -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Get-DomainControllerDiscovery -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Get-UpdateState -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Get-ImeState -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Invoke-MdmDiagnosticsTool -MockWith $okResult
        Mock -ModuleName AutopilotDiagnostics -CommandName Get-JoinState -MockWith { throw 'simulated join state failure' }
        $outputRoot = Join-Path -Path (Get-PSDrive -Name TestDrive).Root -ChildPath ([guid]::NewGuid().ToString('N'))
    }

    It 'keeps going after a step fails and records the failure' {
        $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Domain 'corp.example.com' -WarningAction SilentlyContinue
        ($result.Steps | Where-Object { $_.Name -eq 'JoinState' }).Status | Should -Be 'Failed'
        ($result.Steps | Where-Object { $_.Name -eq 'EventLogs' }).Status | Should -Be 'Succeeded'
        ($result.Steps | Where-Object { $_.Name -eq 'ImeState' }).Status | Should -Be 'Succeeded'
        $result.Failed | Should -Be 1
    }

    It 'writes manifest.json and summary.md' {
        $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -WarningAction SilentlyContinue
        Join-Path -Path $result.OutputFolder -ChildPath 'manifest.json' | Should -Exist
        Join-Path -Path $result.OutputFolder -ChildPath 'summary.md' | Should -Exist
    }

    It 'tags each step in the manifest as Original or Enhancement' {
        $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -WarningAction SilentlyContinue
        $manifest = Get-Content -LiteralPath (Join-Path -Path $result.OutputFolder -ChildPath 'manifest.json') -Raw | ConvertFrom-Json
        ($manifest.Steps | Where-Object { $_.Name -eq 'EventLogs' }).Origin | Should -Be 'Original'
        ($manifest.Steps | Where-Object { $_.Name -eq 'UpdateState' }).Origin | Should -Be 'Enhancement'
    }

    It 'skips DC discovery when no domain is given' {
        $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -WarningAction SilentlyContinue
        ($result.Steps | Where-Object { $_.Name -eq 'DomainControllerDiscovery' }).Status | Should -Be 'Skipped'
        Should -Invoke -ModuleName AutopilotDiagnostics -CommandName Get-DomainControllerDiscovery -Times 0 -Exactly
    }

    It 'does not run the MDM diagnostics tool unless asked' {
        $null = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -WarningAction SilentlyContinue
        Should -Invoke -ModuleName AutopilotDiagnostics -CommandName Invoke-MdmDiagnosticsTool -Times 0 -Exactly
    }

    It 'honors -Skip' {
        $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Skip 'Tpm' -WarningAction SilentlyContinue
        ($result.Steps | Where-Object { $_.Name -eq 'Tpm' }).Status | Should -Be 'Skipped'
        Should -Invoke -ModuleName AutopilotDiagnostics -CommandName Get-TpmState -Times 0 -Exactly
    }

    It 'creates a zip file with -Compress' {
        $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Compress -WarningAction SilentlyContinue
        $result.Archive | Should -Exist
    }

    It 'writes the redaction map only where it was asked, outside the output folder' {
        Mock -ModuleName AutopilotDiagnostics -CommandName Get-LocalRedactionTerm -MockWith { @('DESKTOP-EXAMPLE01') }
        $null = New-Item -ItemType Directory -Path $outputRoot -Force
        $mapPath = Join-Path -Path $outputRoot -ChildPath 'redaction-map.csv'
        $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Redact -RedactionMapPath $mapPath -WarningAction SilentlyContinue
        $mapPath | Should -Exist
        Get-ChildItem -LiteralPath $result.OutputFolder -Filter 'redaction-map.csv' -Recurse | Should -BeNullOrEmpty
    }
}

Describe 'Test-PathInsideFolder' {
    It 'detects a path inside the folder' {
        InModuleScope AutopilotDiagnostics {
            Test-PathInsideFolder -Path 'D:\Out\Run-1\map.csv' -Folder 'D:\Out\Run-1' | Should -BeTrue
        }
    }

    It 'does not treat a sibling folder with a longer name as inside' {
        InModuleScope AutopilotDiagnostics {
            Test-PathInsideFolder -Path 'D:\Out\Run-1-2\map.csv' -Folder 'D:\Out\Run-1' | Should -BeFalse
        }
    }

    It 'ignores case' {
        InModuleScope AutopilotDiagnostics {
            Test-PathInsideFolder -Path 'd:\out\run-1\MAP.csv' -Folder 'D:\Out\Run-1\' | Should -BeTrue
        }
    }
}

Describe 'Repository hygiene' {
    BeforeAll {
        $textFiles = @(Get-ChildItem -Path (Join-Path -Path $repoRoot -ChildPath 'samples'), (Join-Path -Path $repoRoot -ChildPath 'docs'), (Join-Path -Path $repoRoot -ChildPath 'README.md') -Recurse -File |
                Where-Object { $_.Extension -in '.md', '.txt', '.csv', '.json', '.log' })
        $ipPattern = '\b(?:(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\b'
        $allowedIpPrefixes = @('192.0.2.', '198.51.100.', '203.0.113.', '127.0.0.1')
    }

    It 'uses only documentation IP ranges in samples and docs' {
        $unexpected = foreach ($file in $textFiles) {
            $content = Get-Content -LiteralPath $file.FullName -Raw
            foreach ($match in [regex]::Matches($content, $ipPattern)) {
                $allowed = $false
                foreach ($prefix in $allowedIpPrefixes) {
                    if ($match.Value.StartsWith($prefix)) { $allowed = $true }
                }
                if (-not $allowed) { '{0}: {1}' -f $file.Name, $match.Value }
            }
        }
        $unexpected | Should -BeNullOrEmpty
    }

    It 'uses only example.com addresses for UPNs in samples and docs' {
        $unexpected = foreach ($file in $textFiles) {
            $content = Get-Content -LiteralPath $file.FullName -Raw
            foreach ($match in [regex]::Matches($content, '[A-Za-z0-9._%+-]+@([A-Za-z0-9.-]+\.[A-Za-z]{2,})')) {
                if ($match.Groups[1].Value -notmatch '(^|\.)example\.com$') { '{0}: {1}' -f $file.Name, $match.Value }
            }
        }
        $unexpected | Should -BeNullOrEmpty
    }
}

Describe 'Publication review fixes (review of 9ed514b)' {
    BeforeEach {
        $okResult = { [pscustomobject]@{ Files = @(); Warnings = @(); Notes = @() } }
        Mock -ModuleName AutopilotDiagnostics -CommandName Test-IsWindowsPlatform -MockWith { $true }
        Mock -ModuleName AutopilotDiagnostics -CommandName Test-IsElevated -MockWith { $true }
        Mock -ModuleName AutopilotDiagnostics -CommandName Get-LocalRedactionTerm -MockWith { @('DESKTOP-EXAMPLE01') }
        foreach ($collector in 'Export-DiagnosticEventLog', 'Copy-DomainJoinLog', 'Get-JoinState', 'Get-TpmState', 'Test-EndpointReachability', 'Get-DomainControllerDiscovery', 'Get-UpdateState', 'Get-ImeState', 'Invoke-MdmDiagnosticsTool') {
            Mock -ModuleName AutopilotDiagnostics -CommandName $collector -MockWith $okResult
        }
        $outputRoot = Join-Path -Path (Get-PSDrive -Name TestDrive).Root -ChildPath ([guid]::NewGuid().ToString('N'))
    }

    Context 'A: redaction covers what is returned and printed, not only saved files' {
        It 'removes identifiers from step notes, errors, warnings, the warning stream, manifest and summary' {
            Mock -ModuleName AutopilotDiagnostics -CommandName Get-DomainControllerDiscovery -MockWith {
                [pscustomobject]@{ Files = @(); Warnings = @(); Notes = @('SRV lookup failed for _ldap._tcp.dc._msdcs.corp.example.com') }
            }
            Mock -ModuleName AutopilotDiagnostics -CommandName Get-JoinState -MockWith {
                throw 'Lookup failed for jdoe@corp.example.com on fileserver01.corp.example.com'
            }
            Mock -ModuleName AutopilotDiagnostics -CommandName Get-ImeState -MockWith {
                [pscustomobject]@{ Files = @(); Warnings = @('Log copy failed on DESKTOP-EXAMPLE01'); Notes = @() }
            }
            $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Domain 'corp.example.com' -Redact -RedactTerm 'fileserver01' -WarningVariable capturedWarnings -WarningAction SilentlyContinue

            $texts = @(
                ($result.Steps | ConvertTo-Json -Depth 5)
                (@($capturedWarnings | ForEach-Object { $_.Message }) -join "`n")
                (Get-Content -LiteralPath (Join-Path -Path $result.OutputFolder -ChildPath 'manifest.json') -Raw)
                (Get-Content -LiteralPath (Join-Path -Path $result.OutputFolder -ChildPath 'summary.md') -Raw)
            )
            foreach ($text in $texts) {
                $text | Should -Not -Match 'corp\.example\.com|jdoe|fileserver01|DESKTOP-EXAMPLE01'
            }
            # The reason for each problem survives without the identifiers.
            ($result.Steps | Where-Object { $_.Name -eq 'DomainControllerDiscovery' }).Note | Should -Match '^SRV lookup failed for _ldap\._tcp\.dc\._msdcs\.\[TERM-\d+\]$'
            ($result.Steps | Where-Object { $_.Name -eq 'JoinState' }).Error | Should -Match '^Lookup failed for \[UPN-1\] on \[TERM-\d+\]\.\[TERM-\d+\]$'
            ($result.Steps | Where-Object { $_.Name -eq 'ImeState' }).Warnings | Should -Match '^Log copy failed on \[TERM-\d+\]$'
        }
    }

    Context 'B: binary files never travel with a redacted run' {
        It 'rejects -Redact with -IncludeRawEventLogs before writing anything' {
            { Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Redact -IncludeRawEventLogs } | Should -Throw '*cannot be combined*'
            $outputRoot | Should -Not -Exist
        }

        It 'rejects -Redact with -IncludeMdmDiagnosticsCab before writing anything' {
            { Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Redact -IncludeMdmDiagnosticsCab } | Should -Throw '*cannot be combined*'
            $outputRoot | Should -Not -Exist
        }

        It 'produces a redacted zip that holds no .evtx or .cab files' {
            $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Redact -Compress -WarningAction SilentlyContinue
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [System.IO.Compression.ZipFile]::OpenRead($result.Archive)
            try { $names = @($zip.Entries | ForEach-Object { $_.FullName }) } finally { $zip.Dispose() }
            $names | Should -Contain 'manifest.json'
            @($names | Where-Object { $_ -match '\.(evtx|cab)$' }).Count | Should -Be 0
        }
    }

    Context 'C: existing files are never overwritten' {
        It 'leaves an existing file at the redaction map path unchanged and warns' {
            $null = New-Item -ItemType Directory -Path $outputRoot -Force
            $mapPath = Join-Path -Path $outputRoot -ChildPath 'existing-map.csv'
            Set-Content -LiteralPath $mapPath -Value 'sentinel' -NoNewline
            $null = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Redact -RedactionMapPath $mapPath -WarningVariable capturedWarnings -WarningAction SilentlyContinue
            Get-Content -LiteralPath $mapPath -Raw | Should -Be 'sentinel'
            (@($capturedWarnings | ForEach-Object { $_.Message }) -join ' ') | Should -Match 'already exists'
        }

        It 'picks a new name instead of overwriting an existing zip' {
            # Pester 6 does not fall through to the real command when a filter misses,
            # so plain Get-Date calls need their own default mock.
            Mock -ModuleName AutopilotDiagnostics -CommandName Get-Date -MockWith { [datetime]::new(2026, 1, 1, 0, 0, 0) }
            Mock -ModuleName AutopilotDiagnostics -CommandName Get-Date -ParameterFilter { $Format -eq 'yyyyMMdd-HHmmss' } -MockWith { '20260101-000000' }
            $null = New-Item -ItemType Directory -Path $outputRoot -Force
            $existingZip = Join-Path -Path $outputRoot -ChildPath 'AutopilotDiagnostics-20260101-000000.zip'
            Set-Content -LiteralPath $existingZip -Value 'sentinel' -NoNewline
            $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -Compress -WarningAction SilentlyContinue
            Get-Content -LiteralPath $existingZip -Raw | Should -Be 'sentinel'
            $result.Archive | Should -Not -Be $existingZip
            $result.Archive | Should -Exist
        }
    }

    Context 'Diagnostic accuracy' {
        It 'labels the summary table as collection status, not device health' {
            $result = Invoke-AutopilotDiagnostics -OutputPath $outputRoot -WarningAction SilentlyContinue
            $summary = Get-Content -LiteralPath (Join-Path -Path $result.OutputFolder -ChildPath 'summary.md') -Raw
            $summary | Should -Match '\| Collection status \|'
            $summary | Should -Match 'does not say whether the device is healthy'
        }
    }
}

Describe 'Get-ImeState service lookup' {
    It 'reports "not found" only when the service does not exist' {
        InModuleScope AutopilotDiagnostics {
            Mock Get-Service {
                $exception = New-Object -TypeName System.Exception -ArgumentList "Cannot find any service with service name 'IntuneManagementExtension'."
                throw (New-Object -TypeName System.Management.Automation.ErrorRecord -ArgumentList $exception, 'NoServiceFoundForGivenName,Microsoft.PowerShell.Commands.GetServiceCommand', ([System.Management.Automation.ErrorCategory]::ObjectNotFound), 'IntuneManagementExtension')
            }
            $context = @{ RunRoot = (Get-PSDrive -Name TestDrive).Root; Redact = $false; RedactionState = $null }
            $result = Invoke-CollectionStep -Name 'ImeState' -Origin 'Enhancement' -ScriptBlock { Get-ImeState -Context $context }
            $result.Status | Should -Be 'Succeeded'
            $result.Note | Should -Be 'IME service not found'
        }
    }

    It 'reports "unknown", not missing, when the lookup itself fails' {
        InModuleScope AutopilotDiagnostics {
            Mock Get-Service {
                $exception = New-Object -TypeName System.Exception -ArgumentList 'Access is denied.'
                throw (New-Object -TypeName System.Management.Automation.ErrorRecord -ArgumentList $exception, 'CouldNotGetServiceInfo,Microsoft.PowerShell.Commands.GetServiceCommand', ([System.Management.Automation.ErrorCategory]::PermissionDenied), 'IntuneManagementExtension')
            }
            $context = @{ RunRoot = (Get-PSDrive -Name TestDrive).Root; Redact = $false; RedactionState = $null }
            $result = Invoke-CollectionStep -Name 'ImeState' -Origin 'Enhancement' -ScriptBlock { Get-ImeState -Context $context }
            $result.Status | Should -Be 'Partial'
            $result.Note | Should -Be 'IME service state unknown'
        }
    }

    It 'reports the service status when the service exists' {
        InModuleScope AutopilotDiagnostics {
            Mock Get-Service { [pscustomobject]@{ Status = 'Running'; StartType = 'Automatic' } }
            $context = @{ RunRoot = (Get-PSDrive -Name TestDrive).Root; Redact = $false; RedactionState = $null }
            $result = Invoke-CollectionStep -Name 'ImeState' -Origin 'Enhancement' -ScriptBlock { Get-ImeState -Context $context }
            $result.Status | Should -Be 'Succeeded'
            $result.Note | Should -Be 'IME service Running'
        }
    }
}

Describe 'Endpoint probes versus collection status' {
    It 'records collection success even when every endpoint probe fails' {
        InModuleScope AutopilotDiagnostics {
            $context = @{ RunRoot = (Get-PSDrive -Name TestDrive).Root; Redact = $false; RedactionState = $null; Endpoint = @('first.invalid', 'second.invalid'); TimeoutMs = 500 }
            $result = Invoke-CollectionStep -Name 'EndpointReachability' -Origin 'Original' -ScriptBlock { Test-EndpointReachability -Context $context }
            $result.Status | Should -Be 'Succeeded'
            $result.Note | Should -Be '0 of 2 endpoints reachable on TCP 443'
        }
    }
}
