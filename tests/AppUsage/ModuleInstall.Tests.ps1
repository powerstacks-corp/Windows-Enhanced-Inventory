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
