# The modular script as the release build writes it (D56), run whole in a child powershell.exe with
# the device reads and the upload stubbed. The modules folder, the folder trust check, and
# Get-AuthenticodeSignature are stand-ins, so nothing touches Program Files or a certificate store,
# and the real App Usage collection never runs here: the module that loads is a stand-in too.
BeforeAll {
    . "$PSScriptRoot\_Import.ps1"
    . "$PSScriptRoot\_ImportInventory.ps1"
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $PowerShellExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $Out = Join-Path $TestDrive 'release'
    $BuildOutput = @(& $PowerShellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $RepoRoot 'Build-InventoryRelease.ps1') -SourceScript (Join-Path $RepoRoot 'Intune_Windows_Inventory.ps1') -MappingsPath (Join-Path $RepoRoot 'powerstacks-mappings.json') -OutFile (Join-Path $Out 'Intune_Windows_Inventory.ps1') 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { throw "The build failed: $($BuildOutput -join ' | ')" }
    $Modular = [IO.File]::ReadAllText((Join-Path $Out 'Intune_Windows_Inventory_Modular.ps1'), [Text.Encoding]::UTF8)
    $Thumb = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'

    # The reads and the upload, and the three stand-ins the loader needs. They go just before the
    # script region, after the loader's own functions, so they replace them.
    $Stubs = @'
function Get-InstalledApplications { param ($UserSid) @([pscustomobject]@{ DisplayName = 'Contoso Alpha'; DisplayVersion = '2.0'; Publisher = 'Contoso'; PSPath = 'Microsoft.PowerShell.Core\Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Contoso' }) }
function Get-WmiObject { [pscustomobject]@{ UserName = $null } }
function Send-LogIngestionAPI { param ($tenantId, $clientId, $clientSecret, $body, $dceURI, $dcrImmutableId, $logType)
    [IO.File]::AppendAllText($env:AU_TEST_SENDS, [Text.Encoding]::UTF8.GetString($body) + "`n")
    $script:LastSubmissionStatusCode = 204
    "204 : Upload payload size is 1.0Kb " }
function Get-AUModulesRoot { $env:AU_TEST_MODULES }
function Test-AUModuleFolderTrusted { param ($Path, $Root) [bool](Test-Path -LiteralPath $Path -PathType Container) }
function Get-AuthenticodeSignature { param ($LiteralPath)
    $Stamp = [pscustomobject]@{ Thumbprint = 'TIMESTAMP' }
    [pscustomobject]@{ Status = $env:AU_TEST_SIGNATURE; SignerCertificate = [pscustomobject]@{ Thumbprint = $env:AU_TEST_THUMB; Extensions = @() }; TimeStamperCertificate = $Stamp } }
'@

    # A stand-in module: it loads, logs through the host, records that Invoke-AppUsage was called,
    # and returns nothing, so the script falls back to its own upload as it does for any failed run.
    function New-TestStandInModule([string]$Root, [string]$Version = '20.1.0')
    {
        $Folder = Join-Path (Join-Path $Root 'PowerStacks.Intune.AppUsage') $Version
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $Folder 'PowerStacks.Intune.AppUsage.psd1'), "@{ RootModule = 'PowerStacks.Intune.AppUsage.psm1'; ModuleVersion = '$Version'; GUID = 'd82a37b6-2b95-44a5-a31b-7e606f971b79'; FunctionsToExport = @('Initialize-AUModule', 'Invoke-AppUsage') }")
        [IO.File]::WriteAllText((Join-Path $Folder 'PowerStacks.Intune.AppUsage.psm1'), @"
`$script:HostLog = `$null
function Initialize-AUModule { param ([scriptblock]`$Log) `$script:HostLog = `$Log; [pscustomobject]@{ Version = '$Version'; Interface = 20 } }
function Invoke-AppUsage { [IO.File]::AppendAllText(`$env:AU_TEST_CALLS, "Invoke-AppUsage `$(`$args -join ' ')``n"); & `$script:HostLog 'App Usage: the stand-in module ran.'; `$null }
Export-ModuleMember -Function Initialize-AUModule, Invoke-AppUsage
"@)
    }

    # Runs a copy of a script text. Returns its exit code, output, the rows it sent, its log, and
    # the calls the stand-in module recorded.
    function Invoke-TestScriptRun([string]$Text, [hashtable]$Settings = @{}, [string]$ModulesRoot = '', [string]$Signature = 'Valid', [string]$StubText = $Stubs)
    {
        $Dir = Join-Path $TestDrive ("run-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $Dir | Out-Null
        if (-not $ModulesRoot) { $ModulesRoot = Join-Path $Dir 'no-modules'; New-Item -ItemType Directory -Path $ModulesRoot | Out-Null }
        $All = @{ CollectDeviceInventory = '$false'; CollectDriverInventory = '$false'; SubmissionMaxRetries = '0' }
        foreach ($Key in $Settings.Keys) { $All[$Key] = $Settings[$Key] }
        $Copy = Join-Path $Dir 'Intune_Windows_Inventory.ps1'
        New-TestInventoryCopy -Path $Copy -Settings $All -Stubs $StubText -LogDir $Dir -Text $Text
        $env:AU_TEST_SENDS = Join-Path $Dir 'sends.txt'
        $env:AU_TEST_CALLS = Join-Path $Dir 'calls.txt'
        $env:AU_TEST_MODULES = $ModulesRoot
        $env:AU_TEST_SIGNATURE = $Signature
        $env:AU_TEST_THUMB = $Thumb
        try
        {
            $Output = @(& $PowerShellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Copy 2>&1 | ForEach-Object { "$_" })
            $Code = $LASTEXITCODE
        }
        finally { Remove-Item Env:\AU_TEST_SENDS, Env:\AU_TEST_CALLS, Env:\AU_TEST_MODULES, Env:\AU_TEST_SIGNATURE, Env:\AU_TEST_THUMB -ErrorAction SilentlyContinue }
        $Rows = @()
        if (Test-Path -LiteralPath (Join-Path $Dir 'sends.txt')) { $Rows = @([IO.File]::ReadAllLines((Join-Path $Dir 'sends.txt')) | Where-Object { $_ } | ForEach-Object { @(ConvertFrom-Json -InputObject $_)[0] }) }
        $Calls = @()
        if (Test-Path -LiteralPath (Join-Path $Dir 'calls.txt')) { $Calls = @([IO.File]::ReadAllLines((Join-Path $Dir 'calls.txt')) | Where-Object { $_ }) }
        $Log = (@(Get-ChildItem -LiteralPath $Dir -Filter '*.log' | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n")
        return [pscustomobject]@{ Code = $Code; Output = $Output; Rows = $Rows; Calls = $Calls; Log = $Log }
    }
}

Describe 'The modular script, run whole (D56)' {
    It 'with App Usage off it never looks for a module, and sends what the source script sends' {
        $Source = Invoke-TestScriptRun -Text (Get-TestScriptText) -Settings @{ CollectAppMetering = '$false' }
        $Run = Invoke-TestScriptRun -Text $Modular -Settings @{ CollectAppMetering = '$false' }
        $Run.Code | Should -Be 0
        $Run.Code | Should -Be $Source.Code
        $Run.Rows.Count | Should -Be 1
        ($Run.Rows[0] | ConvertTo-Json -Compress) | Should -BeExactly ($Source.Rows[0] | ConvertTo-Json -Compress)
        $Run.Log | Should -Not -Match 'module'
        @($Run.Rows[0].PSObject.Properties.Name | Where-Object { $_ -like 'AppUsage*' }) | Should -BeNullOrEmpty
    }

    It 'with no module on the device, the inventory is still sent, with ModuleUnavailable:NotInstalled on the row' {
        $Run = Invoke-TestScriptRun -Text $Modular -Settings @{ CollectAppMetering = '$true'; AppUsageModuleSigner = "'$Thumb'" }
        $Run.Code | Should -Be 0
        @($Run.Output).Count | Should -Be 1
        $Run.Output[0] | Should -Match 'AppInventory: OK'
        $Run.Rows.Count | Should -Be 1
        $Row = $Run.Rows[0]
        $Row.AppUsageCollectionStatus_s | Should -BeExactly 'ModuleUnavailable:NotInstalled'
        $Row.AppUsageEnabled_b | Should -BeTrue
        $Row.AppUsageScriptVersion_s | Should -BeExactly '20.1.0'
        $Row.InstalledApps1_s | Should -Not -BeNullOrEmpty
        $Row.PSObject.Properties['RunId_g'] | Should -BeNullOrEmpty
        $Row.ComputerName_s | Should -Not -BeNullOrEmpty
        $Run.Log | Should -Match "no App Usage module can be used \(NotInstalled\), so App Usage doesn't run and the inventory uses its own app read\."
    }

    It 'with the signer still the build placeholder, the row says so too, and the log says how to fix it' {
        $Run = Invoke-TestScriptRun -Text $Modular -Settings @{ CollectAppMetering = '$true' }
        $Run.Code | Should -Be 0
        $Run.Rows[0].AppUsageCollectionStatus_s | Should -BeExactly 'ModuleUnavailable:NotInstalled; ConfigInvalid:AppUsageModuleSigner'
        $Run.Log | Should -Match 'the setting \$AppUsageModuleSigner must be a certificate thumbprint'
    }

    It 'with a module whose signature isn''t valid, nothing loads and the row says SignatureInvalid' {
        $Root = Join-Path $TestDrive ("modules-{0}" -f [guid]::NewGuid().ToString('N'))
        New-TestStandInModule $Root
        $Run = Invoke-TestScriptRun -Text $Modular -Settings @{ CollectAppMetering = '$true'; AppUsageModuleSigner = "'$Thumb'" } -ModulesRoot $Root -Signature 'HashMismatch'
        $Run.Code | Should -Be 0
        $Run.Calls.Count | Should -Be 0
        $Run.Rows[0].AppUsageCollectionStatus_s | Should -BeExactly 'ModuleUnavailable:SignatureInvalid'
        $Run.Log | Should -Match "module version 20\.1\.0 isn't used: the signature of PowerStacks\.Intune\.AppUsage\.psd1 is HashMismatch"
    }

    It 'with only a module of another interface number, the row says VersionUnsupported' {
        $Root = Join-Path $TestDrive ("modules-{0}" -f [guid]::NewGuid().ToString('N'))
        New-TestStandInModule $Root '21.0.0'
        $Run = Invoke-TestScriptRun -Text $Modular -Settings @{ CollectAppMetering = '$true'; AppUsageModuleSigner = "'$Thumb'" } -ModulesRoot $Root
        $Run.Rows[0].AppUsageCollectionStatus_s | Should -BeExactly 'ModuleUnavailable:VersionUnsupported'
        $Run.Calls.Count | Should -Be 0
    }

    It 'loads a signed module, hands it the script''s logger, and calls its Invoke-AppUsage with the inventory''s settings' {
        $Root = Join-Path $TestDrive ("modules-{0}" -f [guid]::NewGuid().ToString('N'))
        New-TestStandInModule $Root '20.1.0'
        New-TestStandInModule $Root '20.4.0'
        $Run = Invoke-TestScriptRun -Text $Modular -Settings @{ CollectAppMetering = '$true'; AppUsageModuleSigner = "'$Thumb'"; MinFocusSecondsForUse = '7' } -ModulesRoot $Root
        $Run.Code | Should -Be 0
        $Run.Log | Should -Match 'App Usage: loaded the App Usage module, version 20\.4\.0\.'
        $Run.Log | Should -Match 'App Usage: the stand-in module ran\.'
        $Run.Calls.Count | Should -Be 1
        $Run.Calls[0] | Should -Match '-MinFocusSecondsForUse 7 '
        $Run.Calls[0] | Should -Match '-LogAPIMode LogIngestionAPI '
        # The stand-in returns nothing, so the script reports a failed run and still sends the inventory.
        $Run.Rows.Count | Should -Be 1
        $Run.Output[0] | Should -Match 'AppInventory: OK'
    }

    It 'a wrong $CollectAppMetering counts as off here too: no module is looked for' {
        $Run = Invoke-TestScriptRun -Text $Modular -Settings @{ CollectAppMetering = "'True'" }
        $Run.Code | Should -Be 0
        $Run.Rows.Count | Should -Be 1
        @($Run.Rows[0].PSObject.Properties.Name | Where-Object { $_ -like 'AppUsage*' }) | Should -BeNullOrEmpty
        $Run.Log | Should -Match 'the setting \$CollectAppMetering must be \$true or \$false, but it''s text in quotation marks'
        $Run.Log | Should -Not -Match 'no App Usage module can be used'
    }
}
