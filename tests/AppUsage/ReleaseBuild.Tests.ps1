BeforeAll {
    . "$PSScriptRoot\_Import.ps1"
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $Builder = Join-Path $RepoRoot 'Build-InventoryRelease.ps1'
    $SourceScript = Join-Path $RepoRoot 'Intune_Windows_Inventory.ps1'
    $ShippedMappings = Join-Path $RepoRoot 'powerstacks-mappings.json'
    $Fixtures = Join-Path $PSScriptRoot 'fixtures'
    $RegionPattern = '(?ms)^#region APPUSAGE\r?\n(.*?)^#endregion APPUSAGE'

    function New-TestDir([string]$Name)
    {
        $Dir = Join-Path 'TestDrive:\' $Name
        New-Item -ItemType Directory -Path $Dir -Force | Out-Null
        return (Resolve-Path $Dir).ProviderPath
    }

    function Invoke-TestScript([string]$Path, [string[]]$Arguments)
    {
        $Output = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Path @Arguments 2>&1
        return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($Output | Out-String) }
    }

    function Invoke-TestBuild([string]$Source, [string]$Mappings, [string]$OutFile)
    {
        return Invoke-TestScript $Builder @('-SourceScript', $Source, '-MappingsPath', $Mappings, '-OutFile', $OutFile)
    }

    function Get-TestFileState([string]$Path)
    {
        $Item = Get-Item -LiteralPath $Path
        return [pscustomobject]@{
            Hash    = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
            Written = $Item.LastWriteTimeUtc
            Created = $Item.CreationTimeUtc
        }
    }

    function Get-TestTokens([string]$Text)
    {
        $Tokens = $null
        $Errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$Tokens, [ref]$Errors)
        return [pscustomobject]@{ Tokens = $Tokens; Errors = $Errors }
    }

    # The offsets inside #region <Name>, between its line and its #endregion line.
    function Get-TestRegionSpan([string]$Text, [string]$Name)
    {
        $Start = [regex]::Match($Text, "(?m)^#region $Name\r?$")
        $End = [regex]::Match($Text, "(?m)^#endregion $Name\r?$")
        return @(($Start.Index + $Start.Length), $End.Index)
    }

    function Get-TestRegionLines([string]$Text)
    {
        return @([regex]::Matches($Text, '(?m)^#(end)?region\b.*?\r?$') | ForEach-Object { $_.Value.TrimEnd("`r") })
    }

    function Get-TestEmbedded([string]$Text)
    {
        $Match = [regex]::Match($Text, "(?m)^# BEGIN APPUSAGE MAPPINGS\r?\n\`$script:AppUsageMappingsEmbedded = '([^']*)'\r?\n# END APPUSAGE MAPPINGS\r?$")
        if (-not $Match.Success) { return $null }
        return $Match.Groups[1].Value
    }
}

Describe 'Build-InventoryRelease.ps1' {
    BeforeAll {
        $OutDir = New-TestDir 'release'
        $OutFile = Join-Path $OutDir 'Intune_Windows_Inventory.ps1'
        $Build = Invoke-TestBuild $SourceScript $ShippedMappings $OutFile
        $Source = [IO.File]::ReadAllText($SourceScript, [Text.Encoding]::UTF8)
        $Built = [IO.File]::ReadAllText($OutFile, [Text.Encoding]::UTF8)
        $ModularFile = Join-Path $OutDir 'Intune_Windows_Inventory_Modular.ps1'
        $Modular = ''
        if (Test-Path -LiteralPath $ModularFile) { $Modular = [IO.File]::ReadAllText($ModularFile, [Text.Encoding]::UTF8) }
        # The source as the built-in script carries it (D56): no module settings, and an empty loader region.
        $SourceBuiltIn = [regex]::Replace($Source, '(?ms)^# BEGIN APPUSAGE MODULE SETTINGS\r?\n.*?^# END APPUSAGE MODULE SETTINGS\r?\n', '')
        $SourceBuiltIn = [regex]::Replace($SourceBuiltIn, '(?ms)(^#region APPUSAGELOADER\r?\n).*?(^#endregion APPUSAGELOADER)', '$1$2')
        $TestThumb = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'
        function Get-TestFunctionNames([string]$Text)
        {
            $Ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$null)
            return @($Ast.FindAll({ param ($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
        }
        $Ours = [IO.File]::ReadAllText($ShippedMappings) | ConvertFrom-Json
        $Absent = Join-Path (New-TestDir 'nocustomer') 'customer-mappings.json'

        # A copy of the source in its own TestDrive folder, with the mappings and companions beside
        # it. Head goes right after the #region APPUSAGE line; Tail goes just before #endregion APPUSAGE.
        function New-TestSource([string]$Name, [string]$Head = '', [string]$Tail = '')
        {
            $Dir = New-TestDir $Name
            foreach ($File in @('Test-AppUsageMappings.ps1', 'Set-IntuneRemediationDetectionScript.ps1', 'customer-mappings.example.json', 'powerstacks-mappings.json'))
            {
                Copy-Item -LiteralPath (Join-Path $RepoRoot $File) -Destination (Join-Path $Dir $File)
            }
            # The module-only files the build reads from AppUsage next to the source script (D56).
            Copy-Item -LiteralPath (Join-Path $RepoRoot 'AppUsage') -Destination (Join-Path $Dir 'AppUsage') -Recurse
            $Marker = "#region APPUSAGE`r`n"
            $Text = $Source.Insert($Source.IndexOf($Marker) + $Marker.Length, $Head)
            if ($Tail) { $Text = $Text.Insert($Text.IndexOf('#endregion APPUSAGE'), $Tail) }
            $Path = Join-Path $Dir 'Intune_Windows_Inventory.ps1'
            [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
            return $Path
        }

        # Loads a script text's APPUSAGE region in a fresh runspace and returns what Expression gives.
        function Invoke-TestRegion([string]$Text, [string]$Expression)
        {
            $Shell = [powershell]::Create()
            try
            {
                [void]$Shell.AddScript("function Write-CMTraceLog { }`r`n" + [regex]::Match($Text, $RegionPattern).Groups[1].Value + "`r`n" + $Expression)
                $Result = @($Shell.Invoke())
                if ($Shell.Streams.Error.Count -gt 0) { throw "The region didn't load: $($Shell.Streams.Error[0])" }
                return $Result
            }
            finally { $Shell.Dispose() }
        }
    }

    It 'builds, printing our rules version and the size against the 524,288-byte limit' {
        $Build.ExitCode | Should -Be 0 -Because $Build.Output
        $Build.Output | Should -Match ([regex]::Escape("PowerStacks mappings version $($Ours.powerStacks.version)"))
        $Build.Output | Should -Match "Output: $((Get-Item $OutFile).Length) bytes of the 524288-byte limit"
        # Every rule family is counted, component rules included (D53 e).
        $Counts = "$(@($Ours.powerStacks.identityRules).Count) identity rules, $(@($Ours.powerStacks.classificationRules).Count) classification rules, and $(@($Ours.powerStacks.componentRules).Count) component rules."
        $Build.Output | Should -Match ([regex]::Escape($Counts))
        $Build.Output | Should -Match ([regex]::Escape("the built script reads $(@($Ours.powerStacks.identityRules).Count) identity, $(@($Ours.powerStacks.classificationRules).Count) classification, and $(@($Ours.powerStacks.componentRules).Count) component rules."))
    }

    It 'writes UTF-8 without a BOM, with CRLF line endings' {
        $Bytes = [IO.File]::ReadAllBytes($OutFile)
        ($Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB) | Should -BeFalse
        $Built | Should -Not -Match '[^\r]\n'
    }

    It 'the output parses' {
        (Get-TestTokens $Built).Errors.Count | Should -Be 0
    }

    It 'keeps everything before #region functions unchanged: the header help, the LEGAL DISCLAIMER, and #region initialize with its settings comments' {
        $Head = $SourceBuiltIn.Substring(0, (Get-TestRegionSpan $SourceBuiltIn 'functions')[0])
        $Built.StartsWith($Head, [StringComparison]::Ordinal) | Should -BeTrue
        $Head | Should -Match '(?m)^\.SYNOPSIS'
        $Head | Should -Match '########### LEGAL DISCLAIMER ###########'
        $Head | Should -Match '(?ms)^#region initialize.*\$CollectAppMetering = \$false # Set to true to collect App Usage.*^#endregion initialize'
    }

    It 'keeps every #region and #endregion line, in order' {
        $Lines = Get-TestRegionLines $Built
        $Lines | Should -Be (Get-TestRegionLines $Source)
        $Lines | Should -Contain '#region APPUSAGE'
        $Lines | Should -Contain '#endregion functions'
    }

    It 'keeps the BEGIN and END markers, with the embedded value between them' {
        Get-TestEmbedded $Built | Should -Not -BeNullOrEmpty
        Get-TestEmbedded $Source | Should -Be ''
    }

    It 'removes every other comment inside #region functions and #region APPUSAGE, and no comment outside them' {
        $Parsed = (Get-TestTokens $Built).Tokens
        $Spans = @((Get-TestRegionSpan $Built 'functions'), (Get-TestRegionSpan $Built 'APPUSAGE'))
        $Inside = @($Parsed | Where-Object {
                $Token = $_
                $Token.Kind -eq 'Comment' -and @($Spans | Where-Object { $Token.Extent.StartOffset -ge $_[0] -and $Token.Extent.EndOffset -le $_[1] }).Count -gt 0
            } | ForEach-Object { $_.Text })
        $Inside | Should -Be @('# BEGIN APPUSAGE MAPPINGS', '# END APPUSAGE MAPPINGS')

        # Outside the two regions, the comments are the source's, one for one.
        $Outside = {
            param ([string]$Text)
            $All = (Get-TestTokens $Text).Tokens
            $Ranges = @((Get-TestRegionSpan $Text 'functions'), (Get-TestRegionSpan $Text 'APPUSAGE'))
            @($All | Where-Object {
                    $Token = $_
                    $Token.Kind -eq 'Comment' -and @($Ranges | Where-Object { $Token.Extent.StartOffset -ge $_[0] -and $Token.Extent.EndOffset -le $_[1] }).Count -eq 0
                } | ForEach-Object { $_.Text })
        }
        (& $Outside $Built) | Should -Be (& $Outside $SourceBuiltIn)
    }

    It 'loads its APPUSAGE region with the region regex _Import.ps1 and the validator use (F55)' {
        $Match = [regex]::Match($Built, $RegionPattern)
        $Match.Success | Should -BeTrue
        # A fresh runspace, so only the built region can define the functions.
        $Shell = [powershell]::Create()
        try
        {
            [void]$Shell.AddScript("function Write-CMTraceLog { }`r`n" + $Match.Groups[1].Value + "`r`n@(Get-Command Get-AUMappings, Test-AUMappings, Read-AUCustomerMappingsFile, Invoke-AppUsage -CommandType Function).Count")
            $Result = $Shell.Invoke()
            $Shell.Streams.Error | Should -BeNullOrEmpty
            $Result | Should -Be 4
        }
        finally { $Shell.Dispose() }
    }

    It 'the embedded value round-trips through Get-AUMappings' {
        . ([scriptblock]::Create([regex]::Match($Built, $RegionPattern).Groups[1].Value))
        $r = Get-AUMappings -Embedded (Get-TestEmbedded $Built) -BesideDir '' -CustomerPath $Absent
        $r.Source | Should -Be 'Embedded'
        $r.Errors.Count | Should -Be 0
        $r.PowerStacksVersion | Should -Be $Ours.powerStacks.version
        @($r.Mappings.powerStacks.identityRules | ForEach-Object { $_.id }) | Should -Be @($Ours.powerStacks.identityRules | ForEach-Object { $_.id })
        @($r.Mappings.powerStacks.classificationRules | ForEach-Object { $_.id }) | Should -Be @($Ours.powerStacks.classificationRules | ForEach-Object { $_.id })
        ($r.Mappings.powerStacks | ConvertTo-Json -Depth 10 -Compress) | Should -Be ($Ours.powerStacks | ConvertTo-Json -Depth 10 -Compress)
    }

    It 'produces exactly the release artifact set, with no customer-mappings.json in it or in git (F57)' {
        @(Get-ChildItem -LiteralPath $OutDir -Force | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('customer-mappings.example.json', 'Intune_Windows_Inventory.ps1', 'Intune_Windows_Inventory_Modular.ps1', 'PowerStacks.Intune.AppUsage', 'Set-IntuneRemediationDetectionScript.ps1', 'Test-AppUsageMappings.ps1')
        # The Graph upload helper ships as it is in the repo, and it parses.
        (Get-FileHash -LiteralPath (Join-Path $OutDir 'Set-IntuneRemediationDetectionScript.ps1') -Algorithm SHA256).Hash | Should -Be (Get-FileHash -LiteralPath (Join-Path $RepoRoot 'Set-IntuneRemediationDetectionScript.ps1') -Algorithm SHA256).Hash
        $HelperErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $OutDir 'Set-IntuneRemediationDetectionScript.ps1'), [ref]$null, [ref]$HelperErrors)
        @($HelperErrors).Count | Should -Be 0
        $Tracked = @(& git -C $RepoRoot ls-files)
        $LASTEXITCODE | Should -Be 0
        $Tracked | Should -Contain 'customer-mappings.example.json'
        @($Tracked | Where-Object { ($_ -split '/')[-1] -eq 'customer-mappings.json' }) | Should -BeNullOrEmpty
    }

    It 'Get-AUMappings, loaded from the built output, leaves a customer file unchanged (F57)' {
        . ([scriptblock]::Create([regex]::Match($Built, $RegionPattern).Groups[1].Value))
        $Customer = Join-Path (New-TestDir 'customer') 'customer-mappings.json'
        Copy-Item -LiteralPath (Join-Path $Fixtures 'mappings-customer-valid.json') -Destination $Customer
        $Before = Get-TestFileState $Customer
        $r = Get-AUMappings -Embedded (Get-TestEmbedded $Built) -BesideDir '' -CustomerPath $Customer
        $r.CustomerSource | Should -Be 'File'
        $r.CustomerHash | Should -Be $Before.Hash
        $After = Get-TestFileState $Customer
        $After.Hash | Should -Be $Before.Hash
        $After.Written | Should -Be $Before.Written
        $After.Created | Should -Be $Before.Created
    }

    It 'Test-AppUsageMappings.ps1 from the artifact set validates a good customer file against the built output (F56)' {
        $Customer = Join-Path (New-TestDir 'validate') 'customer-mappings.json'
        Copy-Item -LiteralPath (Join-Path $Fixtures 'mappings-customer-valid.json') -Destination $Customer
        $r = Invoke-TestScript (Join-Path $OutDir 'Test-AppUsageMappings.ps1') @('-Path', $Customer)
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match 'is valid'
    }

    It 'stops, naming the command, when the App Usage code calls a command that doesn''t exist (D56)' {
        $Path = New-TestSource 'bad-command' "function Test-AUBadCommand { Invoke-AUNoSuchCommandXyz -Name 1 }`r`n"
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'Invoke-AUNoSuchCommandXyz'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'stops when a core block calls a function that isn''t in core (D56)' {
        $Path = New-TestSource 'bad-core' '' "# BEGIN APPUSAGE CORE`r`nfunction Test-AUBadCore { Get-AUMappings -Embedded '' -BesideDir '' -CustomerPath '' }`r`n# END APPUSAGE CORE`r`n"
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'core'
        $r.Output | Should -Match 'Get-AUMappings'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'stops when the manifest version isn''t $script:AUVersion (D56)' {
        $Path = New-TestSource 'bad-version'
        $ManifestCopy = Join-Path (Split-Path $Path) 'AppUsage\PowerStacks.Intune.AppUsage.psd1'
        [IO.File]::WriteAllText($ManifestCopy, [IO.File]::ReadAllText($ManifestCopy).Replace("ModuleVersion     = '20.1.0'", "ModuleVersion     = '20.9.9'"))
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match '20\.9\.9'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'stops when the module-only files aren''t next to the source script (D56)' {
        $Path = New-TestSource 'no-module-files'
        Remove-Item -LiteralPath (Join-Path (Split-Path $Path) 'AppUsage') -Recurse -Force
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'AppUsage'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'the built-in script holds no core marker, and the source has them in pairs (D56)' {
        $Built | Should -Not -Match 'APPUSAGE CORE'
        $Begins = ([regex]::Matches($Source, '(?m)^# BEGIN APPUSAGE CORE\r?$')).Count
        $Begins | Should -BeGreaterThan 5
        ([regex]::Matches($Source, '(?m)^# END APPUSAGE CORE\r?$')).Count | Should -Be $Begins
    }

    It 'an invalid rule stops the build, naming its ID, and nothing is written' {
        $Dir = New-TestDir 'bad-role'
        $Bad = [IO.File]::ReadAllText($ShippedMappings).Replace('"id": "ps-class-cli-node", "type": "classification", "description": "Language runtime or build tool: CLI wherever it runs.", "when": { "exeName": "node.exe" }, "role": "CLI"', '"id": "ps-class-cli-node", "type": "classification", "description": "Language runtime or build tool: CLI wherever it runs.", "when": { "exeName": "node.exe" }, "role": "Tool"')
        $Bad | Should -Not -Be ([IO.File]::ReadAllText($ShippedMappings))
        [IO.File]::WriteAllText((Join-Path $Dir 'powerstacks-mappings.json'), $Bad)
        $Out = Join-Path $Dir 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $SourceScript (Join-Path $Dir 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 1
        $r.Output | Should -Match "Rule 'ps-class-cli-node'"
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'a reserved ps-resolve- ID stops the build (F11)' {
        $Dir = New-TestDir 'bad-reserved'
        $Bad = [IO.File]::ReadAllText($ShippedMappings).Replace('"id": "ps-class-cli-node"', '"id": "ps-resolve-path"')
        $Bad | Should -Not -Be ([IO.File]::ReadAllText($ShippedMappings))
        [IO.File]::WriteAllText((Join-Path $Dir 'powerstacks-mappings.json'), $Bad)
        $Out = Join-Path $Dir 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $SourceScript (Join-Path $Dir 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 1
        $r.Output | Should -Match "Rule 'ps-resolve-path': IDs starting ps-resolve- are reserved"
        Test-Path $Out | Should -BeFalse
    }

    It 'never reads a customer file: it takes only a file named powerstacks-mappings.json' {
        $Dir = New-TestDir 'customer-in'
        $Customer = Join-Path $Dir 'customer-mappings.json'
        Copy-Item -LiteralPath (Join-Path $Fixtures 'mappings-customer-valid.json') -Destination $Customer
        $Out = Join-Path $Dir 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $SourceScript $Customer $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'must be powerstacks-mappings\.json'
        Test-Path $Out | Should -BeFalse
    }

    It 'has only the SourceScript, MappingsPath, OutFile, and ModuleSigner parameters' {
        $Ast = [System.Management.Automation.Language.Parser]::ParseFile($Builder, [ref]$null, [ref]$null)
        @($Ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) | Should -Be @('SourceScript', 'MappingsPath', 'OutFile', 'ModuleSigner')
    }

    It 'writes the modular script: it parses, is UTF-8 without a BOM with CRLF, and fits the admin center''s 200,000-byte file picker (D56)' {
        Test-Path -LiteralPath $ModularFile | Should -BeTrue
        $Bytes = [IO.File]::ReadAllBytes($ModularFile)
        $Bytes.Length | Should -BeLessOrEqual 200000
        $Bytes[0] | Should -Not -Be 0xEF
        (Get-TestTokens $Modular).Errors.Count | Should -Be 0
        ([regex]::Matches($Modular, "(?<!`r)`n")).Count | Should -Be 0
        $Build.Output | Should -Match 'Modular script: \d+ bytes of the 200000-byte'
    }

    It 'the modular script has core and the loader, and none of the rest of the App Usage code (D56)' {
        $Names = Get-TestFunctionNames $Modular
        foreach ($Name in @('New-AUFailedResult', 'ConvertTo-AUAppArray', 'ConvertTo-AUChunks', 'Get-AUSafeLogText', 'Test-AUSettings', 'Format-AUStatus', 'Initialize-AUEngine', 'Find-AUInstalledModule', 'Test-AUModuleSignature', 'Import-AUModule')) { $Names | Should -Contain $Name }
        foreach ($Name in @('Invoke-AppUsage', 'Send-AUInventoryRun', 'Add-AUAppFields', 'Get-AUMappings', 'Read-AULedger', 'Merge-AUSrumRecords', 'Initialize-AUModule')) { $Names | Should -Not -Contain $Name }
        $Modular | Should -Not -Match 'APPUSAGE CORE'
        $Modular | Should -Not -Match 'AppUsageMappingsEmbedded'
        $Modular | Should -Match "(?m)^\`$script:AUVersion = '20\.1\.0'\r?`$"
        $Modular | Should -Match "(?m)^\`$AppUsageModuleSigner = '<stamped by the build>' # App Usage module: "
        $Modular | Should -Not -Match 'APPUSAGE MODULE SETTINGS'
        (Get-TestRegionLines $Modular) | Should -Be (Get-TestRegionLines $Source)
    }

    It 'the modular script is the built-in script everywhere else: the same text outside the App Usage, loader, and settings parts (D56)' {
        $Strip = {
            param ([string]$Text)
            $Text = [regex]::Replace($Text, '(?ms)(^#region APPUSAGE\r?\n).*?(^#endregion APPUSAGE\r?$)', '$1$2')
            $Text = [regex]::Replace($Text, '(?ms)(^#region APPUSAGELOADER\r?\n).*?(^#endregion APPUSAGELOADER\r?$)', '$1$2')
            $Text = [regex]::Replace($Text, '(?m)^# App Usage module settings\..*\r?\n', '')
            return [regex]::Replace($Text, '(?m)^\$AppUsage(?:InstallModule|KeepModuleLatest|CustomerHostedModule|HostedModuleUrl|ModuleSigner) = .*\r?\n', '')
        }
        (& $Strip $Modular) | Should -BeExactly (& $Strip $Built)
    }

    It 'the built-in script has no loader and no module setting (D56)' {
        $Names = Get-TestFunctionNames $Built
        foreach ($Name in @('Initialize-AUEngine', 'Find-AUInstalledModule', 'Test-AUModuleSignature', 'Import-AUModule', 'Initialize-AUModule')) { $Names | Should -Not -Contain $Name }
        $Names | Should -Contain 'Invoke-AppUsage'
        $Built | Should -Not -Match '(?m)^\$AppUsageModuleSigner\b'
        $Built | Should -Not -Match 'APPUSAGE MODULE SETTINGS'
        $Built | Should -Match '(?m)^#region APPUSAGELOADER\r?\n#endregion APPUSAGELOADER\r?$'
    }

    It '-ModuleSigner replaces the placeholder in the modular script only (D56)' {
        $Dir = New-TestDir 'signer'
        $Out = Join-Path $Dir 'Intune_Windows_Inventory.ps1'
        $r = Invoke-TestScript $Builder @('-SourceScript', $SourceScript, '-MappingsPath', $ShippedMappings, '-OutFile', $Out, '-ModuleSigner', $TestThumb)
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $Stamped = [IO.File]::ReadAllText((Join-Path $Dir 'Intune_Windows_Inventory_Modular.ps1'), [Text.Encoding]::UTF8)
        $Stamped | Should -Match "(?m)^\`$AppUsageModuleSigner = '$TestThumb' # App Usage module: "
        $Stamped | Should -Not -Match 'stamped by the build'
        [IO.File]::ReadAllText($Out, [Text.Encoding]::UTF8) | Should -BeExactly $Built
    }

    It 'stops when -ModuleSigner isn''t a thumbprint or an Artifact Signing profile ID: <Signer> (D56)' -ForEach @(
        @{ Signer = 'PowerStacks' }
        @{ Signer = '1.3.6.1.4.1.311.97.1.0' }
    ) {
        $Dir = New-TestDir ("badsigner-" + [guid]::NewGuid().ToString('N'))
        $Out = Join-Path $Dir 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestScript $Builder @('-SourceScript', $SourceScript, '-MappingsPath', $ShippedMappings, '-OutFile', $Out, '-ModuleSigner', $Signer)
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'ModuleSigner'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'stops when the modular script would need a function that neither it nor the module''s exports have (D56)' {
        # The App Inventory section calls a module function that isn't exported.
        $Path = New-TestSource 'bad-modular' '' "function Test-AUNotExported { 1 }`r`n"
        $Text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
        $Anchor = "    `$AUResult = `$null`r`n    `$AUNoEngine = `$false`r`n"
        $Text.Contains($Anchor) | Should -BeTrue
        $Text = $Text.Replace($Anchor, $Anchor + "    if (`$false) { Test-AUNotExported }`r`n")
        [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'Test-AUNotExported'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'stops when the Gallery worker holds a double quotation mark, which would cut the child''s command short (D56)' {
        $Path = New-TestSource 'bad-worker'
        $Text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
        $Anchor = "[Console]::Out.WriteLine('AUSAVED=1')"
        $Text.Contains($Anchor) | Should -BeTrue
        $Text = $Text.Replace($Anchor, '[Console]::Out.WriteLine("AUSAVED=1")')
        [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'double quotation mark'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'the modular script holds the five module settings once each, and as released it downloads nothing (D56)' {
        foreach ($Line in @('$AppUsageInstallModule = $false', '$AppUsageKeepModuleLatest = $false', '$AppUsageCustomerHostedModule = $false', "`$AppUsageHostedModuleUrl = ''", "`$AppUsageModuleSigner = '<stamped by the build>'"))
        {
            [regex]::Matches($Modular, '(?m)^' + [regex]::Escape($Line) + ' # App Usage module: ').Count | Should -Be 1 -Because $Line
        }
        foreach ($Name in @('AppUsageInstallModule', 'AppUsageKeepModuleLatest', 'AppUsageCustomerHostedModule', 'AppUsageHostedModuleUrl', 'AppUsageModuleSigner'))
        {
            [regex]::Matches($Modular, '(?m)^\$' + $Name + '\b').Count | Should -Be 1 -Because $Name
        }
    }

    It 'the modular script has the install and keep latest code, and the built-in script has none of it (D56)' {
        $New = @('Get-AUModuleState', 'Set-AUModuleState', 'Test-AUModuleActionDue', 'Remove-AUModuleTree', 'New-AUStagingFolder', 'Remove-AUStagingFolder', 'Install-AUStagedModule', 'Remove-AUOldModuleVersions', 'Invoke-AUChildPowerShell', 'Get-AUGalleryModule', 'Get-AUHostedModule', 'Invoke-AUModuleDownload')
        $InModular = Get-TestFunctionNames $Modular
        $InBuilt = Get-TestFunctionNames $Built
        foreach ($Name in $New)
        {
            $InModular | Should -Contain $Name
            $InBuilt | Should -Not -Contain $Name
        }
        $Built | Should -Not -Match '(?m)^\$AppUsage(?:InstallModule|KeepModuleLatest|CustomerHostedModule|HostedModuleUrl|ModuleSigner)\b'
        foreach ($Word in @('AUGalleryWorker', 'Save-Module', 'PSGallery', 'AppUsageModuleStaging', 'ModuleFailedUtc', 'HttpWebRequest')) { $Built.Contains($Word) | Should -BeFalse -Because $Word }
    }

    It 'stops when the loader defines a function the App Usage code also defines: the source script would run the wrong one (D56)' {
        # Get-AUModulesRoot is the loader's. A second one in the App Usage code is the mistake.
        $Path = New-TestSource 'dup-function' '' "function Get-AUModulesRoot { 'C:\Elsewhere' }`r`n"
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match 'Get-AUModulesRoot'
        $r.Output | Should -Match 'also defines'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'no function is defined in both the loader and the App Usage code of the source (D56)' {
        $Loader = [regex]::Match($Source, '(?ms)^#region APPUSAGELOADER\r?\n(.*?)^#endregion APPUSAGELOADER').Groups[1].Value
        $Engine = [regex]::Match($Source, $RegionPattern).Groups[1].Value
        $InEngine = Get-TestFunctionNames $Engine
        @(Get-TestFunctionNames $Loader | Where-Object { $InEngine -contains $_ }) | Should -BeNullOrEmpty
    }

    It 'stops when the source ships with a module install setting turned on: <Line> (D56)' -ForEach @(
        @{ Line = '$AppUsageInstallModule = $false'; Changed = '$AppUsageInstallModule = $true'; Name = 'AppUsageInstallModule' }
        @{ Line = '$AppUsageKeepModuleLatest = $false'; Changed = '$AppUsageKeepModuleLatest = $true'; Name = 'AppUsageKeepModuleLatest' }
        @{ Line = '$AppUsageCustomerHostedModule = $false'; Changed = '$AppUsageCustomerHostedModule = $true'; Name = 'AppUsageCustomerHostedModule' }
        @{ Line = "`$AppUsageHostedModuleUrl = ''"; Changed = "`$AppUsageHostedModuleUrl = 'https://files.contoso.com/module.nupkg'"; Name = 'AppUsageHostedModuleUrl' }
    ) {
        $Path = New-TestSource ("shipped-on-" + $Name)
        $Text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
        $Text.Contains("$Line # App Usage module: ") | Should -BeTrue
        $Text = $Text.Replace("$Line # App Usage module: ", "$Changed # App Usage module: ")
        [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
        $Out = Join-Path (Split-Path $Path) 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Path (Join-Path (Split-Path $Path) 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match ([regex]::Escape('$' + $Name))
        $r.Output | Should -Match 'downloads nothing'
        $r.Output | Should -Not -Match 'contoso'
        Test-Path (Split-Path $Out) | Should -BeFalse
    }

    It 'an over-limit build leaves nothing that looks like a release' {
        # App Usage code outside core is in the built-in script and not in the modular script, so
        # 100 KB of it pushes only the built-in script over its limit.
        $Code = "`$script:AUTestPadding = '" + ('x' * 100000) + "'`r`n"
        $Big = New-TestSource 'oversize' '' $Code
        $Dir = Split-Path $Big
        $r = Invoke-TestBuild $Big (Join-Path $Dir 'powerstacks-mappings.json') (Join-Path $Dir 'out\Intune_Windows_Inventory.ps1')
        $r.ExitCode | Should -Be 1
        $r.Output | Should -Match 'bytes over the 524288-byte limit'
        Test-Path (Join-Path $Dir 'out') | Should -BeFalse

        # An output folder that was already there stays empty: no script, no companions, no temporary file.
        $Existing = New-TestDir 'oversize\existing'
        $r = Invoke-TestBuild $Big (Join-Path $Dir 'powerstacks-mappings.json') (Join-Path $Existing 'Intune_Windows_Inventory.ps1')
        $r.ExitCode | Should -Be 1
        @(Get-ChildItem -LiteralPath $Existing -Force) | Should -BeNullOrEmpty
    }

    It 'a modular script over the 200,000-byte file picker limit stops the build and leaves nothing (D56)' {
        # Comments outside the stripped regions are kept in both scripts, so 60 KB of them push the
        # modular script over its limit while the built-in script still fits.
        $Padding = (1..600 | ForEach-Object { '# ' + ('x' * 97) }) -join "`r`n"
        $Big = New-TestSource 'oversize-modular'
        [IO.File]::AppendAllText($Big, "`r`n" + $Padding + "`r`n", (New-Object Text.UTF8Encoding($false)))
        $Dir = Split-Path $Big
        $r = Invoke-TestBuild $Big (Join-Path $Dir 'powerstacks-mappings.json') (Join-Path $Dir 'out\Intune_Windows_Inventory.ps1')
        $r.ExitCode | Should -Be 1
        $r.Output | Should -Match 'Modular script: \d+ bytes, \d+ bytes over the 200000-byte limit'
        Test-Path (Join-Path $Dir 'out') | Should -BeFalse
    }

    It 'leaves nothing that looks like a release when writing it fails: <Failing> throws' -ForEach @(
        @{ Failing = 'Move-Item' }
        @{ Failing = 'Copy-Item' }
    ) {
        # The build runs in a child process with the failing cmdlet replaced; a Copy-Item failure
        # writes part of the companion first, as a full disk would.
        $Wrapper = Join-Path (New-TestDir "wrapper-$Failing") 'Invoke-FailingBuild.ps1'
        $Stub = if ($Failing -eq 'Move-Item') { "function Move-Item { throw 'Move failed: the disk is full.' }" }
        else { "function Copy-Item { param (`$LiteralPath, `$Destination, [switch]`$Force) [IO.File]::WriteAllText(`$Destination, 'part'); throw 'Copy failed: the disk is full.' }" }
        [IO.File]::WriteAllText($Wrapper, "param (`$SourceScript, `$MappingsPath, `$OutFile)`r`n$Stub`r`n& '$Builder' -SourceScript `$SourceScript -MappingsPath `$MappingsPath -OutFile `$OutFile`r`nexit `$LASTEXITCODE`r`n")
        $Copy = New-TestSource "writefail-$Failing"
        $Dir = Split-Path $Copy
        # Two folder levels the build creates, so both must go.
        $Out = Join-Path $Dir 'made\deeper\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestScript $Wrapper @('-SourceScript', $Copy, '-MappingsPath', (Join-Path $Dir 'powerstacks-mappings.json'), '-OutFile', $Out)
        $r.ExitCode | Should -Be 2 -Because $r.Output
        $r.Output | Should -Match "couldn't be written"
        Test-Path -LiteralPath (Join-Path $Dir 'made') | Should -BeFalse

        # In an output folder that was already there: no script, no companion, no temporary file left.
        $Existing = New-TestDir "writefail-$Failing\existing"
        $r = Invoke-TestScript $Wrapper @('-SourceScript', $Copy, '-MappingsPath', (Join-Path $Dir 'powerstacks-mappings.json'), '-OutFile', (Join-Path $Existing 'Intune_Windows_Inventory.ps1'))
        $r.ExitCode | Should -Be 2 -Because $r.Output
        @(Get-ChildItem -LiteralPath $Existing -Force) | Should -BeNullOrEmpty
    }

    It 'refuses to build over the source script' {
        $r = Invoke-TestBuild $SourceScript $ShippedMappings $SourceScript
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match "can't be the source script"
    }

    It 'resolves relative paths against the current PowerShell location, not the process folder' {
        $Copy = New-TestSource 'relative'
        $Work = Split-Path $Copy
        $Launch = New-TestDir 'relative-launch'
        $Command = "Set-Location -LiteralPath '$Work'; & '$Builder' -SourceScript .\Intune_Windows_Inventory.ps1 -MappingsPath .\powerstacks-mappings.json -OutFile .\rel\Intune_Windows_Inventory.ps1; exit `$LASTEXITCODE"
        Push-Location -LiteralPath $Launch
        try { $Output = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command $Command 2>&1 }
        finally { Pop-Location }
        $LASTEXITCODE | Should -Be 0 -Because ($Output | Out-String)
        Test-Path (Join-Path $Work 'rel\Intune_Windows_Inventory.ps1') | Should -BeTrue
        Test-Path (Join-Path $Launch 'rel') | Should -BeFalse
    }

    It 'keeps a command ended by a comment line after a line continuation, and the spaces in a multi-line string' {
        $Repro = @(
            'function Get-AUTestContinuation'
            '{'
            '    $out = @(Write-Output 1 `'
            '# dangling comment'
            'Write-Output 2)'
            '    return $out.Count'
            '}'
            'function Get-AUTestStringLength'
            '{'
            '    <#c#> $s = "abc   '
            'def"'
            '    return $s.Length'
            '}'
            ''
        ) -join "`r`n"
        $Fixture = New-TestSource 'repro' -Head $Repro
        $Dir = Split-Path $Fixture
        $Out = Join-Path $Dir 'out\Intune_Windows_Inventory.ps1'
        $r = Invoke-TestBuild $Fixture (Join-Path $Dir 'powerstacks-mappings.json') $Out
        $r.ExitCode | Should -Be 0 -Because $r.Output
        foreach ($Path in @($Fixture, $Out))
        {
            Invoke-TestRegion ([IO.File]::ReadAllText($Path)) 'Get-AUTestContinuation; Get-AUTestStringLength' | Should -Be @(2, 11) -Because $Path
        }
    }

    It 'fails closed when the built script''s Get-AUMappings doesn''t read the embedded rules' {
        $Broken = New-TestSource 'selfload' -Tail "function Get-AUMappings { param (`$Embedded, `$BesideDir, `$CustomerPath) return [pscustomobject]@{ Source = 'None'; Errors = @('broken') } }`r`n"
        $Dir = Split-Path $Broken
        $r = Invoke-TestBuild $Broken (Join-Path $Dir 'powerstacks-mappings.json') (Join-Path $Dir 'out\Intune_Windows_Inventory.ps1')
        $r.ExitCode | Should -Be 2
        $r.Output | Should -Match "didn't read the embedded rules"
        Test-Path (Join-Path $Dir 'out') | Should -BeFalse
    }
}

Describe 'The build''s token check (Compare-BuildTokens)' {
    BeforeAll {
        $Ast = [System.Management.Automation.Language.Parser]::ParseFile($Builder, [ref]$null, [ref]$null)
        $Function = $Ast.Find({ param ($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $Node.Name -eq 'Compare-BuildTokens' }, $true)
        . ([scriptblock]::Create($Function.Extent.Text))
    }

    It 'accepts removed comments and blank lines' {
        Compare-BuildTokens "`$a = 1 # note`r`n# line`r`n`r`n<# block #>`r`n`$b = 2`r`n" "`$a = 1`r`n`$b = 2`r`n" | Should -BeNullOrEmpty
        Compare-BuildTokens "`$a<#c#>+1" "`$a +1" | Should -BeNullOrEmpty
    }

    It 'catches a command merged across a line continuation' {
        Compare-BuildTokens "`$o = @(Write-Output 1 ```r`n# c`r`nWrite-Output 2)" "`$o = @(Write-Output 1 ```r`nWrite-Output 2)" | Should -Match 'became'
    }

    It 'catches a changed string' {
        Compare-BuildTokens "<#c#> `$s = `"abc   `r`ndef`"" " `$s = `"abc`r`ndef`"" | Should -Match 'became'
    }

    It 'catches a changed or missing token' {
        Compare-BuildTokens "`$a = 1`r`n" "`$b = 1`r`n" | Should -Match 'became'
        Compare-BuildTokens "`$a = 1; `$b = 2`r`n" "`$a = 1`r`n" | Should -Not -BeNullOrEmpty
    }
}

Describe 'Seed rules in powerstacks-mappings.json' {
    BeforeAll {
        function Write-CMTraceLog { param ([string]$Message, [string]$Component, [int]$Type) }
        $Absent = Join-Path (New-TestDir 'seed-nocustomer') 'customer-mappings.json'
        $Shipped = Get-AUMappings -Embedded '' -BesideDir $RepoRoot -CustomerPath $Absent
        $SeedClassificationIds = @('ps-class-windows-msftcorp', 'ps-class-windows-msmpeng', 'ps-class-windows-msmpeng-platform', 'ps-class-windows-nissrv', 'ps-class-windows-nissrv-platform', 'ps-class-windows-mpcmdrun', 'ps-class-windows-mpcmdrun-platform', 'ps-class-windows-mpdefendercoreservice', 'ps-class-windows-mpdefendercoreservice-platform', 'ps-class-windows-defenderaiplatformhost-platform', 'ps-class-windows-tabtip', 'ps-class-helper-edgeupdate')

        # Verified facts in the Task 14 shape, with the values seen on lab and test devices.
        function New-TestFacts([string]$Exe, [string]$RunPath, [string]$Company, [string]$Product, [string]$Description)
        {
            return [pscustomobject][ordered]@{
                ExeName         = $Exe
                RunPath         = $RunPath
                LocationClass   = (Get-AULocationClass $RunPath)
                FileDescription = $Description
                FileProductName = $Product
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
        }

        function New-TestApp([string]$Name, [string]$Publisher)
        {
            return [pscustomobject][ordered]@{
                DisplayName = $Name; Publisher = $Publisher; DisplayVersion = $null; ProductCode = $null; PackageFamily = $null
                InstallLocation = $null; DisplayIcon = $null; UninstallString = $null; Architecture = $null; Scope = 'Machine'; ProfilePath = $null
            }
        }

        # Installed apps on a typical device, so each rule has to pick its own app out of several.
        $Apps = @(
            (New-TestApp 'Microsoft 365 Apps for enterprise - en-us' 'Microsoft Corporation')
            (New-TestApp 'Microsoft OneDrive' 'Microsoft Corporation')
            (New-TestApp 'Microsoft Edge' 'Microsoft Corporation')
            (New-TestApp 'Microsoft Visual Studio Code (User)' 'Microsoft Corporation')
            (New-TestApp 'Adobe Creative Cloud' 'Adobe Inc.')
            (New-TestApp 'Adobe Acrobat (64-bit)' 'Adobe Inc.')
        )

        # The typical device's apps, plus a case's own extra entry when it names one.
        function Get-TestCaseApps([string]$Extra, [string]$ExtraPublisher)
        {
            if (-not $Extra) { return , $Apps }
            if (-not $ExtraPublisher) { $ExtraPublisher = 'Microsoft Corporation' }
            return , @($Apps + @((New-TestApp $Extra $ExtraPublisher)))
        }
    }

    BeforeDiscovery {
        $IdentityCases = @(
            @{ Id = 'ps-onedrive-2'; Exe = 'OneDrive.exe'; Path = 'C:\Users\a\AppData\Local\Microsoft\OneDrive\OneDrive.exe'; Company = 'Microsoft Corporation'; Product = 'Microsoft OneDrive'; Description = 'Microsoft OneDrive'; App = 'Microsoft OneDrive' }
            @{ Id = 'ps-onedrive-1'; Exe = 'OneDrive.Sync.Service.exe'; Path = 'C:\Users\a\AppData\Local\Microsoft\OneDrive\26.212.1029.0006\OneDrive.Sync.Service.exe'; Company = 'Microsoft Corporation'; Product = 'Microsoft OneDrive Sync Service'; Description = 'Microsoft OneDrive Sync Service'; App = 'Microsoft OneDrive' }
            @{ Id = 'ps-m365apps-1'; Exe = 'WINWORD.EXE'; Path = 'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE'; Company = 'Microsoft Corporation'; Product = 'Microsoft Office'; Description = 'Microsoft Word'; App = 'Microsoft 365 Apps for enterprise - en-us' }
            @{ Id = 'ps-m365apps-2'; Exe = 'EXCEL.EXE'; Path = 'C:\Program Files\Microsoft Office\root\Office16\EXCEL.EXE'; Company = 'Microsoft Corporation'; Product = 'Microsoft Office'; Description = 'Microsoft Excel'; App = 'Microsoft 365 Apps for enterprise - en-us' }
            @{ Id = 'ps-m365apps-3'; Exe = 'POWERPNT.EXE'; Path = 'C:\Program Files\Microsoft Office\root\Office16\POWERPNT.EXE'; Company = 'Microsoft Corporation'; Product = 'Microsoft Office'; Description = 'Microsoft PowerPoint'; App = 'Microsoft 365 Apps for enterprise - en-us' }
            @{ Id = 'ps-m365apps-4'; Exe = 'OUTLOOK.EXE'; Path = 'C:\Program Files\Microsoft Office\root\Office16\OUTLOOK.EXE'; Company = 'Microsoft Corporation'; Product = 'Microsoft Outlook'; Description = 'Microsoft Outlook'; App = 'Microsoft 365 Apps for enterprise - en-us' }
            @{ Id = 'ps-m365apps-5'; Exe = 'ONENOTE.EXE'; Path = 'C:\Program Files\Microsoft Office\root\Office16\ONENOTE.EXE'; Company = 'Microsoft Corporation'; Product = 'Microsoft OneNote'; Description = 'Microsoft OneNote'; App = 'Microsoft 365 Apps for enterprise - en-us' }
            @{ Id = 'ps-m365apps-6'; Exe = 'MSACCESS.EXE'; Path = 'C:\Program Files\Microsoft Office\root\Office16\MSACCESS.EXE'; Company = 'Microsoft Corporation'; Product = 'Microsoft Office'; Description = 'Microsoft Access'; App = 'Microsoft 365 Apps for enterprise - en-us' }
            @{ Id = 'ps-vscode-1'; Exe = 'Code.exe'; Path = 'C:\Users\a\AppData\Local\Programs\Microsoft VS Code\Code.exe'; Company = 'Microsoft Corporation'; Product = 'Visual Studio Code'; Description = 'Visual Studio Code'; App = 'Microsoft Visual Studio Code (User)' }
            # Insiders is checked with its own entry installed too (Extra).
            @{ Id = 'ps-vscode-insiders-1'; Exe = 'Code - Insiders.exe'; Path = 'C:\Users\a\AppData\Local\Programs\Microsoft VS Code Insiders\Code - Insiders.exe'; Company = 'Microsoft Corporation'; Product = 'Visual Studio Code - Insiders'; Description = 'Visual Studio Code - Insiders'; App = 'Microsoft Visual Studio Code - Insiders (User)'; Extra = 'Microsoft Visual Studio Code - Insiders (User)' }
            @{ Id = 'ps-adobecc-1'; Exe = 'Creative Cloud.exe'; Path = 'C:\Program Files\Adobe\Adobe Creative Cloud\ACC\Creative Cloud.exe'; Company = 'Adobe Inc.'; Product = 'Creative Cloud'; Description = 'Creative Cloud'; App = 'Adobe Creative Cloud' }
            @{ Id = 'ps-adobecc-2'; Exe = 'Creative Cloud Helper.exe'; Path = 'C:\Program Files\Common Files\Adobe\Adobe Desktop Common\ADS\Creative Cloud Helper.exe'; Company = 'Adobe Inc.'; Product = 'Creative Cloud Helper'; Description = 'Creative Cloud Helper'; App = 'Adobe Creative Cloud' }
            @{ Id = 'ps-adobecc-3'; Exe = 'Creative Cloud UI Helper.exe'; Path = 'C:\Program Files\Adobe\Adobe Creative Cloud\ACC\Creative Cloud UI Helper.exe'; Company = 'Adobe Inc.'; Product = 'Creative Cloud UI Helper'; Description = 'Creative Cloud UI Helper'; App = 'Adobe Creative Cloud' }
            @{ Id = 'ps-adobecc-4'; Exe = 'Adobe Desktop Service.exe'; Path = 'C:\Program Files (x86)\Common Files\Adobe\Adobe Desktop Common\ADS\Adobe Desktop Service.exe'; Company = 'Adobe Inc.'; Product = 'Adobe Desktop Service'; Description = 'Adobe Desktop Service'; App = 'Adobe Creative Cloud' }
            @{ Id = 'ps-adobecc-5'; Exe = 'CoreSync.exe'; Path = 'C:\Program Files (x86)\Adobe\Adobe Sync\CoreSync\CoreSync.exe'; Company = 'Adobe Inc.'; Product = 'Core Sync'; Description = 'Core Sync'; App = 'Adobe Creative Cloud' }
            # The named rules from the QA PCs (D53 e), with the CompanyName read from each file. Where
            # the file's ProductName equals the entry's name, the ARP comparison maps a verified build
            # first, so those cases leave the names blank to test the rule itself.
            @{ Id = 'ps-acrobat-1'; Exe = 'Acrobat.exe'; Path = 'C:\Program Files\Adobe\Acrobat DC\Acrobat\Acrobat.exe'; Company = 'Adobe Systems Incorporated'; Product = 'Adobe Acrobat'; Description = 'Adobe Acrobat'; App = 'Adobe Acrobat (64-bit)' }
            @{ Id = 'ps-photoshop-1'; Exe = 'Photoshop.exe'; Path = 'C:\Program Files\Adobe\Adobe Photoshop 2026\Photoshop.exe'; Company = 'Adobe'; Product = $null; Description = $null; App = 'Adobe Photoshop 2026'; Extra = 'Adobe Photoshop 2026'; ExtraPublisher = 'Adobe Inc.' }
            @{ Id = 'ps-7zip-1'; Exe = '7zFM.exe'; Path = 'C:\Program Files\7-Zip\7zFM.exe'; Company = 'Igor Pavlov'; Product = $null; Description = $null; App = '7-Zip 23.01 (x64)'; Extra = '7-Zip 23.01 (x64)'; ExtraPublisher = 'Igor Pavlov' }
            @{ Id = 'ps-notepadpp-1'; Exe = 'notepad++.exe'; Path = 'C:\Program Files\Notepad++\notepad++.exe'; Company = 'Don HO'; Product = 'Notepad++'; Description = 'Notepad++'; App = 'Notepad++ (64-bit x64)'; Extra = 'Notepad++ (64-bit x64)'; ExtraPublisher = 'Notepad++ Team' }
            @{ Id = 'ps-irfanview-1'; Exe = 'i_view64.exe'; Path = 'C:\Program Files\IrfanView\i_view64.exe'; Company = 'Irfan Skiljan'; Product = $null; Description = $null; App = 'IrfanView 4.73 (64-bit)'; Extra = 'IrfanView 4.73 (64-bit)'; ExtraPublisher = 'Irfan Skiljan' }
            @{ Id = 'ps-githubdesktop-1'; Exe = 'GitHubDesktop.exe'; Path = 'C:\Users\a\AppData\Local\GitHubDesktop\app-3.5.8\GitHubDesktop.exe'; Company = 'GitHub, Inc.'; Product = $null; Description = $null; App = 'GitHub Desktop'; Extra = 'GitHub Desktop'; ExtraPublisher = 'GitHub, Inc.' }
            @{ Id = 'ps-cursor-1'; Exe = 'Cursor.exe'; Path = 'C:\Users\a\AppData\Local\Programs\cursor\Cursor.exe'; Company = 'Anysphere'; Product = $null; Description = $null; App = 'Cursor (User)'; Extra = 'Cursor (User)'; ExtraPublisher = 'Anysphere' }
            @{ Id = 'ps-asana-1'; Exe = 'Asana.exe'; Path = 'C:\Users\a\AppData\Local\Asana\app-2.10.6\Asana.exe'; Company = 'Asana, Inc.'; Product = $null; Description = $null; App = 'Asana'; Extra = 'Asana'; ExtraPublisher = 'Asana, Inc.' }
            @{ Id = 'ps-logioptionsplus-1'; Exe = 'logioptionsplus_agent.exe'; Path = 'C:\Program Files\LogiOptionsPlus\logioptionsplus_agent.exe'; Company = 'Logitech, Inc.'; Product = 'Logi Options+ Agent'; Description = 'Logi Options+ Agent'; App = 'Logi Options+'; Extra = 'Logi Options+'; ExtraPublisher = 'Logitech' }
            @{ Id = 'ps-imazing-1'; Exe = 'iMazing.exe'; Path = 'C:\Program Files\DigiDNA\iMazing\iMazing.exe'; Company = 'DigiDNA'; Product = $null; Description = $null; App = 'iMazing'; Extra = 'iMazing'; ExtraPublisher = 'DigiDNA' }
            @{ Id = 'ps-insta360studio-1'; Exe = 'Insta360 Studio.exe'; Path = 'C:\Program Files\Insta360 Studio\Insta360 Studio.exe'; Company = 'Insta360'; Product = 'Insta360 Studio'; Description = 'Insta360 Studio'; App = 'Insta360 Studio version 5.9.10'; Extra = 'Insta360 Studio version 5.9.10'; ExtraPublisher = 'Insta360' }
            @{ Id = 'ps-insta360link-1'; Exe = 'Insta360 Link Controller.exe'; Path = 'C:\Program Files\Insta360 Link Controller\Insta360 Link Controller.exe'; Company = 'Arashi Vision Inc.'; Product = 'Insta360 Link Controller'; Description = 'Insta360 Link Controller'; App = 'Insta360 Link Controller version 2.2.3.13'; Extra = 'Insta360 Link Controller version 2.2.3.13'; ExtraPublisher = 'Arashi Vision Inc.' }
            @{ Id = 'ps-dwgtrueview-1'; Exe = 'dwgviewr.exe'; Path = 'C:\Program Files\Autodesk\DWG TrueView 2026 - English\dwgviewr.exe'; Company = 'Autodesk, Inc.'; Product = 'DWG TrueView'; Description = 'DWG TrueView Application'; App = 'Autodesk DWG TrueView 2026 - English'; Extra = 'Autodesk DWG TrueView 2026 - English'; ExtraPublisher = 'Autodesk, Inc.' }
            @{ Id = 'ps-ssms-1'; Exe = 'SSMS.exe'; Path = 'C:\Program Files\Microsoft SQL Server Management Studio 22\Release\Common7\IDE\SSMS.exe'; Company = 'Microsoft Corporation'; Product = $null; Description = $null; App = 'SQL Server Management Studio 22'; Extra = 'SQL Server Management Studio 22'; ExtraPublisher = 'Microsoft Corporation' }
            @{ Id = 'ps-pandoc-1'; Exe = 'pandoc.exe'; Path = 'C:\Users\a\AppData\Local\Pandoc\pandoc.exe'; Company = ''; Product = $null; Description = $null; App = 'Pandoc 3.10'; Extra = 'Pandoc 3.10'; ExtraPublisher = 'John MacFarlane' }
            @{ Id = 'ps-terraform-1'; Exe = 'terraform.exe'; Path = 'C:\Users\a\AppData\Local\Microsoft\WinGet\Packages\Hashicorp.Terraform_Microsoft.Winget.Source_8wekyb3d8bbwe\terraform.exe'; Company = ''; Product = $null; Description = $null; App = 'HashiCorp Terraform'; Extra = 'HashiCorp Terraform'; ExtraPublisher = 'HashiCorp' }
            @{ Id = 'ps-canonijscan-1'; Exe = 'SCANUTILITY.exe'; Path = 'C:\Program Files (x86)\Canon\IJ Scan Utility\SCANUTILITY.exe'; Company = 'CANON INC.'; Product = $null; Description = $null; App = 'Canon IJ Scan Utility'; Extra = 'Canon IJ Scan Utility'; ExtraPublisher = 'Canon Inc.' }
            @{ Id = 'ps-canonwifi-1'; Exe = 'cnwidadr2.exe'; Path = 'C:\Program Files (x86)\Canon\Wi-Fi Connection Assistant\cnwidadr2.exe'; Company = 'CANON INC.'; Product = $null; Description = 'Wi-Fi Connection Assistant'; App = 'Canon Wi-Fi Connection Assistant'; Extra = 'Canon Wi-Fi Connection Assistant'; ExtraPublisher = 'Canon Inc.' }
            @{ Id = 'ps-keepass-1'; Exe = 'KeePass.exe'; Path = 'C:\Program Files\KeePass Password Safe 2\KeePass.exe'; Company = 'Dominik Reichl'; Product = 'KeePass'; Description = 'KeePass'; App = 'KeePass Password Safe 2.57.1'; Extra = 'KeePass Password Safe 2.57.1'; ExtraPublisher = 'Dominik Reichl' }
            @{ Id = 'ps-zoom-1'; Exe = 'Zoom.exe'; Path = 'C:\Users\a\AppData\Roaming\Zoom\bin\Zoom.exe'; Company = 'Zoom Communications, Inc.'; Product = $null; Description = $null; App = 'Zoom Workplace'; Extra = 'Zoom Workplace'; ExtraPublisher = 'Zoom Communications, Inc.' }
            @{ Id = 'ps-webex-1'; Exe = 'CiscoCollabHost.exe'; Path = 'C:\Users\a\AppData\Local\Programs\Cisco Spark\CiscoCollabHost.exe'; Company = 'Cisco Systems, Inc.'; Product = $null; Description = $null; App = 'Webex'; Extra = 'Webex'; ExtraPublisher = 'Cisco Systems, Inc' }
        )
        $ClassificationCases = @(
            @{ Id = 'ps-class-windows-msftcorp'; Exe = 'Defrag.exe'; Path = 'C:\Windows\System32\Defrag.exe'; Company = 'Microsoft Corp.'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-msmpeng'; Exe = 'MsMpEng.exe'; Path = 'C:\Program Files\Windows Defender\MsMpEng.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-msmpeng-platform'; Exe = 'MsMpEng.exe'; Path = 'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18.26100.4-0\MsMpEng.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-nissrv'; Exe = 'NisSrv.exe'; Path = 'C:\Program Files\Windows Defender\NisSrv.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-nissrv-platform'; Exe = 'NisSrv.exe'; Path = 'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18.26100.4-0\NisSrv.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-mpcmdrun'; Exe = 'MpCmdRun.exe'; Path = 'C:\Program Files\Windows Defender\MpCmdRun.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-mpcmdrun-platform'; Exe = 'MpCmdRun.exe'; Path = 'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18.26100.4-0\MpCmdRun.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-mpdefendercoreservice'; Exe = 'MpDefenderCoreService.exe'; Path = 'C:\Program Files\Windows Defender\MpDefenderCoreService.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-mpdefendercoreservice-platform'; Exe = 'MpDefenderCoreService.exe'; Path = 'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18.26100.4-0\MpDefenderCoreService.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-defenderaiplatformhost-platform'; Exe = 'DefenderAiPlatformHost.exe'; Path = 'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18.26100.4-0\DefenderAiPlatformHost.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-windows-tabtip'; Exe = 'TabTip.exe'; Path = 'C:\Program Files\Common Files\microsoft shared\ink\TabTip.exe'; Company = 'Microsoft Corporation'; Role = 'Windows' }
            @{ Id = 'ps-class-helper-edgeupdate'; Exe = 'MicrosoftEdgeUpdate.exe'; Path = 'C:\Program Files (x86)\Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe'; Company = 'Microsoft Corporation'; Role = 'Helper' }
        )
    }

    It 'the shipped file loads with no errors' {
        $Shipped.Errors | Should -BeNullOrEmpty
        $Shipped.Source | Should -Be 'Beside'
    }

    It 'every identity rule of type identity has a test case' -ForEach @{ Cases = $IdentityCases } {
        @($Shipped.Mappings.powerStacks.identityRules | Where-Object { $_.type -ceq 'identity' } | ForEach-Object { $_.id }) | Should -Be @($Cases | ForEach-Object { $_.Id })
    }

    It 'every seed classification rule has a test case' -ForEach @{ Cases = $ClassificationCases } {
        @($Cases | ForEach-Object { $_.Id }) | Should -Be $SeedClassificationIds
        foreach ($Id in $SeedClassificationIds) { @($Shipped.Mappings.powerStacks.classificationRules | ForEach-Object { $_.id }) | Should -Contain $Id }
    }

    It '<Id> maps <Exe> to <App>' -ForEach $IdentityCases {
        $r = Resolve-AUIdentity (New-TestFacts $Exe $Path $Company $Product $Description) $Shipped (Get-TestCaseApps $Extra $ExtraPublisher)
        $r.MatchSection | Should -Be 'PowerStacks'
        $r.MatchRuleId | Should -Be $Id
        $r.ResolvedAppName | Should -Be $App
        $r.EvidenceUsed | Should -Be 'Verified'
    }

    It '<Id> matches the current file at the path for an unverified <Exe> build (D30)' -ForEach $IdentityCases {
        $Facts = New-TestFacts $Exe $Path $null $null $null
        $Facts.FactsVerified = $false
        $Facts.PathEvidence = [pscustomobject]@{ CompanyName = $Company; ProductName = $Product }
        $r = Resolve-AUIdentity $Facts $Shipped (Get-TestCaseApps $Extra $ExtraPublisher)
        $r.MatchRuleId | Should -Be $Id
        $r.EvidenceUsed | Should -Be 'CurrentFileAtPath'
    }

    It '<Id> leaves <Exe> from another publisher unmatched' -ForEach $IdentityCases {
        $r = Resolve-AUIdentity (New-TestFacts $Exe $Path 'Contoso Ltd.' $Product $Description) $Shipped (Get-TestCaseApps $Extra $ExtraPublisher)
        $r.MatchSection | Should -Be 'None'
        $r.MatchRuleId | Should -BeNullOrEmpty
    }

    It '<Id> gives <Exe> the <Role> role' -ForEach $ClassificationCases {
        $c = Get-AUClassification (New-TestFacts $Exe $Path $Company $null $null) $Shipped 'None'
        $c.ClassificationRuleId | Should -Be $Id
        $c.RuleRole | Should -Be $Role
    }

    It '<Id> leaves <Exe> from another publisher alone' -ForEach $ClassificationCases {
        $c = Get-AUClassification (New-TestFacts $Exe $Path 'Contoso Ltd.' $null $null) $Shipped 'None'
        $c.ClassificationRuleId | Should -BeNullOrEmpty
    }

    It '<Id> leaves a <Exe> in a user folder alone, whatever its publisher says' -ForEach $ClassificationCases {
        $c = Get-AUClassification (New-TestFacts $Exe ('C:\Users\a\AppData\Local\Fake\' + $Exe) $Company $null $null) $Shipped 'None'
        $c.ClassificationRuleId | Should -BeNullOrEmpty
    }

    It '<Id> needs verified facts for its publisher condition (D30)' -ForEach $ClassificationCases {
        $Facts = New-TestFacts $Exe $Path $null $null $null
        $Facts.FactsVerified = $false
        $Facts.PathEvidence = [pscustomobject]@{ CompanyName = $Company; ProductName = $null }
        (Get-AUClassification $Facts $Shipped 'None').ClassificationRuleId | Should -BeNullOrEmpty
    }
}
