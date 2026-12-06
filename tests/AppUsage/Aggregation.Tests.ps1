BeforeAll {
    . "$PSScriptRoot\_Import.ps1"

    $script:UserA = 'S-1-12-1-1111111111-2222222222-3333333333-4444444444'
    $script:UserB = 'S-1-5-21-1111111111-2222222222-3333333333-1002'
    $script:SystemSid = 'S-1-5-18'
    $script:MappingsCount = 0

    function New-TestUtc([string]$Text)
    {
        return [datetime]::SpecifyKind([datetime]::ParseExact($Text, 'yyyy-MM-ddTHH:mm:ss', [Globalization.CultureInfo]::InvariantCulture), [DateTimeKind]::Utc)
    }

    $script:Watching = New-TestUtc '2026-10-01T00:00:00'
    $script:Yesterday = New-TestUtc '2026-11-20T15:30:00'
    $script:Today = New-TestUtc '2026-11-21T09:45:12'

    # Facts in the Task 14 shape. A verified GUI build by default; pass overrides as a hashtable.
    function New-TestFacts([hashtable]$Values = @{})
    {
        $Facts = [ordered]@{
            ExeName         = 'alpha.exe'
            RunPath         = 'C:\Program Files\Contoso\Alpha\alpha.exe'
            LocationClass   = 'ProgramFiles'
            FileDescription = 'Contoso Alpha'
            FileProductName = 'Contoso Alpha'
            FileCompanyName = 'Contoso'
            FileVersion     = '1.0.0.0'
            ProductVersion  = '1.0.0.0'
            FactsVerified   = $true
            Subsystem       = 'GUI'
            MsiProductCode  = $null
            PackageFamily   = $null
            IsServiceBinary = $false
            UserSid         = $script:UserA
            PathEvidence    = $null
        }
        foreach ($Key in $Values.Keys) { $Facts[$Key] = $Values[$Key] }
        return [pscustomobject]$Facts
    }

    # An installed-app entry in the Task 13 shape (internal, with Scope). Machine scope by default.
    function New-TestApp([string]$Name, [string]$Publisher = 'Contoso', [hashtable]$Values = @{})
    {
        $App = [ordered]@{
            DisplayName     = $Name
            Publisher       = $Publisher
            DisplayVersion  = '1.0'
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

    # A de-duplicated inventory entry (ConvertTo-AUInventoryApps shape) for an installed app.
    function ConvertTo-TestInventory([object[]]$Apps)
    {
        $Seen = @{}
        foreach ($App in $Apps)
        {
            if ($Seen.ContainsKey($App.DisplayName)) { continue }
            $Seen[$App.DisplayName] = $true
            [pscustomobject][ordered]@{
                AppName             = $App.DisplayName
                AppVersion          = $App.DisplayVersion
                AppPublisher        = $App.Publisher
                AppType             = 'Win32'
                AppInstallDate      = '01-09-2026'
                AppUninstallString  = $null
                AppUninstallRegPath = $null
            }
        }
    }

    # A Resolve-AUTarget result for the named app: a PowerStacks identity match by default.
    function New-TestTarget([string]$Name = 'Contoso Alpha', [hashtable]$Values = @{})
    {
        $Target = [ordered]@{
            TargetPattern           = $Name
            TargetPublisher         = 'Contoso'
            ResolvedAppName         = $Name
            ProductCode             = $null
            PackageFamily           = $null
            MatchSection            = 'PowerStacks'
            MatchRuleId             = 'ps-contoso-1'
            RuleType                = 'identity'
            InstalledStateDependent = $false
            EvidenceUsed            = 'Verified'
            CandidateTargets        = $null
            RetainedFrom            = $null
        }
        foreach ($Key in $Values.Keys) { $Target[$Key] = $Values[$Key] }
        return [pscustomobject]$Target
    }

    # An unresolved target: no match, with the given candidate DisplayNames (D47 survivors).
    function New-TestUnresolved([string[]]$Candidates = $null)
    {
        return New-TestTarget '' @{ TargetPattern = $null; TargetPublisher = $null; ResolvedAppName = $null; MatchSection = 'None'; MatchRuleId = $null; RuleType = $null; EvidenceUsed = 'None'; CandidateTargets = $Candidates }
    }

    function New-TestClassification([string]$IgnoreRuleId = $null, [string]$ClassificationRuleId = $null)
    {
        return [pscustomobject]@{ RuleRole = $null; ClassificationRuleId = $ClassificationRuleId; Ignored = [bool]$IgnoreRuleId; IgnoreRuleId = $IgnoreRuleId }
    }

    # A ledger entry with this run's Target, Classification, Role, UserType, and InstallStatus attached
    # (the shape Invoke-AppUsage builds). User A, matched to Contoso Alpha, nothing run, by default.
    function New-TestEntry([hashtable]$Values = @{})
    {
        $Entry = [ordered]@{
            UserSid                = $script:UserA
            ExeInfo                = '!!alpha.exe!2026/10/01:00:00:00!1a2b3!'
            ExeName                = 'alpha.exe'
            FirstSeen              = $script:Watching
            Counted                = @{}
            ArchivedFocus          = [double]0
            ArchivedInput          = [double]0
            LastFocusOrInputTime   = $null
            LastInteractiveRunTime = $null
            LastRanTime            = $null
            Facts                  = (New-TestFacts)
            FactsVerified          = $true
            StoredTarget           = $null
            FocusTotal             = [double]0
            Target                 = (New-TestTarget)
            Classification         = (New-TestClassification)
            Role                   = 'App'
            UserType               = 'CloudOnly'
            InstallStatus          = 'Installed'
        }
        foreach ($Key in $Values.Keys) { $Entry[$Key] = $Values[$Key] }
        return [pscustomobject]$Entry
    }

    # An entry the user focused at the given time.
    function New-TestUsedEntry([datetime]$When, [hashtable]$Values = @{})
    {
        $Base = @{ LastFocusOrInputTime = $When; LastInteractiveRunTime = $When; LastRanTime = $When; FocusTotal = [double]120 }
        foreach ($Key in $Values.Keys) { $Base[$Key] = $Values[$Key] }
        return New-TestEntry $Base
    }

    function New-TestScopeRead([hashtable]$Values = @{})
    {
        $Read = @{ Machine = 'Read'; $script:UserA = 'Read'; $script:UserB = 'Read'; $script:SystemSid = 'Read' }
        foreach ($Key in $Values.Keys) { $Read[$Key] = $Values[$Key] }
        return $Read
    }

    # Runs Get-AUAppUsage the way Invoke-AppUsage does: known exes from Get-AUKnownExes unless given.
    function Invoke-TestAppUsage
    {
        param (
            [object[]]$Entries = @(),
            [object[]]$Apps = @((New-TestApp 'Contoso Alpha')),
            [hashtable]$Known = $null,
            [object]$WatchingSince = $script:Watching,
            [hashtable]$ScopeRead = (New-TestScopeRead),
            [bool]$CollectionOk = $true,
            [hashtable]$ComponentApps = $null
        )
        if ($null -eq $Known) { $Known = Get-AUKnownExes $Apps @{} $null $Entries }
        # ComponentApps only when a test gives it (D53 e).
        $More = @{}
        if ($null -ne $ComponentApps) { $More['ComponentApps'] = $ComponentApps }
        return Get-AUAppUsage -Entries $Entries -InventoryApps @(ConvertTo-TestInventory $Apps) -KnownExesByApp $Known -WatchingSince $WatchingSince -ScopeRead $ScopeRead -Apps $Apps -CollectionOk $CollectionOk @More
    }

    function New-TestKnown([hashtable]$Values)
    {
        $Known = New-Object Collections.Hashtable ([StringComparer]::OrdinalIgnoreCase)
        foreach ($Key in $Values.Keys)
        {
            $Set = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach ($Exe in @($Values[$Key])) { [void]$Set.Add($Exe) }
            $Known[$Key] = $Set
        }
        return $Known
    }

    # The whole Get-AUMappings result, built through the real loader from PowerStacks rule JSON texts.
    function New-TestMappings([string[]]$PowerStacks, [string[]]$Classification = @())
    {
        $script:MappingsCount++
        $Dir = Join-Path 'TestDrive:\' "mappings$($script:MappingsCount)"
        New-Item -ItemType Directory -Path $Dir -Force | Out-Null
        $Dir = (Resolve-Path $Dir).ProviderPath
        $Json = '{ "schemaVersion": 1, "powerStacks": { "version": "test", "identityRules": [' + ($PowerStacks -join ',') + '], "classificationRules": [' + ($Classification -join ',') + '] } }'
        [IO.File]::WriteAllText((Join-Path $Dir 'powerstacks-mappings.json'), $Json)
        $Result = Get-AUMappings -Embedded '' -BesideDir $Dir -CustomerPath (Join-Path $Dir 'customer-mappings.json')
        if ($Result.Errors.Count -gt 0) { throw "Test mappings are invalid: $($Result.Errors -join ' | ')" }
        return $Result
    }

    $script:AppFields = @('AppLastUsedDate', 'AppUsageStatus', 'AppLastRanDate', 'AppInFocusSeconds', 'AppUsersWithUse', 'AppMappedExeCount', 'AppRunsAsService')
    $script:ExeFields = @('ExeInfo', 'ExeName', 'RunPath', 'LocationClass', 'FileDescription', 'FileProductName', 'FileCompanyName', 'FileVersion', 'ProductVersion', 'FactsVerified',
        'EvidenceCompanyName', 'EvidenceProductName', 'EvidenceSource', 'Subsystem', 'Role', 'ClassificationRuleId', 'ResolvedAppName', 'TargetPattern', 'Publisher', 'ProductCode',
        'MappingSection', 'MappingRuleId', 'InstallStatus', 'FirstSeen', 'LastUsedTime', 'LastRanTime', 'InFocusSeconds', 'UsersWithUse', 'RanAsSystemOnly')
}

Describe 'Get-AUAppUsage across users (D19)' {
    It 'gives one result with the latest use, both users, and Used when user A used it yesterday and user B today' {
        $entries = @(
            (New-TestUsedEntry $script:Yesterday)
            (New-TestUsedEntry $script:Today @{ UserSid = $script:UserB; UserType = 'Domain' })
        )
        $result = Invoke-TestAppUsage -Entries $entries
        $result.Count | Should -Be 1
        $value = $result['Contoso Alpha']
        $value.AppLastUsedDate | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
        $value.AppUsersWithUse | Should -Be 2
        $value.AppUsageStatus | Should -BeExactly 'Used'
        $value.AppLastRanDate | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
        $value.AppInFocusSeconds | Should -Be 240
        $value.AppMappedExeCount | Should -Be 1
        $value.AppRunsAsService | Should -BeFalse
    }

    It 'keys the result by inventory DisplayName, ignoring case, with exactly the seven fields' {
        $result = Invoke-TestAppUsage -Entries @((New-TestUsedEntry $script:Today))
        $result['CONTOSO ALPHA'] | Should -Not -BeNullOrEmpty
        @($result['Contoso Alpha'].PSObject.Properties.Name) | Should -Be $script:AppFields
    }

    It 'is Used when user A used it and user B only ran it in the background' {
        $entries = @(
            (New-TestUsedEntry $script:Yesterday)
            (New-TestEntry @{ UserSid = $script:UserB; UserType = 'Domain'; LastInteractiveRunTime = $script:Today; LastRanTime = $script:Today })
        )
        $value = (Invoke-TestAppUsage -Entries $entries)['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'Used'
        $value.AppUsersWithUse | Should -Be 1
        $value.AppLastUsedDate | Should -BeExactly '2026-11-20T15:30:00.0000000Z'
        $value.AppLastRanDate | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
    }

    It 'is Used for a CLI tool with zero focus run by a user, dated at that run in the V71 format' {
        $run = New-TestUtc '2026-11-18T09:15:00'
        $git = New-TestEntry @{ ExeInfo = '!!git.exe!2026/10/08:00:00:00!3c4d5!'; ExeName = 'git.exe'; Role = 'CLI'; LastInteractiveRunTime = $run; LastRanTime = $run; Target = (New-TestTarget 'Git' @{ TargetPublisher = 'The Git Development Community' }) }
        $value = (Invoke-TestAppUsage -Entries @($git) -Apps @((New-TestApp 'Git' 'The Git Development Community')))['Git']
        $value.AppUsageStatus | Should -BeExactly 'Used'
        $value.AppLastUsedDate | Should -BeExactly '2026-11-18T09:15:00.0000000Z'
        $value.AppInFocusSeconds | Should -Be 0
        $value.AppUsersWithUse | Should -Be 1
    }

    It 'is RanNotUsed for SYSTEM-only runs, even with focus recorded' {
        $agent = New-TestEntry @{ UserSid = $script:SystemSid; UserType = 'System'; LastFocusOrInputTime = $script:Today; LastInteractiveRunTime = $script:Today; LastRanTime = $script:Today; FocusTotal = [double]30 }
        $value = (Invoke-TestAppUsage -Entries @($agent))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'RanNotUsed'
        $value.AppLastUsedDate | Should -BeNullOrEmpty
        $value.AppUsersWithUse | Should -Be 0
        $value.AppLastRanDate | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
        $value.AppInFocusSeconds | Should -Be 0
    }

    It 'counts focus and users only for interactive users with a SID' {
        $entries = @(
            (New-TestUsedEntry $script:Today)
            (New-TestUsedEntry $script:Today @{ UserSid = ''; UserType = 'CloudOnly' })
            (New-TestEntry @{ UserSid = 'S-1-5-19'; UserType = 'Service'; LastRanTime = $script:Today; FocusTotal = [double]50 })
            (New-TestEntry @{ UserSid = 'S-1-5-99'; UserType = 'Unknown'; LastRanTime = $script:Today; FocusTotal = [double]70 })
        )
        $value = (Invoke-TestAppUsage -Entries $entries)['Contoso Alpha']
        $value.AppUsersWithUse | Should -Be 1
        $value.AppInFocusSeconds | Should -Be 240
        $out = (ConvertTo-AUExeUsage $entries)[0]
        $out.UsersWithUse | Should -Be 1
        $out.InFocusSeconds | Should -Be 240
    }

    It 'is NotUsed when its exes are known and none ran' {
        $value = (Invoke-TestAppUsage -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe' }))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'NotUsed'
        $value.AppLastUsedDate | Should -BeNullOrEmpty
        $value.AppLastRanDate | Should -BeNullOrEmpty
        $value.AppInFocusSeconds | Should -Be 0
        $value.AppUsersWithUse | Should -Be 0
        $value.AppMappedExeCount | Should -Be 0
        $value.AppRunsAsService | Should -BeFalse
    }

    It 'is NoExeMapped when no exe is known for it' {
        (Invoke-TestAppUsage)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
    }

    It 'leaves every field blank, never NotUsed, when App Usage failed (F24)' {
        $apps = @((New-TestApp 'Contoso Alpha'), (New-TestApp 'Contoso Beta'))
        $result = Invoke-TestAppUsage -Apps $apps -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe'; 'Contoso Beta' = 'beta.exe' }) -CollectionOk $false
        $result.Count | Should -Be 2
        foreach ($Name in @('Contoso Alpha', 'Contoso Beta'))
        {
            foreach ($Field in $script:AppFields) { $result[$Name].$Field | Should -BeNullOrEmpty -Because "$Name $Field" }
        }
    }

    It 'credits a renamed update through the target-app test (arpCompare normalized name)' {
        $target = New-TestTarget 'Contoso Alpha 1.0' @{ TargetPattern = 'Contoso Alpha 1.0'; RuleType = 'arpCompare'; InstalledStateDependent = $true; MatchRuleId = 'ps-arp-compare' }
        $value = (Invoke-TestAppUsage -Entries @((New-TestUsedEntry $script:Today @{ Target = $target })) -Apps @((New-TestApp 'Contoso Alpha 1.1')))['Contoso Alpha 1.1']
        $value.AppUsageStatus | Should -BeExactly 'Used'
    }

    It 'credits a Store package entry (no ExeName) by its package family' {
        $family = 'Contoso.Notes_8wekyb3d8bbwe'
        $entry = New-TestUsedEntry $script:Today @{ ExeInfo = 'Contoso.Notes_1.2.3.0_x64__8wekyb3d8bbwe'; ExeName = $null; Facts = (New-TestFacts @{ ExeName = $null; RunPath = $null; PackageFamily = $family }); Target = (New-TestTarget 'Contoso Notes' @{ PackageFamily = $family; RuleType = 'ownership'; InstalledStateDependent = $true; MatchRuleId = 'ps-own-store' }) }
        $apps = @((New-TestApp 'Contoso Notes' 'Contoso' @{ PackageFamily = $family }))
        $value = (Invoke-TestAppUsage -Entries @($entry) -Apps $apps)['Contoso Notes']
        $value.AppUsageStatus | Should -BeExactly 'Used'
        $value.AppMappedExeCount | Should -Be 1
    }

    It 'leaves out a date that is not UTC instead of throwing' {
        $local = [datetime]::SpecifyKind($script:Today, [DateTimeKind]::Unspecified)
        $value = (Invoke-TestAppUsage -Entries @((New-TestUsedEntry $script:Yesterday @{ LastRanTime = $local })))['Contoso Alpha']
        $value.AppLastRanDate | Should -BeNullOrEmpty
        $value.AppLastUsedDate | Should -BeExactly '2026-11-20T15:30:00.0000000Z'
    }
}

Describe 'Get-AUAppUsage with a target resolved among siblings (D47, F11, I2)' {
    It 'credits none of the chosen app''s use to a sibling that stays installed after the chosen app is removed (<RuleId>)' -ForEach @(
        @{ RuleId = 'ps-resolve-arch' }, @{ RuleId = 'ps-resolve-path' }
    ) {
        $apps = @((New-TestApp 'Contoso Tool (x86)' 'Contoso' @{ Architecture = 'x86' }))
        $target = New-TestTarget 'Contoso Tool' @{ MatchSection = 'Retained'; RetainedFrom = 'PowerStacks'; MatchRuleId = $RuleId; RuleType = 'arpCompare'; InstalledStateDependent = $true }
        $tool = New-TestUsedEntry $script:Today @{ ExeInfo = '!!tool.exe!2026/09/15:00:00:00!aaaa1!'; ExeName = 'tool.exe'; Target = $target; InstallStatus = 'NotInstalled' }
        $value = (Invoke-TestAppUsage -Entries @($tool) -Apps $apps)['Contoso Tool (x86)']
        $value.AppUsageStatus | Should -BeExactly 'NoExeMapped'
        $value.AppLastUsedDate | Should -BeNullOrEmpty
        $value.AppInFocusSeconds | Should -Be 0
        $value.AppMappedExeCount | Should -Be 0
    }
}

Describe 'Get-AUAppUsage Ambiguous (D30, D47)' {
    BeforeAll {
        $script:ViewerApps = @((New-TestApp 'Contoso Viewer'), (New-TestApp 'Contoso Viewer Pro'))
        $script:ViewerKnown = New-TestKnown @{ 'Contoso Viewer' = 'viewer.exe'; 'Contoso Viewer Pro' = 'viewerpro.exe' }
        $script:Unresolved = New-TestUsedEntry $script:Today @{ ExeInfo = '!!viewer.exe!2026/08/01:00:00:00!bbbb2!'; ExeName = 'viewer.exe'; Role = 'Unmapped'; InstallStatus = 'Unmapped'; Target = (New-TestUnresolved @('Contoso Viewer', 'Contoso Viewer Pro')) }
    }

    It 'is Ambiguous, never NotUsed, for each candidate of an unresolved exe that ran' {
        $result = Invoke-TestAppUsage -Entries @($script:Unresolved) -Apps $script:ViewerApps -Known $script:ViewerKnown
        $result['Contoso Viewer'].AppUsageStatus | Should -BeExactly 'Ambiguous'
        $result['Contoso Viewer Pro'].AppUsageStatus | Should -BeExactly 'Ambiguous'
        $result['Contoso Viewer'].AppUsersWithUse | Should -Be 0
    }

    It 'is Ambiguous even when the candidate has no known exes (over NoExeMapped)' {
        $result = Invoke-TestAppUsage -Entries @($script:Unresolved) -Apps $script:ViewerApps -Known (New-TestKnown @{})
        $result['Contoso Viewer'].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'is Used for a candidate that also has a matched exe with credited use' {
        $pro = New-TestUsedEntry $script:Yesterday @{ ExeInfo = '!!viewerpro.exe!2026/08/01:00:00:00!cccc3!'; ExeName = 'viewerpro.exe'; Target = (New-TestTarget 'Contoso Viewer Pro') }
        $result = Invoke-TestAppUsage -Entries @($script:Unresolved, $pro) -Apps $script:ViewerApps -Known $script:ViewerKnown
        $result['Contoso Viewer'].AppUsageStatus | Should -BeExactly 'Ambiguous'
        $result['Contoso Viewer Pro'].AppUsageStatus | Should -BeExactly 'Used'
    }
}

Describe 'Get-AUAppUsage known exe that ran unmatched (D30)' {
    BeforeAll {
        $script:AlphaCode = '{11111111-1111-1111-1111-111111111111}'
        $script:AlphaApps = @((New-TestApp 'Contoso Alpha' 'Contoso' @{ ProductCode = $script:AlphaCode }))
        # An unverified alpha.exe build that ran today with focus: MSI ownership needs a verified build,
        # so it stays unmatched with no candidates.
        function New-TestUnmatchedRun([string]$ExeName = 'alpha.exe', [hashtable]$Values = @{})
        {
            $Base = @{ UserSid = $script:UserB; UserType = 'Domain'; ExeInfo = "!!$ExeName!2026/11/01:00:00:00!77777!"; ExeName = $ExeName; Role = 'Unmapped'; InstallStatus = 'Unmapped'; Target = (New-TestUnresolved); Facts = (New-TestFacts @{ ExeName = $ExeName; FactsVerified = $false; FileVersion = $null; FileCompanyName = $null }); FactsVerified = $false; FocusTotal = [double]600 }
            foreach ($Key in $Values.Keys) { $Base[$Key] = $Values[$Key] }
            return New-TestUsedEntry $script:Today $Base
        }
    }

    It 'is Ambiguous, not NotUsed, when an exe Windows Installer lists for the app ran unmatched' {
        $run = New-TestUnmatchedRun
        $known = Get-AUKnownExes $script:AlphaApps @{ 'c:\program files\contoso\alpha\alpha.exe' = $script:AlphaCode } $null @($run)
        @($known['Contoso Alpha']) | Should -Be @('alpha.exe')
        (Invoke-TestAppUsage -Entries @($run) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'is Ambiguous when an exe an identity rule names for the app ran unmatched' {
        $mappings = New-TestMappings @('{ "id": "ps-alpha-1", "type": "identity", "when": { "exeName": "alpha.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Alpha", "publisher": "Contoso*" } }')
        $run = New-TestUnmatchedRun
        $known = Get-AUKnownExes $script:AlphaApps @{} $mappings @($run)
        (Invoke-TestAppUsage -Entries @($run) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'is Ambiguous when an earlier, matched build of the exe is known and a new build ran unmatched' {
        $old = New-TestEntry @{ ExeInfo = '!!alpha.exe!2026/06/01:00:00:00!11111!'; LastRanTime = (New-TestUtc '2026-09-01T00:00:00') }
        $run = New-TestUnmatchedRun
        $entries = @($old, $run)
        $value = (Invoke-TestAppUsage -Entries $entries -Apps $script:AlphaApps -Known (Get-AUKnownExes $script:AlphaApps @{} $null $entries))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'Ambiguous'
        $value.AppMappedExeCount | Should -Be 1
    }

    It 'matches an unmatched run against a wildcard exeName with -like' {
        $mappings = New-TestMappings @('{ "id": "ps-alpha-2", "type": "identity", "when": { "exeName": "contoso*.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Alpha", "publisher": "Contoso*" } }')
        $known = Get-AUKnownExes $script:AlphaApps @{} $mappings @()
        @($known['Contoso Alpha']) | Should -Be @('contoso*.exe')
        (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun 'contosoalpha.exe')) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Ambiguous'
        (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun 'fabrikam.exe')) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'is Ambiguous when the known exe ran unmatched only as SYSTEM' {
        $run = New-TestUnmatchedRun 'alpha.exe' @{ UserSid = $script:SystemSid; UserType = 'System' }
        $value = (Invoke-TestAppUsage -Entries @($run) -Apps $script:AlphaApps -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe' }))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'treats a Windows Installer name holding [ as literal: an unmatched run of that name is Ambiguous, without throwing' {
        $run = New-TestUnmatchedRun 'alpha[.exe'
        $known = Get-AUKnownExes $script:AlphaApps @{ 'c:\program files\contoso\alpha\alpha[.exe' = $script:AlphaCode } $null @($run)
        { Invoke-TestAppUsage -Entries @($run) -Apps $script:AlphaApps -Known $known } | Should -Not -Throw
        (Invoke-TestAppUsage -Entries @($run) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Ambiguous'
        (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun 'beta.exe')) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'treats a Windows Installer name <Name> as literal: it matches itself and nothing else, without throwing' -ForEach @(
        @{ Name = 'a`[b].exe' }
        @{ Name = 'a`[b.exe' }
    ) {
        $known = Get-AUKnownExes $script:AlphaApps @{ ('c:\program files\contoso\alpha\' + $Name) = $script:AlphaCode } $null @()
        { Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun $Name)) -Apps $script:AlphaApps -Known $known } | Should -Not -Throw
        (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun $Name)) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Ambiguous'
        foreach ($Other in @('a`b.exe', 'ab.exe', 'a[b].exe', 'a`].exe', 'a``[b].exe'))
        {
            (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun $Other)) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed' -Because $Other
        }
    }

    It 'treats a literal foo[1].exe as literal: an unmatched foo1.exe does not match it' {
        $known = Get-AUKnownExes $script:AlphaApps @{ 'c:\program files\contoso\alpha\foo[1].exe' = $script:AlphaCode } $null @()
        (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun 'foo1.exe')) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed'
        (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun 'foo[1].exe')) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'treats a matched exe name holding [ as literal too' {
        $old = New-TestEntry @{ ExeInfo = '!!foo[1].exe!2026/06/01:00:00:00!11111!'; ExeName = 'foo[1].exe'; LastRanTime = (New-TestUtc '2026-09-01T00:00:00') }
        $entries = @($old, (New-TestUnmatchedRun 'foo1.exe'))
        $known = Get-AUKnownExes $script:AlphaApps @{} $null $entries
        (Invoke-TestAppUsage -Entries $entries -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'never throws on a known-exe pattern that will not parse' {
        { $script:BadPattern = (Invoke-TestAppUsage -Entries @((New-TestUnmatchedRun 'beta.exe')) -Apps $script:AlphaApps -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha[.exe' }))['Contoso Alpha'] } | Should -Not -Throw
        $script:BadPattern.AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'stays NotUsed when the unmatched run is ignored, has another name, or ran before WatchingSince' {
        $known = New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe' }
        $ignored = New-TestUnmatchedRun 'alpha.exe' @{ Classification = (New-TestClassification 'ps-ignore-1') }
        $other = New-TestUnmatchedRun 'beta.exe'
        $early = New-TestUnmatchedRun 'alpha.exe' @{ LastRanTime = (New-TestUtc '2026-09-01T00:00:00'); LastFocusOrInputTime = (New-TestUtc '2026-09-01T00:00:00'); LastInteractiveRunTime = (New-TestUtc '2026-09-01T00:00:00') }
        foreach ($Entry in @($ignored, $other, $early))
        {
            (Invoke-TestAppUsage -Entries @($Entry) -Apps $script:AlphaApps -Known $known)['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed' -Because $Entry.ExeInfo
        }
    }

    It 'keeps NotUsed for an app whose known exe ran but resolved to another app (sample 11)' {
        $apps = @((New-TestApp 'Fabrikam Studio 7' 'Fabrikam' @{ ProductCode = '{77777777-7777-7777-7777-777777777777}' }), (New-TestApp 'Fabrikam Studio Pro 7' 'Fabrikam'))
        $editor = New-TestUsedEntry $script:Today @{ ExeInfo = '!!editor.exe!2026/09/15:00:00:00!cccc3!'; ExeName = 'editor.exe'; Target = (New-TestTarget 'Fabrikam Studio Pro 7' @{ TargetPublisher = 'Fabrikam'; MatchRuleId = 'ps-resolve-path' }) }
        $known = Get-AUKnownExes $apps @{ 'c:\program files\fabrikam\studio\editor.exe' = '{77777777-7777-7777-7777-777777777777}' } $null @($editor)
        $result = Invoke-TestAppUsage -Entries @($editor) -Apps $apps -Known $known
        $result['Fabrikam Studio 7'].AppUsageStatus | Should -BeExactly 'NotUsed'
        $result['Fabrikam Studio Pro 7'].AppUsageStatus | Should -BeExactly 'Used'
    }
}

Describe 'Get-AUAppUsage with the shipped and example rules (final review A)' {
    BeforeAll {
        $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
        $script:Shipped = Get-AUMappings -Embedded '' -BesideDir $RepoRoot -CustomerPath (Join-Path $TestDrive 'no-customer-mappings.json')
        # The example customer file, loaded as the customer file through the real loader.
        $script:WithExample = Get-AUMappings -Embedded '' -BesideDir $RepoRoot -CustomerPath (Join-Path $RepoRoot 'customer-mappings.example.json')
        $script:Stable = New-TestApp 'Microsoft Visual Studio Code (User)' 'Microsoft Corporation' @{ Scope = $script:UserA; InstallLocation = 'C:\Users\a\AppData\Local\Programs\Microsoft VS Code\' }
        $script:Insiders = New-TestApp 'Microsoft Visual Studio Code - Insiders (User)' 'Microsoft Corporation' @{ Scope = $script:UserA; InstallLocation = 'C:\Users\a\AppData\Local\Programs\Microsoft VS Code Insiders\' }

        # An entry user A used today, matched and classified the way Invoke-AppUsage does it.
        function New-TestRuleEntry([pscustomobject]$Facts, [object[]]$Apps, [pscustomobject]$Mappings = $script:Shipped, [hashtable]$Values = @{})
        {
            $Identity = Resolve-AUIdentity -Facts $Facts -Mappings $Mappings -InstalledApps $Apps
            $Target = Resolve-AUTarget -Identity $Identity -StoredTarget $null -Mappings $Mappings
            $Classification = Get-AUClassification -Facts $Facts -Mappings $Mappings -MatchSection $Target.MatchSection
            $Role = Get-AURole -Facts $Facts -Target $Target -Classification $Classification -InstalledApps $Apps
            $Exe = [string]$Facts.ExeName
            $Entry = @{ ExeInfo = "!!$Exe!2026/11/01:00:00:00!1a2b!"; ExeName = $Exe; Facts = $Facts; FactsVerified = $Facts.FactsVerified; Target = $Target; Classification = $Classification; Role = $Role }
            foreach ($Key in $Values.Keys) { $Entry[$Key] = $Values[$Key] }
            return New-TestUsedEntry $script:Today $Entry
        }

        function New-TestCodeFacts([string]$Exe, [string]$Folder, [string]$Product)
        {
            $Path = "C:\Users\a\AppData\Local\Programs\$Folder\$Exe"
            return New-TestFacts @{ ExeName = $Exe; RunPath = $Path; LocationClass = (Get-AULocationClass $Path); FileDescription = $Product; FileProductName = $Product; FileCompanyName = 'Microsoft Corporation'; FileVersion = '1.96.0'; ProductVersion = '1.96.0' }
        }

        function Get-TestRuleUsage([object[]]$Entries, [object[]]$Apps, [hashtable]$MsiFileMap = @{}, [pscustomobject]$Mappings = $script:Shipped)
        {
            $Known = Get-AUKnownExes $Apps $MsiFileMap $Mappings $Entries
            return Invoke-TestAppUsage -Entries $Entries -Apps $Apps -Known $Known
        }
    }

    It 'reports VS Code Insiders Used, never NotUsed, when it is the only VS Code and in daily use (Critical 1)' {
        $apps = @($script:Insiders)
        $insiders = New-TestRuleEntry (New-TestCodeFacts 'Code - Insiders.exe' 'Microsoft VS Code Insiders' 'Visual Studio Code - Insiders') $apps
        # Its own install folder maps it first (Ruling 11); the named rule maps it when there's none.
        $insiders.Target.MatchRuleId | Should -BeExactly 'ps-own-folder'
        (Get-TestRuleUsage @($insiders) $apps)[$script:Insiders.DisplayName].AppUsageStatus | Should -BeExactly 'Used'
        $noFolder = $script:Insiders.PSObject.Copy()
        $noFolder.InstallLocation = $null
        $insiders = New-TestRuleEntry (New-TestCodeFacts 'Code - Insiders.exe' 'Microsoft VS Code Insiders' 'Visual Studio Code - Insiders') @($noFolder)
        $insiders.Target.MatchRuleId | Should -BeExactly 'ps-vscode-insiders-1'
        (Get-TestRuleUsage @($insiders) @($noFolder))[$noFolder.DisplayName].AppUsageStatus | Should -BeExactly 'Used'
    }

    It 'credits stable VS Code and Insiders each with their own use when both are installed' {
        $apps = @($script:Stable, $script:Insiders)
        $stable = New-TestRuleEntry (New-TestCodeFacts 'Code.exe' 'Microsoft VS Code' 'Visual Studio Code') $apps
        $insiders = New-TestRuleEntry (New-TestCodeFacts 'Code - Insiders.exe' 'Microsoft VS Code Insiders' 'Visual Studio Code - Insiders') $apps
        $stable.Target.ResolvedAppName | Should -BeExactly $script:Stable.DisplayName
        $insiders.Target.ResolvedAppName | Should -BeExactly $script:Insiders.DisplayName
        $onlyInsiders = Get-TestRuleUsage @($insiders) $apps
        $onlyInsiders[$script:Insiders.DisplayName].AppUsageStatus | Should -BeExactly 'Used'
        $onlyInsiders[$script:Stable.DisplayName].AppUsageStatus | Should -BeExactly 'NotUsed'
        $onlyStable = Get-TestRuleUsage @($stable) $apps
        $onlyStable[$script:Stable.DisplayName].AppUsageStatus | Should -BeExactly 'Used'
        $onlyStable[$script:Insiders.DisplayName].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'is Ambiguous, never NotUsed, for Office 2016 (MSI) when an unverified Word build is matched to Microsoft 365 Apps, which is not installed (A2)' {
        $code = '{90160000-0011-0000-1000-0000000FF1CE}'
        $apps = @((New-TestApp 'Microsoft Office Professional Plus 2016' 'Microsoft Corporation' @{ ProductCode = $code; InstallLocation = 'C:\Program Files\Microsoft Office\' }))
        $facts = New-TestFacts @{ ExeName = 'WINWORD.EXE'; RunPath = 'C:\Program Files\Microsoft Office\Office16\WINWORD.EXE'; FactsVerified = $false; FileCompanyName = $null; FileProductName = $null; FileDescription = $null; FileVersion = $null; ProductVersion = $null; PathEvidence = [pscustomobject]@{ CompanyName = 'Microsoft Corporation'; ProductName = 'Microsoft Office' } }
        $word = New-TestRuleEntry $facts $apps
        $word.Target.MatchRuleId | Should -BeExactly 'ps-m365apps-1'
        $usage = Get-TestRuleUsage @($word) $apps @{ 'c:\program files\microsoft office\office16\winword.exe' = $code }
        $usage['Microsoft Office Professional Plus 2016'].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'is NoExeMapped, never NotUsed, for Office LTSC 2021 when Word is matched to Microsoft 365 Apps, which is not installed (A2)' {
        # No InstallLocation, so ps-own-folder can't map Word and the named Microsoft 365 Apps rule does.
        $apps = @((New-TestApp 'Microsoft Office LTSC Professional Plus 2021 - en-us' 'Microsoft Corporation'))
        $facts = New-TestFacts @{ ExeName = 'WINWORD.EXE'; RunPath = 'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE'; FileCompanyName = 'Microsoft Corporation'; FileProductName = 'Microsoft Office'; FileDescription = 'Microsoft Word'; FileVersion = '16.0.14332.20800'; ProductVersion = '16.0.14332.20800' }
        $word = New-TestRuleEntry $facts $apps
        $word.Target.MatchRuleId | Should -BeExactly 'ps-m365apps-1'
        $usage = Get-TestRuleUsage @($word) $apps
        $usage['Microsoft Office LTSC Professional Plus 2021 - en-us'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
    }

    It 'reports Office LTSC 2021 and Visio LTSC Ambiguous when they tie on Word''s folder and the Microsoft 365 Apps rule finds no installed app (Task 3 carry-over)' {
        $office = 'C:\Program Files\Microsoft Office'
        $ltsc = New-TestApp 'Microsoft Office LTSC Professional Plus 2021 - en-us' 'Microsoft Corporation' @{ InstallLocation = $office }
        $visio = New-TestApp 'Microsoft Visio LTSC Professional 2021 - en-us' 'Microsoft Corporation' @{ InstallLocation = $office }
        $apps = @($ltsc, $visio)
        $wordPath = 'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE'
        $facts = New-TestFacts @{ ExeName = 'WINWORD.EXE'; RunPath = $wordPath; LocationClass = (Get-AULocationClass $wordPath); FileCompanyName = 'Microsoft Corporation'; FileProductName = 'Microsoft Office'; FileDescription = 'Microsoft Word'; FileVersion = '16.0.14332.20800'; ProductVersion = '16.0.14332.20800' }
        $word = New-TestRuleEntry $facts $apps
        # While the folder tie is pending, a rule with no installed app is no hit (the ruling).
        $word.Target.MatchSection | Should -BeExactly 'None'
        $word.Target.MatchRuleId | Should -BeNullOrEmpty
        @($word.Target.CandidateTargets) | Should -Be @($ltsc.DisplayName, $visio.DisplayName)
        $usage = Get-TestRuleUsage @($word) $apps
        $usage[$ltsc.DisplayName].AppUsageStatus | Should -BeExactly 'Ambiguous'
        $usage[$visio.DisplayName].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'maps Word to Office LTSC 2021 by its install folder before the Microsoft 365 Apps rule (Ruling 11)' {
        $apps = @((New-TestApp 'Microsoft Office LTSC Professional Plus 2021 - en-us' 'Microsoft Corporation' @{ InstallLocation = 'C:\Program Files\Microsoft Office' }))
        $facts = New-TestFacts @{ ExeName = 'WINWORD.EXE'; RunPath = 'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE'; FileCompanyName = 'Microsoft Corporation'; FileProductName = 'Microsoft Office'; FileDescription = 'Microsoft Word'; FileVersion = '16.0.14332.20800'; ProductVersion = '16.0.14332.20800' }
        $word = New-TestRuleEntry $facts $apps
        $word.Target.MatchRuleId | Should -BeExactly 'ps-own-folder'
        $word.Target.ResolvedAppName | Should -BeExactly 'Microsoft Office LTSC Professional Plus 2021 - en-us'
        (Get-TestRuleUsage @($word) $apps)['Microsoft Office LTSC Professional Plus 2021 - en-us'].AppUsageStatus | Should -BeExactly 'Used'
    }

    It 'reports Microsoft 365 Apps RanNotUsed when only OfficeClickToRun.exe ran as SYSTEM and sdxhelper.exe, mapped by folder, ran in the background (re-review, D53 b)' {
        $c2r = 'C:\Program Files\Common Files\Microsoft Shared\ClickToRun\OfficeClickToRun.exe'
        $apps = @((New-TestApp 'Microsoft 365 Apps for enterprise - en-us' 'Microsoft Corporation' @{ InstallLocation = 'C:\Program Files\Microsoft Office'; DisplayIcon = $c2r; UninstallString = ('"' + $c2r + '" scenario=install scenariosubtype=ARP sourcetype=None productstoremove=O365ProPlusRetail.16_en-us_x-none culture=en-us version.16=16.0') }))
        $notUsed = @{ LastFocusOrInputTime = $null; FocusTotal = [double]0 }
        $serviceFacts = New-TestFacts @{ ExeName = 'officeclicktorun.exe'; RunPath = $c2r; LocationClass = (Get-AULocationClass $c2r); FileCompanyName = 'Microsoft Corporation'; FileProductName = 'Microsoft Office'; FileDescription = 'Microsoft Office Click-to-Run (SxS)'; IsServiceBinary = $true }
        $service = New-TestRuleEntry $serviceFacts $apps -Values ($notUsed + @{ UserSid = $script:SystemSid; UserType = 'System'; LastInteractiveRunTime = $null })
        $helperPath = 'C:\Program Files\Microsoft Office\root\Office16\sdxhelper.exe'
        $helperFacts = New-TestFacts @{ ExeName = 'sdxhelper.exe'; RunPath = $helperPath; LocationClass = (Get-AULocationClass $helperPath); FileCompanyName = 'Microsoft Corporation'; FileProductName = 'Microsoft Office'; FileDescription = 'Microsoft Office SdxHelper' }
        $helper = New-TestRuleEntry $helperFacts $apps -Values $notUsed
        # The shipped rules map sdxhelper.exe to Microsoft 365 Apps by its folder, as a helper.
        $helper.Target.MatchRuleId | Should -BeExactly 'ps-own-folder'
        $helper.Role | Should -BeExactly 'Helper'
        $usage = Get-TestRuleUsage @($service, $helper) $apps
        $usage['Microsoft 365 Apps for enterprise - en-us'].AppUsageStatus | Should -BeExactly 'RanNotUsed'
    }

    It 'maps Word to Microsoft 365 Apps with Visio and Project Click-to-Run in the same install folder (D53 b)' {
        $office = 'C:\Program Files\Microsoft Office'
        $m365 = New-TestApp 'Microsoft 365 Apps for enterprise - en-us' 'Microsoft Corporation' @{ InstallLocation = $office }
        $visio = New-TestApp 'Microsoft Visio - en-us' 'Microsoft Corporation' @{ InstallLocation = $office }
        $project = New-TestApp 'Microsoft Project - en-us' 'Microsoft Corporation' @{ InstallLocation = $office }
        $wordPath = 'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE'
        $facts = New-TestFacts @{ ExeName = 'WINWORD.EXE'; RunPath = $wordPath; LocationClass = (Get-AULocationClass $wordPath); FileCompanyName = 'Microsoft Corporation'; FileProductName = 'Microsoft Office'; FileDescription = 'Microsoft Word'; FileVersion = '16.0.19029.20000'; ProductVersion = '16.0.19029.20000' }
        foreach ($apps in @(@($m365, $visio), @($m365, $project), @($m365, $visio, $project)))
        {
            $word = New-TestRuleEntry $facts $apps
            $word.Target.MatchRuleId | Should -BeExactly 'ps-m365apps-1' -Because ($apps.DisplayName -join ', ')
            $word.Target.ResolvedAppName | Should -BeExactly $m365.DisplayName
            $usage = Get-TestRuleUsage @($word) $apps
            $usage[$m365.DisplayName].AppUsageStatus | Should -BeExactly 'Used'
        }
    }

    It 'still reports the review A sibling case Ambiguous: an Insiders build no rule matches, used from its install folder (re-review)' {
        $apps = @($script:Stable, $script:Insiders)
        $facts = New-TestCodeFacts 'Insiders Launcher.exe' 'Microsoft VS Code Insiders' 'Visual Studio Code - Insiders'
        $facts.FactsVerified = $false; $facts.FileCompanyName = $null; $facts.FileProductName = $null; $facts.FileDescription = $null
        $insiders = New-TestRuleEntry $facts $apps
        $insiders.Target.MatchSection | Should -BeExactly 'None'
        (Get-TestRuleUsage @($insiders) $apps)[$script:Insiders.DisplayName].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    Context 'Background use (D53 d, John''s OneDrive)' {
        BeforeAll {
            $script:OneDrive = New-TestApp 'Microsoft OneDrive' 'Microsoft Corporation' @{ InstallLocation = 'C:\Program Files\Microsoft OneDrive' }
            $script:OneDriveRun = New-TestUtc '2026-11-24T18:40:00'
            function New-TestOneDriveEntry([hashtable]$Values = @{})
            {
                $facts = New-TestFacts @{ ExeName = 'OneDrive.exe'; RunPath = 'C:\Program Files\Microsoft OneDrive\OneDrive.exe'; LocationClass = 'ProgramFiles'; FileDescription = 'Microsoft OneDrive'; FileProductName = 'Microsoft OneDrive'; FileCompanyName = 'Microsoft Corporation'; FileVersion = '25.200.1012.0001'; ProductVersion = '25.200.1012.0001' }
                # Runs all day in the background: never in focus.
                $Base = @{ LastFocusOrInputTime = $null; LastInteractiveRunTime = $script:OneDriveRun; LastRanTime = $script:OneDriveRun; FocusTotal = [double]0 }
                foreach ($Key in $Values.Keys) { $Base[$Key] = $Values[$Key] }
                return New-TestRuleEntry $facts @($script:OneDrive) $script:Shipped $Base
            }
        }

        It 'reports OneDrive Used when a signed-in user runs it with zero focus, mapped by ps-onedrive-2 before ps-own-folder (Ruling 11)' {
            $entry = New-TestOneDriveEntry
            $entry.Target.MatchRuleId | Should -BeExactly 'ps-onedrive-2'
            $entry.Target.BackgroundUse | Should -BeExactly $true
            $usage = Get-TestRuleUsage @($entry) @($script:OneDrive)
            $usage['Microsoft OneDrive'].AppUsageStatus | Should -BeExactly 'Used'
            $usage['Microsoft OneDrive'].AppLastUsedDate | Should -BeExactly '2026-11-24T18:40:00.0000000Z'
            $usage['Microsoft OneDrive'].AppUsersWithUse | Should -Be 1
            (ConvertTo-AUExeUsage @($entry))[0].LastUsedTime | Should -BeExactly '2026-11-24T18:40:00.0000000Z'
        }

        It 'reports OneDrive RanNotUsed when only SYSTEM runs it (D32)' {
            $entry = New-TestOneDriveEntry @{ UserSid = $script:SystemSid; UserType = 'System' }
            $entry.Target.BackgroundUse | Should -BeExactly $true
            $usage = Get-TestRuleUsage @($entry) @($script:OneDrive)
            $usage['Microsoft OneDrive'].AppUsageStatus | Should -BeExactly 'RanNotUsed'
            $usage['Microsoft OneDrive'].AppLastUsedDate | Should -BeNullOrEmpty
            (ConvertTo-AUExeUsage @($entry))[0].LastUsedTime | Should -BeNullOrEmpty
        }

        It 'counts a run with zero focus as use for a customer-file identity rule with backgroundUse (D38, D53 d)' {
            $Dir = Join-Path (Resolve-Path 'TestDrive:\').ProviderPath 'customer-background'
            New-Item -ItemType Directory -Path $Dir -Force | Out-Null
            $CustomerPath = Join-Path $Dir 'customer-mappings.json'
            [IO.File]::WriteAllText($CustomerPath, '{ "schemaVersion": 1, "customer": { "identityRules": [ { "id": "c-sync-1", "type": "identity", "when": { "exeName": "contososync.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Sync", "publisher": "Contoso*" }, "backgroundUse": true } ] } }')
            $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
            $m = Get-AUMappings -Embedded '' -BesideDir $RepoRoot -CustomerPath $CustomerPath
            $m.Errors | Should -BeNullOrEmpty
            $sync = New-TestApp 'Contoso Sync' 'Contoso Ltd.' @{ InstallLocation = 'C:\Program Files\Contoso Sync' }
            $facts = New-TestFacts @{ ExeName = 'contososync.exe'; RunPath = 'C:\Program Files\Contoso Sync\contososync.exe'; LocationClass = 'ProgramFiles'; FileCompanyName = 'Contoso Ltd.'; FileProductName = 'Contoso Sync'; FileDescription = 'Contoso Sync' }
            $entry = New-TestRuleEntry $facts @($sync) $m @{ LastFocusOrInputTime = $null; LastInteractiveRunTime = $script:OneDriveRun; LastRanTime = $script:OneDriveRun; FocusTotal = [double]0 }
            $entry.Target.MatchSection | Should -BeExactly 'Customer'
            $entry.Target.MatchRuleId | Should -BeExactly 'c-sync-1'
            $entry.Target.BackgroundUse | Should -BeExactly $true
            (ConvertTo-AUStoredTarget $entry.Target).BackgroundUse | Should -BeExactly $true
            $usage = Get-TestRuleUsage @($entry) @($sync) @{} $m
            $usage['Contoso Sync'].AppUsageStatus | Should -BeExactly 'Used'
            $usage['Contoso Sync'].AppLastUsedDate | Should -BeExactly '2026-11-24T18:40:00.0000000Z'
            # Without the flag, the same run is only a background run.
            [IO.File]::WriteAllText($CustomerPath, [IO.File]::ReadAllText($CustomerPath).Replace(', "backgroundUse": true', ''))
            $m = Get-AUMappings -Embedded '' -BesideDir $RepoRoot -CustomerPath $CustomerPath
            $entry = New-TestRuleEntry $facts @($sync) $m @{ LastFocusOrInputTime = $null; LastInteractiveRunTime = $script:OneDriveRun; LastRanTime = $script:OneDriveRun; FocusTotal = [double]0 }
            $entry.Target.BackgroundUse | Should -BeExactly $false
            (Get-TestRuleUsage @($entry) @($sync) @{} $m)['Contoso Sync'].AppUsageStatus | Should -BeExactly 'RanNotUsed'
        }

        It 'gives no credited use from the flag while the exe is unmapped (Ruling 13)' {
            $entry = New-TestOneDriveEntry @{ Target = (New-TestUnresolved @('Microsoft OneDrive', 'Microsoft OneDrive Beta')) }
            $entry.Target | Add-Member -NotePropertyName BackgroundUse -NotePropertyValue $true
            (ConvertTo-AUExeUsage @($entry))[0].LastUsedTime | Should -BeNullOrEmpty
        }
    }

    It 'is NoExeMapped, never NotUsed, for an app whose only known exe the example file ignores, while that exe runs all day (A4)' {
        $code = '{11111111-2222-3333-4444-555555555555}'
        $apps = @((New-TestApp 'Contoso Kiosk' 'Contoso Ltd.' @{ ProductCode = $code; InstallLocation = 'C:\Program Files\Contoso\Kiosk\' }))
        $facts = New-TestFacts @{ ExeName = 'contosokiosk.exe'; RunPath = 'C:\Program Files\Contoso\Kiosk\contosokiosk.exe'; FileCompanyName = 'Contoso Ltd.'; FileProductName = 'Contoso Kiosk'; FileDescription = 'Contoso Kiosk'; FileVersion = '3.1.0'; ProductVersion = '3.1.0'; MsiProductCode = $code }
        $kiosk = New-TestRuleEntry $facts $apps $script:WithExample
        $kiosk.Classification.IgnoreRuleId | Should -BeExactly 'c-ignore-kiosk-1'
        $usage = Get-TestRuleUsage @($kiosk) $apps @{ 'c:\program files\contoso\kiosk\contosokiosk.exe' = $code } $script:WithExample
        $usage['Contoso Kiosk'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
    }
}

Describe 'Get-AUAppUsage siblings under a target pattern that matches several apps (final review A, A1)' {
    BeforeAll {
        # The docs' example: one rule names alpha.exe with a Contoso* target, so both apps know alpha.exe.
        $script:SiblingMappings = New-TestMappings @('{ "id": "ps-contoso-all", "type": "identity", "when": { "exeName": "alpha.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso*", "publisher": "Contoso*" } }')
        $script:SiblingApps = @(
            (New-TestApp 'Contoso Alpha' 'Contoso' @{ InstallLocation = 'C:\Program Files\Contoso\Alpha\' })
            (New-TestApp 'Contoso Beta' 'Contoso' @{ InstallLocation = 'C:\Program Files\Contoso\Beta' })
        )
        $script:AlphaRun = New-TestUsedEntry $script:Today @{ Target = (New-TestTarget 'Contoso Alpha' @{ TargetPattern = 'Contoso*'; MatchRuleId = 'ps-resolve-path' }) }
        function New-TestBetaRun([string]$RunPath = 'C:\Program Files\Contoso\Beta\bin\beta.exe', [hashtable]$Values = @{})
        {
            $Base = @{ ExeInfo = '!!beta.exe!2026/11/01:00:00:00!b1b1!'; ExeName = 'beta.exe'; Role = 'Unmapped'; InstallStatus = 'Unmapped'; Target = (New-TestUnresolved); Facts = (New-TestFacts @{ ExeName = 'beta.exe'; RunPath = $RunPath; FileProductName = 'Beta'; FileDescription = 'Beta' }) }
            foreach ($Key in $Values.Keys) { $Base[$Key] = $Values[$Key] }
            return New-TestUsedEntry $script:Today $Base
        }
        function Get-TestSiblingStatus([object[]]$Entries)
        {
            $Known = Get-AUKnownExes $script:SiblingApps @{} $script:SiblingMappings $Entries
            return (Invoke-TestAppUsage -Entries $Entries -Apps $script:SiblingApps -Known $Known)['Contoso Beta'].AppUsageStatus
        }
    }

    It 'is Ambiguous, never NotUsed, for the sibling when an unmatched exe ran from inside its install folder' {
        Get-TestSiblingStatus @($script:AlphaRun, (New-TestBetaRun)) | Should -BeExactly 'Ambiguous'
    }

    It 'compares the install folder ignoring case, and uses InstallLocation only, not the DisplayIcon or UninstallString folder (re-review)' {
        Get-TestSiblingStatus @($script:AlphaRun, (New-TestBetaRun 'c:\PROGRAM FILES\contoso\beta\beta.exe')) | Should -BeExactly 'Ambiguous'
        $script:SiblingApps[1].InstallLocation = $null
        $script:SiblingApps[1].DisplayIcon = '"C:\Program Files\Contoso\Beta\beta.exe",0'
        $script:SiblingApps[1].UninstallString = '"C:\Program Files\Contoso\Beta\uninstall.exe" /x'
        try { Get-TestSiblingStatus @($script:AlphaRun, (New-TestBetaRun)) | Should -BeExactly 'NotUsed' }
        finally { $script:SiblingApps[1].InstallLocation = 'C:\Program Files\Contoso\Beta'; $script:SiblingApps[1].DisplayIcon = $null; $script:SiblingApps[1].UninstallString = $null }
    }

    It 'counts only an unmatched exe with credited use: one that ran only in the background, or only as SYSTEM, leaves NotUsed (re-review)' {
        $background = New-TestBetaRun -Values @{ LastFocusOrInputTime = $null; FocusTotal = [double]0 }
        $system = New-TestBetaRun -Values @{ UserSid = $script:SystemSid; UserType = 'System' }
        foreach ($Entry in @($background, $system))
        {
            Get-TestSiblingStatus @($script:AlphaRun, $Entry) | Should -BeExactly 'NotUsed' -Because $Entry.UserType
        }
    }

    It 'never treats a broad root as an install folder: <Root> (re-review)' -ForEach @(
        @{ Root = 'C:\Program Files\'; Run = 'C:\Program Files\SomeVendor\tool.exe' }
        @{ Root = 'c:\program files'; Run = 'C:\Program Files\SomeVendor\tool.exe' }
        @{ Root = 'C:\Program Files (x86)\'; Run = 'C:\Program Files (x86)\SomeVendor\tool.exe' }
        @{ Root = 'C:\ProgramData'; Run = 'C:\ProgramData\SomeVendor\tool.exe' }
        @{ Root = 'C:\Windows\'; Run = 'C:\Windows\System32\tool.exe' }
        @{ Root = 'C:\Users'; Run = 'C:\Users\alice\Downloads\tool.exe' }
        @{ Root = 'C:\Users\alice\'; Run = 'C:\Users\alice\Downloads\tool.exe' }
        @{ Root = 'C:\Users\alice\AppData\Local\Programs\\'; Run = 'C:\Users\alice\AppData\Local\Programs\Other\tool.exe' }
        @{ Root = 'D:\'; Run = 'D:\Tools\tool.exe' }
        @{ Root = 'C:\Program Files\Common Files'; Run = 'C:\Program Files\Common Files\SomeVendor\tool.exe' }
        @{ Root = 'C:\Program Files (x86)\Common Files\'; Run = 'C:\Program Files (x86)\Common Files\SomeVendor\tool.exe' }
        @{ Root = 'C:\Program Files\WindowsApps'; Run = 'C:\Program Files\WindowsApps\SomeVendor\tool.exe' }
        @{ Root = 'C:\Windows\System32\DriverStore'; Run = 'C:\Windows\System32\DriverStore\FileRepository\tool.exe' }
        @{ Root = 'C:\Users\Public'; Run = 'C:\Users\Public\SomeVendor\tool.exe' }
        @{ Root = 'C:\Users\alice\AppData'; Run = 'C:\Users\alice\AppData\SomeVendor\tool.exe' }
        @{ Root = 'C:\Users\alice\AppData\Local'; Run = 'C:\Users\alice\AppData\Local\SomeVendor\tool.exe' }
        @{ Root = 'C:\Users\alice\AppData\Roaming\'; Run = 'C:\Users\alice\AppData\Roaming\SomeVendor\tool.exe' }
        @{ Root = 'C:\Users\alice\AppData\LocalLow'; Run = 'C:\Users\alice\AppData\LocalLow\SomeVendor\tool.exe' }
    ) {
        $code = '{55555555-5555-5555-5555-555555555555}'
        $apps = @((New-TestApp 'Fabrikam Legacy Tool' 'Fabrikam' @{ ProductCode = $code; InstallLocation = $Root }))
        $tool = New-TestBetaRun $Run -Values @{ ExeName = 'tool.exe'; ExeInfo = '!!tool.exe!2026/11/01:00:00:00!f1f1!' }
        $known = Get-AUKnownExes $apps @{ 'c:\program files\fabrikam\legacy.exe' = $code } $null @($tool)
        (Invoke-TestAppUsage -Entries @($tool) -Apps $apps -Known $known)['Fabrikam Legacy Tool'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'still counts a vendor root, a folder that holds another app''s own folder, for the folder check, so the app is Ambiguous, never NotUsed (D30, correction ruling)' {
        # Another publisher's exe, so only the folder check can make Beta Ambiguous. A vendor root is
        # left out of ps-own-folder mapping only.
        $facts = New-TestFacts @{ ExeName = 'update.exe'; RunPath = 'C:\Program Files\Contoso\Beta\bin\update.exe'; FileCompanyName = 'Fabrikam'; FileProductName = 'Fabrikam Updater'; FileDescription = 'Fabrikam Updater' }
        $update = New-TestBetaRun $facts.RunPath -Values @{ ExeName = 'update.exe'; ExeInfo = '!!update.exe!2026/11/01:00:00:00!b2b2!'; Facts = $facts }
        Get-TestSiblingStatus @($script:AlphaRun, $update) | Should -BeExactly 'Ambiguous'
        $apps = @($script:SiblingApps) + @((New-TestApp 'Contoso Beta Viewer' 'Contoso' @{ InstallLocation = 'C:\Program Files\Contoso\Beta\Viewer' }))
        $known = Get-AUKnownExes $apps @{} $script:SiblingMappings @($script:AlphaRun, $update)
        (New-AUAppIndex $apps).VendorRoots.Contains('C:\Program Files\Contoso\Beta\') | Should -BeTrue
        (Invoke-TestAppUsage -Entries @($script:AlphaRun, $update) -Apps $apps -Known $known)['Contoso Beta'].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'stays NotUsed when the unmatched exe ran outside the folder, before WatchingSince, or is ignored' {
        $old = (New-TestUtc '2026-09-01T00:00:00')
        $outside = New-TestBetaRun 'C:\Program Files\Contoso\Betamax\beta.exe'
        $early = New-TestBetaRun -Values @{ LastRanTime = $old; LastFocusOrInputTime = $old; LastInteractiveRunTime = $old }
        $ignored = New-TestBetaRun -Values @{ Classification = (New-TestClassification 'ps-ignore-1') }
        foreach ($Entry in @($outside, $early, $ignored))
        {
            Get-TestSiblingStatus @($script:AlphaRun, $Entry) | Should -BeExactly 'NotUsed' -Because $Entry.Facts.RunPath
        }
    }

    It 'stays NoExeMapped, not Ambiguous, for an app with no known exe when an unmatched exe ran from its folder' {
        $apps = @((New-TestApp 'Contoso Gamma' 'Contoso' @{ InstallLocation = 'C:\Program Files\Contoso\Gamma\' }))
        $run = New-TestBetaRun 'C:\Program Files\Contoso\Gamma\gamma.exe'
        (Invoke-TestAppUsage -Entries @($run) -Apps $apps -Known (New-TestKnown @{}))['Contoso Gamma'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
    }

    It 'keeps a matched exe from another app out of the folder check' {
        $other = New-TestUsedEntry $script:Today @{ ExeInfo = '!!tool.exe!2026/11/01:00:00:00!c1c1!'; ExeName = 'tool.exe'; Target = (New-TestTarget 'Contoso Alpha'); Facts = (New-TestFacts @{ ExeName = 'tool.exe'; RunPath = 'C:\Program Files\Contoso\Beta\tool.exe' }) }
        Get-TestSiblingStatus @($script:AlphaRun, $other) | Should -BeExactly 'NotUsed'
    }
}

Describe 'Get-AUAppUsage exes matched to a target that is not installed (final review A, A2)' {
    BeforeAll {
        $script:SuiteCode = '{33333333-3333-3333-3333-333333333333}'
        $script:SuiteApps = @((New-TestApp 'Contoso Suite 2016' 'Contoso' @{ ProductCode = $script:SuiteCode }))
        $script:SuiteMsi = @{ 'c:\program files\contoso\suite\writer.exe' = $script:SuiteCode }
        function New-TestAbsentTargetRun([hashtable]$Values = @{})
        {
            $Target = New-TestTarget 'Contoso Cloud Suite' @{ TargetPattern = 'Contoso Cloud Suite*'; ResolvedAppName = $null }
            $Base = @{ ExeInfo = '!!writer.exe!2026/11/01:00:00:00!d1d1!'; ExeName = 'writer.exe'; Target = $Target; InstallStatus = 'NotInstalled'; Facts = (New-TestFacts @{ ExeName = 'writer.exe'; RunPath = 'D:\Elsewhere\writer.exe' }) }
            foreach ($Key in $Values.Keys) { $Base[$Key] = $Values[$Key] }
            return New-TestUsedEntry $script:Today $Base
        }
        function Get-TestSuiteStatus([object[]]$Entries)
        {
            $Known = Get-AUKnownExes $script:SuiteApps $script:SuiteMsi $null $Entries
            return (Invoke-TestAppUsage -Entries $Entries -Apps $script:SuiteApps -Known $Known)['Contoso Suite 2016'].AppUsageStatus
        }
    }

    It 'is Ambiguous, never NotUsed, when an exe with one of the app''s known names ran matched to an app that is not installed' {
        Get-TestSuiteStatus @((New-TestAbsentTargetRun)) | Should -BeExactly 'Ambiguous'
    }

    It 'is Ambiguous when that exe ran from inside the app''s install folder, whatever its name' {
        $script:SuiteApps[0].InstallLocation = 'C:\Program Files\Contoso\Suite\'
        try { Get-TestSuiteStatus @((New-TestAbsentTargetRun @{ ExeName = 'cloudhelper.exe'; ExeInfo = '!!cloudhelper.exe!2026/11/01:00:00:00!d2d2!'; Facts = (New-TestFacts @{ ExeName = 'cloudhelper.exe'; RunPath = 'C:\Program Files\Contoso\Suite\cloudhelper.exe' }) })) | Should -BeExactly 'Ambiguous' }
        finally { $script:SuiteApps[0].InstallLocation = $null }
    }

    It 'stays NotUsed when that exe ran before WatchingSince, or when its target is installed' {
        $old = (New-TestUtc '2026-09-01T00:00:00')
        Get-TestSuiteStatus @((New-TestAbsentTargetRun @{ LastRanTime = $old; LastFocusOrInputTime = $old; LastInteractiveRunTime = $old })) | Should -BeExactly 'NotUsed'
        $apps = @($script:SuiteApps[0], (New-TestApp 'Contoso Cloud Suite' 'Contoso'))
        $run = New-TestAbsentTargetRun @{ Target = (New-TestTarget 'Contoso Cloud Suite' @{ TargetPattern = 'Contoso Cloud Suite*' }); InstallStatus = 'Installed' }
        $known = Get-AUKnownExes $apps $script:SuiteMsi $null @($run)
        $result = Invoke-TestAppUsage -Entries @($run) -Apps $apps -Known $known
        $result['Contoso Suite 2016'].AppUsageStatus | Should -BeExactly 'NotUsed'
        $result['Contoso Cloud Suite'].AppUsageStatus | Should -BeExactly 'Used'
    }
}

Describe 'Get-AUKnownExes and ignored executables (final review A, A4)' {
    BeforeAll {
        $script:KioskCode = '{44444444-4444-4444-4444-444444444444}'
        $script:KioskApps = @((New-TestApp 'Contoso Kiosk' 'Contoso' @{ ProductCode = $script:KioskCode }))
        $script:KioskMsi = @{ 'c:\program files\contoso\kiosk\kiosk.exe' = $script:KioskCode; 'c:\program files\contoso\kiosk\kioskadmin.exe' = $script:KioskCode }
        $script:KioskIgnore = New-TestClassification 'c-ignore-kiosk-1'
        function New-TestKioskRun([string]$Exe = 'kiosk.exe', [hashtable]$Values = @{})
        {
            $Base = @{ ExeInfo = "!!$Exe!2026/11/01:00:00:00!e1e1!"; ExeName = $Exe; Target = (New-TestTarget 'Contoso Kiosk' @{ RuleType = 'ownership'; MatchRuleId = 'ps-own-msi'; InstalledStateDependent = $true }); Classification = $script:KioskIgnore; Facts = (New-TestFacts @{ ExeName = $Exe }) }
            foreach ($Key in $Values.Keys) { $Base[$Key] = $Values[$Key] }
            return New-TestUsedEntry $script:Today $Base
        }
    }

    It 'leaves an ignored exe out of the app''s Windows Installer exes, so the app is NoExeMapped when it was the only one' {
        $msi = @{ 'c:\program files\contoso\kiosk\kiosk.exe' = $script:KioskCode }
        $run = New-TestKioskRun
        $known = Get-AUKnownExes $script:KioskApps $msi $null @($run)
        $known.ContainsKey('Contoso Kiosk') | Should -BeFalse
        (Invoke-TestAppUsage -Entries @($run) -Apps $script:KioskApps -Known $known)['Contoso Kiosk'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
    }

    It 'keeps the app''s other known exes, so it is NotUsed only on those' {
        $run = New-TestKioskRun
        $known = Get-AUKnownExes $script:KioskApps $script:KioskMsi $null @($run)
        @($known['Contoso Kiosk']) | Should -Be @('kioskadmin.exe')
        (Invoke-TestAppUsage -Entries @($run) -Apps $script:KioskApps -Known $known)['Contoso Kiosk'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'leaves an ignored exe out of the exes an identity rule names, a wildcard exeName included' {
        $mappings = New-TestMappings @(
            '{ "id": "ps-kiosk-1", "type": "identity", "when": { "exeName": "kiosk.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Kiosk", "publisher": "Contoso*" } }'
            '{ "id": "ps-kiosk-2", "type": "identity", "when": { "exeName": "kiosk*.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Kiosk", "publisher": "Contoso*" } }'
        )
        $run = New-TestKioskRun
        (Get-AUKnownExes $script:KioskApps @{} $mappings @($run)).ContainsKey('Contoso Kiosk') | Should -BeFalse
        (Get-AUKnownExes $script:KioskApps @{} $mappings @()).ContainsKey('Contoso Kiosk') | Should -BeTrue
    }

    It 'keeps an exe known when a build of it that is not ignored was matched to the app' {
        $ignored = New-TestKioskRun
        $plain = New-TestKioskRun -Values @{ ExeInfo = '!!kiosk.exe!2026/11/02:00:00:00!e2e2!'; Classification = (New-TestClassification) }
        @((Get-AUKnownExes $script:KioskApps $script:KioskMsi $null @($ignored, $plain))['Contoso Kiosk'] | Sort-Object) | Should -Be @('kiosk.exe', 'kioskadmin.exe')
    }
}

Describe 'Get-AUAppUsage coverage (D32, F24)' {
    It 'is blank, not NotUsed, when the per-user scope holding the app is <State>' -ForEach @(
        @{ State = 'Unread' }, @{ State = 'Deleted' }
    ) {
        $apps = @((New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:UserA }))
        $value = (Invoke-TestAppUsage -Apps $apps -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe' }) -ScopeRead (New-TestScopeRead @{ $script:UserA = $State }))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeNullOrEmpty
    }

    It 'is blank when the scope holding the app is missing from ScopeRead' {
        $apps = @((New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = 'S-1-5-21-1111111111-2222222222-3333333333-1009' }))
        (Invoke-TestAppUsage -Apps $apps -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe' }))['Contoso Alpha'].AppUsageStatus | Should -BeNullOrEmpty
    }

    It 'is blank when one of two scopes holding the app is unread' {
        $apps = @((New-TestApp 'Contoso Alpha'), (New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:UserB }))
        $value = (Invoke-TestAppUsage -Apps $apps -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe' }) -ScopeRead (New-TestScopeRead @{ $script:UserB = 'Unread' }))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeNullOrEmpty
    }

    It 'is NotUsed when every scope holding the app was read' {
        $apps = @((New-TestApp 'Contoso Alpha'), (New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:UserB }))
        (Invoke-TestAppUsage -Apps $apps -Known (New-TestKnown @{ 'Contoso Alpha' = 'alpha.exe' }))['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'is blank when WatchingSince is unknown, but keeps the usage facts' {
        $value = (Invoke-TestAppUsage -Entries @((New-TestUsedEntry $script:Today)) -WatchingSince $null)['Contoso Alpha']
        $value.AppUsageStatus | Should -BeNullOrEmpty
        $value.AppLastUsedDate | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
        $value.AppUsersWithUse | Should -Be 1
    }
}

Describe 'Get-AUAppUsage service-backed apps (D32)' {
    It 'is RanNotUsed with AppRunsAsService when the service ran with no focus' {
        $svc = New-TestEntry @{ UserSid = $script:SystemSid; UserType = 'System'; Role = 'Service'; LastRanTime = $script:Today; Facts = (New-TestFacts @{ IsServiceBinary = $true }) }
        $value = (Invoke-TestAppUsage -Entries @($svc))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'RanNotUsed'
        $value.AppRunsAsService | Should -BeTrue
    }

    It 'is NotUsed with AppRunsAsService only when the service never ran' {
        $svc = New-TestEntry @{ UserSid = $script:SystemSid; UserType = 'System'; Role = 'Service'; Facts = (New-TestFacts @{ IsServiceBinary = $true }) }
        $value = (Invoke-TestAppUsage -Entries @($svc))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'NotUsed'
        $value.AppRunsAsService | Should -BeTrue
    }

    It 'flags a service binary whose role came from a classification rule' {
        $svc = New-TestEntry @{ Role = 'Helper'; LastRanTime = $script:Today; Facts = (New-TestFacts @{ IsServiceBinary = $true }) }
        (Invoke-TestAppUsage -Entries @($svc))['Contoso Alpha'].AppRunsAsService | Should -BeTrue
    }
}

Describe 'Ignored executables (F22)' {
    BeforeAll {
        $script:Ignore = New-TestClassification 'ps-ignore-updater'
    }

    It 'an ignored exe that ran with focus does not make its app Used' {
        $entry = New-TestUsedEntry $script:Today @{ ExeInfo = '!!alphaupdate.exe!2026/10/01:00:00:00!9f9f9!'; ExeName = 'alphaupdate.exe'; Classification = $script:Ignore }
        $value = (Invoke-TestAppUsage -Entries @($entry))['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'NoExeMapped'
        $value.AppLastUsedDate | Should -BeNullOrEmpty
        $value.AppMappedExeCount | Should -Be 0
    }

    It 'an ignored unmatched exe is not counted as unmatched' {
        $ignored = New-TestUsedEntry $script:Today @{ ExeInfo = '!!helper.exe!2026/10/01:00:00:00!1!'; ExeName = 'helper.exe'; Role = 'Unmapped'; InstallStatus = 'Unmapped'; Target = (New-TestUnresolved); Classification = $script:Ignore }
        $plain = New-TestUsedEntry $script:Today @{ ExeInfo = '!!other.exe!2026/10/01:00:00:00!2!'; ExeName = 'other.exe'; Role = 'Unmapped'; InstallStatus = 'Unmapped'; Target = (New-TestUnresolved) }
        Get-AUUnmatchedExeCount @($ignored, $plain) | Should -Be 1
        Get-AUUnmatchedExeCount @($ignored) | Should -Be 0
    }

    It 'an ignored unresolved exe does not make a candidate app Ambiguous' {
        $entry = New-TestUsedEntry $script:Today @{ ExeInfo = '!!viewer.exe!2026/08/01:00:00:00!bbbb2!'; ExeName = 'viewer.exe'; Role = 'Unmapped'; InstallStatus = 'Unmapped'; Target = (New-TestUnresolved @('Contoso Viewer', 'Contoso Viewer Pro')); Classification = $script:Ignore }
        $apps = @((New-TestApp 'Contoso Viewer'), (New-TestApp 'Contoso Viewer Pro'))
        $result = Invoke-TestAppUsage -Entries @($entry) -Apps $apps -Known (New-TestKnown @{ 'Contoso Viewer' = 'viewer.exe' })
        $result['Contoso Viewer'].AppUsageStatus | Should -BeExactly 'NotUsed'
        $result['Contoso Viewer Pro'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
    }

    It 'an ignored exe stays in the executable output with the ignore rule ID' {
        $entry = New-TestUsedEntry $script:Today @{ ExeInfo = '!!alphaupdate.exe!2026/10/01:00:00:00!9f9f9!'; ExeName = 'alphaupdate.exe'; Classification = $script:Ignore }
        $out = @(ConvertTo-AUExeUsage @($entry))
        $out.Count | Should -Be 1
        $out[0].ClassificationRuleId | Should -BeExactly 'ps-ignore-updater'
        $out[0].LastUsedTime | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
    }

    It 'reports the classification rule ID when the exe is not ignored' {
        $entry = New-TestEntry @{ Classification = (New-TestClassification $null 'c-class-1'); Role = 'Helper' }
        (ConvertTo-AUExeUsage @($entry))[0].ClassificationRuleId | Should -BeExactly 'c-class-1'
    }
}

Describe 'Get-AUKnownExes (F23)' {
    BeforeAll {
        $script:KnownApps = @(
            (New-TestApp 'Contoso Alpha' 'Contoso' @{ ProductCode = '{11111111-1111-1111-1111-111111111111}' })
            (New-TestApp 'Contoso Beta')
            (New-TestApp 'Contoso Gamma')
            (New-TestApp 'Contoso Delta')
        )
        $script:MsiMap = @{
            'c:\program files\contoso\alpha\alpha.exe'     = '{11111111-1111-1111-1111-111111111111}'
            'c:\program files\contoso\alpha\alphacore.dll' = '{11111111-1111-1111-1111-111111111111}'
            'c:\program files\other\other.exe'             = '{22222222-2222-2222-2222-222222222222}'
        }
        $script:KnownMappings = New-TestMappings @('{ "id": "ps-beta-1", "type": "identity", "when": { "exeName": "Beta.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Beta", "publisher": "Contoso*" } }')
        $script:GammaEntry = New-TestEntry @{ ExeInfo = '!!gamma.exe!2026/10/01:00:00:00!4!'; ExeName = 'gamma.exe'; Target = (New-TestTarget 'Contoso Gamma') }
        $script:KnownResult = Get-AUKnownExes $script:KnownApps $script:MsiMap $script:KnownMappings @($script:GammaEntry)
    }

    It 'lists an exe Windows Installer records for the app''s ProductCode, and no other file' {
        @($script:KnownResult['Contoso Alpha']) | Should -Be @('alpha.exe')
    }

    It 'lists the exe an identity rule names, lowercased, when the rule''s target matches the app' {
        @($script:KnownResult['Contoso Beta']) | Should -Be @('beta.exe')
    }

    It 'lists a matched entry''s exe' {
        @($script:KnownResult['contoso gamma']) | Should -Be @('gamma.exe')
    }

    It 'gives the same results with the run''s app index, and builds none of its own' {
        # The index Invoke-AUCollection builds once per run, with the component apps.
        $index = New-AUAppIndex $script:KnownApps -ComponentApps @{}
        Mock New-AUAppIndex { throw 'must not be called' }
        $known = Get-AUKnownExes $script:KnownApps $script:MsiMap $script:KnownMappings @($script:GammaEntry) -AppIndex $index
        @($known.Keys | Sort-Object) | Should -Be @($script:KnownResult.Keys | Sort-Object)
        foreach ($name in @($known.Keys)) { @($known[$name] | Sort-Object) | Should -Be @($script:KnownResult[$name] | Sort-Object) }
        $usage = Get-AUAppUsage -Entries @($script:GammaEntry) -InventoryApps @(ConvertTo-TestInventory $script:KnownApps) -KnownExesByApp $known -WatchingSince $script:Watching -ScopeRead (New-TestScopeRead) -Apps $script:KnownApps -CollectionOk $true -AppIndex $index
        $usage['Contoso Delta'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
        $usage['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed'
        $usage['Contoso Gamma'].AppUsageStatus | Should -BeExactly 'NotUsed'
        Should -Invoke New-AUAppIndex -Times 0
    }

    It 'leaves out an app with none of the three, so it is NoExeMapped' {
        $script:KnownResult.ContainsKey('Contoso Delta') | Should -BeFalse
        $result = Get-AUAppUsage -Entries @($script:GammaEntry) -InventoryApps @(ConvertTo-TestInventory $script:KnownApps) -KnownExesByApp $script:KnownResult -WatchingSince $script:Watching -ScopeRead (New-TestScopeRead) -Apps $script:KnownApps -CollectionOk $true
        $result['Contoso Delta'].AppUsageStatus | Should -BeExactly 'NoExeMapped'
        $result['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'NotUsed'
        $result['Contoso Beta'].AppUsageStatus | Should -BeExactly 'NotUsed'
        $result['Contoso Gamma'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'leaves out ignored and unmatched entries' {
        $ignored = New-TestEntry @{ ExeInfo = '!!delta.exe!2026/10/01:00:00:00!5!'; ExeName = 'delta.exe'; Target = (New-TestTarget 'Contoso Delta'); Classification = (New-TestClassification 'ps-ignore-1') }
        $unmatched = New-TestEntry @{ ExeInfo = '!!delta2.exe!2026/10/01:00:00:00!6!'; ExeName = 'delta2.exe'; Target = (New-TestUnresolved @('Contoso Delta', 'Contoso Gamma')) }
        (Get-AUKnownExes $script:KnownApps @{} $null @($ignored, $unmatched)).Count | Should -Be 0
    }

    It 'lists a Store package entry by its ExeInfo' {
        $family = 'Contoso.Notes_8wekyb3d8bbwe'
        $apps = @((New-TestApp 'Contoso Notes' 'Contoso' @{ PackageFamily = $family }))
        $entry = New-TestEntry @{ ExeInfo = 'Contoso.Notes_1.2.3.0_x64__8wekyb3d8bbwe'; ExeName = $null; Target = (New-TestTarget 'Contoso Notes' @{ PackageFamily = $family }) }
        @((Get-AUKnownExes $apps @{} $null @($entry))['Contoso Notes']) | Should -Be @('contoso.notes_1.2.3.0_x64__8wekyb3d8bbwe')
    }

    It 'lists a process in a Store package by its family and exe name, never its bare exe name (D53 a)' {
        $family = 'Contoso.Notes_8wekyb3d8bbwe'
        $apps = @((New-TestApp 'Contoso Notes' 'Contoso' @{ PackageFamily = $family }))
        $facts = New-TestFacts @{ ExeName = 'runtimebroker.exe'; RunPath = $null; LocationClass = $null; FactsVerified = $false; PackageFamily = $family }
        $entry = New-TestEntry @{ ExeInfo = 'Contoso.Notes_1.2.3.0_x64__8wekyb3d8bbwe!App!RuntimeBroker.exe!2059/09/25:22:12:04!25e3e!'; ExeName = 'runtimebroker.exe'; Facts = $facts; Target = (New-TestTarget 'Contoso Notes' @{ PackageFamily = $family; MatchRuleId = 'ps-own-store'; RuleType = 'ownership' }) }
        Get-AUExeKey $entry | Should -BeExactly 'contoso.notes_8wekyb3d8bbwe!runtimebroker.exe'
        @((Get-AUKnownExes $apps @{} $null @($entry))['Contoso Notes']) | Should -Be @('contoso.notes_8wekyb3d8bbwe!runtimebroker.exe')
        # A Win32 build keeps its bare exe name.
        Get-AUExeKey (New-TestEntry @{ ExeInfo = '!!RuntimeBroker.exe!2059/09/25:22:12:04!25e3e!'; ExeName = 'RuntimeBroker.exe'; Facts = (New-TestFacts @{ ExeName = 'runtimebroker.exe'; RunPath = 'C:\Windows\System32\RuntimeBroker.exe' }) }) | Should -BeExactly 'runtimebroker.exe'
    }

    It 'keeps a Store app NotUsed when a Win32 build with the name of its package''s process ran unmatched (D30, D53 a)' {
        $family = 'Contoso.Notes_8wekyb3d8bbwe'
        $apps = @((New-TestApp 'Contoso Notes' 'Contoso' @{ PackageFamily = $family }))
        $before = $script:Watching.AddDays(-1)
        $packaged = New-TestUsedEntry $before @{ ExeInfo = 'Contoso.Notes_1.2.3.0_x64__8wekyb3d8bbwe!App!RuntimeBroker.exe!2059/09/25:22:12:04!25e3e!'; ExeName = 'runtimebroker.exe'
            Facts = (New-TestFacts @{ ExeName = 'runtimebroker.exe'; RunPath = $null; LocationClass = $null; FactsVerified = $false; PackageFamily = $family })
            Target = (New-TestTarget 'Contoso Notes' @{ PackageFamily = $family; MatchRuleId = 'ps-own-store'; RuleType = 'ownership' }) }
        $win32 = New-TestUsedEntry $script:Today @{ ExeInfo = '!!RuntimeBroker.exe!2059/09/25:22:12:04!25e3e!'; ExeName = 'runtimebroker.exe'
            Facts = (New-TestFacts @{ ExeName = 'runtimebroker.exe'; RunPath = 'C:\Windows\System32\RuntimeBroker.exe'; LocationClass = 'Windows' }); Target = (New-TestUnresolved); Role = 'Windows' }
        (Invoke-TestAppUsage -Entries @($packaged, $win32) -Apps $apps)['Contoso Notes'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }
}

Describe 'ConvertTo-AUExeUsage (D30, D31, F25, F26)' {
    It 'gives one entry per exe build and target, with users combined' {
        $entries = @(
            (New-TestUsedEntry $script:Yesterday @{ FirstSeen = $script:Watching })
            (New-TestUsedEntry $script:Today @{ UserSid = $script:UserB; UserType = 'Domain'; FirstSeen = $script:Yesterday })
        )
        $out = @(ConvertTo-AUExeUsage $entries)
        $out.Count | Should -Be 1
        $out[0].UsersWithUse | Should -Be 2
        $out[0].InFocusSeconds | Should -Be 240
        $out[0].FirstSeen | Should -BeExactly '2026-10-01T00:00:00.0000000Z'
        $out[0].LastUsedTime | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
        $out[0].LastRanTime | Should -BeExactly '2026-11-21T09:45:12.0000000Z'
        $out[0].RanAsSystemOnly | Should -BeFalse
        $out[0].ExeName | Should -BeExactly 'alpha.exe'
        $out[0].ResolvedAppName | Should -BeExactly 'Contoso Alpha'
        $out[0].Publisher | Should -BeExactly 'Contoso'
        $out[0].MappingSection | Should -BeExactly 'PowerStacks'
        $out[0].MappingRuleId | Should -BeExactly 'ps-contoso-1'
        $out[0].FileVersion | Should -BeExactly '1.0.0.0'
    }

    It 'carries the spec''s per-executable fields in order, and no CandidateTargets on a resolved exe' {
        $out = @(ConvertTo-AUExeUsage @((New-TestEntry)))
        @($out[0].PSObject.Properties.Name) | Should -Be $script:ExeFields
    }

    It 'keeps separate entries for the same build with different targets' {
        $entries = @(
            (New-TestEntry)
            (New-TestEntry @{ UserSid = $script:UserB; Target = (New-TestTarget 'Contoso Alpha (User)') })
        )
        @(ConvertTo-AUExeUsage $entries).Count | Should -Be 2
    }

    It 'gives install status <Expected> for users with <First> and <Second>' -ForEach @(
        @{ First = 'Installed'; Second = 'NotInstalled'; Expected = 'Installed' }
        @{ First = 'NotInstalled'; Second = 'Installed'; Expected = 'Installed' }
        @{ First = 'Unknown'; Second = 'NotInstalled'; Expected = 'Unknown' }
        @{ First = 'Installed'; Second = 'Unknown'; Expected = 'Installed' }
        @{ First = 'NotInstalled'; Second = 'NotInstalled'; Expected = 'NotInstalled' }
    ) {
        $entries = @(
            (New-TestEntry @{ InstallStatus = $First })
            (New-TestEntry @{ UserSid = $script:UserB; InstallStatus = $Second })
        )
        (ConvertTo-AUExeUsage $entries)[0].InstallStatus | Should -BeExactly $Expected
    }

    It 'is Unmapped only when there is no target' {
        $out = @(ConvertTo-AUExeUsage @((New-TestEntry @{ Target = (New-TestUnresolved); InstallStatus = 'Unmapped'; Role = 'Unmapped' })))
        $out[0].InstallStatus | Should -BeExactly 'Unmapped'
        $out[0].MappingSection | Should -BeExactly 'None'
        $out[0].ResolvedAppName | Should -BeNullOrEmpty
    }

    It 'carries CandidateTargets as an array of both DisplayNames on an ambiguous exe' {
        $entry = New-TestEntry @{ Target = (New-TestUnresolved @('Contoso Viewer', 'Contoso Viewer Pro')); InstallStatus = 'Unmapped'; Role = 'Unmapped' }
        $out = (ConvertTo-AUExeUsage @($entry))[0]
        @($out.PSObject.Properties.Name) | Should -Be ($script:ExeFields + 'CandidateTargets')
        , $out.CandidateTargets | Should -BeOfType [string[]]
        $out.CandidateTargets | Should -Be @('Contoso Viewer', 'Contoso Viewer Pro')
        $json = ConvertTo-Json @($out) -Depth 5 -Compress
        $json | Should -Match '"CandidateTargets":\["Contoso Viewer","Contoso Viewer Pro"\]'
    }

    It 'has no CandidateTargets on an unresolved exe with fewer than two candidates' {
        $entry = New-TestEntry @{ Target = (New-TestUnresolved @('Contoso Viewer')); InstallStatus = 'Unmapped'; Role = 'Unmapped' }
        (ConvertTo-AUExeUsage @($entry))[0].PSObject.Properties.Name | Should -Not -Contain 'CandidateTargets'
    }

    It 'marks a build run only by SYSTEM as RanAsSystemOnly, with no use' {
        $entry = New-TestEntry @{ UserSid = $script:SystemSid; UserType = 'System'; LastFocusOrInputTime = $script:Today; LastRanTime = $script:Today }
        $out = (ConvertTo-AUExeUsage @($entry))[0]
        $out.RanAsSystemOnly | Should -BeTrue
        $out.LastUsedTime | Should -BeNullOrEmpty
        $out.UsersWithUse | Should -Be 0
        $out.InFocusSeconds | Should -Be 0
    }

    It 'is RanAsSystemOnly <Expected> for runs by <Types>' -ForEach @(
        @{ Types = @('System', 'Service'); Expected = $true }
        @{ Types = @('Service'); Expected = $true }
        @{ Types = @('Unknown'); Expected = $false }
        @{ Types = @('System', 'Unknown'); Expected = $false }
        @{ Types = @('System', 'CloudOnly'); Expected = $false }
    ) {
        $i = 0
        $entries = @(foreach ($Type in $Types) { $i++; New-TestEntry @{ UserSid = "S-1-5-21-9-9-9-$i"; UserType = $Type; LastRanTime = $script:Today } })
        (ConvertTo-AUExeUsage $entries)[0].RanAsSystemOnly | Should -Be $Expected
    }

    It 'is not RanAsSystemOnly when it never ran' {
        (ConvertTo-AUExeUsage @((New-TestEntry @{ UserSid = $script:SystemSid; UserType = 'System' })))[0].RanAsSystemOnly | Should -BeFalse
    }

    It 'labels unverified identity evidence and blanks the build-specific facts' {
        $facts = New-TestFacts @{ FactsVerified = $false; FileVersion = '9.9'; FileCompanyName = 'Wrong'; PathEvidence = [pscustomobject]@{ CompanyName = 'Google LLC'; ProductName = 'Google Chrome' } }
        $out = (ConvertTo-AUExeUsage @((New-TestEntry @{ Facts = $facts; FactsVerified = $false })))[0]
        $out.FactsVerified | Should -BeFalse
        $out.EvidenceCompanyName | Should -BeExactly 'Google LLC'
        $out.EvidenceProductName | Should -BeExactly 'Google Chrome'
        $out.EvidenceSource | Should -BeExactly 'CurrentFileAtPath'
        foreach ($Field in @('FileDescription', 'FileProductName', 'FileCompanyName', 'FileVersion', 'ProductVersion')) { $out.$Field | Should -BeNullOrEmpty -Because $Field }
        $out.RunPath | Should -BeExactly 'C:\Program Files\Contoso\Alpha\alpha.exe'
    }

    It 'has no evidence fields on a verified build' {
        $out = (ConvertTo-AUExeUsage @((New-TestEntry)))[0]
        $out.EvidenceSource | Should -BeNullOrEmpty
        $out.EvidenceCompanyName | Should -BeNullOrEmpty
    }

    It 'keeps unmatched entries, entries with a Retained target, and NotInstalled entries' {
        $entries = @(
            (New-TestEntry @{ ExeInfo = '!!one.exe!2026/10/01:00:00:00!1!'; ExeName = 'one.exe'; Target = (New-TestUnresolved); InstallStatus = 'Unmapped'; Role = 'Unmapped' })
            (New-TestEntry @{ ExeInfo = '!!two.exe!2026/10/01:00:00:00!2!'; ExeName = 'two.exe'; Target = (New-TestTarget 'Contoso Two' @{ MatchSection = 'Retained'; RetainedFrom = 'Customer'; MatchRuleId = 'c-two-1' }); InstallStatus = 'Installed' })
            (New-TestEntry @{ ExeInfo = '!!visio.exe!2026/05/02:01:00:00!55aa1!'; ExeName = 'visio.exe'; Target = (New-TestTarget 'Microsoft Visio - en-us' @{ MatchSection = 'Customer'; MatchRuleId = 'c-visio-1' }); InstallStatus = 'NotInstalled' })
        )
        $out = @(ConvertTo-AUExeUsage $entries)
        $out.Count | Should -Be 3
        ($out | Where-Object ExeName -EQ 'one.exe').InstallStatus | Should -BeExactly 'Unmapped'
        ($out | Where-Object ExeName -EQ 'two.exe').MappingSection | Should -BeExactly 'Retained'
        ($out | Where-Object ExeName -EQ 'visio.exe').InstallStatus | Should -BeExactly 'NotInstalled'
        ($out | Where-Object ExeName -EQ 'visio.exe').ResolvedAppName | Should -BeExactly 'Microsoft Visio - en-us'
    }

    It 'keeps a Store package entry with ExeName blank and the package family as ProductCode' {
        $family = 'Contoso.Notes_8wekyb3d8bbwe'
        $entry = New-TestEntry @{ ExeInfo = 'Contoso.Notes_1.2.3.0_x64__8wekyb3d8bbwe'; ExeName = $null; Facts = (New-TestFacts @{ ExeName = $null; RunPath = $null; PackageFamily = $family }); Target = (New-TestTarget 'Contoso Notes' @{ PackageFamily = $family }) }
        $out = (ConvertTo-AUExeUsage @($entry))[0]
        $out.ExeName | Should -BeNullOrEmpty
        $out.ExeInfo | Should -BeExactly 'Contoso.Notes_1.2.3.0_x64__8wekyb3d8bbwe'
        $out.ProductCode | Should -BeExactly $family
    }

    It 'returns nothing for no entries' {
        @(ConvertTo-AUExeUsage @()).Count | Should -Be 0
    }
}

Describe 'No user identity in the output (D19, D31)' {
    It 'has no user SID, UPN, or scope in any key or field' {
        $apps = @((New-TestApp 'Contoso Alpha' 'Contoso' @{ Scope = $script:UserA }), (New-TestApp 'Contoso Viewer'), (New-TestApp 'Contoso Viewer Pro'))
        $facts = New-TestFacts @{ RunPath = 'C:\Program Files\Contoso\Alpha\alpha.exe'; UserSid = $script:UserA }
        $entries = @(
            (New-TestUsedEntry $script:Yesterday @{ Facts = $facts })
            (New-TestUsedEntry $script:Today @{ UserSid = $script:UserB; UserType = 'Domain' })
            (New-TestEntry @{ UserSid = $script:SystemSid; UserType = 'System'; LastRanTime = $script:Today })
            (New-TestUsedEntry $script:Today @{ ExeInfo = '!!viewer.exe!2026/08/01:00:00:00!bbbb2!'; ExeName = 'viewer.exe'; Target = (New-TestUnresolved @('Contoso Viewer', 'Contoso Viewer Pro')); InstallStatus = 'Unmapped'; Role = 'Unmapped' })
        )
        $appUsage = Invoke-TestAppUsage -Entries $entries -Apps $apps
        $exeUsage = @(ConvertTo-AUExeUsage $entries)
        $json = (ConvertTo-Json @($appUsage) -Depth 6 -Compress) + (ConvertTo-Json $exeUsage -Depth 6 -Compress)
        foreach ($Sid in @($script:UserA, $script:UserB, $script:SystemSid)) { $json.Contains($Sid) | Should -BeFalse -Because $Sid }
        $json | Should -Not -Match 'S-1-\d'
        $json | Should -Not -Match '@'
        $names = @($appUsage.Keys) + @($appUsage.Values | ForEach-Object { $_.PSObject.Properties.Name }) + @($exeUsage | ForEach-Object { $_.PSObject.Properties.Name })
        foreach ($Bad in @('UserSid', 'Scope', 'AppScope', 'Upn', 'UserPrincipalName', 'AppLastUsedBy', 'LastUsedBy', 'ProfilePath'))
        {
            $names | Should -Not -Contain $Bad
        }
    }
}

Describe 'Mapping vocabulary in the output (D52)' {
    It 'gives an unmapped exe MappingSection None, no MappingRuleId, and Unmapped status and role, with no Match fields' {
        $out = @(ConvertTo-AUExeUsage @((New-TestEntry @{ Target = (New-TestUnresolved); InstallStatus = 'Unmapped'; Role = 'Unmapped' })))
        $out[0].MappingSection | Should -BeExactly 'None'
        $out[0].MappingRuleId | Should -BeNullOrEmpty
        $out[0].InstallStatus | Should -BeExactly 'Unmapped'
        $out[0].Role | Should -BeExactly 'Unmapped'
        @($out[0].PSObject.Properties.Name) | Should -Contain 'MappingSection'
        @($out[0].PSObject.Properties.Name) | Should -Contain 'MappingRuleId'
        @($out[0].PSObject.Properties.Name) | Should -Not -Contain 'MatchSection'
        @($out[0].PSObject.Properties.Name) | Should -Not -Contain 'MatchRuleId'
    }

    It 'gives Get-AURole and Get-AUInstallStatus Unmapped for an exe with no target' {
        Get-AURole (New-TestFacts) (New-TestUnresolved) (New-TestClassification) @() | Should -BeExactly 'Unmapped'
        Get-AUInstallStatus (New-TestUnresolved) @((New-TestApp 'Contoso Alpha')) (New-TestScopeRead) $script:UserA | Should -BeExactly 'Unmapped'
    }

    It 'gives a mapped exe its MappingSection and MappingRuleId' {
        $target = New-TestTarget 'Contoso Alpha' @{ MatchRuleId = 'ps-arp-compare'; RuleType = 'arpCompare' }
        $out = @(ConvertTo-AUExeUsage @((New-TestEntry @{ Target = $target })))
        $out[0].MappingSection | Should -BeExactly 'PowerStacks'
        $out[0].MappingRuleId | Should -BeExactly 'ps-arp-compare'
    }

    It 'gives an app with no known exe NoExeMapped, with AppMappedExeCount and no AppMatchedExeCount' {
        $value = (Invoke-TestAppUsage)['Contoso Alpha']
        $value.AppUsageStatus | Should -BeExactly 'NoExeMapped'
        $value.AppMappedExeCount | Should -Be 0
        @($value.PSObject.Properties.Name) | Should -Contain 'AppMappedExeCount'
        @($value.PSObject.Properties.Name) | Should -Not -Contain 'AppMatchedExeCount'
    }

    It 'lists AppMappedExeCount in the installed-app field names' {
        $script:AUAppFieldNames | Should -Contain 'AppMappedExeCount'
        $script:AUAppFieldNames | Should -Not -Contain 'AppMatchedExeCount'
    }
}

Describe 'Publisher guard (D53 c)' {
    BeforeAll {
        $script:KeePassName = 'KeePass Password Safe 2.57.1'
        $script:KeePassApps = @((New-TestApp $script:KeePassName 'Dominik Reichl'))
        $script:KeePassKnown = New-TestKnown @{ $script:KeePassName = 'keepass.exe' }
        # Julien's case: the vendor renamed the exe, so the new one is unmapped and the known one never ran.
        function New-TestRenamedRun([hashtable]$Facts = @{}, [hashtable]$Values = @{})
        {
            $FactValues = @{ ExeName = 'kp.exe'; RunPath = 'D:\Portable\KeePass\kp.exe'; FileCompanyName = 'Dominik Reichl'; FileProductName = 'KeePass'; FileDescription = 'KeePass' }
            foreach ($Key in $Facts.Keys) { $FactValues[$Key] = $Facts[$Key] }
            $Base = @{ ExeInfo = '!!kp.exe!2026/11/01:00:00:00!4b4b!'; ExeName = 'kp.exe'; Role = 'Unmapped'; InstallStatus = 'Unmapped'; Target = (New-TestUnresolved); Facts = (New-TestFacts $FactValues); FocusTotal = [double]60 }
            foreach ($Key in $Values.Keys) { $Base[$Key] = $Values[$Key] }
            return New-TestUsedEntry $script:Today $Base
        }
        function Get-TestKeePassStatus([object[]]$Entries, [hashtable]$Known = $script:KeePassKnown)
        {
            return (Invoke-TestAppUsage -Entries $Entries -Apps $script:KeePassApps -Known $Known)[$script:KeePassName].AppUsageStatus
        }
    }

    It 'gives the distinctive words of <Text>' -ForEach @(
        @{ Text = 'KeePass Password Safe 2.57.1'; Publisher = 'Dominik Reichl'; Expected = @('keepass', 'password', 'safe') }
        @{ Text = 'Microsoft Visual Studio Setup WMI Provider'; Publisher = 'Microsoft Corporation'; Expected = @('provider', 'visual', 'wmi') }
    ) {
        @(Get-AUDistinctiveWords $Text $Publisher) | Should -Be $Expected
    }

    It 'gives no distinctive words for generic, publisher, short, numeric, or blank text' {
        @(Get-AUDistinctiveWords "Microsoft$([char]0x00AE) Windows$([char]0x00AE) Operating System" 'Microsoft Corporation').Count | Should -Be 0
        @(Get-AUDistinctiveWords 'Contoso 2026 Go' 'Contoso, Inc.').Count | Should -Be 0
        @(Get-AUDistinctiveWords $null 'Contoso').Count | Should -Be 0
        @(Get-AUDistinctiveWords '   ' 'Contoso').Count | Should -Be 0
    }

    It 'is Ambiguous, not NotUsed, when a renamed exe with the app''s publisher and a shared word was used' {
        Get-TestKeePassStatus @((New-TestRenamedRun)) | Should -BeExactly 'Ambiguous'
    }

    It 'stays NotUsed when the renamed exe ran only in the background' {
        $background = New-TestRenamedRun -Values @{ LastFocusOrInputTime = $null; FocusTotal = [double]0 }
        Get-TestKeePassStatus @($background) | Should -BeExactly 'NotUsed'
    }

    It 'stays NotUsed when the exe''s company is another publisher' {
        Get-TestKeePassStatus @((New-TestRenamedRun @{ FileCompanyName = 'Contoso' })) | Should -BeExactly 'NotUsed'
    }

    It 'stays NotUsed when the exe has the Windows role, is ignored, or was used only as SYSTEM' {
        $windows = New-TestRenamedRun -Values @{ Role = 'Windows' }
        $ignored = New-TestRenamedRun -Values @{ Classification = (New-TestClassification 'ps-ignore-1') }
        $system = New-TestRenamedRun -Values @{ UserSid = $script:SystemSid; UserType = 'System' }
        foreach ($Entry in @($windows, $ignored, $system))
        {
            Get-TestKeePassStatus @($Entry) | Should -BeExactly 'NotUsed' -Because "$($Entry.Role) $($Entry.UserType)"
        }
    }

    It 'leaves a big vendor''s unrelated app NotUsed beside its other used exes (John''s run)' {
        $name = 'Microsoft Visual Studio Setup WMI Provider'
        $apps = @((New-TestApp $name 'Microsoft Corporation'))
        $mstsc = New-TestRenamedRun @{ ExeName = 'mstsc.exe'; RunPath = 'C:\Windows\System32\mstsc.exe'; FileCompanyName = 'Microsoft Corporation'; FileProductName = "Microsoft$([char]0x00AE) Windows$([char]0x00AE) Operating System"; FileDescription = 'Remote Desktop Connection' } @{ ExeInfo = '!!mstsc.exe!2026/11/01:00:00:00!5c5c!'; ExeName = 'mstsc.exe'; Role = 'Windows'; FocusTotal = [double]35261 }
        $ssms = New-TestRenamedRun @{ ExeName = 'ssms.exe'; RunPath = 'C:\Program Files (x86)\Microsoft SQL Server Management Studio 19\Common7\IDE\Ssms.exe'; FileCompanyName = 'Microsoft Corporation'; FileProductName = 'SQL Server Management Studio'; FileDescription = 'SSMS' } @{ ExeInfo = '!!ssms.exe!2026/11/01:00:00:00!6d6d!'; ExeName = 'ssms.exe'; Role = 'App'; FocusTotal = [double]120 }
        $known = New-TestKnown @{ $name = 'wmiprovider.exe' }
        (Invoke-TestAppUsage -Entries @($mstsc, $ssms) -Apps $apps -Known $known)[$name].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'counts current-file evidence for an unverified build' {
        $pathEvidence = [pscustomobject]@{ CompanyName = 'Dominik Reichl'; ProductName = 'KeePass' }
        $run = New-TestRenamedRun @{ FactsVerified = $false; FileCompanyName = $null; FileProductName = $null; FileDescription = $null; FileVersion = $null; ProductVersion = $null; PathEvidence = $pathEvidence } @{ FactsVerified = $false }
        Get-TestKeePassStatus @($run) | Should -BeExactly 'Ambiguous'
    }

    It 'changes only NotUsed: NoExeMapped and Used stay' {
        Get-TestKeePassStatus @((New-TestRenamedRun)) (New-TestKnown @{}) | Should -BeExactly 'NoExeMapped'
        $keepass = New-TestUsedEntry $script:Today @{ ExeInfo = '!!keepass.exe!2026/10/01:00:00:00!3a3a!'; ExeName = 'keepass.exe'; Target = (New-TestTarget $script:KeePassName @{ TargetPublisher = 'Dominik Reichl' }); Facts = (New-TestFacts @{ ExeName = 'keepass.exe'; RunPath = 'C:\Program Files\KeePass Password Safe 2\KeePass.exe'; FileCompanyName = 'Dominik Reichl'; FileProductName = 'KeePass' }) }
        Get-TestKeePassStatus @($keepass, (New-TestRenamedRun)) | Should -BeExactly 'Used'
    }
}

Describe 'Component (D53 e)' {
    BeforeAll {
        $script:VcName = 'Microsoft Visual C++ 2022 X64 Minimum Runtime - 14.51.36247'
        $script:DotnetName = 'Microsoft .NET Runtime - 8.0.34 (x64)'
        $script:DotnetCode = '{5A66E598-37BD-4C8A-A7CB-A71C32ABCD6B}'
        $script:Vc = New-TestApp $script:VcName 'Microsoft Corporation'
        $script:Dotnet = New-TestApp $script:DotnetName 'Microsoft Corporation' @{ ProductCode = $script:DotnetCode }
        $script:Components = @{ $script:VcName = 'ps-comp-vcredist-2'; $script:DotnetName = 'ps-comp-dotnet-2' }

        # Both files through the real loader: our component rules, and the customer's when given.
        function New-TestComponentMappings([string[]]$Ours, [string[]]$Theirs = @())
        {
            $script:MappingsCount++
            $Dir = Join-Path 'TestDrive:\' "components$($script:MappingsCount)"
            New-Item -ItemType Directory -Path $Dir -Force | Out-Null
            $Dir = (Resolve-Path $Dir).ProviderPath
            [IO.File]::WriteAllText((Join-Path $Dir 'powerstacks-mappings.json'), '{ "schemaVersion": 1, "powerStacks": { "version": "test", "identityRules": [], "componentRules": [' + ($Ours -join ',') + '] } }')
            $CustomerPath = Join-Path $Dir 'customer-mappings.json'
            if ($Theirs.Count -gt 0) { [IO.File]::WriteAllText($CustomerPath, '{ "schemaVersion": 1, "customer": { "componentRules": [' + ($Theirs -join ',') + '] } }') }
            $Result = Get-AUMappings -Embedded '' -BesideDir $Dir -CustomerPath $CustomerPath
            if ($Result.Errors.Count -gt 0) { throw "Test mappings are invalid: $($Result.Errors -join ' | ')" }
            return $Result
        }
    }

    It 'is Component for a runtime with no known exe' {
        $apps = @($script:Vc)
        (Invoke-TestAppUsage -Entries @() -Apps $apps)[$script:VcName].AppUsageStatus | Should -BeExactly 'NoExeMapped'
        (Invoke-TestAppUsage -Entries @() -Apps $apps -ComponentApps $script:Components)[$script:VcName].AppUsageStatus | Should -BeExactly 'Component'
    }

    It 'is Component, not NotUsed, for a runtime whose known exe (Windows Installer) didn''t run' {
        $apps = @($script:Dotnet)
        $known = Get-AUKnownExes $apps @{ 'c:\program files\dotnet\dotnet.exe' = $script:DotnetCode } $null @()
        @($known[$script:DotnetName]) | Should -Contain 'dotnet.exe'
        (Invoke-TestAppUsage -Entries @() -Apps $apps -Known $known)[$script:DotnetName].AppUsageStatus | Should -BeExactly 'NotUsed'
        (Invoke-TestAppUsage -Entries @() -Apps $apps -Known $known -ComponentApps $script:Components)[$script:DotnetName].AppUsageStatus | Should -BeExactly 'Component'
    }

    It 'is Used for a component whose mapped exe has credited use' {
        $apps = @($script:Dotnet)
        $used = New-TestUsedEntry $script:Today @{ ExeInfo = '!!dotnet.exe!2026/11/01:00:00:00!7e7e!'; ExeName = 'dotnet.exe'; Target = (New-TestTarget $script:DotnetName @{ TargetPublisher = 'Microsoft Corporation' }) }
        $usage = Invoke-TestAppUsage -Entries @($used) -Apps $apps -ComponentApps $script:Components
        $usage[$script:DotnetName].AppUsageStatus | Should -BeExactly 'Used'
        $usage[$script:DotnetName].AppLastUsedDate | Should -Not -BeNullOrEmpty
    }

    It 'is Ambiguous for a component among an unresolved exe''s CandidateTargets that ran' {
        $apps = @($script:Vc, (New-TestApp 'Contoso Alpha'))
        $ran = New-TestUsedEntry $script:Today @{ Target = (New-TestUnresolved @($script:VcName, 'Contoso Alpha')) }
        $usage = Invoke-TestAppUsage -Entries @($ran) -Apps $apps -ComponentApps $script:Components
        $usage[$script:VcName].AppUsageStatus | Should -BeExactly 'Ambiguous'
        $usage['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Ambiguous'
    }

    It 'is blank for a component whose scope wasn''t read' {
        $apps = @((New-TestApp $script:VcName 'Microsoft Corporation' @{ Scope = $script:UserB }))
        $usage = Invoke-TestAppUsage -Entries @() -Apps $apps -ScopeRead (New-TestScopeRead @{ $script:UserB = 'Unread' }) -ComponentApps $script:Components
        $usage[$script:VcName].AppUsageStatus | Should -BeNullOrEmpty
    }

    It 'Get-AUComponentApps gives a customer rule over a PowerStacks rule for the same app' {
        $m = New-TestComponentMappings @('{ "id": "ps-comp-vc-1", "type": "component", "target": { "displayName": "Microsoft Visual C++ *", "publisher": "Microsoft Corporation" } }') @('{ "id": "c-comp-vc-1", "type": "component", "target": { "displayName": "Microsoft Visual C++ 2022*", "publisher": "Microsoft*" } }')
        $other = New-TestApp 'Microsoft Visual C++ 2013 x86 Additional Runtime - 12.0.40664' 'Microsoft Corporation'
        $r = Get-AUComponentApps -Apps @($script:Vc, $other, (New-TestApp 'Contoso Alpha')) -Mappings $m
        $r.Count | Should -Be 2
        $r[$script:VcName] | Should -BeExactly 'c-comp-vc-1'
        $r[$script:VcName.ToUpperInvariant()] | Should -BeExactly 'c-comp-vc-1'
        $r[$other.DisplayName] | Should -BeExactly 'ps-comp-vc-1'
        $r.ContainsKey('Contoso Alpha') | Should -BeFalse
    }

    It 'Get-AUComponentApps matches a "" target publisher only to a blank Publisher' {
        $m = New-TestComponentMappings @('{ "id": "ps-comp-shim-1", "type": "component", "target": { "displayName": "Microsoft Windows Application Compatibility Fix Database", "publisher": "" } }')
        $name = 'Microsoft Windows Application Compatibility Fix Database'
        foreach ($Blank in @('', '  ', $null))
        {
            $app = New-TestApp $name 'Microsoft'
            $app.Publisher = $Blank
            (Get-AUComponentApps -Apps @($app) -Mappings $m)[$name] | Should -BeExactly 'ps-comp-shim-1' -Because "Publisher '$Blank'"
        }
        (Get-AUComponentApps -Apps @((New-TestApp $name 'Microsoft')) -Mappings $m).Count | Should -Be 0
    }
}

Describe 'An add-in under a pattern target (known limitation, Task 7 fix round 2)' {
    # Pins current behavior so a change is deliberate: a rule whose target pattern matches an app and
    # its add-in gives the add-in the app's exe, so the add-in reads NotUsed while the app is in use.
    # A component rule is the fix (PowerStacks ships them for the Zoom and Webex plug-ins).
    BeforeAll {
        $script:AddinMappings = New-TestMappings @('{ "id": "ps-contoso-alpha-1", "type": "identity", "when": { "exeName": "alpha.exe", "publisher": "Contoso*" }, "target": { "displayName": "Contoso Alpha*", "publisher": "Contoso*" } }')
        $script:AddinApps = @((New-TestApp 'Contoso Alpha'), (New-TestApp 'Contoso Alpha Outlook Add-in'))
        $script:AlphaUsed = New-TestUsedEntry $script:Today @{ Target = (New-TestTarget 'Contoso Alpha' @{ MatchRuleId = 'ps-resolve-product' }) }
        $script:AddinKnown = Get-AUKnownExes $script:AddinApps @{} $script:AddinMappings @($script:AlphaUsed)
    }

    It 'gives the add-in the rule''s exe as a known exe' {
        @($script:AddinKnown['Contoso Alpha Outlook Add-in']) | Should -Contain 'alpha.exe'
    }

    It 'reads NotUsed for the add-in without a component rule, while the app is Used' {
        $usage = Invoke-TestAppUsage -Entries @($script:AlphaUsed) -Apps $script:AddinApps -Known $script:AddinKnown
        $usage['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Used'
        $usage['Contoso Alpha Outlook Add-in'].AppUsageStatus | Should -BeExactly 'NotUsed'
    }

    It 'reads Component for the add-in with a component rule' {
        $usage = Invoke-TestAppUsage -Entries @($script:AlphaUsed) -Apps $script:AddinApps -Known $script:AddinKnown -ComponentApps @{ 'Contoso Alpha Outlook Add-in' = 'c-comp-alpha-addin-1' }
        $usage['Contoso Alpha'].AppUsageStatus | Should -BeExactly 'Used'
        $usage['Contoso Alpha Outlook Add-in'].AppUsageStatus | Should -BeExactly 'Component'
    }
}
