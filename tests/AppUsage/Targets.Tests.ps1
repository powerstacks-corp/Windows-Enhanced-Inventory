BeforeAll {
    # A silent logger with the real one's parameters, so tests can check what was logged with a ParameterFilter.
    function Write-CMTraceLog { param ([string]$Message, [string]$Component, [int]$Type) }
    . "$PSScriptRoot\_Import.ps1"

    $script:TestSid = 'S-1-5-21-1111111111-2222222222-3333333333-1001'
    $script:OtherSid = 'S-1-5-21-1111111111-2222222222-3333333333-1002'
    $script:MappingsCount = 0

    # Facts in the Task 14 shape. Verified by default; pass overrides as a hashtable.
    function New-TestFacts([hashtable]$Values = @{})
    {
        $Facts = [ordered]@{
            ExeName         = 'tool.exe'
            RunPath         = $null
            LocationClass   = 'Other'
            FileDescription = $null
            FileProductName = $null
            FileCompanyName = $null
            FileVersion     = $null
            ProductVersion  = $null
            FactsVerified   = $true
            Subsystem       = 'GUI'
            MsiProductCode  = $null
            PackageFamily   = $null
            IsServiceBinary = $false
            UserSid         = $script:TestSid
            PathEvidence    = $null
        }
        foreach ($Key in $Values.Keys) { $Facts[$Key] = $Values[$Key] }
        return [pscustomobject]$Facts
    }

    # An unverified build whose current file at the same path has this CompanyName and ProductName (D30).
    function New-TestUnverifiedFacts([string]$Company, [string]$Product, [hashtable]$Values = @{})
    {
        $All = @{ FactsVerified = $false; PathEvidence = [pscustomobject]@{ CompanyName = $Company; ProductName = $Product } }
        foreach ($Key in $Values.Keys) { $All[$Key] = $Values[$Key] }
        return New-TestFacts $All
    }

    # An installed-app entry in the Task 13 shape. Machine scope by default.
    function New-TestApp([string]$Name, [string]$Publisher, [hashtable]$Values = @{})
    {
        $App = [ordered]@{
            DisplayName     = $Name
            Publisher       = $Publisher
            DisplayVersion  = $null
            ProductCode     = $null
            PackageFamily   = $null
            InstallLocation = $null
            DisplayIcon     = $null
            UninstallString = $null
            Architecture    = $null
            Scope           = 'Machine'
            ProfilePath     = $null
        }
        foreach ($Key in $Values.Keys) { $App[$Key] = $Values[$Key] }
        return [pscustomobject]$App
    }

    # The whole Get-AUMappings result, built through the real loader. -CustomerRaw writes the customer
    # file as given (for an Invalid or TooLarge file) and allows the errors that causes.
    function New-TestMappings([string[]]$Customer = @(), [string[]]$PowerStacks = @(), [string]$CustomerRaw = $null)
    {
        $script:MappingsCount++
        $Dir = Join-Path 'TestDrive:\' "mappings$($script:MappingsCount)"
        New-Item -ItemType Directory -Path $Dir -Force | Out-Null
        $Dir = (Resolve-Path $Dir).ProviderPath

        $Split = {
            param ([string[]]$Rules)
            $Identity = @(); $Classification = @()
            foreach ($Text in $Rules)
            {
                if (($Text | ConvertFrom-Json).type -in @('classification', 'ignore')) { $Classification += $Text } else { $Identity += $Text }
            }
            return '{ "identityRules": [' + ($Identity -join ',') + '], "classificationRules": [' + ($Classification -join ',') + '] }'
        }
        $Ours = (& $Split $PowerStacks).Insert(1, ' "version": "test",')
        [IO.File]::WriteAllText((Join-Path $Dir 'powerstacks-mappings.json'), '{ "schemaVersion": 1, "powerStacks": ' + $Ours + ' }')
        $CustomerPath = Join-Path $Dir 'customer-mappings.json'
        if ($CustomerRaw) { [IO.File]::WriteAllText($CustomerPath, $CustomerRaw) }
        elseif ($Customer.Count -gt 0)
        {
            [IO.File]::WriteAllText($CustomerPath, '{ "schemaVersion": 1, "customer": ' + (& $Split $Customer) + ' }')
        }
        $Result = Get-AUMappings -Embedded '' -BesideDir $Dir -CustomerPath $CustomerPath
        if (-not $CustomerRaw -and $Result.Errors.Count -gt 0) { throw "Test mappings are invalid: $($Result.Errors -join ' | ')" }
        return $Result
    }

    # A stored target in the F16 shape. Verified PowerStacks arpCompare for Contoso Alpha by default.
    function New-TestStored([hashtable]$Values = @{})
    {
        $Stored = [ordered]@{
            Section         = 'PowerStacks'
            MatchRuleId     = 'ps-arp-compare'
            RuleType        = 'arpCompare'
            TargetPattern   = 'Contoso Alpha'
            TargetPublisher = 'Contoso'
            ResolvedAppName = 'Contoso Alpha'
            ProductCode     = $null
            PackageFamily   = $null
            EvidenceUsed    = 'Verified'
        }
        foreach ($Key in $Values.Keys) { $Stored[$Key] = $Values[$Key] }
        return [pscustomobject]$Stored
    }

    # Every scope read this run.
    function New-TestScopeRead([hashtable]$Values = @{})
    {
        $Scopes = @{ Machine = 'Read'; $script:TestSid = 'Read' }
        foreach ($Key in $Values.Keys) { $Scopes[$Key] = $Values[$Key] }
        return $Scopes
    }

    $script:NoMatch = [pscustomobject]@{
        TargetPattern = $null; TargetPublisher = $null; ResolvedAppName = $null; ProductCode = $null; PackageFamily = $null
        MatchSection = 'None'; MatchRuleId = $null; RuleType = $null; InstalledStateDependent = $false; EvidenceUsed = 'None'; CandidateTargets = $null
    }

    $script:RuleArp = '{ "id": "ps-arp-compare", "type": "arpCompare" }'
    $script:RuleContoso = '{ "id": "ps-contoso-1", "type": "identity", "when": { "exeName": "tool.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso*", "publisher": "Contoso*" } }'
    $script:RuleCustomerBeta = '{ "id": "c-tool-1", "type": "identity", "when": { "exeName": "tool.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Beta*", "publisher": "Contoso*" } }'
}

Describe 'Get-AUInstallStatus' {
    BeforeAll {
        $script:Target = [pscustomobject]@{ MatchSection = 'PowerStacks'; MatchRuleId = 'ps-contoso-1'; TargetPattern = 'Contoso Alpha*'; TargetPublisher = 'Contoso*'; ProductCode = $null; PackageFamily = $null }
    }

    It 'is Installed when the target is present' {
        Get-AUInstallStatus $script:Target @((New-TestApp 'Contoso Alpha 2.1' 'Contoso Ltd')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
    }

    It 'is Installed when the target is a per-user install of the entry user, even with the Machine scope unread' {
        $apps = @((New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:TestSid }))
        Get-AUInstallStatus $script:Target $apps (New-TestScopeRead @{ Machine = 'Unread' }) $script:TestSid | Should -BeExactly 'Installed'
    }

    It 'is Installed when the ProductCode matches after the DisplayName changed in an update' {
        $t = [pscustomobject]@{ MatchSection = 'Retained'; MatchRuleId = 'ps-own-msi'; TargetPattern = 'Contoso Alpha 1.0'; TargetPublisher = 'Contoso'; ProductCode = '{AAAAAAAA-0000-0000-0000-000000000001}'; PackageFamily = $null }
        $apps = @((New-TestApp 'Contoso Alpha 1.1' 'Contoso' @{ ProductCode = '{aaaaaaaa-0000-0000-0000-000000000001}' }))
        Get-AUInstallStatus $t $apps (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
    }

    It 'is NotInstalled when every scope was Read and the target is absent, and leaves the target unchanged (D17)' {
        $before = $script:Target | ConvertTo-Json -Compress
        Get-AUInstallStatus $script:Target @((New-TestApp 'Fabrikam Designer' 'Fabrikam')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
        $script:Target.MatchSection | Should -BeExactly 'PowerStacks'
        $script:Target.MatchRuleId | Should -BeExactly 'ps-contoso-1'
        ($script:Target | ConvertTo-Json -Compress) | Should -BeExactly $before
    }

    It 'is Unknown when the per-user scope is Unread' {
        Get-AUInstallStatus $script:Target @() (New-TestScopeRead @{ $script:TestSid = 'Unread' }) $script:TestSid | Should -BeExactly 'Unknown'
    }

    It 'is Unknown when the Machine scope is Unread' {
        Get-AUInstallStatus $script:Target @() (New-TestScopeRead @{ Machine = 'Unread' }) $script:TestSid | Should -BeExactly 'Unknown'
    }

    It 'is NotInstalled when the entry user''s profile is Deleted' {
        Get-AUInstallStatus $script:Target @() (New-TestScopeRead @{ $script:TestSid = 'Deleted' }) $script:TestSid | Should -BeExactly 'NotInstalled'
    }

    It 'is Unknown for a SID missing from ScopeRead (F29)' {
        Get-AUInstallStatus $script:Target @() (New-TestScopeRead) $script:OtherSid | Should -BeExactly 'Unknown'
    }

    It 'is Unknown with no ScopeRead at all' {
        Get-AUInstallStatus $script:Target @() $null $script:TestSid | Should -BeExactly 'Unknown'
    }

    It 'checks Machine plus the entry user only: another user''s per-user install doesn''t count (F30)' {
        $apps = @((New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:OtherSid }))
        Get-AUInstallStatus $script:Target $apps (New-TestScopeRead @{ $script:OtherSid = 'Read' }) $script:TestSid | Should -BeExactly 'NotInstalled'
    }

    It 'is Installed for a per-user target present in the entry user''s scope (F30)' {
        $apps = @((New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:OtherSid }))
        Get-AUInstallStatus $script:Target $apps @{ Machine = 'Read'; $script:OtherSid = 'Read' } $script:OtherSid | Should -BeExactly 'Installed'
    }

    It 'is NotInstalled for a per-user target whose user scope is Read and absent (F30)' {
        Get-AUInstallStatus $script:Target @() @{ Machine = 'Read'; $script:OtherSid = 'Read' } $script:OtherSid | Should -BeExactly 'NotInstalled'
    }

    It 'is Unknown with a blank UserSid, even with Machine Read, because the user scope is unknown' {
        Get-AUInstallStatus $script:Target @() (New-TestScopeRead) '' | Should -BeExactly 'Unknown'
        Get-AUInstallStatus $script:Target @() (New-TestScopeRead) $null | Should -BeExactly 'Unknown'
        Get-AUInstallStatus $script:Target @((New-TestApp 'Contoso Alpha' 'Contoso')) (New-TestScopeRead) '' | Should -BeExactly 'Installed'
    }

    It 'is Installed after an update renames the entry and changes its ProductCode, on an unverified run (arpCompare)' {
        Mock Write-CMTraceLog { }
        $m = New-TestMappings -PowerStacks @($script:RuleArp)
        $old = @((New-TestApp 'Contoso Alpha 1.0' 'Contoso Ltd' @{ ProductCode = '{AAAAAAAA-0000-0000-0000-000000000001}' }))
        $new = @((New-TestApp 'Contoso Alpha 1.1' 'Contoso Ltd' @{ ProductCode = '{AAAAAAAA-0000-0000-0000-000000000002}' }))

        # First run, verified: the target is stored as the exact DisplayName Contoso Alpha 1.0.
        $stored = ConvertTo-AUStoredTarget (Resolve-AUTarget (Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso'; FileProductName = 'Contoso Alpha' }) $m $old) $null $m)
        $stored.TargetPattern | Should -BeExactly 'Contoso Alpha 1.0'

        # After the update, an unverified run: the stored target is kept (D30) and the renamed entry still counts.
        $identity = Resolve-AUIdentity (New-TestUnverifiedFacts 'Contoso' 'Contoso Alpha') $m $new
        $identity.EvidenceUsed | Should -BeExactly 'CurrentFileAtPath'
        $identity.ResolvedAppName | Should -BeExactly 'Contoso Alpha 1.1'
        $t = Resolve-AUTarget $identity $stored $m
        $t.MatchSection | Should -BeExactly 'Retained'
        $t.TargetPattern | Should -BeExactly 'Contoso Alpha 1.0'
        Get-AUInstallStatus $t $new (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'

        # A different app from the same publisher doesn't count.
        Get-AUInstallStatus $t @((New-TestApp 'Contoso Beta 1.1' 'Contoso Ltd')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
    }

    It 'keeps identity-rule targets on their pattern only: no normalized-name match' {
        $t = [pscustomobject]@{ MatchSection = 'Customer'; MatchRuleId = 'c-tool-1'; RuleType = 'identity'; InstalledStateDependent = $false; TargetPattern = 'Contoso Alpha 1.0'; TargetPublisher = 'Contoso'; ResolvedAppName = 'Contoso Alpha 1.0'; ProductCode = $null; PackageFamily = $null }
        Get-AUInstallStatus $t @((New-TestApp 'Contoso Alpha 1.1' 'Contoso')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
    }

    It 'is Unmapped with no target' {
        Get-AUInstallStatus $script:NoMatch @((New-TestApp 'Contoso Alpha' 'Contoso')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Unmapped'
        Get-AUInstallStatus $null @() (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Unmapped'
    }
}

Describe 'Text from files and the registry in -like patterns (I1)' {
    It 'ConvertTo-AUWildcardLiteral gives a pattern that matches <Name> and nothing else' -ForEach @(
        @{ Name = 'Contoso `[EU' }
        @{ Name = 'Contoso `[EU`]' }
        @{ Name = 'a`b*c?[d]' }
        @{ Name = 'x`' }
        @{ Name = 'Contoso Alpha' }
    ) {
        $p = ConvertTo-AUWildcardLiteral $Name
        { $Name -like $p } | Should -Not -Throw
        ($Name -like $p) | Should -BeTrue
        ($Name.ToUpperInvariant() -like $p) | Should -BeTrue
        foreach ($Other in @($Name.Replace('`', ''), $Name.Replace('[', ''), ($Name + 'x'), $Name.Replace('`', '``'), 'Contoso `E', 'a`b'))
        {
            if ($Other -ceq $Name) { continue }
            ($Other -like $p) | Should -BeFalse -Because "'$Other' isn't '$Name'"
        }
        [Management.Automation.WildcardPattern]::Unescape($p) | Should -BeExactly $Name
    }

    It 'ConvertTo-AUWildcardLiteral gives an empty pattern for an empty or null text' {
        ConvertTo-AUWildcardLiteral '' | Should -BeExactly ''
        ConvertTo-AUWildcardLiteral $null | Should -BeExactly ''
    }

    It 'Test-AUTargetApp matches a literal pattern for a DisplayName with a backtick and [ only to that name' {
        $name = 'Contoso `[EU'
        $keys = Get-AUTargetKeys ([pscustomobject]@{ TargetPattern = (ConvertTo-AUWildcardLiteral $name); TargetPublisher = 'Contoso'; RuleType = 'identity'; InstalledStateDependent = $false })
        Test-AUTargetApp (New-TestApp $name 'Contoso') $keys | Should -BeTrue
        Test-AUTargetApp (New-TestApp 'Contoso `E' 'Contoso') $keys | Should -BeFalse
        Test-AUTargetApp (New-TestApp 'Contoso [EU' 'Contoso') $keys | Should -BeFalse
    }

    It 'Test-AUTargetApp never throws on a stored pattern that won''t parse (a ledger written before this fix), and compares it exactly' {
        # WildcardPattern.Escape on Windows PowerShell 5.1 leaves the backtick, so this pattern is invalid.
        $old = [Management.Automation.WildcardPattern]::Escape('Contoso `[EU')
        { 'Contoso `[EU' -like $old } | Should -Throw
        $keys = Get-AUTargetKeys ([pscustomobject]@{ TargetPattern = $old; TargetPublisher = 'Contoso'; RuleType = 'identity'; InstalledStateDependent = $false })
        { Test-AUTargetApp (New-TestApp 'Contoso `[EU' 'Contoso') $keys } | Should -Not -Throw
        Test-AUTargetApp (New-TestApp 'Contoso `[EU' 'Contoso') $keys | Should -BeTrue
        Test-AUTargetApp (New-TestApp 'Contoso `E' 'Contoso') $keys | Should -BeFalse
    }

    It 'an arpCompare target on the DisplayName <Name> is Installed on itself and NotInstalled on another app, without throwing' -ForEach @(
        @{ Name = 'Contoso `[EU'; Product = 'Contoso EU' }
        @{ Name = 'Contoso `[EU]'; Product = 'Contoso' }
    ) {
        $m = New-TestMappings -PowerStacks @($script:RuleArp)
        $app = New-TestApp $Name 'Contoso'
        $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso'; FileProductName = $Product }) $m @($app)
        $identity.ResolvedAppName | Should -BeExactly $Name
        $stored = ConvertTo-AUStoredTarget (Resolve-AUTarget $identity $null $m)
        $t = Resolve-AUTarget $script:NoMatch $stored $m
        $t.MatchSection | Should -BeExactly 'Retained'
        { Get-AUInstallStatus $t @($app) (New-TestScopeRead) $script:TestSid } | Should -Not -Throw
        Get-AUInstallStatus $t @($app) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
        Get-AUInstallStatus $t @((New-TestApp 'Contoso `E' 'Contoso')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
    }
}

Describe 'The installed-app index (Task 21 scale)' {
    BeforeAll {
        $Kelvin = [string][char]0x212A
        # Apps that probe each lookup: case, scope, tags, escapes, blank and padded values, and a
        # non-ASCII name that -like matches to an ASCII pattern (the Kelvin sign lowercases to k).
        $script:IndexApps = @(
            (New-TestApp 'Contoso Alpha 2.1' 'Contoso Ltd')
            (New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:TestSid })
            (New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:OtherSid })
            (New-TestApp 'Contoso Tool [x64]' 'Contoso')
            (New-TestApp 'Contoso Tool (x86) 1.0' 'Contoso')
            (New-TestApp 'Contoso Tool 1.0' 'Contoso')
            (New-TestApp 'CONTOSO BETA' 'contoso')
            (New-TestApp "${Kelvin}elvin Tool" "${Kelvin}elvin Corp")
            (New-TestApp 'Fabrikam Coded' 'Fabrikam' @{ ProductCode = '{aaaaaaaa-0000-0000-0000-000000000001}' })
            (New-TestApp 'Fabrikam Package' 'Fabrikam' @{ PackageFamily = 'Fabrikam.Package_abc'; Scope = $script:TestSid })
            (New-TestApp 'Fabrikam Solo' $null)
            (New-TestApp '  Contoso Gamma  ' ' Contoso ')
            (New-TestApp 'Odd`Name' 'Odd')
            (New-TestApp 'Contoso `[EU' 'Contoso')
            (New-TestApp '' 'Contoso')
            $null
        )
        $Target = {
            param ([string]$Pattern, [AllowNull()][string]$Publisher, [hashtable]$Values = @{})
            $t = [ordered]@{ MatchSection = 'PowerStacks'; MatchRuleId = 'ps-test-1'; RuleType = 'identity'; InstalledStateDependent = $false; TargetPattern = $Pattern; TargetPublisher = $Publisher; ResolvedAppName = $null; ProductCode = $null; PackageFamily = $null }
            foreach ($Key in $Values.Keys) { $t[$Key] = $Values[$Key] }
            return [pscustomobject]$t
        }
        $Exact = @{ RuleType = 'arpCompare'; InstalledStateDependent = $true; MatchRuleId = 'ps-arp-compare' }
        $script:IndexTargets = @(
            (& $Target 'Contoso Alpha*' 'Contoso*')
            (& $Target 'Contoso Beta' 'Contoso')
            (& $Target 'Contoso T*' 'Contoso')
            (& $Target 'Contoso T*' 'CONTOSO')
            (& $Target '*' '')
            (& $Target 'Contoso Tool `[x64`]' 'Contoso' ($Exact + @{ ResolvedAppName = 'Contoso Tool [x64]' }))
            (& $Target 'Contoso Alpha 1.0' 'Contoso Ltd' ($Exact + @{ ResolvedAppName = 'Contoso Alpha 1.0' }))
            (& $Target 'Contoso Tool*' 'Contoso*' @{ MatchRuleId = 'ps-resolve-arch'; ResolvedAppName = 'Contoso Tool (x86) 1.1' })
            (& $Target 'Contoso Tool*' 'Contoso*' @{ MatchRuleId = 'ps-resolve-path'; ResolvedAppName = 'Contoso Tool 2.0' })
            (& $Target 'Nothing' 'Nobody' @{ ProductCode = ' {AAAAAAAA-0000-0000-0000-000000000001} ' })
            (& $Target 'Nothing' 'Nobody' @{ PackageFamily = 'FABRIKAM.PACKAGE_ABC' })
            (& $Target 'Kelvin Tool' 'Kelvin Corp')
            (& $Target 'Kelvin*' "${Kelvin}elvin Corp")
            (& $Target "${Kelvin}elvin Tool" 'Kelvin Corp')
            (& $Target 'Contoso Alpha 2.1`' 'Contoso Ltd')
            (& $Target 'Odd``Name' 'Odd')
            (& $Target 'Odd`Name' 'Odd')
            (& $Target ([Management.Automation.WildcardPattern]::Escape('Contoso `[EU')) 'Contoso')
            (& $Target 'Contoso [Alpha' 'Contoso')
            (& $Target 'Contoso]' 'Contoso')
            (& $Target 'Fabrikam Solo' '')
            (& $Target 'Fabrikam Solo' $null)
            (& $Target '  Contoso Gamma  ' ' Contoso ')
            (& $Target 'Contoso Gamma' 'Contoso')
            (& $Target $null 'Contoso')
        )
        # The reference: every in-scope app, one by one, as Get-AUInstallStatus did before the index.
        $script:ScanInstalled = {
            param ($Target, [string]$Sid)
            $Keys = Get-AUTargetKeys $Target
            foreach ($App in $script:IndexApps)
            {
                if ($null -eq $App) { continue }
                $Scope = ([string]$App.Scope).Trim()
                if ($Scope -and $Scope -ne 'Machine' -and -not ($Sid -and [string]::Equals($Scope, $Sid, [StringComparison]::OrdinalIgnoreCase))) { continue }
                if (Test-AUTargetApp $App $Keys) { return $true }
            }
            return $false
        }
    }

    It 'gives Get-AUInstallStatus the same answer as checking every installed app, for every target and user' {
        $Index = New-AUAppIndex $script:IndexApps
        $ScopeRead = New-TestScopeRead @{ $script:OtherSid = 'Read' }
        $Installed = 0
        foreach ($t in $script:IndexTargets)
        {
            foreach ($Sid in @($script:TestSid, $script:OtherSid, ''))
            {
                $Expected = 'Unknown'
                if (& $script:ScanInstalled $t $Sid) { $Expected = 'Installed'; $Installed++ }
                elseif ($Sid) { $Expected = 'NotInstalled' }
                $Because = "target '$($t.TargetPattern)' / '$($t.TargetPublisher)' for '$Sid'"
                Get-AUInstallStatus -Target $t -InstalledApps $script:IndexApps -ScopeRead $ScopeRead -UserSid $Sid -AppIndex $Index | Should -BeExactly $Expected -Because $Because
                Get-AUInstallStatus -Target $t -InstalledApps $script:IndexApps -ScopeRead $ScopeRead -UserSid $Sid | Should -BeExactly $Expected -Because $Because
            }
        }
        # The cases above really do match, through every lookup.
        $Installed | Should -BeGreaterThan 40
    }

    It 'Get-AUPatternLiteral gives <Text> for the pattern <Pattern>' -ForEach @(
        @{ Pattern = 'Contoso Alpha'; Text = 'Contoso Alpha' }
        @{ Pattern = ''; Text = '' }
        @{ Pattern = 'Contoso Tool `[x64`]'; Text = 'Contoso Tool [x64]' }
        @{ Pattern = 'Odd``Name `* `?'; Text = 'Odd`Name * ?' }
        @{ Pattern = 'Contoso*'; Text = $null }
        @{ Pattern = 'Contoso?'; Text = $null }
        @{ Pattern = 'Contoso [Alpha'; Text = $null }
        @{ Pattern = 'Contoso]'; Text = $null }
        @{ Pattern = 'Contoso`'; Text = $null }
        @{ Pattern = 'Odd`Name'; Text = $null }
    ) {
        Get-AUPatternLiteral $Pattern | Should -Be $Text
        if ($null -ne $Text) { $Text -like $Pattern | Should -BeTrue }
    }

    It 'matches the Kelvin sign app to the ASCII pattern Kelvin Tool, as -like does' {
        $t = $script:IndexTargets[11]
        $t.TargetPattern | Should -BeExactly 'Kelvin Tool'
        (Get-AUPatternLiteral $t.TargetPattern) | Should -BeExactly 'Kelvin Tool'
        Get-AUInstallStatus -Target $t -InstalledApps $script:IndexApps -ScopeRead (New-TestScopeRead) -UserSid $script:TestSid -AppIndex (New-AUAppIndex $script:IndexApps) | Should -BeExactly 'Installed'
    }

    It 'uses the given -AppIndex in place of scanning InstalledApps' {
        $t = $script:IndexTargets[0]
        $Index = New-AUAppIndex @((New-TestApp 'Contoso Alpha 3.0' 'Contoso'))
        Get-AUInstallStatus -Target $t -InstalledApps @() -ScopeRead (New-TestScopeRead) -UserSid $script:TestSid -AppIndex $Index | Should -BeExactly 'Installed'
        Get-AUInstallStatus -Target $t -InstalledApps @() -ScopeRead (New-TestScopeRead) -UserSid $script:TestSid | Should -BeExactly 'NotInstalled'
    }

    It 'gives Get-AUTargetAppNames the names in installed-app order, as a scan does' {
        $Index = New-AUAppIndex $script:IndexApps
        foreach ($t in $script:IndexTargets)
        {
            $Keys = Get-AUTargetKeys $t
            $Expected = New-Object 'Collections.Generic.List[string]'
            foreach ($App in $script:IndexApps)
            {
                if ($null -eq $App) { continue }
                $Name = ([string]$App.DisplayName).Trim()
                if (-not $Name -or $Expected.Contains($Name)) { continue }
                if (Test-AUTargetApp $App $Keys) { $Expected.Add($Name) }
            }
            $Resolved = ([string]$t.ResolvedAppName).Trim()
            if ($Resolved -and $Index.Names.ContainsKey($Resolved)) { continue }
            @(Get-AUTargetAppNames $t $Index) | Should -Be @($Expected) -Because "target '$($t.TargetPattern)' / '$($t.TargetPublisher)'"
        }
    }

    It 'gives Resolve-AUIdentity the result it gave before the index, with and without -AppIndex, for <Name>' -ForEach @(
        @{ Name = 'arpCompare'; Facts = @{ FileCompanyName = 'Contoso, Inc.'; FileProductName = 'Contoso Alpha' }
            Expected = '{"TargetPattern":null,"TargetPublisher":null,"ResolvedAppName":null,"ProductCode":null,"PackageFamily":null,"MatchSection":"None","MatchRuleId":null,"RuleType":null,"InstalledStateDependent":false,"EvidenceUsed":"Verified","CandidateTargets":["Contoso Alpha 2.1","Contoso Alpha"],"BackgroundUse":false}' }
        @{ Name = 'arpCompare among siblings'; Facts = @{ FileCompanyName = 'Contoso'; FileDescription = 'Contoso Tool'; RunPath = 'C:\Program Files (x86)\Contoso\tool.exe' }
            Expected = '{"TargetPattern":null,"TargetPublisher":null,"ResolvedAppName":null,"ProductCode":null,"PackageFamily":null,"MatchSection":"None","MatchRuleId":null,"RuleType":null,"InstalledStateDependent":false,"EvidenceUsed":"Verified","CandidateTargets":["Contoso Tool [x64]","Contoso Tool (x86) 1.0","Contoso Tool 1.0"],"BackgroundUse":false}' }
        @{ Name = 'ownership msi'; Facts = @{ MsiProductCode = '{AAAAAAAA-0000-0000-0000-000000000001}' }
            Expected = '{"TargetPattern":"Fabrikam Coded","TargetPublisher":"Fabrikam","ResolvedAppName":"Fabrikam Coded","ProductCode":"{aaaaaaaa-0000-0000-0000-000000000001}","PackageFamily":null,"MatchSection":"PowerStacks","MatchRuleId":"ps-own-msi","RuleType":"ownership","InstalledStateDependent":true,"EvidenceUsed":"Verified","CandidateTargets":null,"BackgroundUse":false}' }
        @{ Name = 'ownership store'; Facts = @{ ExeName = $null; PackageFamily = 'fabrikam.package_abc' }
            Expected = '{"TargetPattern":"Fabrikam Package","TargetPublisher":"Fabrikam","ResolvedAppName":"Fabrikam Package","ProductCode":null,"PackageFamily":"Fabrikam.Package_abc","MatchSection":"PowerStacks","MatchRuleId":"ps-own-store","RuleType":"ownership","InstalledStateDependent":true,"EvidenceUsed":"Verified","CandidateTargets":null,"BackgroundUse":false}' }
        @{ Name = 'no match'; Facts = @{ FileCompanyName = 'Northwind'; FileProductName = 'Northwind Traders' }
            Expected = '{"TargetPattern":null,"TargetPublisher":null,"ResolvedAppName":null,"ProductCode":null,"PackageFamily":null,"MatchSection":"None","MatchRuleId":null,"RuleType":null,"InstalledStateDependent":false,"EvidenceUsed":"None","CandidateTargets":null,"BackgroundUse":false}' }
    ) {
        Mock Write-CMTraceLog { }
        $m = New-TestMappings -PowerStacks @('{ "id": "ps-own-msi", "type": "ownership", "source": "msi" }', '{ "id": "ps-own-store", "type": "ownership", "source": "store" }', $script:RuleArp)
        $f = New-TestFacts $Facts
        Resolve-AUIdentity -Facts $f -Mappings $m -InstalledApps $script:IndexApps | ConvertTo-Json -Compress | Should -BeExactly $Expected
        Resolve-AUIdentity -Facts $f -Mappings $m -InstalledApps $script:IndexApps -AppIndex (New-AUAppIndex $script:IndexApps) | ConvertTo-Json -Compress | Should -BeExactly $Expected
    }
}

Describe 'Resolve-AUTarget' {
    Context 'Retained targets (D17, F11)' {
        It 'keeps an arpCompare target after the app is uninstalled: Retained, same rule, NotInstalled' {
            $m = New-TestMappings -PowerStacks @($script:RuleArp)
            $facts = New-TestFacts @{ FileCompanyName = 'Contoso'; FileProductName = 'Contoso Alpha' }
            $installed = @((New-TestApp 'Contoso Alpha' 'Contoso'))

            # First run: the app is installed, so arpCompare matches and the target is stored.
            $first = Resolve-AUTarget (Resolve-AUIdentity $facts $m $installed) $null $m
            $first.MatchSection | Should -BeExactly 'PowerStacks'
            $stored = ConvertTo-AUStoredTarget $first
            $stored.Section | Should -BeExactly 'PowerStacks'
            $stored.MatchRuleId | Should -BeExactly 'ps-arp-compare'

            # Later run: the app is gone, so the identity no longer matches.
            $identity = Resolve-AUIdentity $facts $m @()
            $identity.MatchSection | Should -BeExactly 'None'
            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.RetainedFrom | Should -BeExactly 'PowerStacks'
            $t.MatchRuleId | Should -BeExactly 'ps-arp-compare'
            $t.RuleType | Should -BeExactly 'arpCompare'
            $t.InstalledStateDependent | Should -BeTrue
            $t.ResolvedAppName | Should -BeExactly 'Contoso Alpha'
            Get-AUInstallStatus $t @() (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
        }

        It 'keeps a ps-resolve-path target after the app is uninstalled: Retained, same rule, NotInstalled (D47, F11)' {
            $m = New-TestMappings -PowerStacks @($script:RuleArp)
            $facts = New-TestFacts @{ FileCompanyName = 'Contoso'; FileProductName = 'Contoso Tool'; RunPath = 'C:\Program Files\Contoso Tool\tool.exe' }
            $installed = @(
                (New-TestApp 'Contoso Tool' 'Contoso' @{ InstallLocation = 'C:\Program Files\Contoso Tool' })
                (New-TestApp 'Contoso Tool (x86)' 'Contoso' @{ InstallLocation = 'C:\Program Files (x86)\Contoso Tool' })
            )
            $first = Resolve-AUTarget (Resolve-AUIdentity $facts $m $installed) $null $m
            $first.MatchRuleId | Should -BeExactly 'ps-resolve-path'
            $stored = ConvertTo-AUStoredTarget $first

            $t = Resolve-AUTarget (Resolve-AUIdentity $facts $m @()) $stored $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.MatchRuleId | Should -BeExactly 'ps-resolve-path'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Tool'
            Get-AUInstallStatus $t @() (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
        }

        It 'drops a stored target whose rule ID is gone, so the entry re-resolves from scratch' {
            $m = New-TestMappings -PowerStacks @($script:RuleContoso)
            $t = Resolve-AUTarget $script:NoMatch (New-TestStored @{ MatchRuleId = 'ps-deleted-1' }) $m
            $t.MatchSection | Should -BeExactly 'None'
            $t.MatchRuleId | Should -BeNullOrEmpty
            $t.RetainedFrom | Should -BeNullOrEmpty
            Get-AUInstallStatus $t @() (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Unmapped'
        }

        It 'keeps CandidateTargets on a None result with no stored target' {
            $identity = $script:NoMatch.PSObject.Copy()
            $identity.CandidateTargets = @('Contoso Alpha', 'Contoso Beta')
            $t = Resolve-AUTarget $identity $null (New-TestMappings -PowerStacks @($script:RuleContoso))
            $t.MatchSection | Should -BeExactly 'None'
            $t.CandidateTargets | Should -Be @('Contoso Alpha', 'Contoso Beta')
        }

        It 'keeps the last concrete DisplayName when the same target now resolves to no installed app' {
            $m = New-TestMappings -Customer @($script:RuleCustomerBeta)
            $stored = New-TestStored @{ Section = 'Customer'; MatchRuleId = 'c-tool-1'; RuleType = 'identity'; TargetPattern = 'Contoso Beta*'; TargetPublisher = 'Contoso*'; ResolvedAppName = 'Contoso Beta 3' }
            $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso' }) $m @()
            $identity.ResolvedAppName | Should -BeNullOrEmpty
            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'Customer'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Beta 3'
            (ConvertTo-AUStoredTarget $t).ResolvedAppName | Should -BeExactly 'Contoso Beta 3'
        }
    }

    Context 'Targets resolved among siblings (D47, F11, I2)' {
        BeforeAll {
            # A 64-bit build in Program Files, with a 64-bit and a 32-bit sibling installed. The names
            # normalize the same, and neither has an install folder, so the arch step decides.
            $script:ArchFacts = New-TestFacts @{ FileCompanyName = 'Contoso'; FileProductName = 'Contoso Tool'; RunPath = 'C:\Program Files\Contoso Tool\tool.exe' }
            $script:Tool64 = New-TestApp 'Contoso Tool' 'Contoso' @{ Architecture = 'x64' }
            $script:Tool32 = New-TestApp 'Contoso Tool (x86)' 'Contoso' @{ Architecture = 'x86' }
            $script:RuleContosoTool = '{ "id": "ps-contoso-tool", "type": "identity", "when": { "exeName": "tool.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso*", "publisher": "Contoso*" } }'
        }

        It 'keeps a <Rule> target resolved by arch on the chosen app when it is uninstalled and a sibling stays: Retained, NotInstalled' -ForEach @(
            @{ Rule = 'arpCompare'; Json = '{ "id": "ps-arp-compare", "type": "arpCompare" }'; Replacement = 'ps-arp-compare' }
            @{ Rule = 'identity'; Json = '{ "id": "ps-contoso-tool", "type": "identity", "when": { "exeName": "tool.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso*", "publisher": "Contoso*" } }'; Replacement = 'ps-contoso-tool' }
        ) {
            Mock Write-CMTraceLog { }
            $m = New-TestMappings -PowerStacks @($Json)
            $first = Resolve-AUTarget (Resolve-AUIdentity $script:ArchFacts $m @($script:Tool64, $script:Tool32)) $null $m
            $first.MatchRuleId | Should -BeExactly 'ps-resolve-arch'
            $first.ResolvedAppName | Should -BeExactly 'Contoso Tool'
            $stored = ConvertTo-AUStoredTarget $first

            # The chosen app is uninstalled. This run's Verified match lands on the sibling.
            $identity = Resolve-AUIdentity $script:ArchFacts $m @($script:Tool32)
            $identity.MatchRuleId | Should -BeExactly $Replacement
            $identity.EvidenceUsed | Should -BeExactly 'Verified'
            $identity.ResolvedAppName | Should -BeExactly 'Contoso Tool (x86)'

            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.RetainedFrom | Should -BeExactly 'PowerStacks'
            $t.MatchRuleId | Should -BeExactly 'ps-resolve-arch'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Tool'
            Get-AUInstallStatus $t @($script:Tool32) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
            Get-AUInstallStatus $t @($script:Tool32) (New-TestScopeRead @{ Machine = 'Unread' }) $script:TestSid | Should -BeExactly 'Unknown'
            Get-AUTargetAppNames $t (New-AUAppIndex @($script:Tool32)) | Should -BeNullOrEmpty
            (ConvertTo-AUStoredTarget $t).MatchRuleId | Should -BeExactly 'ps-resolve-arch'
            (ConvertTo-AUStoredTarget $t).ResolvedAppName | Should -BeExactly 'Contoso Tool'
            Should -Invoke Write-CMTraceLog -Times 1 -Exactly -ParameterFilter { $Message -like '*kept stored target ps-resolve-arch*' }
        }

        It 'is still Installed when the chosen app is reinstalled, with or without the sibling' {
            $m = New-TestMappings -PowerStacks @($script:RuleArp)
            $stored = ConvertTo-AUStoredTarget (Resolve-AUTarget (Resolve-AUIdentity $script:ArchFacts $m @($script:Tool64, $script:Tool32)) $null $m)
            $stored.MatchRuleId | Should -BeExactly 'ps-resolve-arch'
            foreach ($Apps in @(, @($script:Tool64, $script:Tool32)) + @(, @($script:Tool64)))
            {
                $t = Resolve-AUTarget (Resolve-AUIdentity $script:ArchFacts $m $Apps) $stored $m
                $t.MatchSection | Should -BeExactly 'PowerStacks'
                $t.ResolvedAppName | Should -BeExactly 'Contoso Tool'
                Get-AUInstallStatus $t $Apps (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
                @(Get-AUTargetAppNames $t (New-AUAppIndex $Apps)) | Should -Be @('Contoso Tool')
            }
        }

        It 'is replaced by a Verified match to the same app by ProductCode, even under a new DisplayName' {
            $m = New-TestMappings -PowerStacks @($script:RuleArp)
            $stored = New-TestStored @{ MatchRuleId = 'ps-resolve-path'; TargetPattern = 'Contoso Tool'; ResolvedAppName = 'Contoso Tool'; ProductCode = '{AAAAAAAA-0000-0000-0000-000000000001}' }
            $renamed = New-TestApp 'Contoso Tool 2' 'Contoso' @{ ProductCode = '{aaaaaaaa-0000-0000-0000-000000000001}' }
            $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso'; FileProductName = 'Contoso Tool 2' }) $m @($renamed)
            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'PowerStacks'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Tool 2'
        }

        It 'is replaced by a customer match to the sibling' {
            $m = New-TestMappings -Customer @('{ "id": "c-tool-x86", "type": "identity", "when": { "exeName": "tool.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Tool (x86)", "publisher": "Contoso*" } }') -PowerStacks @($script:RuleArp)
            $stored = New-TestStored @{ MatchRuleId = 'ps-resolve-arch'; TargetPattern = 'Contoso Tool'; ResolvedAppName = 'Contoso Tool' }
            $t = Resolve-AUTarget (Resolve-AUIdentity $script:ArchFacts $m @($script:Tool32)) $stored $m
            $t.MatchSection | Should -BeExactly 'Customer'
            $t.MatchRuleId | Should -BeExactly 'c-tool-x86'
            Get-AUInstallStatus $t @($script:Tool32) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
        }

        It 'with no PowerStacks rules at all (Source None), keeps the stored target, and a customer match still replaces it' {
            $dir = (New-Item -ItemType Directory -Path (Join-Path 'TestDrive:\' 'source-none') -Force).FullName
            $none = Get-AUMappings -Embedded '' -BesideDir $dir -CustomerPath ''
            $none.Source | Should -BeExactly 'None'
            $stored = New-TestStored @{ MatchRuleId = 'ps-resolve-arch'; TargetPattern = 'Contoso Tool'; ResolvedAppName = 'Contoso Tool' }
            $t = Resolve-AUTarget (Resolve-AUIdentity $script:ArchFacts $none @($script:Tool32)) $stored $none
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.MatchRuleId | Should -BeExactly 'ps-resolve-arch'
            Get-AUInstallStatus $t @($script:Tool32) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
            Get-AUInstallStatus $t @($script:Tool64, $script:Tool32) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'

            $customerPath = Join-Path $dir 'customer-mappings.json'
            [IO.File]::WriteAllText($customerPath, '{ "schemaVersion": 1, "customer": { "identityRules": [{ "id": "c-tool-x86", "type": "identity", "when": { "exeName": "tool.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Tool (x86)", "publisher": "Contoso*" } }] } }')
            $customer = Get-AUMappings -Embedded '' -BesideDir $dir -CustomerPath $customerPath
            $customer.Source | Should -BeExactly 'None'
            $customer.CustomerSource | Should -BeExactly 'File'
            $t = Resolve-AUTarget (Resolve-AUIdentity $script:ArchFacts $customer @($script:Tool32)) $stored $customer
            $t.MatchSection | Should -BeExactly 'Customer'
            $t.MatchRuleId | Should -BeExactly 'c-tool-x86'
        }

        It 'a target resolved by <Step> never counts a sibling that differs only in its tags (<Chosen> / <Sibling>)' -ForEach @(
            foreach ($Step in @('path', 'msi', 'publisher', 'product', 'version', 'arch', 'scope'))
            {
                @{ Step = $Step; Chosen = 'Contoso Tool'; Sibling = 'Contoso Tool (x86)' }
                @{ Step = $Step; Chosen = 'Contoso Tool (x86)'; Sibling = 'Contoso Tool' }
                @{ Step = $Step; Chosen = 'Contoso Tool 64-bit'; Sibling = 'Contoso Tool 32-bit' }
                @{ Step = $Step; Chosen = 'Contoso Tool [EU]'; Sibling = 'Contoso Tool [US]' }
            }
        ) {
            $t = Resolve-AUTarget $script:NoMatch (New-TestStored @{ MatchRuleId = "ps-resolve-$Step"; TargetPattern = (ConvertTo-AUWildcardLiteral $Chosen); ResolvedAppName = $Chosen }) (New-TestMappings -PowerStacks @($script:RuleArp))
            $t.MatchSection | Should -BeExactly 'Retained'
            Get-AUInstallStatus $t @((New-TestApp $Sibling 'Contoso')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
            Get-AUInstallStatus $t @((New-TestApp $Chosen 'Contoso')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
        }

        It 'a target resolved by <Step> still counts a renamed version update: <Chosen> to <Renamed>' -ForEach @(
            foreach ($Step in @('path', 'version', 'arch'))
            {
                @{ Step = $Step; Chosen = 'Contoso Tool 1.0'; Renamed = 'Contoso Tool 1.1' }
                @{ Step = $Step; Chosen = 'Contoso Tool (x86) 1.0'; Renamed = 'Contoso Tool (x86) 1.1' }
                @{ Step = $Step; Chosen = 'Contoso Tool 24.08 (x64)'; Renamed = 'Contoso Tool 24.09 (x64)' }
                @{ Step = $Step; Chosen = 'Contoso Tool (v1.0)'; Renamed = 'Contoso Tool (v1.1)' }
            }
        ) {
            $t = Resolve-AUTarget $script:NoMatch (New-TestStored @{ MatchRuleId = "ps-resolve-$Step"; TargetPattern = (ConvertTo-AUWildcardLiteral $Chosen); ResolvedAppName = $Chosen }) (New-TestMappings -PowerStacks @($script:RuleArp))
            Get-AUInstallStatus $t @((New-TestApp $Renamed 'Contoso Ltd')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
        }

        It 'a target that no D47 step chose keeps today''s normalized match, tags ignored' {
            $t = Resolve-AUTarget $script:NoMatch (New-TestStored @{ MatchRuleId = 'ps-arp-compare'; TargetPattern = 'Contoso Tool'; ResolvedAppName = 'Contoso Tool' }) (New-TestMappings -PowerStacks @($script:RuleArp))
            Get-AUInstallStatus $t @((New-TestApp 'Contoso Tool (x86)' 'Contoso')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
        }

        It 'keeps the review''s install-folder pair on the chosen app: ps-resolve-path, chosen removed, sibling installed' {
            Mock Write-CMTraceLog { }
            $m = New-TestMappings -PowerStacks @($script:RuleArp)
            $facts = New-TestFacts @{ FileCompanyName = 'Contoso'; FileProductName = 'Contoso Tool'; RunPath = 'C:\Program Files\Contoso Tool\tool.exe' }
            $tool64 = New-TestApp 'Contoso Tool' 'Contoso' @{ InstallLocation = 'C:\Program Files\Contoso Tool' }
            $tool32 = New-TestApp 'Contoso Tool (x86)' 'Contoso' @{ InstallLocation = 'C:\Program Files (x86)\Contoso Tool' }
            $first = Resolve-AUTarget (Resolve-AUIdentity $facts $m @($tool64, $tool32)) $null $m
            $first.MatchRuleId | Should -BeExactly 'ps-resolve-path'
            $stored = ConvertTo-AUStoredTarget $first

            $identity = Resolve-AUIdentity $facts $m @($tool32)
            $identity.ResolvedAppName | Should -BeExactly 'Contoso Tool (x86)'
            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.MatchRuleId | Should -BeExactly 'ps-resolve-path'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Tool'
            Get-AUInstallStatus $t @($tool32) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
            Get-AUTargetAppNames $t (New-AUAppIndex @($tool32)) | Should -BeNullOrEmpty
            (ConvertTo-AUStoredTarget $t).ResolvedAppName | Should -BeExactly 'Contoso Tool'

            # Reinstalled: Installed again, on the chosen app only.
            $back = Resolve-AUTarget (Resolve-AUIdentity $facts $m @($tool64, $tool32)) $stored $m
            Get-AUInstallStatus $back @($tool64, $tool32) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
            @(Get-AUTargetAppNames $back (New-AUAppIndex @($tool64, $tool32))) | Should -Be @('Contoso Tool')
        }

        It 'Get-AUTargetAppNames tells apart two targets that differ only in their rule, on one shared index' {
            $index = New-AUAppIndex @($script:Tool32)
            $arp = [pscustomobject]@{ MatchSection = 'Retained'; MatchRuleId = 'ps-arp-compare'; RuleType = 'arpCompare'; InstalledStateDependent = $true; TargetPattern = 'Contoso Tool'; TargetPublisher = 'Contoso'; ResolvedAppName = 'Contoso Tool'; ProductCode = $null; PackageFamily = $null }
            $arch = $arp.PSObject.Copy()
            $arch.MatchRuleId = 'ps-resolve-arch'
            @(Get-AUTargetAppNames $arch $index).Count | Should -Be 0
            @(Get-AUTargetAppNames $arp $index) | Should -Be @('Contoso Tool (x86)')
            @(Get-AUTargetAppNames $arch $index).Count | Should -Be 0
        }

        It 'an identity-rule target resolved by a D47 step counts only the chosen app, not every app its pattern matches' {
            $m = New-TestMappings -PowerStacks @($script:RuleContosoTool)
            $t = Resolve-AUTarget $script:NoMatch (New-TestStored @{ MatchRuleId = 'ps-resolve-arch'; RuleType = 'identity'; TargetPattern = 'Contoso*'; TargetPublisher = 'Contoso*'; ResolvedAppName = 'Contoso Tool' }) $m
            Get-AUInstallStatus $t @((New-TestApp 'Contoso Other' 'Contoso')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
            Get-AUInstallStatus $t @($script:Tool64) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
        }

        It 'an identity-rule target resolved by path still counts the chosen app after an update renames it' {
            $m = New-TestMappings -PowerStacks @($script:RuleContosoTool)
            $t = Resolve-AUTarget $script:NoMatch (New-TestStored @{ MatchRuleId = 'ps-resolve-path'; RuleType = 'identity'; TargetPattern = 'Contoso*'; TargetPublisher = 'Contoso*'; ResolvedAppName = 'Contoso Tool 8.1' }) $m
            Get-AUInstallStatus $t @((New-TestApp 'Contoso Tool 8.2' 'Contoso Ltd')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'Installed'
            Get-AUInstallStatus $t @((New-TestApp 'Contoso Tool 8.2' 'Fabrikam')) (New-TestScopeRead) $script:TestSid | Should -BeExactly 'NotInstalled'
        }
    }

    Context 'Precedence (D38, D30, F15)' {
        It 'a new customer identity match beats a stored PowerStacks target' {
            $m = New-TestMappings -Customer @($script:RuleCustomerBeta) -PowerStacks @($script:RuleArp)
            $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso' }) $m @((New-TestApp 'Contoso Beta' 'Contoso'))
            $t = Resolve-AUTarget $identity (New-TestStored) $m
            $t.MatchSection | Should -BeExactly 'Customer'
            $t.MatchRuleId | Should -BeExactly 'c-tool-1'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Beta'
            $t.RetainedFrom | Should -BeNullOrEmpty
        }

        It 'a customer match on current-file evidence still replaces a stored PowerStacks target and keeps EvidenceUsed CurrentFileAtPath' {
            $m = New-TestMappings -Customer @($script:RuleCustomerBeta) -PowerStacks @($script:RuleArp)
            $identity = Resolve-AUIdentity (New-TestUnverifiedFacts 'Contoso' 'Contoso Tool') $m @((New-TestApp 'Contoso Beta' 'Contoso'))
            $t = Resolve-AUTarget $identity (New-TestStored) $m
            $t.MatchSection | Should -BeExactly 'Customer'
            $t.EvidenceUsed | Should -BeExactly 'CurrentFileAtPath'
        }

        It 'a stored customer target beats a new PowerStacks identity match' {
            # The customer rule's version range doesn't cover this build, so only the PowerStacks rule matches it.
            $m = New-TestMappings -Customer @('{ "id": "c-tool-1", "type": "identity", "when": { "exeName": "tool.exe", "publisher": "Contoso*", "versionMin": "3.0" }, "target": { "displayName": "Contoso Beta*", "publisher": "Contoso*" } }') -PowerStacks @($script:RuleContoso)
            $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso'; FileVersion = '2.0.0.0' }) $m @((New-TestApp 'Contoso Alpha' 'Contoso'))
            $identity.MatchSection | Should -BeExactly 'PowerStacks'
            $identity.EvidenceUsed | Should -BeExactly 'Verified'
            $stored = New-TestStored @{ Section = 'Customer'; MatchRuleId = 'c-tool-1'; RuleType = 'identity'; TargetPattern = 'Contoso Beta*'; TargetPublisher = 'Contoso*'; ResolvedAppName = 'Contoso Beta' }
            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.RetainedFrom | Should -BeExactly 'Customer'
            $t.MatchRuleId | Should -BeExactly 'c-tool-1'
            $t.TargetPattern | Should -BeExactly 'Contoso Beta*'
        }

        It 'a stored PowerStacks target beats an unverified PowerStacks match for a different target, and the conflict is logged (F15)' {
            Mock Write-CMTraceLog { }
            $m = New-TestMappings -PowerStacks @($script:RuleContoso, $script:RuleArp)
            $identity = Resolve-AUIdentity (New-TestUnverifiedFacts 'Contoso' 'Contoso Tool') $m @((New-TestApp 'Contoso Beta' 'Contoso'))
            $identity.MatchSection | Should -BeExactly 'PowerStacks'
            $identity.EvidenceUsed | Should -BeExactly 'CurrentFileAtPath'
            $t = Resolve-AUTarget $identity (New-TestStored) $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.RetainedFrom | Should -BeExactly 'PowerStacks'
            $t.MatchRuleId | Should -BeExactly 'ps-arp-compare'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Alpha'
            $t.EvidenceUsed | Should -BeExactly 'Verified'
            Should -Invoke Write-CMTraceLog -Times 1 -Exactly -ParameterFilter { $Message -like '*kept stored target ps-arp-compare*over CurrentFileAtPath match ps-contoso-1*' }
        }

        It 'a stored PowerStacks target beats an unverified match for the same target, with nothing logged' {
            Mock Write-CMTraceLog { }
            $m = New-TestMappings -PowerStacks @($script:RuleContoso)
            $identity = Resolve-AUIdentity (New-TestUnverifiedFacts 'Contoso' 'Contoso Tool') $m @((New-TestApp 'Contoso Alpha' 'Contoso'))
            $stored = New-TestStored @{ MatchRuleId = 'ps-contoso-1'; RuleType = 'identity'; TargetPattern = 'Contoso*'; TargetPublisher = 'Contoso*' }
            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.EvidenceUsed | Should -BeExactly 'Verified'
            Should -Invoke Write-CMTraceLog -Times 0 -Exactly -ParameterFilter { $Message -like '*kept stored target*' }
        }

        It 'a Verified PowerStacks match for a different target replaces a stored PowerStacks target (F15)' {
            $m = New-TestMappings -PowerStacks @($script:RuleContoso, $script:RuleArp)
            $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso' }) $m @((New-TestApp 'Contoso Beta' 'Contoso'))
            $identity.EvidenceUsed | Should -BeExactly 'Verified'
            $t = Resolve-AUTarget $identity (New-TestStored) $m
            $t.MatchSection | Should -BeExactly 'PowerStacks'
            $t.MatchRuleId | Should -BeExactly 'ps-contoso-1'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Beta'
        }
    }

    Context 'Customer file state (D41, D45)' {
        It 'with the customer file <State>, keeps a stored customer target whose rule ID isn''t loaded' -ForEach @(
            @{ State = 'Invalid'; Raw = '{ "schemaVersion": 1, "customer": ' }
            @{ State = 'TooLarge'; Raw = ('{ "schemaVersion": 1 }' + (' ' * 1048576)) }
        ) {
            $m = New-TestMappings -PowerStacks @($script:RuleContoso) -CustomerRaw $Raw
            $m.CustomerSource | Should -BeExactly $State
            $m.RuleIds.Contains('c-tool-1') | Should -BeFalse
            $stored = New-TestStored @{ Section = 'Customer'; MatchRuleId = 'c-tool-1'; RuleType = 'identity'; TargetPattern = 'Contoso Beta*'; TargetPublisher = 'Contoso*'; ResolvedAppName = 'Contoso Beta' }
            $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso' }) $m @((New-TestApp 'Contoso Alpha' 'Contoso'))
            $identity.MatchSection | Should -BeExactly 'PowerStacks'

            $t = Resolve-AUTarget $identity $stored $m -CustomerRulesUnavailable
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.RetainedFrom | Should -BeExactly 'Customer'
            $t.MatchRuleId | Should -BeExactly 'c-tool-1'

            # An entry with no stored target resolves on our rules.
            $fresh = Resolve-AUTarget $identity $null $m -CustomerRulesUnavailable
            $fresh.MatchSection | Should -BeExactly 'PowerStacks'
            $fresh.MatchRuleId | Should -BeExactly 'ps-contoso-1'
        }

        It 'with the customer file Absent, a stored customer target whose rule is gone re-resolves from our rules' {
            $m = New-TestMappings -PowerStacks @($script:RuleContoso)
            $m.CustomerSource | Should -BeExactly 'Absent'
            $stored = New-TestStored @{ Section = 'Customer'; MatchRuleId = 'c-tool-1'; RuleType = 'identity'; TargetPattern = 'Contoso Beta*'; TargetPublisher = 'Contoso*'; ResolvedAppName = 'Contoso Beta' }
            $identity = Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso' }) $m @((New-TestApp 'Contoso Alpha' 'Contoso'))
            $t = Resolve-AUTarget $identity $stored $m
            $t.MatchSection | Should -BeExactly 'PowerStacks'
            $t.MatchRuleId | Should -BeExactly 'ps-contoso-1'
            $t.ResolvedAppName | Should -BeExactly 'Contoso Alpha'
        }
    }
}

Describe 'ConvertTo-AUStoredTarget' {
    It 'stores a Retained target from Customer with Section Customer, never Retained (F16)' {
        $m = New-TestMappings -Customer @($script:RuleCustomerBeta)
        $retained = Resolve-AUTarget $script:NoMatch (New-TestStored @{ Section = 'Customer'; MatchRuleId = 'c-tool-1'; RuleType = 'identity'; TargetPattern = 'Contoso Beta*'; TargetPublisher = 'Contoso*' }) $m
        $retained.MatchSection | Should -BeExactly 'Retained'
        $s = ConvertTo-AUStoredTarget $retained
        $s.Section | Should -BeExactly 'Customer'
        $s.MatchRuleId | Should -BeExactly 'c-tool-1'
        @($s.PSObject.Properties.Name) | Should -Be @('Section', 'MatchRuleId', 'RuleType', 'TargetPattern', 'TargetPublisher', 'ResolvedAppName', 'ProductCode', 'PackageFamily', 'EvidenceUsed', 'BackgroundUse')
    }

    Context 'BackgroundUse (D53 d, Ruling 13)' {
        BeforeAll {
            $script:RuleOneDrive = '{ "id": "ps-onedrive-2", "type": "identity", "when": { "exeName": "OneDrive.exe", "publisher": "Microsoft Corporation" }, "target": { "displayName": "Microsoft OneDrive", "publisher": "Microsoft Corporation" }, "backgroundUse": true }'
            $script:OneDriveFacts = New-TestFacts @{ ExeName = 'OneDrive.exe'; FileCompanyName = 'Microsoft Corporation'; RunPath = 'C:\Program Files\Microsoft OneDrive\OneDrive.exe' }
        }

        It 'keeps BackgroundUse in the stored target, and a Retained target carries it' {
            $m = New-TestMappings -PowerStacks @($script:RuleOneDrive)
            $t = Resolve-AUTarget (Resolve-AUIdentity $script:OneDriveFacts $m @((New-TestApp 'Microsoft OneDrive' 'Microsoft Corporation'))) $null $m
            $t.MatchSection | Should -BeExactly 'PowerStacks'
            $t.BackgroundUse | Should -BeExactly $true
            $s = ConvertTo-AUStoredTarget $t
            $s.BackgroundUse | Should -BeExactly $true

            # Later run: OneDrive is gone, so the identity has no installed candidate and the stored target is kept.
            $retained = Resolve-AUTarget $script:NoMatch $s $m
            $retained.MatchSection | Should -BeExactly 'Retained'
            $retained.BackgroundUse | Should -BeExactly $true
        }

        It 'reads a stored target from a record without the field as BackgroundUse false' {
            $m = New-TestMappings -PowerStacks @($script:RuleArp)
            $stored = New-TestStored
            $stored.PSObject.Properties.Name | Should -Not -Contain 'BackgroundUse'
            $t = Resolve-AUTarget $script:NoMatch $stored $m
            $t.MatchSection | Should -BeExactly 'Retained'
            $t.BackgroundUse | Should -BeExactly $false
            (ConvertTo-AUStoredTarget $t).BackgroundUse | Should -BeExactly $false
        }

        It 'gives BackgroundUse false for a match by a rule without the flag and for no match' {
            $m = New-TestMappings -PowerStacks @($script:RuleContoso)
            $t = Resolve-AUTarget (Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso' }) $m @((New-TestApp 'Contoso Alpha' 'Contoso'))) $null $m
            $t.MatchSection | Should -BeExactly 'PowerStacks'
            $t.BackgroundUse | Should -BeExactly $false
            (Resolve-AUTarget $null $null $m).BackgroundUse | Should -BeExactly $false
        }
    }

    It 'doesn''t store an unverified PowerStacks identity match (F16, D30)' {
        $m = New-TestMappings -PowerStacks @($script:RuleContoso)
        $t = Resolve-AUTarget (Resolve-AUIdentity (New-TestUnverifiedFacts 'Contoso' 'Contoso Tool') $m @((New-TestApp 'Contoso Alpha' 'Contoso'))) $null $m
        $t.MatchSection | Should -BeExactly 'PowerStacks'
        $t.EvidenceUsed | Should -BeExactly 'CurrentFileAtPath'
        ConvertTo-AUStoredTarget $t | Should -BeNullOrEmpty
    }

    It 'stores a customer match, even on current-file evidence' {
        $m = New-TestMappings -Customer @($script:RuleCustomerBeta)
        $t = Resolve-AUTarget (Resolve-AUIdentity (New-TestUnverifiedFacts 'Contoso' 'Contoso Tool') $m @((New-TestApp 'Contoso Beta' 'Contoso'))) $null $m
        $s = ConvertTo-AUStoredTarget $t
        $s.Section | Should -BeExactly 'Customer'
        $s.EvidenceUsed | Should -BeExactly 'CurrentFileAtPath'
    }

    It 'stores a Verified PowerStacks identity match and an unverified arpCompare match' {
        $m = New-TestMappings -PowerStacks @($script:RuleContoso)
        $verified = Resolve-AUTarget (Resolve-AUIdentity (New-TestFacts @{ FileCompanyName = 'Contoso' }) $m @((New-TestApp 'Contoso Alpha' 'Contoso'))) $null $m
        (ConvertTo-AUStoredTarget $verified).Section | Should -BeExactly 'PowerStacks'

        $arp = New-TestMappings -PowerStacks @($script:RuleArp)
        $unverified = Resolve-AUTarget (Resolve-AUIdentity (New-TestUnverifiedFacts 'Contoso' 'Contoso Alpha') $arp @((New-TestApp 'Contoso Alpha' 'Contoso'))) $null $arp
        $unverified.RuleType | Should -BeExactly 'arpCompare'
        (ConvertTo-AUStoredTarget $unverified).MatchRuleId | Should -BeExactly 'ps-arp-compare'
    }

    It 'stores nothing for no target' {
        ConvertTo-AUStoredTarget $script:NoMatch | Should -BeNullOrEmpty
        ConvertTo-AUStoredTarget $null | Should -BeNullOrEmpty
    }

    It 'no Task 7 function or field references ARP history (D17)' {
        $text = [IO.File]::ReadAllText((Resolve-Path "$PSScriptRoot\..\..\Intune_Windows_Inventory.ps1").Path)
        foreach ($Name in @('Get-AUStoredTargetSection', 'Test-AUSameTarget', 'Resolve-AUTarget', 'ConvertTo-AUStoredTarget', 'Get-AUInstallStatus'))
        {
            $body = [regex]::Match($text, "(?ms)^function $Name\r?\n.*?^\}#endfunction").Value
            $body | Should -Not -BeNullOrEmpty
            $body | Should -Not -Match 'LastSeenInArp|ArpHistory|UninstallDate|PreviouslyInstalled'
        }
    }
}
