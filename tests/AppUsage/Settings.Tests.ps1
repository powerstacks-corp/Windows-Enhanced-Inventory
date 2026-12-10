# The App Usage settings check (D56): a wrong setting is logged with a clear error, its safe default
# is used, a ConfigInvalid:<setting> status value is added, and nothing is thrown.
BeforeAll {
    . "$PSScriptRoot\_Import.ps1"
    function Write-CMTraceLog { param ([string]$Message, [string]$Path, [string]$Component, [int]$Type = 1) }
    $script:Thumbprint = 'ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12'
    $script:Eku = '1.3.6.1.4.1.311.97.990309390.766961637.194916062.941502583'

    # Good values for every setting, with the given ones changed. A value of '<absent>' removes the name.
    function New-TestSettings([hashtable]$Changes = @{})
    {
        $All = @{ CollectAppMetering = $true; MinFocusSecondsForUse = 1; AppUsageCustomerMappingsPath = 'C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json'; AppUsageModuleSigner = $script:Thumbprint }
        foreach ($Key in $Changes.Keys)
        {
            if ($Changes[$Key] -is [string] -and $Changes[$Key] -ceq '<absent>') { $All.Remove($Key) } else { $All[$Key] = $Changes[$Key] }
        }
        return $All
    }
    $script:AllNames = @('CollectAppMetering', 'MinFocusSecondsForUse', 'AppUsageCustomerMappingsPath', 'AppUsageModuleSigner')
}

Describe 'Test-AUSettings' {
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[object]'
        Mock Write-CMTraceLog { $script:Lines.Add([pscustomobject]@{ Message = [string]$Message; Type = $Type }) }
    }

    It 'accepts good settings: no status value and no log line' {
        $r = Test-AUSettings -Settings (New-TestSettings) -Names $script:AllNames
        @($r.Tokens).Count | Should -Be 0
        $script:Lines.Count | Should -Be 0
        $r.Values.CollectAppMetering | Should -BeTrue
        $r.Values.MinFocusSecondsForUse | Should -Be 1
        $r.Values.AppUsageCustomerMappingsPath | Should -BeExactly 'C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json'
        $r.Values.AppUsageModuleSigner | Should -BeExactly 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12'
    }

    It 'treats $CollectAppMetering given as <Label> as $false, with one error line and ConfigInvalid (Review Focus 4)' -ForEach @(
        @{ Label = 'the text False'; Value = 'False'; Expect = 'text in quotation marks' }
        @{ Label = 'the text true'; Value = 'true'; Expect = 'text in quotation marks' }
        @{ Label = 'the text yes'; Value = 'yes'; Expect = 'text in quotation marks' }
        @{ Label = 'the number 1'; Value = 1; Expect = 'a number' }
        @{ Label = 'the number 0'; Value = 0; Expect = 'a number' }
        @{ Label = 'nothing'; Value = $null; Expect = 'empty' }
        @{ Label = 'a list'; Value = @($true); Expect = 'a value of another kind' }
    ) {
        $r = Test-AUSettings -Settings (New-TestSettings @{ CollectAppMetering = $Value }) -Names $script:AllNames
        $r.Values.CollectAppMetering | Should -BeExactly $false
        @($r.Tokens) | Should -Be @('ConfigInvalid:CollectAppMetering')
        $script:Lines.Count | Should -Be 1
        $script:Lines[0].Type | Should -Be 3
        $script:Lines[0].Message | Should -Match ([regex]::Escape("the setting `$CollectAppMetering must be `$true or `$false, but it's $Expect."))
        $script:Lines[0].Message | Should -Match ([regex]::Escape('so the script treated it as $false. To fix it, '))
    }

    It 'writes the exact line for text in quotation marks' {
        [void](Test-AUSettings -Settings (New-TestSettings @{ CollectAppMetering = 'False' }) -Names $script:AllNames)
        $script:Lines[0].Message | Should -BeExactly 'App Usage: the setting $CollectAppMetering must be $true or $false, but it''s text in quotation marks. Text always counts as on, so the script treated it as $false. To fix it, remove the quotation marks.'
    }

    It 'says a deleted line is missing' {
        $r = Test-AUSettings -Settings (New-TestSettings @{ CollectAppMetering = '<absent>' }) -Names $script:AllNames
        $r.Values.CollectAppMetering | Should -BeExactly $false
        @($r.Tokens) | Should -Be @('ConfigInvalid:CollectAppMetering')
        $script:Lines[0].Message | Should -BeExactly 'App Usage: the setting $CollectAppMetering is missing, so the script used $false. To fix it, restore the line from the original script.'
    }

    It 'checks nothing else while App Usage is off: with $CollectAppMetering $false, other wrong settings are not reported' {
        $r = Test-AUSettings -Settings (New-TestSettings @{ CollectAppMetering = $false; MinFocusSecondsForUse = 'abc'; AppUsageModuleSigner = '' }) -Names $script:AllNames
        $r.Values.CollectAppMetering | Should -BeExactly $false
        @($r.Tokens).Count | Should -Be 0
        $script:Lines.Count | Should -Be 0
    }

    It 'uses <Used> for $MinFocusSecondsForUse given as <Label>' -ForEach @(
        @{ Label = '5'; Value = 5; Used = 5; Wrong = $false }
        @{ Label = 'the whole number 3.0'; Value = [double]3; Used = 3; Wrong = $false }
        @{ Label = '0'; Value = 0; Used = 1; Wrong = $true }
        @{ Label = '-2'; Value = -2; Used = 1; Wrong = $true }
        @{ Label = '2.5'; Value = 2.5; Used = 1; Wrong = $true }
        @{ Label = 'the text abc'; Value = 'abc'; Used = 1; Wrong = $true }
        @{ Label = 'the text 5'; Value = '5'; Used = 1; Wrong = $true }
        @{ Label = 'nothing'; Value = $null; Used = 1; Wrong = $true }
        @{ Label = 'a deleted line'; Value = '<absent>'; Used = 1; Wrong = $true }
    ) {
        $r = Test-AUSettings -Settings (New-TestSettings @{ MinFocusSecondsForUse = $Value }) -Names $script:AllNames
        $r.Values.MinFocusSecondsForUse | Should -Be $Used
        $r.Values.CollectAppMetering | Should -BeTrue
        if ($Wrong)
        {
            @($r.Tokens) | Should -Be @('ConfigInvalid:MinFocusSecondsForUse')
            $script:Lines.Count | Should -Be 1
            $script:Lines[0].Type | Should -Be 3
            $script:Lines[0].Message | Should -Match '^App Usage: the setting \$MinFocusSecondsForUse '
        }
        else
        {
            @($r.Tokens).Count | Should -Be 0
            $script:Lines.Count | Should -Be 0
        }
    }

    It 'accepts a blank customer mappings path, and refuses one that isn''t text' {
        $r = Test-AUSettings -Settings (New-TestSettings @{ AppUsageCustomerMappingsPath = '' }) -Names $script:AllNames
        @($r.Tokens).Count | Should -Be 0
        $r.Values.AppUsageCustomerMappingsPath | Should -BeExactly ''
        $r = Test-AUSettings -Settings (New-TestSettings @{ AppUsageCustomerMappingsPath = 424242 }) -Names $script:AllNames
        @($r.Tokens) | Should -Be @('ConfigInvalid:AppUsageCustomerMappingsPath')
        $r.Values.AppUsageCustomerMappingsPath | Should -BeExactly ''
    }

    It 'takes the signer <Label>' -ForEach @(
        @{ Label = 'as a thumbprint, in uppercase'; Value = 'ab12cd34ef56ab12cd34ef56ab12cd34ef56ab12'; Used = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12' }
        @{ Label = 'as a thumbprint with spaces'; Value = 'ab12 cd34 ef56 ab12 cd34 ef56 ab12 cd34 ef56 ab12'; Used = 'AB12CD34EF56AB12CD34EF56AB12CD34EF56AB12' }
        @{ Label = 'as an Artifact Signing profile ID'; Value = '1.3.6.1.4.1.311.97.990309390.766961637.194916062.941502583'; Used = '1.3.6.1.4.1.311.97.990309390.766961637.194916062.941502583' }
    ) {
        $r = Test-AUSettings -Settings (New-TestSettings @{ AppUsageModuleSigner = $Value }) -Names $script:AllNames
        @($r.Tokens).Count | Should -Be 0
        $r.Values.AppUsageModuleSigner | Should -BeExactly $Used
    }

    It 'refuses the signer given as <Label>' -ForEach @(
        @{ Label = 'the build placeholder'; Value = '<stamped by the build>' }
        @{ Label = 'a blank value'; Value = '' }
        @{ Label = 'nothing'; Value = $null }
        @{ Label = '39 characters'; Value = 'ab12cd34ef56ab12cd34ef56ab12cd34ef56ab1' }
        @{ Label = 'a thumbprint with a letter outside A to F'; Value = 'zz12cd34ef56ab12cd34ef56ab12cd34ef56ab12' }
        @{ Label = 'the code signing EKU'; Value = '1.3.6.1.5.5.7.3.3' }
        @{ Label = 'the bare Artifact Signing prefix'; Value = '1.3.6.1.4.1.311.97.' }
        @{ Label = 'the ID every Artifact Signing public certificate carries'; Value = '1.3.6.1.4.1.311.97.1.0' }
        @{ Label = 'an Artifact Signing ID that is too short to name one profile'; Value = '1.3.6.1.4.1.311.97.1.3.1' }
        @{ Label = 'a number'; Value = 42 }
        @{ Label = 'a deleted line'; Value = '<absent>' }
    ) {
        $r = Test-AUSettings -Settings (New-TestSettings @{ AppUsageModuleSigner = $Value }) -Names $script:AllNames
        @($r.Tokens) | Should -Be @('ConfigInvalid:AppUsageModuleSigner')
        $r.Values.AppUsageModuleSigner | Should -BeExactly ''
        $script:Lines.Count | Should -Be 1
        $script:Lines[0].Type | Should -Be 3
    }

    It 'checks only the names it is given: no signer check for the built-in script' {
        $r = Test-AUSettings -Settings (New-TestSettings @{ AppUsageModuleSigner = '<absent>' }) -Names @('CollectAppMetering', 'MinFocusSecondsForUse', 'AppUsageCustomerMappingsPath')
        @($r.Tokens).Count | Should -Be 0
        $r.Values.ContainsKey('AppUsageModuleSigner') | Should -BeFalse
    }

    It 'reports every wrong setting in one call' {
        $r = Test-AUSettings -Settings (New-TestSettings @{ MinFocusSecondsForUse = 0; AppUsageCustomerMappingsPath = 7; AppUsageModuleSigner = '' }) -Names $script:AllNames
        @($r.Tokens) | Should -Be @('ConfigInvalid:MinFocusSecondsForUse', 'ConfigInvalid:AppUsageCustomerMappingsPath', 'ConfigInvalid:AppUsageModuleSigner')
        $script:Lines.Count | Should -Be 3
    }

    It 'never prints a value' {
        [void](Test-AUSettings -Settings (New-TestSettings @{ CollectAppMetering = 'secret-switch-424242' }) -Names $script:AllNames)
        [void](Test-AUSettings -Settings (New-TestSettings @{ MinFocusSecondsForUse = 'secret-focus-424242'; AppUsageCustomerMappingsPath = 424242; AppUsageModuleSigner = 'secret-signer-424242' }) -Names $script:AllNames)
        $script:Lines.Count | Should -Be 4
        foreach ($Line in $script:Lines) { $Line.Message | Should -Not -Match '424242' }
    }

    It 'never throws: <Label>' -ForEach @(
        @{ Label = 'no settings at all'; Settings = $null }
        @{ Label = 'an empty table'; Settings = @{} }
    ) {
        { $script:r = Test-AUSettings -Settings $Settings -Names $script:AllNames } | Should -Not -Throw
        $script:r.Values.CollectAppMetering | Should -BeExactly $false
        @($script:r.Tokens) | Should -Be @('ConfigInvalid:CollectAppMetering')
    }

    It 'still answers, with the defaults, when the logger throws' {
        Mock Write-CMTraceLog { throw 'the log is locked' }
        { $script:r = Test-AUSettings -Settings (New-TestSettings @{ MinFocusSecondsForUse = 0 }) -Names $script:AllNames } | Should -Not -Throw
        $script:r.Values.MinFocusSecondsForUse | Should -Be 1
        @($script:r.Tokens) | Should -Contain 'ConfigInvalid:MinFocusSecondsForUse'
    }
}

Describe 'Test-AUSettings, the module install settings' {
    BeforeAll {
        $script:InstallNames = @('CollectAppMetering', 'MinFocusSecondsForUse', 'AppUsageCustomerMappingsPath', 'AppUsageInstallModule', 'AppUsageKeepModuleLatest', 'AppUsageCustomerHostedModule', 'AppUsageHostedModuleUrl', 'AppUsageModuleSigner')
        $script:SecretUrl = 'https://example.blob.core.windows.net/m/p.nupkg?sig=SECRET'

        # Good values for every setting of the modular script, with the given ones changed.
        function New-InstallSettings([hashtable]$Changes = @{})
        {
            $All = New-TestSettings
            $All.AppUsageInstallModule = $true
            $All.AppUsageKeepModuleLatest = $false
            $All.AppUsageCustomerHostedModule = $false
            $All.AppUsageHostedModuleUrl = ''
            foreach ($Key in $Changes.Keys)
            {
                if ($Changes[$Key] -is [string] -and $Changes[$Key] -ceq '<absent>') { $All.Remove($Key) } else { $All[$Key] = $Changes[$Key] }
            }
            return $All
        }
    }
    BeforeEach {
        $script:Lines = New-Object 'System.Collections.Generic.List[object]'
        Mock Write-CMTraceLog { $script:Lines.Add([pscustomobject]@{ Message = [string]$Message; Type = $Type }) }
    }

    It 'accepts good values: no status value and no log line' {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ AppUsageKeepModuleLatest = $true }) -Names $script:InstallNames
        @($r.Tokens).Count | Should -Be 0
        $script:Lines.Count | Should -Be 0
        $r.Values.AppUsageInstallModule | Should -BeExactly $true
        $r.Values.AppUsageKeepModuleLatest | Should -BeExactly $true
        $r.Values.AppUsageCustomerHostedModule | Should -BeExactly $false
        $r.Values.AppUsageHostedModuleUrl | Should -BeExactly ''
    }

    It 'treats $<Name> given as <Label> as $false, with one error line and ConfigInvalid' -ForEach @(
        foreach ($Name in @('AppUsageInstallModule', 'AppUsageKeepModuleLatest', 'AppUsageCustomerHostedModule'))
        {
            @{ Name = $Name; Label = 'the text False'; Value = 'False' }
            @{ Name = $Name; Label = 'the text true'; Value = 'true' }
            @{ Name = $Name; Label = 'the number 1'; Value = 1 }
            @{ Name = $Name; Label = 'nothing'; Value = $null }
            @{ Name = $Name; Label = 'a deleted line'; Value = '<absent>' }
        }
    ) {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ $Name = $Value }) -Names $script:InstallNames
        $r.Values[$Name] | Should -BeExactly $false
        @($r.Tokens) | Should -Be @("ConfigInvalid:$Name")
        $Errors = @($script:Lines | Where-Object { $_.Type -eq 3 })
        $Errors.Count | Should -Be 1
        $Errors[0].Message | Should -Match ([regex]::Escape("`$$Name"))
    }

    It 'takes an HTTPS address unchanged when customer hosting is on' {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ AppUsageCustomerHostedModule = $true; AppUsageHostedModuleUrl = $script:SecretUrl }) -Names $script:InstallNames
        @($r.Tokens).Count | Should -Be 0
        $script:Lines.Count | Should -Be 0
        $r.Values.AppUsageHostedModuleUrl | Should -BeExactly $script:SecretUrl
    }

    It 'refuses the hosted URL given as <Label> when customer hosting is on, and uses a blank value' -ForEach @(
        @{ Label = 'blank'; Value = '' }
        @{ Label = 'spaces'; Value = '   ' }
        @{ Label = 'an http address'; Value = 'http://example.com/p.nupkg?sig=SECRET' }
        @{ Label = 'text that is no address'; Value = 'not a url' }
        @{ Label = 'an ftp address'; Value = 'ftp://example.com/p?sig=SECRET' }
        @{ Label = 'a file path'; Value = 'C:\example\p.nupkg' }
        @{ Label = 'a number'; Value = 42 }
        @{ Label = 'a deleted line'; Value = '<absent>' }
    ) {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ AppUsageCustomerHostedModule = $true; AppUsageHostedModuleUrl = $Value }) -Names $script:InstallNames
        $r.Values.AppUsageHostedModuleUrl | Should -BeExactly ''
        @($r.Tokens) | Should -Be @('ConfigInvalid:AppUsageHostedModuleUrl')
        $Errors = @($script:Lines | Where-Object { $_.Type -eq 3 })
        $Errors.Count | Should -Be 1
        $Errors[0].Message | Should -Match ([regex]::Escape('$AppUsageHostedModuleUrl'))
        $Errors[0].Message | Should -Match 'To fix it, '
    }

    It 'writes the exact line for a blank URL with customer hosting on' {
        [void](Test-AUSettings -Settings (New-InstallSettings @{ AppUsageCustomerHostedModule = $true }) -Names $script:InstallNames)
        $script:Lines[0].Message | Should -BeExactly 'App Usage: $AppUsageCustomerHostedModule is $true, but $AppUsageHostedModuleUrl is blank, so the module can''t be downloaded. To fix it, set the URL to the HTTPS address of the module package, or set $AppUsageCustomerHostedModule to $false.'
    }

    It 'takes any text as the hosted URL while customer hosting is off, with a warning that it isn''t used' -ForEach @(
        @{ Value = 'http://example.com/p.nupkg?sig=SECRET' }
        @{ Value = 'not a url' }
        @{ Value = 'https://example.blob.core.windows.net/m/p.nupkg?sig=SECRET' }
    ) {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ AppUsageHostedModuleUrl = $Value }) -Names $script:InstallNames
        @($r.Tokens).Count | Should -Be 0
        @($script:Lines | Where-Object { $_.Type -eq 3 }).Count | Should -Be 0
        $Warnings = @($script:Lines | Where-Object { $_.Type -eq 2 })
        $Warnings.Count | Should -Be 1
        $Warnings[0].Message | Should -Match ([regex]::Escape('$AppUsageCustomerHostedModule is $false'))
    }

    It 'refuses a hosted URL that isn''t text even while customer hosting is off' {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ AppUsageHostedModuleUrl = 42 }) -Names $script:InstallNames
        @($r.Tokens) | Should -Be @('ConfigInvalid:AppUsageHostedModuleUrl')
        $r.Values.AppUsageHostedModuleUrl | Should -BeExactly ''
    }

    It 'warns, without a status value, when customer hosting is on and install and keep latest are both off' {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ AppUsageInstallModule = $false; AppUsageCustomerHostedModule = $true; AppUsageHostedModuleUrl = $script:SecretUrl }) -Names $script:InstallNames
        @($r.Tokens).Count | Should -Be 0
        $r.Values.AppUsageCustomerHostedModule | Should -BeExactly $true
        $Warnings = @($script:Lines | Where-Object { $_.Type -eq 2 })
        $Warnings.Count | Should -Be 1
        $Warnings[0].Message | Should -Match ([regex]::Escape('$AppUsageInstallModule and $AppUsageKeepModuleLatest are both $false'))
    }

    It 'never prints any part of the hosted URL: <Label>' -ForEach @(
        @{ Label = 'good, hosting on'; Hosted = $true; Value = 'https://example.blob.core.windows.net/m/p.nupkg?sig=SECRET'; Install = $true }
        @{ Label = 'http, hosting on'; Hosted = $true; Value = 'http://example.com/p.nupkg?sig=SECRET'; Install = $true }
        @{ Label = 'ftp, hosting on'; Hosted = $true; Value = 'ftp://example.com/p?sig=SECRET'; Install = $true }
        @{ Label = 'no address, hosting on'; Hosted = $true; Value = 'example sig=SECRET'; Install = $true }
        @{ Label = 'set, hosting off'; Hosted = $false; Value = 'https://example.com/p.nupkg?sig=SECRET'; Install = $true }
        @{ Label = 'good, nothing to download'; Hosted = $true; Value = 'https://example.com/p.nupkg?sig=SECRET'; Install = $false }
    ) {
        [void](Test-AUSettings -Settings (New-InstallSettings @{ AppUsageInstallModule = $Install; AppUsageCustomerHostedModule = $Hosted; AppUsageHostedModuleUrl = $Value }) -Names $script:InstallNames)
        foreach ($Line in $script:Lines)
        {
            $Line.Message | Should -Not -Match 'SECRET'
            $Line.Message | Should -Not -Match 'example'
            $Line.Message | Should -Not -Match 'sig='
        }
    }

    It 'checks none of the four while App Usage is off' {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ CollectAppMetering = $false; AppUsageInstallModule = 'yes'; AppUsageCustomerHostedModule = $true; AppUsageHostedModuleUrl = 'http://example.com' }) -Names $script:InstallNames
        @($r.Tokens).Count | Should -Be 0
        $script:Lines.Count | Should -Be 0
    }

    It 'reports every wrong setting in one call, and still checks the signer' {
        $r = Test-AUSettings -Settings (New-InstallSettings @{ AppUsageInstallModule = 'True'; AppUsageKeepModuleLatest = 1; AppUsageCustomerHostedModule = $true; AppUsageHostedModuleUrl = 'http://example.com'; AppUsageModuleSigner = '' }) -Names $script:InstallNames
        @($r.Tokens) | Should -Be @('ConfigInvalid:AppUsageInstallModule', 'ConfigInvalid:AppUsageKeepModuleLatest', 'ConfigInvalid:AppUsageHostedModuleUrl', 'ConfigInvalid:AppUsageModuleSigner')
    }

    It 'checks only the names it is given: the built-in script has none of the four' {
        $r = Test-AUSettings -Settings (New-TestSettings) -Names @('CollectAppMetering', 'MinFocusSecondsForUse', 'AppUsageCustomerMappingsPath')
        @($r.Tokens).Count | Should -Be 0
        $r.Values.ContainsKey('AppUsageInstallModule') | Should -BeFalse
    }
}
