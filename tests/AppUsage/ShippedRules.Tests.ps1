BeforeAll {
    . "$PSScriptRoot\_Import.ps1"
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    # The shipped powerstacks-mappings.json, through the real loader, with no customer file.
    $script:Shipped = Get-AUMappings -Embedded '' -BesideDir $RepoRoot -CustomerPath (Join-Path $TestDrive 'no-customer-mappings.json')

    # Verified facts in the Task 14 shape, with only the exe name and the file's CompanyName known, so
    # the ARP comparison has no name to compare and the named rule is what maps the exe.
    function New-TestFacts([string]$Exe, [string]$Company, [hashtable]$Values = @{})
    {
        $Path = 'C:\Program Files\Vendor\' + $Exe
        $Facts = [ordered]@{
            ExeName         = $Exe
            RunPath         = $Path
            LocationClass   = (Get-AULocationClass $Path)
            FileDescription = $null
            FileProductName = $null
            FileCompanyName = $Company
            FileVersion     = '1.0.0.0'
            ProductVersion  = '1.0.0.0'
            FactsVerified   = $true
            Subsystem       = 'GUI'
            MsiProductCode  = $null
            PackageFamily   = $null
            IsServiceBinary = $false
            UserSid         = 'S-1-5-21-1111111111-2222222222-3333333333-1001'
            PathEvidence    = $null
        }
        foreach ($Key in $Values.Keys) { $Facts[$Key] = $Values[$Key] }
        return [pscustomobject]$Facts
    }

    # An installed-app entry in the Task 13 shape, machine scope, no install folder unless given.
    function New-TestApp([string]$Name, [string]$Publisher, [hashtable]$Values = @{})
    {
        $App = [ordered]@{
            DisplayName = $Name; Publisher = $Publisher; DisplayVersion = $null; ProductCode = $null; PackageFamily = $null
            InstallLocation = $null; DisplayIcon = $null; UninstallString = $null; Architecture = $null; Scope = 'Machine'; ProfilePath = $null
        }
        foreach ($Key in $Values.Keys) { $App[$Key] = $Values[$Key] }
        return [pscustomobject]$App
    }

    # Apps from the same device, so each rule has to pick its own app out of several.
    $script:Neighbors = @(
        (New-TestApp 'Google Chrome' 'Google LLC')
        (New-TestApp 'Microsoft Edge' 'Microsoft Corporation')
        (New-TestApp 'Adobe Creative Cloud' 'Adobe Inc.')
        (New-TestApp 'Git' 'The Git Development Community')
    )
}

Describe 'Shipped component rules (D53 e)' {
    It 'the shipped file loads with no errors' {
        $script:Shipped.Errors | Should -BeNullOrEmpty
        @($script:Shipped.Mappings.powerStacks.componentRules).Count | Should -BeGreaterThan 0
        foreach ($Rule in $script:Shipped.Mappings.powerStacks.componentRules)
        {
            $Rule.id | Should -Match '^ps-comp-'
            $Rule.type | Should -BeExactly 'component'
        }
    }

    It '<Name> is a component' -ForEach @(
        @{ Name = 'Microsoft Visual C++ 2013 x86 Additional Runtime - 12.0.40664'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Microsoft .NET Host FX Resolver - 7.0.20 (x64)'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Microsoft.NET.Workload.Mono.Toolchain.net6.Manifest (x64)'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Microsoft ASP.NET Core 8.0.34 Shared Framework (x64)'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'GDR 1155 for SQL Server 2025 (KB5132748) (64-bit)'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'SQL Server 2025 XEvent'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'vs_minshellx64msi'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Windows PE ARM ARM64 wims'; Publisher = 'Microsoft' }
        @{ Name = 'NVIDIA Graphics Driver 610.60'; Publisher = 'NVIDIA Corporation' }
        @{ Name = 'Realtek Audio Driver'; Publisher = 'Realtek Semiconductor Corp.' }
        @{ Name = 'Intel(R) Graphics Software & Drivers'; Publisher = 'Intel(R) Corporation' }
    ) {
        $r = Get-AUComponentApps -Apps @((New-TestApp $Name $Publisher)) -Mappings $script:Shipped
        $r.Count | Should -Be 1
        $r[$Name] | Should -Match '^ps-comp-'
    }

    It '<Name> is not a component' -ForEach @(
        @{ Name = 'Google Chrome'; Publisher = 'Google LLC' }
        @{ Name = 'Microsoft Edge'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Microsoft Visual Studio Code'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Git'; Publisher = 'The Git Development Community' }
        @{ Name = 'Python 3.14.3'; Publisher = 'Python Software Foundation' }
        @{ Name = 'Adobe Creative Cloud'; Publisher = 'Adobe Inc.' }
        @{ Name = 'PowerToys (Preview)'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Snagit 2021'; Publisher = 'TechSmith Corporation' }
        @{ Name = 'Telegram Desktop'; Publisher = 'Telegram FZ-LLC' }
        @{ Name = 'Microsoft OneDrive'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'Microsoft 365 - en-us'; Publisher = 'Microsoft Corporation' }
        @{ Name = 'SQL Server Management Studio 22'; Publisher = 'Microsoft Corporation' }
    ) {
        (Get-AUComponentApps -Apps @((New-TestApp $Name $Publisher)) -Mappings $script:Shipped).Count | Should -Be 0
    }
}

Describe 'Shipped named rules (D53 e)' {
    It '<Id> maps <Exe> to <App>' -ForEach @(
        @{ Id = 'ps-m365apps-1'; Exe = 'WINWORD.EXE'; Company = 'Microsoft Corporation'; App = 'Microsoft 365 - en-us'; AppPublisher = 'Microsoft Corporation' }
        @{ Id = 'ps-m365apps-2'; Exe = 'EXCEL.EXE'; Company = 'Microsoft Corporation'; App = 'Microsoft 365 - en-us'; AppPublisher = 'Microsoft Corporation' }
        @{ Id = 'ps-m365apps-3'; Exe = 'POWERPNT.EXE'; Company = 'Microsoft Corporation'; App = 'Microsoft 365 - en-us'; AppPublisher = 'Microsoft Corporation' }
        @{ Id = 'ps-m365apps-4'; Exe = 'OUTLOOK.EXE'; Company = 'Microsoft Corporation'; App = 'Microsoft 365 - en-us'; AppPublisher = 'Microsoft Corporation' }
        @{ Id = 'ps-m365apps-5'; Exe = 'ONENOTE.EXE'; Company = 'Microsoft Corporation'; App = 'Microsoft 365 - en-us'; AppPublisher = 'Microsoft Corporation' }
        @{ Id = 'ps-m365apps-6'; Exe = 'MSACCESS.EXE'; Company = 'Microsoft Corporation'; App = 'Microsoft 365 - en-us'; AppPublisher = 'Microsoft Corporation' }
        @{ Id = 'ps-acrobat-1'; Exe = 'Acrobat.exe'; Company = 'Adobe Systems Incorporated'; App = 'Adobe Acrobat (64-bit)'; AppPublisher = 'Adobe' }
        @{ Id = 'ps-photoshop-1'; Exe = 'Photoshop.exe'; Company = 'Adobe'; App = 'Adobe Photoshop 2026'; AppPublisher = 'Adobe Inc.' }
        @{ Id = 'ps-7zip-1'; Exe = '7zFM.exe'; Company = 'Igor Pavlov'; App = '7-Zip 23.01 (x64)'; AppPublisher = 'Igor Pavlov' }
        @{ Id = 'ps-notepadpp-1'; Exe = 'notepad++.exe'; Company = 'Don HO'; App = 'Notepad++ (64-bit x64)'; AppPublisher = 'Notepad++ Team' }
        @{ Id = 'ps-irfanview-1'; Exe = 'i_view64.exe'; Company = 'Irfan Skiljan'; App = 'IrfanView 4.73 (64-bit)'; AppPublisher = 'Irfan Skiljan' }
        @{ Id = 'ps-githubdesktop-1'; Exe = 'GitHubDesktop.exe'; Company = 'GitHub, Inc.'; App = 'GitHub Desktop'; AppPublisher = 'GitHub, Inc.' }
        @{ Id = 'ps-cursor-1'; Exe = 'Cursor.exe'; Company = 'Anysphere'; App = 'Cursor (User)'; AppPublisher = 'Anysphere' }
        @{ Id = 'ps-asana-1'; Exe = 'Asana.exe'; Company = 'Asana, Inc.'; App = 'Asana'; AppPublisher = 'Asana, Inc.' }
        @{ Id = 'ps-logioptionsplus-1'; Exe = 'logioptionsplus_agent.exe'; Company = 'Logitech, Inc.'; App = 'Logi Options+'; AppPublisher = 'Logitech' }
        @{ Id = 'ps-imazing-1'; Exe = 'iMazing.exe'; Company = 'DigiDNA'; App = 'iMazing'; AppPublisher = 'DigiDNA' }
        @{ Id = 'ps-insta360studio-1'; Exe = 'Insta360 Studio.exe'; Company = 'Insta360'; App = 'Insta360 Studio version 5.9.10'; AppPublisher = 'Insta360' }
        @{ Id = 'ps-insta360link-1'; Exe = 'Insta360 Link Controller.exe'; Company = 'Arashi Vision Inc.'; App = 'Insta360 Link Controller version 2.2.3.13'; AppPublisher = 'Arashi Vision Inc.' }
        @{ Id = 'ps-dwgtrueview-1'; Exe = 'dwgviewr.exe'; Company = 'Autodesk, Inc.'; App = 'Autodesk DWG TrueView 2026 - English'; AppPublisher = 'Autodesk, Inc.' }
        @{ Id = 'ps-ssms-1'; Exe = 'SSMS.exe'; Company = 'Microsoft Corporation'; App = 'SQL Server Management Studio 22'; AppPublisher = 'Microsoft Corporation' }
        @{ Id = 'ps-pandoc-1'; Exe = 'pandoc.exe'; Company = ''; App = 'Pandoc 3.10'; AppPublisher = 'John MacFarlane' }
        @{ Id = 'ps-terraform-1'; Exe = 'terraform.exe'; Company = ''; App = 'HashiCorp Terraform'; AppPublisher = 'HashiCorp' }
        @{ Id = 'ps-canonijscan-1'; Exe = 'SCANUTILITY.exe'; Company = 'CANON INC.'; App = 'Canon IJ Scan Utility'; AppPublisher = 'Canon Inc.' }
        @{ Id = 'ps-canonwifi-1'; Exe = 'cnwidadr2.exe'; Company = 'CANON INC.'; App = 'Canon Wi-Fi Connection Assistant'; AppPublisher = 'Canon Inc.' }
        @{ Id = 'ps-keepass-1'; Exe = 'KeePass.exe'; Company = 'Dominik Reichl'; App = 'KeePass Password Safe 2.57.1'; AppPublisher = 'Dominik Reichl' }
        @{ Id = 'ps-zoom-1'; Exe = 'Zoom.exe'; Company = 'Zoom Communications, Inc.'; App = 'Zoom Workplace'; AppPublisher = 'Zoom Communications, Inc.' }
        @{ Id = 'ps-webex-1'; Exe = 'CiscoCollabHost.exe'; Company = 'Cisco Systems, Inc.'; App = 'Webex'; AppPublisher = 'Cisco Systems, Inc' }
    ) {
        $apps = @($script:Neighbors) + @((New-TestApp $App $AppPublisher))
        $r = Resolve-AUIdentity (New-TestFacts $Exe $Company) $script:Shipped $apps
        $r.MatchSection | Should -BeExactly 'PowerStacks'
        $r.MatchRuleId | Should -BeExactly $Id
        $r.ResolvedAppName | Should -BeExactly $App
        $r.EvidenceUsed | Should -BeExactly 'Verified'
    }

    It 'maps 7z.exe in another app''s install folder to that app, before the 7-Zip rule (Ruling 11)' {
        $studio = New-TestApp 'Insta360 Studio version 5.9.10' 'Insta360' @{ InstallLocation = 'C:\Program Files\Insta360 Studio\' }
        $apps = @($studio, (New-TestApp '7-Zip 23.01 (x64)' 'Igor Pavlov'))
        $facts = New-TestFacts '7z.exe' 'Igor Pavlov' @{ RunPath = 'C:\Program Files\Insta360 Studio\7z.exe'; LocationClass = 'ProgramFiles' }
        $r = Resolve-AUIdentity $facts $script:Shipped $apps
        $r.ResolvedAppName | Should -BeExactly 'Insta360 Studio version 5.9.10'
        $r.MatchRuleId | Should -BeExactly 'ps-own-folder'
    }

    It 'knows winword.exe for an installed Microsoft 365 - en-us' {
        $apps = @((New-TestApp 'Microsoft 365 - en-us' 'Microsoft Corporation'))
        $known = Get-AUKnownExes $apps @{} $script:Shipped @()
        @($known['Microsoft 365 - en-us']) | Should -Contain 'winword.exe'
    }
}

Describe 'Plug-ins beside their main app (Task 7 fix round 1)' {
    BeforeAll {
        $script:Watching = [datetime]::SpecifyKind([datetime]'2026-10-01T00:00:00', 'Utc')
        $script:Today = [datetime]::SpecifyKind([datetime]'2026-11-21T09:45:12', 'Utc')

        # The main exe used today by an interactive user, matched and classified the way Invoke-AppUsage does it.
        function New-TestUsedRun([pscustomobject]$Facts, [object[]]$Apps, [hashtable]$ComponentApps)
        {
            $Index = New-AUAppIndex $Apps -ComponentApps $ComponentApps
            $Identity = Resolve-AUIdentity -Facts $Facts -Mappings $script:Shipped -InstalledApps $Apps -AppIndex $Index
            $Target = Resolve-AUTarget -Identity $Identity -StoredTarget $null -Mappings $script:Shipped
            $Classification = Get-AUClassification -Facts $Facts -Mappings $script:Shipped -MatchSection $Target.MatchSection
            $Role = Get-AURole -Facts $Facts -Target $Target -Classification $Classification -InstalledApps $Apps -AppIndex $Index
            $Exe = [string]$Facts.ExeName
            return [pscustomobject][ordered]@{
                UserSid = [string]$Facts.UserSid; ExeInfo = "!!$Exe!2026/11/01:00:00:00!1a2b!"; ExeName = $Exe; FirstSeen = $script:Watching
                Counted = @{}; ArchivedFocus = [double]0; ArchivedInput = [double]0
                LastFocusOrInputTime = $script:Today; LastInteractiveRunTime = $script:Today; LastRanTime = $script:Today
                Facts = $Facts; FactsVerified = $true; StoredTarget = $null; FocusTotal = [double]120
                Target = $Target; Classification = $Classification; Role = $Role; UserType = 'Local'; InstallStatus = 'Installed'
            }
        }

        function Get-TestPairUsage([pscustomobject]$Facts, [object[]]$Apps)
        {
            $Components = Get-AUComponentApps -Apps $Apps -Mappings $script:Shipped
            $Entry = New-TestUsedRun $Facts $Apps $Components
            $Known = Get-AUKnownExes $Apps @{} $script:Shipped @($Entry)
            $Inventory = @(foreach ($App in $Apps) { [pscustomobject]@{ AppName = $App.DisplayName } })
            $ScopeRead = @{ Machine = 'Read'; [string]$Facts.UserSid = 'Read' }
            return Get-AUAppUsage -Entries @($Entry) -InventoryApps $Inventory -KnownExesByApp $Known -WatchingSince $script:Watching -ScopeRead $ScopeRead -Apps $Apps -CollectionOk $true -ComponentApps $Components
        }
    }

    It '<Main> reads Used and <Plugin> reads Component when <Exe> is used' -ForEach @(
        @{ Exe = 'Zoom.exe'; Company = 'Zoom Communications, Inc.'; Main = 'Zoom Workplace'; MainPublisher = 'Zoom Communications, Inc.'; Plugin = 'Zoom Outlook Plugin'; PluginPublisher = 'Zoom Video Communications, Inc.'; Rule = 'ps-comp-zoom-1' }
        @{ Exe = 'CiscoCollabHost.exe'; Company = 'Cisco Systems, Inc.'; Main = 'Webex'; MainPublisher = 'Cisco Systems, Inc'; Plugin = 'Webex Productivity Tools'; PluginPublisher = 'Cisco Webex LLC'; Rule = 'ps-comp-webex-1' }
    ) {
        $apps = @((New-TestApp $Main $MainPublisher), (New-TestApp $Plugin $PluginPublisher))
        (Get-AUComponentApps -Apps $apps -Mappings $script:Shipped)[$Plugin] | Should -BeExactly $Rule
        $usage = Get-TestPairUsage (New-TestFacts $Exe $Company) $apps
        $usage[$Main].AppUsageStatus | Should -BeExactly 'Used'
        $usage[$Plugin].AppUsageStatus | Should -BeExactly 'Component'
    }
}

Describe 'Shipped rules on the final review''s layouts (D53 clarified)' {
    BeforeAll {
        $script:Watching = [datetime]::SpecifyKind([datetime]'2026-10-01T00:00:00', 'Utc')
        $script:Today = [datetime]::SpecifyKind([datetime]'2026-11-21T09:45:12', 'Utc')

        # Each exe used today by an interactive user, matched and classified the way Invoke-AppUsage does
        # it, with the run's component apps and app index; then the apps' usage.
        function Get-TestRunUsage([object[]]$FactsList, [object[]]$Apps, [hashtable]$MsiFileMap = @{})
        {
            $Components = Get-AUComponentApps -Apps $Apps -Mappings $script:Shipped
            $Index = New-AUAppIndex $Apps -ComponentApps $Components
            $Entries = @(foreach ($Facts in $FactsList)
                {
                    $Identity = Resolve-AUIdentity -Facts $Facts -Mappings $script:Shipped -InstalledApps $Apps -AppIndex $Index
                    $Target = Resolve-AUTarget -Identity $Identity -StoredTarget $null -Mappings $script:Shipped
                    $Classification = Get-AUClassification -Facts $Facts -Mappings $script:Shipped -MatchSection $Target.MatchSection
                    $Role = Get-AURole -Facts $Facts -Target $Target -Classification $Classification -InstalledApps $Apps -AppIndex $Index
                    $Exe = [string]$Facts.ExeName
                    [pscustomobject][ordered]@{
                        UserSid = [string]$Facts.UserSid; ExeInfo = "!!$Exe!2026/11/01:00:00:00!1a2b!"; ExeName = $Exe; FirstSeen = $script:Watching
                        Counted = @{}; ArchivedFocus = [double]0; ArchivedInput = [double]0
                        LastFocusOrInputTime = $script:Today; LastInteractiveRunTime = $script:Today; LastRanTime = $script:Today
                        Facts = $Facts; FactsVerified = $true; StoredTarget = $null; FocusTotal = [double]120
                        Target = $Target; Classification = $Classification; Role = $Role; UserType = 'Local'; InstallStatus = 'Installed'
                    }
                })
            $Known = Get-AUKnownExes $Apps $MsiFileMap $script:Shipped $Entries
            $Inventory = @(foreach ($App in $Apps) { [pscustomobject]@{ AppName = $App.DisplayName } })
            $ScopeRead = @{ Machine = 'Read'; 'S-1-5-21-1111111111-2222222222-3333333333-1001' = 'Read' }
            $Usage = Get-AUAppUsage -Entries $Entries -InventoryApps $Inventory -KnownExesByApp $Known -WatchingSince $script:Watching -ScopeRead $ScopeRead -Apps $Apps -CollectionOk $true -ComponentApps $Components
            return [pscustomobject]@{ Entries = $Entries; Usage = $Usage }
        }
    }

    Context 'Autodesk on John''s PC (final review A1)' {
        BeforeAll {
            $script:TrueViewName = 'Autodesk DWG TrueView 2026 - English'
            $script:TrueView = New-TestApp $script:TrueViewName 'Autodesk, Inc.' @{ InstallLocation = 'C:\Program Files\Autodesk' }
            $script:AutodeskApps = @($script:Neighbors) + @($script:TrueView, (New-TestApp 'Autodesk CER' 'Autodesk Inc.'))
            $Setup = 'C:\Program Files\Autodesk\AdODIS\V1\Setup\'
            $Delivery = 'Autodesk Desktop Delivery Application'
            # The AdODIS installer and updater exes the user ran, with their file facts from john-run.json.
            $script:AdOdis = @(
                (New-TestFacts 'AdskExecutorProxy.exe' 'Autodesk, Inc.' @{ RunPath = $Setup + 'AdskExecutorProxy.exe'; FileProductName = $Delivery; FileDescription = "$Delivery CLI"; Subsystem = 'Console' })
                (New-TestFacts 'AdskUpdateCheck.exe' 'Autodesk, Inc.' @{ RunPath = $Setup + 'AdskUpdateCheck.exe'; FileProductName = $Delivery; FileDescription = "$Delivery CLI"; Subsystem = 'Console' })
                (New-TestFacts 'DownloadManager.exe' 'Autodesk, Inc.' @{ RunPath = $Setup + 'DownloadManager.exe'; FileProductName = $Delivery; FileDescription = "$Delivery CLI"; Subsystem = 'Console' })
                (New-TestFacts 'AdskAccessServiceHost.exe' 'Autodesk, Inc.' @{ RunPath = $Setup + 'AdskAccessServiceHost.exe'; FileProductName = $Delivery; FileDescription = "$Delivery Service" })
                (New-TestFacts 'AdskAccessService.exe' 'Autodesk, Inc.' @{ RunPath = $Setup + 'AdskAccessService.exe'; FileProductName = 'Autodesk Installer'; FileDescription = 'Autodesk Desktop Agent' })
                (New-TestFacts 'Installer.exe' 'Autodesk, Inc.' @{ RunPath = 'C:\Program Files\Autodesk\AdODIS\V1\Installer.exe'; FileProductName = 'Autodesk Installer'; FileDescription = 'Autodesk Installer' })
                (New-TestFacts 'install_manager.exe' 'Autodesk, Inc.' @{ RunPath = $Setup + 'install_manager.exe'; FileProductName = 'Autodesk Installer'; FileDescription = 'Autodesk Installer'; Subsystem = 'Console' })
                (New-TestFacts 'upi.exe' $null @{ RunPath = $Setup + 'CER\CER\upi.exe'; FileProductName = 'Autodesk Upi'; FileDescription = 'Autodesk Upi'; Subsystem = 'Console' })
            )
        }

        It 'ignores the AdODIS installer and updater exes, so TrueView reads NotUsed, not Used, from them' {
            $run = Get-TestRunUsage $script:AdOdis $script:AutodeskApps
            foreach ($Entry in $run.Entries)
            {
                $Entry.Classification.Ignored | Should -BeTrue -Because $Entry.ExeName
                $Entry.Classification.IgnoreRuleId | Should -Match '^ps-ignore-adodis-' -Because $Entry.ExeName
                $Entry.Target.MatchSection | Should -BeExactly 'None' -Because $Entry.ExeName
            }
            $run.Usage[$script:TrueViewName].AppUsageStatus | Should -BeExactly 'NotUsed'
            $run.Usage[$script:TrueViewName].AppLastUsedDate | Should -BeNullOrEmpty
        }

        It 'keeps TrueView in C:\Program Files\Autodesk from reading Used or Ambiguous from the ignored AdODIS exes (correction ruling)' {
            # The install-folder Ambiguous check reads the raw InstallLocation again (vendor roots are left
            # out of ps-own-folder mapping only), and C:\Program Files\Autodesk is a shared location; the
            # ignore rules keep the AdODIS runs out of every check, the publisher guard included.
            $run = Get-TestRunUsage $script:AdOdis $script:AutodeskApps
            foreach ($Entry in $run.Entries) { $Entry.Classification.Ignored | Should -BeTrue -Because $Entry.ExeName }
            $usage = $run.Usage[$script:TrueViewName]
            $usage.AppUsageStatus | Should -BeExactly 'NotUsed'
            $usage.AppUsersWithUse | Should -Be 0
            $usage.AppMappedExeCount | Should -Be 0
            # Without the ignore rules, the same runs would be unmapped use from Autodesk, Inc.
            @($run.Entries | Where-Object { $_.Classification.IgnoreRuleId -like 'ps-ignore-adodis-*' }).Count | Should -Be $script:AdOdis.Count
        }

        It 'maps dwgviewr.exe to TrueView by ps-dwgtrueview-1, not by the vendor folder' {
            $facts = New-TestFacts 'dwgviewr.exe' 'Autodesk, Inc.' @{ RunPath = 'C:\Program Files\Autodesk\DWG TrueView 2026 - English\dwgviewr.exe'; FileProductName = 'DWG TrueView'; FileDescription = 'DWG TrueView' }
            $run = Get-TestRunUsage (@($facts) + $script:AdOdis) $script:AutodeskApps
            $run.Entries[0].Target.MatchRuleId | Should -BeExactly 'ps-dwgtrueview-1'
            $run.Entries[0].Target.ResolvedAppName | Should -BeExactly $script:TrueViewName
            $run.Usage[$script:TrueViewName].AppUsageStatus | Should -BeExactly 'Used'
            $run.Usage[$script:TrueViewName].AppMappedExeCount | Should -Be 1
        }
    }

    Context 'Components as rule candidates (final review B1)' {
        It 'maps python.exe in a python.org install to Python, not its Executables part, and Python reads Used' {
            $code = '{8a5d8c2f-3e3e-4b1e-9c7a-313300000001}'
            $apps = @($script:Neighbors) + @(
                (New-TestApp 'Python 3.13.3 (64-bit)' 'Python Software Foundation')
                (New-TestApp 'Python 3.13.3 Executables (64-bit)' 'Python Software Foundation' @{ ProductCode = $code })
                (New-TestApp 'Python 3.13.3 Core Interpreter (64-bit)' 'Python Software Foundation' @{ ProductCode = '{8a5d8c2f-3e3e-4b1e-9c7a-313300000002}' })
                (New-TestApp 'Python 3.13.3 Standard Library (64-bit)' 'Python Software Foundation' @{ ProductCode = '{8a5d8c2f-3e3e-4b1e-9c7a-313300000003}' })
                (New-TestApp 'Python Launcher' 'Python Software Foundation')
            )
            $path = 'C:\Program Files\Python313\python.exe'
            $facts = New-TestFacts 'python.exe' 'Python Software Foundation' @{ RunPath = $path; FileProductName = 'Python'; FileDescription = 'Python'; FileVersion = '3.13.3'; ProductVersion = '3.13.3'; MsiProductCode = $code; Subsystem = 'Console' }
            $run = Get-TestRunUsage @($facts) $apps @{ $path.ToLowerInvariant() = $code }
            $run.Entries[0].Target.MatchRuleId | Should -BeExactly 'ps-arp-compare'
            $run.Entries[0].Target.ResolvedAppName | Should -BeExactly 'Python 3.13.3 (64-bit)'
            $run.Usage['Python 3.13.3 (64-bit)'].AppUsageStatus | Should -BeExactly 'Used'
            $run.Usage['Python 3.13.3 Executables (64-bit)'].AppUsageStatus | Should -BeExactly 'Component'
        }

        It 'resolves the same-publisher Zoom Workplace and Zoom Outlook Plugin tie to Workplace' {
            $apps = @($script:Neighbors) + @((New-TestApp 'Zoom Workplace' 'Zoom Communications, Inc.'), (New-TestApp 'Zoom Outlook Plugin' 'Zoom Communications, Inc.'))
            $run = Get-TestRunUsage @((New-TestFacts 'Zoom.exe' 'Zoom Communications, Inc.')) $apps
            $run.Entries[0].Target.MatchRuleId | Should -BeExactly 'ps-zoom-1'
            $run.Entries[0].Target.ResolvedAppName | Should -BeExactly 'Zoom Workplace'
            $run.Usage['Zoom Workplace'].AppUsageStatus | Should -BeExactly 'Used'
            $run.Usage['Zoom Outlook Plugin'].AppUsageStatus | Should -BeExactly 'Component'
        }

        It 'keeps dotnet.exe mapped to .NET Host when nothing else claims it' {
            $code = '{5a66e598-37bd-4c8a-a7cb-a71c32ab0001}'
            $name = 'Microsoft .NET Host - 8.0.34 (x64)'
            $apps = @($script:Neighbors) + @((New-TestApp $name 'Microsoft Corporation' @{ ProductCode = $code }))
            $path = 'C:\Program Files\dotnet\dotnet.exe'
            $facts = New-TestFacts 'dotnet.exe' 'Microsoft Corporation' @{ RunPath = $path; FileProductName = "Microsoft$([char]0x00AE) .NET"; FileDescription = '.NET Host'; MsiProductCode = $code; Subsystem = 'Console' }
            $run = Get-TestRunUsage @($facts) $apps @{ $path.ToLowerInvariant() = $code }
            $run.Entries[0].Target.MatchRuleId | Should -BeExactly 'ps-own-msi'
            $run.Entries[0].Target.ResolvedAppName | Should -BeExactly $name
            $run.Usage[$name].AppUsageStatus | Should -BeExactly 'Used'
        }
    }

    Context 'Microsoft 365 Access Runtime (final review B2)' {
        It 'is a component' {
            (Get-AUComponentApps -Apps @((New-TestApp 'Microsoft 365 Access Runtime - en-us' 'Microsoft Corporation')) -Mappings $script:Shipped)['Microsoft 365 Access Runtime - en-us'] | Should -Match '^ps-comp-'
        }

        It 'maps WINWORD.EXE to Microsoft 365 Apps beside the Access Runtime, <Layout>, and Microsoft 365 Apps reads Used' -ForEach @(
            @{ Layout = 'in one Click-to-Run folder'; Folder = 'C:\Program Files\Microsoft Office' }
            @{ Layout = 'with no install folder recorded'; Folder = $null }
        ) {
            $apps = @($script:Neighbors) + @(
                (New-TestApp 'Microsoft 365 Apps for enterprise - en-us' 'Microsoft Corporation' @{ InstallLocation = $Folder })
                (New-TestApp 'Microsoft 365 Access Runtime - en-us' 'Microsoft Corporation' @{ InstallLocation = $Folder })
            )
            $facts = New-TestFacts 'WINWORD.EXE' 'Microsoft Corporation' @{ RunPath = 'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE'; FileProductName = 'Microsoft Office'; FileDescription = 'Microsoft Word' }
            $run = Get-TestRunUsage @($facts) $apps
            $run.Entries[0].Target.ResolvedAppName | Should -BeExactly 'Microsoft 365 Apps for enterprise - en-us'
            $run.Entries[0].Target.CandidateTargets | Should -BeNullOrEmpty
            $run.Usage['Microsoft 365 Apps for enterprise - en-us'].AppUsageStatus | Should -BeExactly 'Used'
            $run.Usage['Microsoft 365 Access Runtime - en-us'].AppUsageStatus | Should -BeExactly 'Component'
        }
    }

    Context 'Narrowed named-rule targets (final review B Minor 4)' {
        It '<Id> no longer gives <Sibling> the main exe as a known exe, and still maps <Exe> to <App>' -ForEach @(
            @{ Id = 'ps-imazing-1'; Exe = 'iMazing.exe'; Company = 'DigiDNA'; App = 'iMazing'; AppPublisher = 'DigiDNA'; Sibling = 'iMazing Converter' }
            @{ Id = 'ps-acrobat-1'; Exe = 'Acrobat.exe'; Company = 'Adobe Systems Incorporated'; App = 'Adobe Acrobat (64-bit)'; AppPublisher = 'Adobe'; Sibling = 'Adobe Acrobat Reader' }
        ) {
            $apps = @($script:Neighbors) + @((New-TestApp $App $AppPublisher), (New-TestApp $Sibling $AppPublisher))
            $r = Resolve-AUIdentity (New-TestFacts $Exe $Company) $script:Shipped $apps
            $r.MatchRuleId | Should -BeExactly $Id
            $r.ResolvedAppName | Should -BeExactly $App
            $known = Get-AUKnownExes $apps @{} $script:Shipped @()
            @($known[$App]) | Should -Contain $Exe.ToLowerInvariant()
            @($known[$Sibling]) | Should -Not -Contain $Exe.ToLowerInvariant()
        }
    }
}
