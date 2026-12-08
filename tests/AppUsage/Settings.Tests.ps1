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
