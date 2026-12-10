# The modular script's loader (D56): finding a module version on the device, checking its signature,
# and loading it. Module folders are made under TestDrive, signatures come from a stand-in for
# Get-AuthenticodeSignature, and the trusted root is TestDrive, so nothing touches Program Files or
# any certificate store.
BeforeAll {
    . "$PSScriptRoot\_Import.ps1"
    function Write-CMTraceLog { param ([string]$Message, [string]$Path, [string]$Component, [int]$Type = 1) }
    $LoaderMatch = [regex]::Match($AUScriptText, '(?ms)^#region APPUSAGELOADER\r?\n(.*?)^#endregion APPUSAGELOADER')
    if (-not $LoaderMatch.Success) { throw 'The APPUSAGELOADER region was not found.' }
    . ([scriptblock]::Create($LoaderMatch.Groups[1].Value))

    $script:Thumb = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'
    $script:Eku = '1.3.6.1.4.1.311.97.990309390.766961637.194916062.941502583'
    $script:ModuleName = 'PowerStacks.Intune.AppUsage'

    # A signature as Get-AuthenticodeSignature returns it, as far as the loader reads it.
    function New-TestSignature([string]$Status = 'Valid', [string]$Thumbprint = $script:Thumb, [string[]]$Ekus = @('1.3.6.1.5.5.7.3.3'), [bool]$TimeStamp = $true)
    {
        $Oids = New-Object Security.Cryptography.OidCollection
        foreach ($Eku in $Ekus) { [void]$Oids.Add((New-Object Security.Cryptography.Oid $Eku)) }
        $Extension = New-Object Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension($Oids, $false)
        $Stamp = $null
        if ($TimeStamp) { $Stamp = [pscustomobject]@{ Thumbprint = 'TIMESTAMP' } }
        return [pscustomobject]@{ Status = $Status; SignerCertificate = [pscustomobject]@{ Thumbprint = $Thumbprint; Extensions = @($Extension) }; TimeStamperCertificate = $Stamp }
    }

    # A fresh modules root under TestDrive.
    function New-TestModulesRoot
    {
        $Root = Join-Path $TestDrive ("modules-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $Root | Out-Null
        return $Root
    }

    # A module version folder. ManifestExtra: text added inside the manifest. Body: the .psm1 text.
    function New-TestModuleVersion([string]$Root, [string]$Version, [string]$ManifestExtra = '', [string]$Body, [string]$ManifestVersion, [string]$RootModule = 'PowerStacks.Intune.AppUsage.psm1', [int]$Interface = 20)
    {
        $Folder = Join-Path (Join-Path $Root $script:ModuleName) $Version
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        if (-not $ManifestVersion) { $ManifestVersion = $Version }
        if (-not $Body) { $Body = "function Initialize-AUModule { param ([scriptblock]`$Log) [pscustomobject]@{ Version = '$Version'; Interface = $Interface } }`r`nExport-ModuleMember -Function Initialize-AUModule" }
        [IO.File]::WriteAllText((Join-Path $Folder "$($script:ModuleName).psd1"), "@{ RootModule = '$RootModule'; ModuleVersion = '$ManifestVersion'; GUID = 'd82a37b6-2b95-44a5-a31b-7e606f971b79'; FunctionsToExport = @('Initialize-AUModule'); $ManifestExtra }")
        [IO.File]::WriteAllText((Join-Path $Folder "$($script:ModuleName).psm1"), $Body)
        return $Folder
    }

    function Find-TestModule([string]$Root, [string]$Signer = $script:Thumb, [string]$Minimum = '20.1.0')
    {
        return Find-AUInstalledModule -ModulesRoot $Root -Interface 20 -MinimumVersion ([version]$Minimum) -Signer $Signer -TrustedRoot $TestDrive
    }
}

Describe 'Test-AUModuleSignature' {
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
        $script:Signature = New-TestSignature
        Mock Get-AuthenticodeSignature { $script:Signature }
        $script:Root = New-TestModulesRoot
    }

    It 'accepts a folder whose two files are signed by the thumbprint signer' {
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Test-AUModuleSignature -Folder $Folder -Signer $script:Thumb | Should -BeTrue
        Should -Invoke Get-AuthenticodeSignature -Times 2 -Exactly
        $script:Lines.Count | Should -Be 0
    }

    It 'accepts a thumbprint signer whatever its letter case' {
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Test-AUModuleSignature -Folder $Folder -Signer $script:Thumb.ToLowerInvariant() | Should -BeTrue
    }

    It 'accepts a folder signed by a certificate that carries the Artifact Signing profile ID' {
        $script:Signature = New-TestSignature -Thumbprint ('F' * 40) -Ekus @('1.3.6.1.5.5.7.3.3', '1.3.6.1.4.1.311.97.1.0', $script:Eku)
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Test-AUModuleSignature -Folder $Folder -Signer $script:Eku | Should -BeTrue
    }

    It 'accepts the note PowerShellGet leaves in a folder it installed' {
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        [IO.File]::WriteAllText((Join-Path $Folder 'PSGetModuleInfo.xml'), '<Objs />')
        Test-AUModuleSignature -Folder $Folder -Signer $script:Thumb | Should -BeTrue
    }

    It 'refuses a folder with <Case> (Review Focus 1)' -ForEach @(
        @{ Case = 'a third file'; Extra = { param ($Folder) [IO.File]::WriteAllText((Join-Path $Folder 'extra.ps1'), "'planted'") } }
        @{ Case = 'a planted DLL'; Extra = { param ($Folder) [IO.File]::WriteAllBytes((Join-Path $Folder 'helper.dll'), [byte[]](1, 2, 3)) } }
        @{ Case = 'a subfolder'; Extra = { param ($Folder) New-Item -ItemType Directory -Path (Join-Path $Folder 'en-US') | Out-Null } }
        @{ Case = 'no .psm1'; Extra = { param ($Folder) Remove-Item -LiteralPath (Join-Path $Folder 'PowerStacks.Intune.AppUsage.psm1') } }
    ) {
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        & $Extra $Folder
        Test-AUModuleSignature -Folder $Folder -Signer $script:Thumb | Should -BeFalse
        $script:Lines.Count | Should -Be 1
        $script:Lines[0] | Should -Match "^App Usage: module version 20\.1\.0 isn't used: "
    }

    It 'refuses a manifest that <Case> (Review Focus 1)' -ForEach @(
        @{ Case = 'has ScriptsToProcess'; Extra = "ScriptsToProcess = @('run.ps1')" }
        @{ Case = 'has NestedModules'; Extra = "NestedModules = @('other.psm1')" }
        @{ Case = 'has RequiredAssemblies'; Extra = "RequiredAssemblies = @('helper.dll')" }
        @{ Case = 'has RequiredModules'; Extra = "RequiredModules = @('Other')" }
        @{ Case = 'has TypesToProcess'; Extra = "TypesToProcess = @('t.ps1xml')" }
        @{ Case = 'has FormatsToProcess'; Extra = "FormatsToProcess = @('f.ps1xml')" }
    ) {
        $Folder = New-TestModuleVersion $script:Root '20.1.0' -ManifestExtra $Extra
        Test-AUModuleSignature -Folder $Folder -Signer $script:Thumb | Should -BeFalse
    }

    It 'refuses a manifest that names another root module, or another version than its folder' {
        Test-AUModuleSignature -Folder (New-TestModuleVersion $script:Root '20.1.0' -RootModule 'Other.psm1') -Signer $script:Thumb | Should -BeFalse
        Test-AUModuleSignature -Folder (New-TestModuleVersion $script:Root '20.2.0' -ManifestVersion '20.1.0') -Signer $script:Thumb | Should -BeFalse
    }

    It 'refuses a signature that is <Case>' -ForEach @(
        @{ Case = 'missing'; Make = { New-TestSignature -Status 'NotSigned' } }
        @{ Case = 'broken by a changed file'; Make = { New-TestSignature -Status 'HashMismatch' } }
        @{ Case = 'not trusted on this device'; Make = { New-TestSignature -Status 'UnknownError' } }
        @{ Case = 'from another thumbprint'; Make = { New-TestSignature -Thumbprint ('C' * 40) } }
        @{ Case = 'without a time stamp'; Make = { New-TestSignature -TimeStamp $false } }
    ) {
        $script:Signature = & $Make
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Test-AUModuleSignature -Folder $Folder -Signer $script:Thumb | Should -BeFalse
        $script:Lines.Count | Should -Be 1
    }

    It 'refuses an Artifact Signing certificate of another profile' {
        $script:Signature = New-TestSignature -Ekus @('1.3.6.1.5.5.7.3.3', '1.3.6.1.4.1.311.97.1.0', '1.3.6.1.4.1.311.97.1.2.3.4')
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Test-AUModuleSignature -Folder $Folder -Signer $script:Eku | Should -BeFalse
    }

    It 'refuses everything when no signer is set, without reading a signature' {
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Test-AUModuleSignature -Folder $Folder -Signer '' | Should -BeFalse
        Should -Invoke Get-AuthenticodeSignature -Times 0 -Exactly
    }

    It 'answers $false, and doesn''t throw, when the signature can''t be read' {
        Mock Get-AuthenticodeSignature { throw 'the file is locked' }
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        { $script:Answer = Test-AUModuleSignature -Folder $Folder -Signer $script:Thumb } | Should -Not -Throw
        $script:Answer | Should -BeFalse
    }
}

Describe 'Find-AUInstalledModule' {
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
        $script:Bad = @()
        # Valid for every version folder except those named in $script:Bad.
        Mock Get-AuthenticodeSignature {
            $Version = Split-Path -Leaf (Split-Path -Parent $LiteralPath)
            if ($script:Bad -contains $Version) { New-TestSignature -Status 'HashMismatch' } else { New-TestSignature }
        }
        $script:Root = New-TestModulesRoot
    }

    It 'picks the highest valid version' {
        [void](New-TestModuleVersion $script:Root '20.1.0')
        [void](New-TestModuleVersion $script:Root '20.2.0')
        [void](New-TestModuleVersion $script:Root '20.10.0')
        $Found = Find-TestModule $script:Root
        $Found.Version | Should -Be ([version]'20.10.0')
        $Found.ManifestPath | Should -BeExactly (Join-Path $script:Root 'PowerStacks.Intune.AppUsage\20.10.0\PowerStacks.Intune.AppUsage.psd1')
        $Found.Reason | Should -BeExactly ''
    }

    It 'falls back when the highest version fails the signature check, and logs why (Review Focus 2)' {
        [void](New-TestModuleVersion $script:Root '20.1.0')
        [void](New-TestModuleVersion $script:Root '20.2.0')
        $script:Bad = @('20.2.0')
        $Found = Find-TestModule $script:Root
        $Found.Version | Should -Be ([version]'20.1.0')
        @($script:Lines | Where-Object { $_ -match "module version 20\.2\.0 isn't used: the signature of .* is HashMismatch" }).Count | Should -Be 1
    }

    It 'gives <Reason> when <Case>' -ForEach @(
        @{ Reason = 'NotInstalled'; Case = 'no module folder is there'; Versions = @(); Bad = @() }
        @{ Reason = 'VersionUnsupported'; Case = 'only other interface numbers are there'; Versions = @('19.9.0', '21.0.0'); Bad = @() }
        @{ Reason = 'VersionUnsupported'; Case = 'only a version below the minimum is there'; Versions = @('20.0.5'); Bad = @() }
        @{ Reason = 'SignatureInvalid'; Case = 'the only version in range fails the check'; Versions = @('20.1.0'); Bad = @('20.1.0') }
        @{ Reason = 'SignatureInvalid'; Case = 'every version in range fails the check'; Versions = @('19.0.0', '20.1.0', '20.3.0'); Bad = @('20.1.0', '20.3.0') }
    ) {
        foreach ($Version in $Versions) { [void](New-TestModuleVersion $script:Root $Version) }
        $script:Bad = $Bad
        $Found = Find-TestModule $script:Root
        $Found.ManifestPath | Should -BeNullOrEmpty
        $Found.Reason | Should -BeExactly $Reason
    }

    It 'gives NotInstalled when the module folder holds no version folder, or names that aren''t versions' {
        New-Item -ItemType Directory -Path (Join-Path $script:Root 'PowerStacks.Intune.AppUsage\latest') -Force | Out-Null
        (Find-TestModule $script:Root).Reason | Should -BeExactly 'NotInstalled'
    }

    It 'refuses a version folder that is a junction (Review Focus 5)' {
        [void](New-TestModuleVersion $script:Root '20.1.0')
        $Elsewhere = New-TestModuleVersion (New-TestModulesRoot) '20.2.0'
        $Link = Join-Path $script:Root 'PowerStacks.Intune.AppUsage\20.2.0'
        $Out = cmd /c mklink /J "$Link" "$Elsewhere" 2>&1
        if ($LASTEXITCODE -ne 0) { throw "mklink /J failed: $Out" }
        try
        {
            $Found = Find-TestModule $script:Root
            $Found.Version | Should -Be ([version]'20.1.0')
            @($script:Lines | Where-Object { $_ -match "module version 20\.2\.0 isn't used: its folder isn't a real folder" }).Count | Should -Be 1
        }
        finally { [IO.Directory]::Delete($Link) }
    }

    It 'refuses a module folder that is a junction (Review Focus 5)' {
        $Elsewhere = New-TestModulesRoot
        [void](New-TestModuleVersion $Elsewhere '20.1.0')
        $Link = Join-Path $script:Root 'PowerStacks.Intune.AppUsage'
        $Out = cmd /c mklink /J "$Link" (Join-Path $Elsewhere 'PowerStacks.Intune.AppUsage') 2>&1
        if ($LASTEXITCODE -ne 0) { throw "mklink /J failed: $Out" }
        try { (Find-TestModule $script:Root).Reason | Should -BeExactly 'NotInstalled' }
        finally { [IO.Directory]::Delete($Link) }
    }

    It 'refuses a modules root that isn''t under Program Files, which is the default (Review Focus 5)' {
        [void](New-TestModuleVersion $script:Root '20.1.0')
        $Found = Find-AUInstalledModule -ModulesRoot $script:Root -Interface 20 -MinimumVersion ([version]'20.1.0') -Signer $script:Thumb
        $Found.ManifestPath | Should -BeNullOrEmpty
        $Found.Reason | Should -BeExactly 'NotInstalled'
        Should -Invoke Get-AuthenticodeSignature -Times 0 -Exactly
    }

    It 'looks in the all-users modules folder under Program Files' {
        Get-AUModulesRoot | Should -BeExactly (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'WindowsPowerShell\Modules')
    }
}

Describe 'Import-AUModule and Initialize-AUEngine' {
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[string]'
        Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
        $script:Root = New-TestModulesRoot
    }
    AfterEach { Remove-Module -Name PowerStacks.Intune.AppUsage -Force -ErrorAction SilentlyContinue }

    It 'loads a module by its manifest path and says which version it loaded' {
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Import-AUModule -ManifestPath (Join-Path $Folder 'PowerStacks.Intune.AppUsage.psd1') -Log { } | Should -BeTrue
        (Get-Module PowerStacks.Intune.AppUsage).Version | Should -Be ([version]'20.1.0')
        $script:Lines | Should -Contain 'App Usage: loaded the App Usage module, version 20.1.0.'
    }

    It 'still loads when writing the log line about it fails' {
        Mock Write-CMTraceLog { throw 'the log is locked' }
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Import-AUModule -ManifestPath (Join-Path $Folder 'PowerStacks.Intune.AppUsage.psd1') -Log { } | Should -BeTrue
        (Get-Module PowerStacks.Intune.AppUsage).Version | Should -Be ([version]'20.1.0')
    }

    It 'answers $false, unloads it, and doesn''t throw when <Case>' -ForEach @(
        @{ Case = 'the module throws while it loads'; Body = "throw 'broken module'"; Interface = 20 }
        @{ Case = 'the module answers with another interface number'; Body = ''; Interface = 21 }
        @{ Case = 'the module has no Initialize-AUModule'; Body = "function Other { }`r`nExport-ModuleMember -Function Other"; Interface = 20 }
    ) {
        $Folder = New-TestModuleVersion $script:Root '20.1.0' -Body $Body -Interface $Interface
        { $script:Answer = Import-AUModule -ManifestPath (Join-Path $Folder 'PowerStacks.Intune.AppUsage.psd1') -Log { } } | Should -Not -Throw
        $script:Answer | Should -BeFalse
        Get-Module PowerStacks.Intune.AppUsage | Should -BeNullOrEmpty
        @($script:Lines | Where-Object { $_ -match "^App Usage: the App Usage module didn't load: " }).Count | Should -Be 1
    }

    It 'Initialize-AUEngine is ready when a checked module loads' {
        $Folder = New-TestModuleVersion $script:Root '20.1.0'
        Mock Find-AUInstalledModule { [pscustomobject]@{ ManifestPath = (Join-Path $Folder 'PowerStacks.Intune.AppUsage.psd1'); Version = [version]'20.1.0'; Reason = '' } }
        $Engine = Initialize-AUEngine -Signer $script:Thumb
        $Engine.Ready | Should -BeTrue
        @($Engine.Tokens).Count | Should -Be 0
        Should -Invoke Find-AUInstalledModule -Times 1 -Exactly -ParameterFilter { $Interface -eq 20 -and $MinimumVersion -eq [version]'20.1.0' -and $Signer -eq $script:Thumb -and $ModulesRoot -eq (Get-AUModulesRoot) }
    }

    It 'Initialize-AUEngine gives ModuleUnavailable:<Reason> when no module can be used' -ForEach @(
        @{ Reason = 'NotInstalled' }
        @{ Reason = 'VersionUnsupported' }
        @{ Reason = 'SignatureInvalid' }
    ) {
        Mock Find-AUInstalledModule { [pscustomobject]@{ ManifestPath = $null; Version = $null; Reason = $Reason } }
        $Engine = Initialize-AUEngine -Signer $script:Thumb
        $Engine.Ready | Should -BeFalse
        @($Engine.Tokens) | Should -Be @("ModuleUnavailable:$Reason")
        Test-AUStatusToken $Engine.Tokens[0] | Should -BeTrue
    }

    It 'Initialize-AUEngine gives ModuleUnavailable:LoadFailed when the import fails, and never throws' {
        $Folder = New-TestModuleVersion $script:Root '20.1.0' -Body "throw 'broken module'"
        Mock Find-AUInstalledModule { [pscustomobject]@{ ManifestPath = (Join-Path $Folder 'PowerStacks.Intune.AppUsage.psd1'); Version = [version]'20.1.0'; Reason = '' } }
        { $script:Engine = Initialize-AUEngine -Signer $script:Thumb } | Should -Not -Throw
        $script:Engine.Ready | Should -BeFalse
        @($script:Engine.Tokens) | Should -Be @('ModuleUnavailable:LoadFailed')
        Mock Find-AUInstalledModule { throw 'unexpected' }
        { $script:Engine = Initialize-AUEngine -Signer $script:Thumb } | Should -Not -Throw
        @($script:Engine.Tokens) | Should -Be @('ModuleUnavailable:LoadFailed')
    }
}
