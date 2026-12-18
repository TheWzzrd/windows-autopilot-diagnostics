@{
    # Fail CI on warnings and errors. Information-level rules are left to review.
    Severity     = @('Error', 'Warning')

    Rules        = @{
        # The tool must run in Windows PowerShell 5.1 at OOBE. This rule flags
        # syntax that only works in newer versions.
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.0')
        }
    }
}
