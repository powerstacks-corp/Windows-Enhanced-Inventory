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
