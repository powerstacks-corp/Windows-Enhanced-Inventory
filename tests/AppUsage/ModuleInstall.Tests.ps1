# The modular script's install and keep latest (D56): when it may try, staging and placing a
# download, the PowerShell Gallery in a child process, the customer-hosted file, and the decisions.
# Nothing here touches Program Files, HKLM, a certificate store, or the internet: folders are under
# TestDrive, the registry key is under TestRegistry, signatures come from a stand-in for
# Get-AuthenticodeSignature, the Gallery is a local folder repository, and the hosted file comes
# from a listener on localhost.
BeforeAll {
    . "$PSScriptRoot\_Import.ps1"
    function Write-CMTraceLog { param ([string]$Message, [string]$Path, [string]$Component, [int]$Type = 1) }
    $LoaderMatch = [regex]::Match($AUScriptText, '(?ms)^#region APPUSAGELOADER\r?\n(.*?)^#endregion APPUSAGELOADER')
    if (-not $LoaderMatch.Success) { throw 'The APPUSAGELOADER region was not found.' }
    . ([scriptblock]::Create($LoaderMatch.Groups[1].Value))

    $script:Thumb = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'
    $script:ModuleName = 'PowerStacks.Intune.AppUsage'

    # A signature as Get-AuthenticodeSignature returns it, as far as the loader reads it.
    function New-TestSignature([string]$Status = 'Valid', [string]$Thumbprint = $script:Thumb, [bool]$TimeStamp = $true)
    {
        $Oids = New-Object Security.Cryptography.OidCollection
        [void]$Oids.Add((New-Object Security.Cryptography.Oid '1.3.6.1.5.5.7.3.3'))
        $Extension = New-Object Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension($Oids, $false)
        $Stamp = $null
        if ($TimeStamp) { $Stamp = [pscustomobject]@{ Thumbprint = 'TIMESTAMP' } }
        return [pscustomobject]@{ Status = $Status; SignerCertificate = [pscustomobject]@{ Thumbprint = $Thumbprint; Extensions = @($Extension) }; TimeStamperCertificate = $Stamp }
    }

    # A fresh folder under TestDrive.
    function New-TestFolder([string]$Prefix = 'f')
    {
        $Path = Join-Path $TestDrive ("{0}-{1}" -f $Prefix, [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $Path | Out-Null
        return $Path
    }

    # The two module files of a version, written to a folder.
    function Set-TestModuleFiles([string]$Folder, [string]$Version, [string]$ManifestVersion, [int]$Interface = 20)
    {
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        if (-not $ManifestVersion) { $ManifestVersion = $Version }
        $Body = "function Initialize-AUModule { param ([scriptblock]`$Log) [pscustomobject]@{ Version = '$Version'; Interface = $Interface } }`r`nExport-ModuleMember -Function Initialize-AUModule"
        [IO.File]::WriteAllText((Join-Path $Folder "$($script:ModuleName).psd1"), "@{ RootModule = 'PowerStacks.Intune.AppUsage.psm1'; ModuleVersion = '$ManifestVersion'; GUID = 'd82a37b6-2b95-44a5-a31b-7e606f971b79'; Author = 'Test'; Description = 'Test module'; FunctionsToExport = @('Initialize-AUModule') }")
        [IO.File]::WriteAllText((Join-Path $Folder "$($script:ModuleName).psm1"), $Body)
        return $Folder
    }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    # A module package as the PowerShell Gallery serves it: a zip that holds the manifest, the code
    # file, and a .nuspec. Entries: entry name to text, added to or replacing those three; a $null
    # value leaves that entry out. Returns the file's path.
    function New-TestPackage([string]$Folder, [string]$Version, [string]$ManifestVersion, [hashtable]$Entries = @{}, [string]$FileName)
    {
        if (-not $ManifestVersion) { $ManifestVersion = $Version }
        if (-not $FileName) { $FileName = "$($script:ModuleName).$Version.nupkg" }
        $Files = [ordered]@{
            "$($script:ModuleName).nuspec" = "<?xml version=`"1.0`" encoding=`"utf-8`"?><package xmlns=`"http://schemas.microsoft.com/packaging/2011/08/nuspec.xsd`"><metadata><id>$($script:ModuleName)</id><version>$Version</version><authors>Test</authors><owners>Test</owners><requireLicenseAcceptance>false</requireLicenseAcceptance><description>Test module</description><tags>PSModule</tags></metadata></package>"
            "$($script:ModuleName).psd1"   = "@{ RootModule = 'PowerStacks.Intune.AppUsage.psm1'; ModuleVersion = '$ManifestVersion'; GUID = 'd82a37b6-2b95-44a5-a31b-7e606f971b79'; Author = 'Test'; Description = 'Test module'; FunctionsToExport = @('Initialize-AUModule') }"
            "$($script:ModuleName).psm1"   = "function Initialize-AUModule { param ([scriptblock]`$Log) [pscustomobject]@{ Version = '$Version'; Interface = 20 } }`r`nExport-ModuleMember -Function Initialize-AUModule"
            '[Content_Types].xml'          = '<?xml version="1.0" encoding="utf-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types" />'
            'package/services/metadata/core-properties/x.psmdcp' = '<coreProperties />'
        }
        foreach ($Key in $Entries.Keys) { $Files[$Key] = $Entries[$Key] }
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $Path = Join-Path $Folder $FileName
        $Zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
        try
        {
            foreach ($Name in $Files.Keys)
            {
                if ($null -eq $Files[$Name]) { continue }
                $Writer = New-Object IO.StreamWriter($Zip.CreateEntry($Name).Open())
                try { $Writer.Write([string]$Files[$Name]) } finally { $Writer.Dispose() }
            }
        }
        finally { $Zip.Dispose() }
        return $Path
    }
}

Describe 'When the script may try: Get-AUModuleState, Set-AUModuleState, Test-AUModuleActionDue' {
    BeforeEach {
        $script:Key = "TestRegistry:\AU-$([guid]::NewGuid().ToString('N'))"
        $script:Now = [datetime]::new(2026, 12, 10, 12, 0, 0, [DateTimeKind]::Utc)
    }

    It 'has the limits the design gives: 24 hours between checks, 4 hours after a failure' {
        $script:AUUpdateCheckHours | Should -Be 24
        $script:AURetryHours | Should -Be 4
        $script:AUModuleStateKey | Should -BeExactly 'HKLM:\SOFTWARE\PowerStacks\AppUsage'
    }

    It 'reads no times when the key isn''t there, and both kinds are due' {
        $State = Get-AUModuleState -KeyPath $script:Key -Now $script:Now
        $State.CheckedUtc | Should -BeNullOrEmpty
        $State.FailedUtc | Should -BeNullOrEmpty
        Test-AUModuleActionDue -State $State -Kind Install -Now $script:Now | Should -BeTrue
        Test-AUModuleActionDue -State $State -Kind Update -Now $script:Now | Should -BeTrue
        Test-Path -LiteralPath $script:Key | Should -BeFalse
    }

    It 'returns the instant it stored' {
        $When = $script:Now.AddMinutes(-90)
        Set-AUModuleState -KeyPath $script:Key -Checked $When -Failed $When.AddMinutes(1) | Should -BeTrue
        $State = Get-AUModuleState -KeyPath $script:Key -Now $script:Now
        $State.CheckedUtc | Should -Be $When
        $State.CheckedUtc.Kind | Should -Be 'Utc'
        $State.FailedUtc | Should -Be $When.AddMinutes(1)
    }

    It 'waits 4 hours after a failure: <Minutes> minutes later, due is <Due>' -ForEach @(
        @{ Minutes = 1; Due = $false }
        @{ Minutes = 239; Due = $false }
        @{ Minutes = 240; Due = $true }
        @{ Minutes = 600; Due = $true }
    ) {
        [void](Set-AUModuleState -KeyPath $script:Key -Failed $script:Now.AddMinutes(-$Minutes))
        $State = Get-AUModuleState -KeyPath $script:Key -Now $script:Now
        Test-AUModuleActionDue -State $State -Kind Install -Now $script:Now | Should -Be $Due
        Test-AUModuleActionDue -State $State -Kind Update -Now $script:Now | Should -Be $Due
    }

    It 'checks for an update at most once in 24 hours, and an install never waits on that: <Hours> hours later, update due is <Due>' -ForEach @(
        @{ Hours = 1; Due = $false }
        @{ Hours = 23; Due = $false }
        @{ Hours = 24; Due = $true }
        @{ Hours = 100; Due = $true }
    ) {
        [void](Set-AUModuleState -KeyPath $script:Key -Checked $script:Now.AddHours(-$Hours))
        $State = Get-AUModuleState -KeyPath $script:Key -Now $script:Now
        Test-AUModuleActionDue -State $State -Kind Update -Now $script:Now | Should -Be $Due
        Test-AUModuleActionDue -State $State -Kind Install -Now $script:Now | Should -BeTrue
    }

    It 'reads <Label> as no record, so the device tries (Review Focus 4)' -ForEach @(
        @{ Label = 'text that is no time'; Value = 'garbage'; Type = 'String' }
        @{ Label = 'an empty value'; Value = ''; Type = 'String' }
        @{ Label = 'a number'; Value = 42; Type = 'DWord' }
        @{ Label = 'a time 6 minutes ahead (the clock was set back)'; Value = '2026-12-10T12:06:00.0000000Z'; Type = 'String' }
        @{ Label = 'a time years ahead'; Value = '2031-01-01T00:00:00.0000000Z'; Type = 'String' }
    ) {
        New-Item -Path $script:Key -Force | Out-Null
        New-ItemProperty -LiteralPath $script:Key -Name ModuleCheckedUtc -Value $Value -PropertyType $Type -Force | Out-Null
        New-ItemProperty -LiteralPath $script:Key -Name ModuleFailedUtc -Value $Value -PropertyType $Type -Force | Out-Null
        $State = Get-AUModuleState -KeyPath $script:Key -Now $script:Now
        $State.CheckedUtc | Should -BeNullOrEmpty
        $State.FailedUtc | Should -BeNullOrEmpty
        Test-AUModuleActionDue -State $State -Kind Update -Now $script:Now | Should -BeTrue
        Test-AUModuleActionDue -State $State -Kind Install -Now $script:Now | Should -BeTrue
    }

    It 'keeps a time up to 5 minutes ahead: clocks drift' {
        [void](Set-AUModuleState -KeyPath $script:Key -Failed $script:Now.AddMinutes(4))
        (Get-AUModuleState -KeyPath $script:Key -Now $script:Now).FailedUtc | Should -Be $script:Now.AddMinutes(4)
    }

    It 'clears the failure time and keeps the check time' {
        [void](Set-AUModuleState -KeyPath $script:Key -Checked $script:Now.AddHours(-30) -Failed $script:Now.AddHours(-1))
        Set-AUModuleState -KeyPath $script:Key -Checked $script:Now -ClearFailed | Should -BeTrue
        $State = Get-AUModuleState -KeyPath $script:Key -Now $script:Now
        $State.FailedUtc | Should -BeNullOrEmpty
        $State.CheckedUtc | Should -Be $script:Now
    }

    It 'answers $false and doesn''t throw when the key can''t be written or read' {
        { $script:Wrote = Set-AUModuleState -KeyPath 'NoSuchDrive:\AU' -Failed $script:Now } | Should -Not -Throw
        $script:Wrote | Should -BeFalse
        { $script:Read = Get-AUModuleState -KeyPath 'NoSuchDrive:\AU' -Now $script:Now } | Should -Not -Throw
        $script:Read.FailedUtc | Should -BeNullOrEmpty
    }

    It 'treats a missing state as due' {
        Test-AUModuleActionDue -State $null -Kind Install -Now $script:Now | Should -BeTrue
        Test-AUModuleActionDue -State $null -Kind Update -Now $script:Now | Should -BeTrue
    }
}

Describe 'Stage, check, place: New-AUStagingFolder, Install-AUStagedModule, Remove-AUOldModuleVersions' {
    BeforeAll {
        # A staged download: a folder named for the version that holds the module files.
        function New-TestStaged([string]$Version, [string]$ManifestVersion)
        {
            return Set-TestModuleFiles -Folder (Join-Path (New-TestFolder 'staged') $Version) -Version $Version -ManifestVersion $ManifestVersion
        }
        # A version already in a modules root.
        function New-TestInstalled([string]$Root, [string]$Version)
        {
            return Set-TestModuleFiles -Folder (Join-Path (Join-Path $Root $script:ModuleName) $Version) -Version $Version
        }
        function New-TestJunction([string]$Link, [string]$Target)
        {
            $Out = cmd /c mklink /J "$Link" "$Target" 2>&1
            if ($LASTEXITCODE -ne 0) { throw "mklink /J failed: $Out" }
        }
    }
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
        $script:Signature = New-TestSignature
        Mock Get-AuthenticodeSignature { $script:Signature }
        $script:Root = New-TestFolder 'modules'
    }

    It 'places a good staged version where the loader finds it' {
        $Staged = New-TestStaged '20.2.0'
        $r = Install-AUStagedModule -StagedFolder $Staged -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive
        $r.Installed | Should -BeTrue
        $r.Version | Should -Be ([version]'20.2.0')
        $Found = Find-AUInstalledModule -ModulesRoot $script:Root -Interface 20 -MinimumVersion ([version]'20.1.0') -Signer $script:Thumb -TrustedRoot $TestDrive
        $Found.Version | Should -Be ([version]'20.2.0')
        $Target = Join-Path (Join-Path $script:Root $script:ModuleName) '20.2.0'
        @(Get-ChildItem -LiteralPath $Target -Force | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('PowerStacks.Intune.AppUsage.psd1', 'PowerStacks.Intune.AppUsage.psm1')
        # Nothing is left beside it.
        @(Get-ChildItem -LiteralPath (Join-Path $script:Root $script:ModuleName) -Force).Count | Should -Be 1
    }

    It 'carries the note PowerShellGet leaves, and nothing else' {
        $Staged = New-TestStaged '20.2.0'
        [IO.File]::WriteAllText((Join-Path $Staged 'PSGetModuleInfo.xml'), '<Objs />')
        (Install-AUStagedModule -StagedFolder $Staged -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive).Installed | Should -BeTrue
        Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $script:Root $script:ModuleName) '20.2.0') 'PSGetModuleInfo.xml') | Should -BeTrue
    }

    It 'never places a version whose files fail the signature check: <Label> (Review Focus 2)' -ForEach @(
        @{ Label = 'not signed'; Status = 'NotSigned'; Thumbprint = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'; Stamp = $true }
        @{ Label = 'changed after signing'; Status = 'HashMismatch'; Thumbprint = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'; Stamp = $true }
        @{ Label = 'signed by someone else'; Status = 'Valid'; Thumbprint = '0000000000000000000000000000000000000000'; Stamp = $true }
        @{ Label = 'no time stamp'; Status = 'Valid'; Thumbprint = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'; Stamp = $false }
    ) {
        $script:Signature = New-TestSignature -Status $Status -Thumbprint $Thumbprint -TimeStamp $Stamp
        $Staged = New-TestStaged '20.2.0'
        $r = Install-AUStagedModule -StagedFolder $Staged -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive
        $r.Installed | Should -BeFalse
        $r.Reason | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $script:Root $script:ModuleName) | Should -BeFalse
    }

    It 'refuses a staged folder that holds <Label>' -ForEach @(
        @{ Label = 'an extra file'; Kind = 'File' }
        @{ Label = 'a subfolder'; Kind = 'Folder' }
    ) {
        $Staged = New-TestStaged '20.2.0'
        if ($Kind -eq 'File') { [IO.File]::WriteAllText((Join-Path $Staged 'extra.ps1'), 'Write-Output 1') } else { New-Item -ItemType Directory -Path (Join-Path $Staged 'sub') | Out-Null }
        (Install-AUStagedModule -StagedFolder $Staged -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive).Installed | Should -BeFalse
        Test-Path -LiteralPath (Join-Path (Join-Path $script:Root $script:ModuleName) '20.2.0') | Should -BeFalse
    }

    It 'refuses a staged folder whose name isn''t the manifest''s version, or isn''t a version' {
        $Staged = New-TestStaged '20.2.0' '20.3.0'
        (Install-AUStagedModule -StagedFolder $Staged -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive).Installed | Should -BeFalse
        $Odd = Set-TestModuleFiles -Folder (Join-Path (New-TestFolder 'staged') 'latest') -Version '20.2.0'
        (Install-AUStagedModule -StagedFolder $Odd -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive).Installed | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Root $script:ModuleName) | Should -BeFalse
    }

    It 'keeps a usable version that is already there, untouched (Review Focus 5)' {
        $There = New-TestInstalled $script:Root '20.2.0'
        $Old = [datetime]::new(2026, 1, 2, 3, 4, 5, [DateTimeKind]::Utc)
        foreach ($File in Get-ChildItem -LiteralPath $There) { $File.LastWriteTimeUtc = $Old }
        $r = Install-AUStagedModule -StagedFolder (New-TestStaged '20.2.0') -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive
        $r.Installed | Should -BeTrue
        foreach ($File in Get-ChildItem -LiteralPath $There) { $File.LastWriteTimeUtc | Should -Be $Old }
    }

    It 'replaces a version that is already there and can''t be used (Review Focus 5)' {
        $There = New-TestInstalled $script:Root '20.2.0'
        [IO.File]::WriteAllText((Join-Path $There 'planted.ps1'), 'Write-Output 1')
        $r = Install-AUStagedModule -StagedFolder (New-TestStaged '20.2.0') -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive
        $r.Installed | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $There 'planted.ps1') | Should -BeFalse
        (Find-AUInstalledModule -ModulesRoot $script:Root -Interface 20 -MinimumVersion ([version]'20.1.0') -Signer $script:Thumb -TrustedRoot $TestDrive).Version | Should -Be ([version]'20.2.0')
    }

    It 'writes nothing through a module folder that is a junction' {
        $Elsewhere = New-TestFolder 'elsewhere'
        New-TestJunction (Join-Path $script:Root $script:ModuleName) $Elsewhere
        $r = Install-AUStagedModule -StagedFolder (New-TestStaged '20.2.0') -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive
        $r.Installed | Should -BeFalse
        @(Get-ChildItem -LiteralPath $Elsewhere -Force).Count | Should -Be 0
    }

    It 'replaces a version folder that is a junction with a real folder, and leaves what the junction pointed at' {
        $Elsewhere = Set-TestModuleFiles -Folder (Join-Path (New-TestFolder 'elsewhere') '20.2.0') -Version '20.2.0'
        New-Item -ItemType Directory -Path (Join-Path $script:Root $script:ModuleName) | Out-Null
        $Link = Join-Path (Join-Path $script:Root $script:ModuleName) '20.2.0'
        New-TestJunction $Link $Elsewhere
        $r = Install-AUStagedModule -StagedFolder (New-TestStaged '20.2.0') -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive
        $r.Installed | Should -BeTrue
        ((Get-Item -LiteralPath $Link -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) | Should -Be 0
        @(Get-ChildItem -LiteralPath $Elsewhere -Force).Count | Should -Be 2
    }

    It 'refuses a modules root that isn''t under the trusted root' {
        $Outside = Join-Path ([IO.Path]::GetTempPath()) ("au-outside-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $Outside | Out-Null
        try
        {
            (Install-AUStagedModule -StagedFolder (New-TestStaged '20.2.0') -ModulesRoot $Outside -Signer $script:Thumb -TrustedRoot $TestDrive).Installed | Should -BeFalse
            @(Get-ChildItem -LiteralPath $Outside -Force).Count | Should -Be 0
        }
        finally { Remove-Item -LiteralPath $Outside -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'never throws, whatever it is given' {
        { $script:r = Install-AUStagedModule -StagedFolder $null -ModulesRoot $null -Signer $null -TrustedRoot $TestDrive } | Should -Not -Throw
        $script:r.Installed | Should -BeFalse
        { $script:r = Install-AUStagedModule -StagedFolder (Join-Path $TestDrive 'nope\20.2.0') -ModulesRoot $script:Root -Signer $script:Thumb -TrustedRoot $TestDrive } | Should -Not -Throw
        $script:r.Installed | Should -BeFalse
    }

    It 'removes older versions except the ones to keep, and nothing that isn''t a plain version folder' {
        foreach ($Version in @('20.1.0', '20.2.0', '20.3.0', '20.0.5')) { [void](New-TestInstalled $script:Root $Version) }
        $Base = Join-Path $script:Root $script:ModuleName
        New-Item -ItemType Directory -Path (Join-Path $Base 'notes') | Out-Null
        [void](New-TestInstalled $script:Root '20.0.7')
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $Base '20.0.7') 'sub') | Out-Null
        $Elsewhere = Set-TestModuleFiles -Folder (Join-Path (New-TestFolder 'elsewhere') '20.0.9') -Version '20.0.9'
        New-TestJunction (Join-Path $Base '20.0.9') $Elsewhere
        Remove-AUOldModuleVersions -ModulesRoot $script:Root -Keep @([version]'20.3.0', [version]'20.2.0') -TrustedRoot $TestDrive
        @(Get-ChildItem -LiteralPath $Base -Force | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('20.0.7', '20.0.9', '20.2.0', '20.3.0', 'notes')
        @(Get-ChildItem -LiteralPath $Elsewhere -Force).Count | Should -Be 2
    }

    It 'removes nothing when it is given nothing to keep, and never throws' {
        [void](New-TestInstalled $script:Root '20.1.0')
        { Remove-AUOldModuleVersions -ModulesRoot $script:Root -Keep @() -TrustedRoot $TestDrive } | Should -Not -Throw
        { Remove-AUOldModuleVersions -ModulesRoot (Join-Path $TestDrive 'nope') -Keep @([version]'20.1.0') -TrustedRoot $TestDrive } | Should -Not -Throw
        Test-Path -LiteralPath (Join-Path (Join-Path $script:Root $script:ModuleName) '20.1.0') | Should -BeTrue
    }

    It 'makes a new, empty staging folder under the trusted root' {
        $Trusted = New-TestFolder 'pf'
        $Staging = New-AUStagingFolder -TrustedRoot $Trusted
        $Staging | Should -Match ([regex]::Escape((Join-Path $Trusted 'PowerStacks\AppUsageModuleStaging')) + '\\[0-9a-f]{32}$')
        Test-AUModuleFolderTrusted -Path $Staging -Root $Trusted | Should -BeTrue
        @(Get-ChildItem -LiteralPath $Staging -Force).Count | Should -Be 0
    }

    It 'removes a staging folder an earlier run left, and keeps one a run still uses' {
        $Trusted = New-TestFolder 'pf'
        $Base = Join-Path $Trusted 'PowerStacks\AppUsageModuleStaging'
        $Old = Join-Path $Base 'old'
        New-Item -ItemType Directory -Path (Join-Path $Old 'PowerStacks.Intune.AppUsage\20.1.0') -Force | Out-Null
        $Hidden = Join-Path $Old 'PowerStacks.Intune.AppUsage\20.1.0\PSGetModuleInfo.xml'
        [IO.File]::WriteAllText($Hidden, '<Objs />')
        (Get-Item -LiteralPath $Hidden).Attributes = 'Hidden, ReadOnly'
        (Get-Item -LiteralPath $Old).CreationTimeUtc = [datetime]::UtcNow.AddHours(-2)
        $Fresh = Join-Path $Base 'fresh'
        New-Item -ItemType Directory -Path $Fresh | Out-Null
        $Staging = New-AUStagingFolder -TrustedRoot $Trusted
        Test-Path -LiteralPath $Old | Should -BeFalse
        Test-Path -LiteralPath $Fresh | Should -BeTrue
        Test-Path -LiteralPath $Staging | Should -BeTrue
    }

    It 'returns nothing when the staging place is a junction' {
        $Trusted = New-TestFolder 'pf'
        $Elsewhere = New-TestFolder 'elsewhere'
        New-TestJunction (Join-Path $Trusted 'PowerStacks') $Elsewhere
        New-AUStagingFolder -TrustedRoot $Trusted | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $Elsewhere -Force).Count | Should -Be 0
    }

    It 'removes a staging folder and all it holds, and nothing outside the staging place' {
        $Trusted = New-TestFolder 'pf'
        $Staging = New-AUStagingFolder -TrustedRoot $Trusted
        [void](Set-TestModuleFiles -Folder (Join-Path $Staging 'PowerStacks.Intune.AppUsage\20.1.0') -Version '20.1.0')
        $Elsewhere = New-TestFolder 'elsewhere'
        [IO.File]::WriteAllText((Join-Path $Elsewhere 'keep.txt'), 'keep')
        New-TestJunction (Join-Path $Staging 'link') $Elsewhere
        Remove-AUStagingFolder -Path $Staging -TrustedRoot $Trusted
        Test-Path -LiteralPath $Staging | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $Elsewhere 'keep.txt') | Should -BeTrue
        # A path that isn't in the staging place is left alone.
        Remove-AUStagingFolder -Path $Elsewhere -TrustedRoot $Trusted
        Test-Path -LiteralPath (Join-Path $Elsewhere 'keep.txt') | Should -BeTrue
    }
}

Describe 'A child PowerShell with a time limit: Invoke-AUChildPowerShell' {
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
    }

    It 'runs the command with the given environment and returns its exit code and output' {
        $r = Invoke-AUChildPowerShell -Command '[Console]::Out.WriteLine(''A='' + $env:AU_X); [Console]::Out.WriteLine(''second''); exit 3' -Environment @{ AU_X = 'value 1' } -Seconds 60
        $r.TimedOut | Should -BeFalse
        $r.ExitCode | Should -Be 3
        @($r.Output) | Should -Be @('A=value 1', 'second')
    }

    It 'runs a command of several lines' {
        $Command = "`$a = 2`r`n`$b = 3`r`nif (`$a -lt `$b)`r`n{`r`n    [Console]::Out.WriteLine('sum=' + (`$a + `$b))`r`n}`r`nexit 0"
        $r = Invoke-AUChildPowerShell -Command $Command -Seconds 60
        $r.ExitCode | Should -Be 0
        @($r.Output) | Should -Be @('sum=5')
    }

    It 'kills a child that runs past the limit, and comes back (Review Focus 1)' {
        $Marker = "au-test-$([guid]::NewGuid().ToString('N'))"
        $Watch = [Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-AUChildPowerShell -Command "`$marker = '$Marker'; [Threading.Thread]::Sleep(60000); exit 0" -Seconds 2
        $Watch.Stop()
        $r.TimedOut | Should -BeTrue
        $r.ExitCode | Should -Not -Be 0
        $Watch.Elapsed.TotalSeconds | Should -BeLessThan 15
        Start-Sleep -Milliseconds 500
        @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -like "*$Marker*" }).Count | Should -Be 0
    }

    It 'doesn''t block on a child that writes a lot to both streams' {
        $r = Invoke-AUChildPowerShell -Command '$t = ''x'' * 200000; [Console]::Out.WriteLine($t); [Console]::Error.WriteLine($t); [Console]::Out.WriteLine(''end''); exit 0' -Seconds 60
        $r.TimedOut | Should -BeFalse
        $r.ExitCode | Should -Be 0
        @($r.Output)[-1] | Should -BeExactly 'end'
    }

    It 'refuses a command with a double quotation mark, which would end the argument early' {
        $r = Invoke-AUChildPowerShell -Command '[Console]::Out.WriteLine("x"); exit 0' -Seconds 60
        $r.ExitCode | Should -Not -Be 0
        @($r.Output).Count | Should -Be 0
    }

    It 'never throws' {
        { $script:r = Invoke-AUChildPowerShell -Command $null -Seconds 5 } | Should -Not -Throw
        $script:r.ExitCode | Should -Not -Be 0
    }
}

Describe 'The PowerShell Gallery, through a local folder repository: Get-AUGalleryModule' {
    BeforeAll {
        # The Gallery commands need the NuGet provider. Without it the tests are skipped: installing
        # it is a download from Microsoft, which no test may make.
        $script:HasNuGet = $false
        try { $script:HasNuGet = @(Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' }).Count -gt 0 } catch { }
        $script:Repository = $null
        if ($script:HasNuGet)
        {
            $script:RepoFolder = New-TestFolder 'repo'
            foreach ($Version in @('20.1.0', '20.2.0', '21.0.0')) { [void](New-TestPackage -Folder $script:RepoFolder -Version $Version) }
            $script:Repository = 'AUTest' + [guid]::NewGuid().ToString('N').Substring(0, 12)
            Register-PSRepository -Name $script:Repository -SourceLocation $script:RepoFolder -InstallationPolicy Trusted
        }
        function Get-TestGallery([hashtable]$More = @{})
        {
            $Arguments = @{ StagingRoot = (New-TestFolder 'staging'); Interface = 20; MinimumVersion = [version]'20.1.0'; Repository = $script:Repository; Seconds = 120 }
            foreach ($Key in $More.Keys) { $Arguments[$Key] = $More[$Key] }
            $script:LastStaging = $Arguments.StagingRoot
            return Get-AUGalleryModule @Arguments
        }
    }
    AfterAll {
        if ($script:Repository) { Unregister-PSRepository -Name $script:Repository -ErrorAction SilentlyContinue }
    }
    BeforeEach {
        if (-not $script:HasNuGet) { Set-ItResult -Skipped -Because 'the NuGet provider (2.8.5.201 or later) is not on this machine' }
        $script:Lines = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
    }

    It 'has the limits the design gives: 180 seconds, NuGet provider 2.8.5.201' {
        $script:AUGalleryLimitSeconds | Should -Be 180
        $script:AUNuGetMinimum | Should -BeExactly '2.8.5.201'
    }

    It 'finds the newest version with the same first number, and stages its files' {
        $r = Get-TestGallery
        $r.Ok | Should -BeTrue -Because ($script:Lines -join ' | ')
        $r.Version | Should -Be ([version]'20.2.0')
        $r.StagedFolder | Should -BeExactly (Join-Path (Join-Path $script:LastStaging $script:ModuleName) '20.2.0')
        Test-Path -LiteralPath (Join-Path $r.StagedFolder "$($script:ModuleName).psd1") | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $r.StagedFolder "$($script:ModuleName).psm1") | Should -BeTrue
    }

    It 'stages a download the placing step accepts' {
        $r = Get-TestGallery
        Mock Get-AuthenticodeSignature { New-TestSignature }
        $Root = New-TestFolder 'modules'
        (Install-AUStagedModule -StagedFolder $r.StagedFolder -ModulesRoot $Root -Signer $script:Thumb -TrustedRoot $TestDrive).Installed | Should -BeTrue
    }

    It 'gets the exact version when one is asked for' {
        $r = Get-TestGallery @{ ExactVersion = [version]'20.1.0' }
        $r.Ok | Should -BeTrue -Because ($script:Lines -join ' | ')
        $r.Version | Should -Be ([version]'20.1.0')
        $r.StagedFolder | Should -BeExactly (Join-Path (Join-Path $script:LastStaging $script:ModuleName) '20.1.0')
    }

    It 'downloads nothing when the device already has the newest' {
        $r = Get-TestGallery @{ NewerThan = [version]'20.2.0' }
        $r.Ok | Should -BeTrue -Because ($script:Lines -join ' | ')
        $r.Version | Should -Be ([version]'20.2.0')
        $r.StagedFolder | Should -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath $script:LastStaging -Force).Count | Should -Be 0
    }

    It 'downloads the newer version when the device has an older one' {
        $r = Get-TestGallery @{ NewerThan = [version]'20.1.0' }
        $r.Ok | Should -BeTrue
        $r.StagedFolder | Should -Not -BeNullOrEmpty
    }

    It 'fails, with a reason, when <Label>' -ForEach @(
        @{ Label = 'the repository isn''t registered'; More = @{ Repository = 'AUNoSuchRepository' } }
        @{ Label = 'no version is in the accepted range'; More = @{ MinimumVersion = [version]'20.5.0' } }
        @{ Label = 'the exact version isn''t there'; More = @{ ExactVersion = [version]'20.1.7' } }
    ) {
        $r = Get-TestGallery $More
        $r.Ok | Should -BeFalse
        $r.Reason | Should -Not -BeNullOrEmpty
        $r.StagedFolder | Should -BeNullOrEmpty
    }

    It 'gives up at the time limit and says so' {
        $Real = $script:AUGalleryWorker
        try
        {
            $script:AUGalleryWorker = '[Threading.Thread]::Sleep(60000); exit 0'
            $Watch = [Diagnostics.Stopwatch]::StartNew()
            $r = Get-TestGallery @{ Seconds = 2 }
            $Watch.Stop()
        }
        finally { $script:AUGalleryWorker = $Real }
        $r.Ok | Should -BeFalse
        $r.Reason | Should -Match '2 seconds'
        $Watch.Elapsed.TotalSeconds | Should -BeLessThan 15
    }

    It 'refuses an answer that isn''t a version this script accepts' {
        $Real = $script:AUGalleryWorker
        try
        {
            $script:AUGalleryWorker = '[Console]::Out.WriteLine(''AUVERSION=21.0.0''); [Console]::Out.WriteLine(''AUSAVED=1''); exit 0'
            $r = Get-TestGallery
        }
        finally { $script:AUGalleryWorker = $Real }
        $r.Ok | Should -BeFalse
    }

    It 'keeps the worker free of double quotation marks, so it can be passed as one argument' {
        $script:AUGalleryWorker | Should -Not -Match '"'
        $script:AUGalleryWorker | Should -Match 'Tls12'
        $script:AUGalleryWorker | Should -Match 'Register-PSRepository -Default'
    }
}

Describe 'The customer-hosted file, through a listener on localhost: Get-AUHostedModule' {
    BeforeAll {
        # What the listener serves: a file of this folder by name, and a few special paths.
        $script:ServeDir = New-TestFolder 'serve'
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -FileName 'good.nupkg')
        [void](New-TestPackage -Folder $script:ServeDir -Version '21.0.0' -FileName 'v21.nupkg')
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.0.5' -FileName 'old.nupkg')
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -ManifestVersion '2.0' -FileName 'twopart.nupkg')
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -FileName 'nomanifest.nupkg' -Entries @{ 'PowerStacks.Intune.AppUsage.psd1' = $null })
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -FileName 'nocode.nupkg' -Entries @{ 'PowerStacks.Intune.AppUsage.psm1' = $null })
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -FileName 'badmanifest.nupkg' -Entries @{ 'PowerStacks.Intune.AppUsage.psd1' = 'this is { not a data file' })
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -FileName 'codemanifest.nupkg' -Entries @{ 'PowerStacks.Intune.AppUsage.psd1' = "@{ ModuleVersion = (Get-Date).Year.ToString() + '.2.0' }" })
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -FileName 'bigcode.nupkg' -Entries @{ 'PowerStacks.Intune.AppUsage.psm1' = ('#' * 300000) })
        [void](New-TestPackage -Folder $script:ServeDir -Version '20.2.0' -FileName 'nested.nupkg' -Entries @{ 'PowerStacks.Intune.AppUsage.psd1' = $null; 'sub/PowerStacks.Intune.AppUsage.psd1' = "@{ ModuleVersion = '20.2.0' }" })
        [IO.File]::WriteAllText((Join-Path $script:ServeDir 'notzip.nupkg'), 'This is text, not a package.')
        [IO.File]::WriteAllBytes((Join-Path $script:ServeDir 'large.nupkg'), (New-Object byte[] 300000))

        $Probe = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
        $Probe.Start(); $script:Port = $Probe.LocalEndpoint.Port; $Probe.Stop()
        $script:Shared = [hashtable]::Synchronized(@{ Hits = 0 })
        $script:Listener = New-Object Net.HttpListener
        $script:Listener.Prefixes.Add("http://localhost:$($script:Port)/")
        $script:Listener.Start()
        $script:Server = [powershell]::Create()
        [void]$script:Server.AddScript({
                param ($Listener, $ServeDir, $Shared)
                while ($Listener.IsListening)
                {
                    try { $Context = $Listener.GetContext() } catch { break }
                    try
                    {
                        $Shared.Hits++
                        $Name = $Context.Request.Url.AbsolutePath.Trim('/')
                        $Response = $Context.Response
                        $File = Join-Path $ServeDir $Name
                        if ($Name -eq 'slow') { Start-Sleep -Seconds 6; $Response.StatusCode = 200 }
                        elseif ($Name -eq 'stall')
                        {
                            # The head and a few bytes arrive, then nothing.
                            $Response.SendChunked = $true
                            $Response.OutputStream.Write((New-Object byte[] 16), 0, 16); $Response.OutputStream.Flush()
                            Start-Sleep -Seconds 6
                        }
                        elseif ($Name -eq 'chunked')
                        {
                            $Response.SendChunked = $true
                            $Block = New-Object byte[] 50000
                            for ($i = 0; $i -lt 6; $i++) { $Response.OutputStream.Write($Block, 0, $Block.Length) }
                        }
                        elseif ($Name -eq 'redirect') { $Response.StatusCode = 302; $Response.RedirectLocation = 'file:///C:/Windows/win.ini' }
                        elseif ($Name -eq 'hop') { $Response.StatusCode = 302; $Response.RedirectLocation = "http://localhost:$($Context.Request.Url.Port)/good.nupkg" }
                        elseif ([IO.File]::Exists($File))
                        {
                            $Bytes = [IO.File]::ReadAllBytes($File)
                            $Response.ContentLength64 = $Bytes.Length
                            $Response.OutputStream.Write($Bytes, 0, $Bytes.Length)
                        }
                        else { $Response.StatusCode = 404 }
                    }
                    catch { }
                    finally { try { $Context.Response.Close() } catch { } }
                }
            }).AddArgument($script:Listener).AddArgument($script:ServeDir).AddArgument($script:Shared)
        $script:ServerHandle = $script:Server.BeginInvoke()

        function Get-TestHosted([string]$Name, [hashtable]$More = @{}, [string]$Scheme = 'http')
        {
            $Arguments = @{ Url = "http://localhost:$($script:Port)/$Name`?sig=SECRET"; StagingRoot = (New-TestFolder 'staging'); Interface = 20; MinimumVersion = [version]'20.1.0'; AllowScheme = $Scheme }
            foreach ($Key in $More.Keys) { $Arguments[$Key] = $More[$Key] }
            $script:LastStaging = $Arguments.StagingRoot
            return Get-AUHostedModule @Arguments
        }
        # No line and no reason may name the address: its host, port, path, or query.
        function Assert-TestNoAddress([object]$Result, [string]$Name)
        {
            foreach ($Text in (@($script:Lines) + @([string]$Result.Reason)))
            {
                $Text | Should -Not -Match 'SECRET'
                $Text | Should -Not -Match 'sig='
                $Text | Should -Not -Match 'localhost'
                $Text | Should -Not -Match ([string]$script:Port)
                if ($Name) { $Text | Should -Not -Match ([regex]::Escape($Name)) }
            }
        }
    }
    AfterAll {
        try { $script:Listener.Stop(); $script:Listener.Close() } catch { }
        try { [void]$script:ServerHandle.AsyncWaitHandle.WaitOne(10000); $script:Server.Dispose() } catch { }
    }
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
    }

    It 'has the limits the design gives: 60 seconds, and the size limits' {
        $script:AUHostedLimitSeconds | Should -Be 60
        $script:AUHostedMaxBytes | Should -Be 20971520
        $script:AUModuleFileMaxBytes | Should -Be 10485760
    }

    It 'stages the two module files of a good package, in a folder named for the manifest''s version' {
        $r = Get-TestHosted 'good.nupkg'
        $r.Ok | Should -BeTrue -Because $r.Reason
        $r.Version | Should -Be ([version]'20.2.0')
        $r.StagedFolder | Should -BeExactly (Join-Path (Join-Path $script:LastStaging $script:ModuleName) '20.2.0')
        @(Get-ChildItem -LiteralPath $r.StagedFolder -Force | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('PowerStacks.Intune.AppUsage.psd1', 'PowerStacks.Intune.AppUsage.psm1')
        Assert-TestNoAddress $r 'good.nupkg'
    }

    It 'stages a download the placing step accepts' {
        $r = Get-TestHosted 'good.nupkg'
        Mock Get-AuthenticodeSignature { New-TestSignature }
        $Root = New-TestFolder 'modules'
        (Install-AUStagedModule -StagedFolder $r.StagedFolder -ModulesRoot $Root -Signer $script:Thumb -TrustedRoot $TestDrive).Installed | Should -BeTrue
    }

    It 'follows a redirect to an address of the same kind' {
        $r = Get-TestHosted 'hop'
        $r.Ok | Should -BeTrue -Because $r.Reason
        $r.Version | Should -Be ([version]'20.2.0')
    }

    It 'stages nothing when the device already has that version or a newer one: <Has>' -ForEach @(
        @{ Has = '20.2.0' }
        @{ Has = '20.3.0' }
    ) {
        $r = Get-TestHosted 'good.nupkg' @{ NewerThan = [version]$Has }
        $r.Ok | Should -BeTrue -Because $r.Reason
        $r.Version | Should -Be ([version]'20.2.0')
        $r.StagedFolder | Should -BeNullOrEmpty
    }

    It 'stages the file''s version when the device has an older one' {
        $r = Get-TestHosted 'good.nupkg' @{ NewerThan = [version]'20.1.0' }
        $r.Ok | Should -BeTrue
        $r.StagedFolder | Should -Not -BeNullOrEmpty
    }

    It 'refuses <Label>, with a reason that doesn''t name the address (Review Focus 3)' -ForEach @(
        @{ Label = 'a version with another first number'; Name = 'v21.nupkg'; More = @{} }
        @{ Label = 'a version below the one the script was built with'; Name = 'old.nupkg'; More = @{} }
        @{ Label = 'a manifest version that isn''t three numbers'; Name = 'twopart.nupkg'; More = @{} }
        @{ Label = 'a file that isn''t a package'; Name = 'notzip.nupkg'; More = @{} }
        @{ Label = 'a package without the manifest'; Name = 'nomanifest.nupkg'; More = @{} }
        @{ Label = 'a package without the code file'; Name = 'nocode.nupkg'; More = @{} }
        @{ Label = 'a manifest only in a subfolder of the package'; Name = 'nested.nupkg'; More = @{} }
        @{ Label = 'a manifest that isn''t a data file'; Name = 'badmanifest.nupkg'; More = @{} }
        @{ Label = 'a manifest that holds code'; Name = 'codemanifest.nupkg'; More = @{} }
        @{ Label = 'a file over the size limit'; Name = 'large.nupkg'; More = @{ MaxBytes = 100000 } }
        @{ Label = 'a response over the size limit that doesn''t say its size'; Name = 'chunked'; More = @{ MaxBytes = 100000 } }
        @{ Label = 'an address that isn''t there (404)'; Name = 'missing.nupkg'; More = @{} }
        @{ Label = 'a redirect to a file address'; Name = 'redirect'; More = @{} }
    ) {
        $r = Get-TestHosted $Name $More
        $r.Ok | Should -BeFalse
        $r.StagedFolder | Should -BeNullOrEmpty
        $r.Reason | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $script:LastStaging $script:ModuleName) | Should -BeFalse
        Assert-TestNoAddress $r $Name
    }

    It 'refuses a package whose code file unpacks over the file limit' {
        $Real = $script:AUModuleFileMaxBytes
        try
        {
            $script:AUModuleFileMaxBytes = 100000
            $r = Get-TestHosted 'bigcode.nupkg'
        }
        finally { $script:AUModuleFileMaxBytes = $Real }
        $r.Ok | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:LastStaging $script:ModuleName) | Should -BeFalse
    }

    It 'gives up at the time limit when the server <Label>' -ForEach @(
        @{ Label = 'doesn''t answer'; Name = 'slow' }
        @{ Label = 'starts to answer and stops'; Name = 'stall' }
    ) {
        $Watch = [Diagnostics.Stopwatch]::StartNew()
        $r = Get-TestHosted $Name @{ Seconds = 2 }
        $Watch.Stop()
        $r.Ok | Should -BeFalse
        $Watch.Elapsed.TotalSeconds | Should -BeLessThan 5.5
        $r.Reason | Should -Match '2 seconds'
        Assert-TestNoAddress $r $Name
    }

    It 'makes no request at all for an address that isn''t HTTPS' {
        $Before = $script:Shared.Hits
        $r = Get-TestHosted 'good.nupkg' @{} 'https'
        $r.Ok | Should -BeFalse
        $r.Reason | Should -Match 'HTTPS'
        $script:Shared.Hits | Should -Be $Before
        Assert-TestNoAddress $r 'good.nupkg'
    }

    It 'never throws, whatever it is given: <Label>' -ForEach @(
        @{ Label = 'no address'; Url = $null }
        @{ Label = 'text that is no address'; Url = 'not a url sig=SECRET' }
        @{ Label = 'a file path'; Url = 'C:\Windows\win.ini' }
    ) {
        { $script:r = Get-AUHostedModule -Url $Url -StagingRoot (New-TestFolder 'staging') -Interface 20 -MinimumVersion ([version]'20.1.0') } | Should -Not -Throw
        $script:r.Ok | Should -BeFalse
        [string]$script:r.Reason | Should -Not -Match 'SECRET'
    }

    It 'works in a new PowerShell process, where nothing has loaded the zip types yet' {
        $Staging = New-TestFolder 'staging'
        $Child = Join-Path (New-TestFolder 'child') 'child.ps1'
        [IO.File]::WriteAllText($Child, @'
param ([string]$ImportPath, [string]$Url, [string]$Staging)
function Write-CMTraceLog { param ([string]$Message, [string]$Path, [string]$Component, [int]$Type = 1) }
. $ImportPath
$LoaderMatch = [regex]::Match($AUScriptText, '(?ms)^#region APPUSAGELOADER\r?\n(.*?)^#endregion APPUSAGELOADER')
. ([scriptblock]::Create($LoaderMatch.Groups[1].Value))
$r = Get-AUHostedModule -Url $Url -StagingRoot $Staging -Interface 20 -MinimumVersion ([version]'20.1.0') -AllowScheme http
"OK=$($r.Ok) VERSION=$($r.Version) REASON=$($r.Reason)"
'@)
        $Out = & (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Child -ImportPath "$PSScriptRoot\_Import.ps1" -Url "http://localhost:$($script:Port)/good.nupkg" -Staging $Staging 2>&1
        ($Out | Out-String).Trim() | Should -BeExactly 'OK=True VERSION=20.2.0 REASON='
    }

    It 'leaves the downloaded package file out of what it stages' {
        $r = Get-TestHosted 'good.nupkg'
        @(Get-ChildItem -LiteralPath $script:LastStaging -Force | ForEach-Object { $_.Name }) | Should -Be @($script:ModuleName)
    }
}
