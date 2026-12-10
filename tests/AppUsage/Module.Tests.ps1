# The PowerStacks.Intune.AppUsage module as the release build writes it (D56). Every check that loads
# the module runs in a child powershell.exe, so this session's dot-sourced App Usage functions can't
# stand in for the module's own.
BeforeAll {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $SourceScript = Join-Path $RepoRoot 'Intune_Windows_Inventory.ps1'
    $PowerShellExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $Out = Join-Path $TestDrive 'release'
    $BuildOutput = @(& $PowerShellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $RepoRoot 'Build-InventoryRelease.ps1') -SourceScript $SourceScript -MappingsPath (Join-Path $RepoRoot 'powerstacks-mappings.json') -OutFile (Join-Path $Out 'Intune_Windows_Inventory.ps1') 2>&1 | ForEach-Object { "$_" })
    $BuildExit = $LASTEXITCODE
    $ModuleDir = Join-Path $Out 'PowerStacks.Intune.AppUsage\20.1.0'
    $Manifest = Join-Path $ModuleDir 'PowerStacks.Intune.AppUsage.psd1'
    $Exports = @('Add-AUAppFields', 'ConvertTo-AUExeUsageJson', 'Format-AUInventoryResponse', 'Initialize-AUModule', 'Invoke-AppUsage', 'Send-AUInventoryRun', 'Test-AUPermanentStatus')

    # Runs script text in a child powershell.exe and returns its output lines. Arguments: the
    # powershell.exe arguments that start the file, with {0} for its path.
    function Invoke-TestChild([string]$Text, [string[]]$Start = @('-File', '{0}'))
    {
        $File = Join-Path $TestDrive ("child-{0}.ps1" -f [guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($File, $Text, (New-Object Text.UTF8Encoding $false))
        $Arguments = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass') + @($Start | ForEach-Object { $_ -f $File })
        return @(& $PowerShellExe @Arguments 2>&1 | ForEach-Object { "$_" })
    }

    # The core blocks of a script text, in order.
    function Get-TestCoreText([string]$Text)
    {
        $Blocks = [regex]::Matches($Text, '(?ms)^# BEGIN APPUSAGE CORE\r?\n(.*?)^# END APPUSAGE CORE\r?$')
        return (@($Blocks | ForEach-Object { $_.Groups[1].Value }) -join "`r`n")
    }
}

Describe 'The PowerStacks.Intune.AppUsage module (D56)' {
    It 'the build writes the module folder: the manifest and the .psm1, and nothing else' {
        $BuildExit | Should -Be 0 -Because ($BuildOutput -join "`n")
        @(Get-ChildItem -LiteralPath $ModuleDir -Force -Recurse | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('PowerStacks.Intune.AppUsage.psd1', 'PowerStacks.Intune.AppUsage.psm1')
    }

    It 'imports, and exports exactly its seven functions' {
        $Lines = Invoke-TestChild "Import-Module '$Manifest' -Force -ErrorAction Stop`r`n'exports=' + ((Get-Command -Module PowerStacks.Intune.AppUsage | Sort-Object Name | ForEach-Object { `$_.Name }) -join ',')"
        $Lines | Should -Contain ('exports=' + ($Exports -join ','))
    }

    It 'has the version of the App Usage code, 20.1.0, in the manifest and in Initialize-AUModule''s answer' {
        $Lines = Invoke-TestChild "Import-Module '$Manifest' -Force -ErrorAction Stop`r`n`$i = Initialize-AUModule -Log { }`r`n'answer=' + `$i.Version + '|' + `$i.Interface + '|' + (Get-Module PowerStacks.Intune.AppUsage).Version"
        $Lines | Should -Contain 'answer=20.1.0|20|20.1.0'
    }

    It 'logs through the host script''s own logger when the host is started <Case> (Review Focus 3)' -ForEach @(
        @{ Case = 'with -File'; Start = @('-File', '{0}') }
        @{ Case = 'with the call operator'; Start = @('-Command', "& '{0}'") }
        @{ Case = 'from inside a function'; Start = @('-Command', "function Run {{ & '{0}' }}; Run") }
    ) {
        $LogFile = Join-Path $TestDrive ("hostlog-{0}.txt" -f [guid]::NewGuid().ToString('N'))
        # The host keeps its log path in a script variable, as the inventory script does. Never call
        # Invoke-AppUsage here: it would run a real collection on this PC.
        $Text = @"
`$script:HostLogFile = '$LogFile'
function Write-CMTraceLog { param ([string]`$Message, [string]`$Path, [string]`$Component, [int]`$Type = 1) Add-Content -LiteralPath `$script:HostLogFile -Value "`$Component|`$Type|`$Message" }
Import-Module '$Manifest' -Force -ErrorAction Stop
[void](Initialize-AUModule -Log `${function:Write-CMTraceLog})
& (Get-Module PowerStacks.Intune.AppUsage) { Write-AULog 'probe'; Write-AULog 'careful' -Type 2 }
"@
        [void](Invoke-TestChild $Text $Start)
        @(Get-Content -LiteralPath $LogFile) | Should -Be @('AppUsage|1|App Usage: probe', 'AppUsage|2|App Usage: careful')
    }

    It 'logs nothing, and doesn''t throw, before Initialize-AUModule' {
        $Lines = Invoke-TestChild "Import-Module '$Manifest' -Force -ErrorAction Stop`r`n& (Get-Module PowerStacks.Intune.AppUsage) { Write-AULog 'too early' }`r`n'done'"
        $Lines | Should -Be @('done')
    }

    It 'reads its embedded mapping rules' {
        $Lines = Invoke-TestChild "Import-Module '$Manifest' -Force -ErrorAction Stop`r`n& (Get-Module PowerStacks.Intune.AppUsage) { `$m = Get-AUMappings -Embedded `$script:AppUsageMappingsEmbedded -BesideDir '' -CustomerPath ''; 'rules=' + `$m.Source + '|' + @(`$m.Errors).Count }"
        $Lines | Should -Contain 'rules=Embedded|0'
    }

    It 'asks PowerShell to load nothing but its own .psm1, and carries the search wording' {
        $Data = Import-PowerShellDataFile -LiteralPath $Manifest
        $Data.RootModule | Should -BeExactly 'PowerStacks.Intune.AppUsage.psm1'
        foreach ($Key in @('ScriptsToProcess', 'NestedModules', 'RequiredAssemblies', 'RequiredModules', 'TypesToProcess', 'FormatsToProcess')) { $Data.ContainsKey($Key) | Should -BeFalse -Because $Key }
        @($Data.FunctionsToExport | Sort-Object) | Should -Be $Exports
        $Data.PowerShellVersion | Should -BeExactly '5.1'
        $Data.Description | Should -Match '^Software metering for Microsoft Intune\. PowerStacks App Usage '
        $Data.Description | Should -Match 'Configuration Manager \(SCCM\)'
        @($Data.PrivateData.PSData.Tags) | Should -Be @('Intune', 'SoftwareMetering', 'AppUsage', 'ApplicationUsage', 'Metering', 'SRUM', 'Inventory', 'EndpointManagement', 'PowerStacks')
        $Data.PrivateData.PSData.ProjectUri | Should -BeExactly 'https://github.com/powerstacks-corp/Windows-Enhanced-Inventory'
    }

    It 'the .psm1 is ASCII and holds no core marker' {
        $Bytes = [IO.File]::ReadAllBytes((Join-Path $ModuleDir 'PowerStacks.Intune.AppUsage.psm1'))
        @($Bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        [Text.Encoding]::ASCII.GetString($Bytes) | Should -Not -Match 'APPUSAGE CORE'
    }
}

Describe 'The core blocks of the App Usage code (D56)' {
    It 'core alone loads and builds a failed result with the tokens it is given' {
        $Core = Get-TestCoreText ([IO.File]::ReadAllText($SourceScript, [Text.Encoding]::UTF8))
        $Core.Length | Should -BeGreaterThan 1000
        $Tail = "`r`n`$r = New-AUFailedResult -RunId '' -LogAPIMode 'LogIngestionAPI' -ScriptVersion '20' -StatusTokens @('ModuleUnavailable:NotInstalled')`r`n'status=' + `$r.Status + '|' + `$r.DeviceColumns['AppUsageCollectionStatus_s'] + '|' + `$r.DeviceColumns['AppUsageScriptVersion_s'] + '|' + `$script:AUMaxRowBytes + '|' + `$script:AUInterface"
        $Lines = Invoke-TestChild ("function Write-CMTraceLog { }`r`n" + $Core + $Tail)
        $Lines | Should -Be @('status=ModuleUnavailable:NotInstalled|ModuleUnavailable:NotInstalled|20.1.0|943718|20')
    }

    It 'New-AUFailedResult still answers AppUsageFailed when it is given no tokens' {
        . "$PSScriptRoot\_Import.ps1"
        $r = New-AUFailedResult -RunId '' -LogAPIMode 'LogIngestionAPI' -ScriptVersion '20'
        $r.Status | Should -BeExactly 'AppUsageFailed'
        @($r.StatusTokens) | Should -Be @('AppUsageFailed')
    }

    It 'the status list names the module values: <Token>' -ForEach @(
        @{ Token = 'ModuleUnavailable:NotInstalled' }
        @{ Token = 'ModuleUnavailable:SignatureInvalid' }
        @{ Token = 'ModuleUnavailable:VersionUnsupported' }
        @{ Token = 'ModuleUnavailable:LoadFailed' }
        @{ Token = 'ConfigInvalid:CollectAppMetering' }
        @{ Token = 'ConfigInvalid:AppUsageModuleSigner' }
    ) {
        . "$PSScriptRoot\_Import.ps1"
        Test-AUStatusToken $Token | Should -BeTrue
        Test-AUStatusToken 'ConfigInvalid:not a name' | Should -BeFalse
        Test-AUStatusToken 'ModuleUnavailable:Other' | Should -BeFalse
    }
}
