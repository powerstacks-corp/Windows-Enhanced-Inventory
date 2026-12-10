BeforeAll {
    $Script = Join-Path $PSScriptRoot 'coverage\Measure-AUCoverage.ps1'
    $Fixture = Join-Path $PSScriptRoot 'fixtures\coverage-run.json'

    function New-TestFile([string]$Name, [string]$Content)
    {
        $Path = Join-Path (Resolve-Path 'TestDrive:\').ProviderPath $Name
        [IO.File]::WriteAllText($Path, $Content)
        return $Path
    }
}

Describe 'Measure-AUCoverage' {
    It 'counts Win32 apps, leaves Component out, and counts Ambiguous as mapped (Ruling 17)' {
        $r = & $Script -Path $Fixture
        $Exit = $LASTEXITCODE
        $r.Win32Apps | Should -Be 9
        $r.ComponentApps | Should -Be 2
        $r.CountedApps | Should -Be 7
        $r.MappedApps | Should -Be 4
        $r.MappedPercent | Should -Be 57.1
        $r.StatusCounts['NoExeMapped'] | Should -Be 2
        $r.StatusCounts['Blank'] | Should -Be 1
        $r.BarMet | Should -BeFalse
        $Exit | Should -Be 1
    }

    It 'orders the status counts and lists the unmapped apps' {
        $r = & $Script -Path $Fixture
        @($r.StatusCounts.Keys) | Should -Be @('Used', 'RanNotUsed', 'Ambiguous', 'Component', 'NotUsed', 'NoExeMapped', 'Blank')
        $r.StatusCounts['Used'] | Should -Be 1
        $r.StatusCounts['Component'] | Should -Be 2
        $r.NoExeMappedApps | Should -Contain 'Contoso Zeta | Contoso'
        $r.NoExeMappedApps | Should -Be @('Contoso Epsilon | Contoso', 'Contoso Zeta | Contoso')
        $r.BlankApps | Should -Be @('Contoso Eta | Contoso')
        $r.ExeRows | Should -Be 3
    }

    It 'meets the bar at a lower threshold and exits 0' {
        $r = & $Script -Path $Fixture -MinPercent 50
        $Exit = $LASTEXITCODE
        $r.BarMet | Should -BeTrue
        $Exit | Should -Be 0
    }

    It 'checks named apps across every app type' {
        (& $Script -Path $Fixture -MinPercent 50 -UsedApps 'Contoso Alpha', 'ContosoStore.App').BarMet | Should -BeTrue
        $LASTEXITCODE | Should -Be 0
    }

    It 'fails a named app that is not Used or matches nothing' {
        $c = & $Script -Path $Fixture -MinPercent 50 -UsedApps 'Contoso Gamma', 'Missing App'
        $Exit = $LASTEXITCODE
        $c.BarMet | Should -BeFalse
        $Exit | Should -Be 1
        @($c.UsedAppChecks | Where-Object { -not $_.Ok }).Pattern | Should -Be @('Contoso Gamma', 'Missing App')
        ($c.UsedAppChecks | Where-Object Pattern -EQ 'Contoso Gamma').Statuses | Should -Be @('NotUsed')
        ($c.UsedAppChecks | Where-Object Pattern -EQ 'Missing App').Matches | Should -Be 0
    }

    It 'fails a wildcard pattern when any match is not Used' {
        $c = & $Script -Path $Fixture -MinPercent 50 -UsedApps 'Contoso Al*', 'ContosoStore.*'
        $Checks = @($c.UsedAppChecks)
        $Checks[0].Ok | Should -BeTrue
        $Checks[1].Matches | Should -Be 2
        $Checks[1].Ok | Should -BeFalse
    }

    It 'reads the InstalledApps and ExeUsage shape' {
        $Path = New-TestFile 'run-object.json' '{ "InstalledApps": [ { "AppName": "A", "AppPublisher": "P", "AppType": "Win32", "AppUsageStatus": "Used" } ], "ExeUsage": [ { "ExeName": "a.exe" } ] }'
        $r = & $Script -Path $Path
        $LASTEXITCODE | Should -Be 0
        $r.MappedPercent | Should -Be 100
        $r.ExeRows | Should -Be 1
    }

    It 'prints report lines with -Text' {
        $Lines = @(& $Script -Path $Fixture -Text)
        $LASTEXITCODE | Should -Be 1
        $Lines | ForEach-Object { $_ | Should -BeOfType [string] }
        ($Lines -join "`n") | Should -Match 'Mapped: 4 of 7 \(57\.1%\)'
        ($Lines -join "`n") | Should -Match 'Contoso Zeta \| Contoso'
    }

    It 'never writes a file' {
        $Before = (Get-FileHash -LiteralPath $Fixture -Algorithm SHA256).Hash
        $Dir = Split-Path -Parent $Fixture
        $Count = @(Get-ChildItem -LiteralPath $Dir).Count
        & $Script -Path $Fixture -Text | Out-Null
        (Get-FileHash -LiteralPath $Fixture -Algorithm SHA256).Hash | Should -Be $Before
        @(Get-ChildItem -LiteralPath $Dir).Count | Should -Be $Count
    }

    It 'lists the apps whose status is a value it doesn''t know, and counts them as not mapped' {
        $Path = New-TestFile 'unknown-status.json' '{ "apps": [ { "AppName": "A", "AppPublisher": "P", "AppType": "Win32", "AppUsageStatus": "Used" }, { "AppName": "B", "AppPublisher": "P", "AppType": "Win32", "AppUsageStatus": "NotCoverd" }, { "AppName": "C", "AppPublisher": "P", "AppType": "Win32", "AppUsageStatus": "Future" } ] }'
        $r = & $Script -Path $Path
        $LASTEXITCODE | Should -Be 1
        $r.MappedPercent | Should -Be 33.3
        $r.OtherStatusApps | Should -Be @('B | P = NotCoverd', 'C | P = Future')
        $r.StatusCounts['NotCoverd'] | Should -Be 1
        $Text = (& $Script -Path $Path -Text) -join "`n"
        $Text | Should -Match 'Apps with an unknown status \(2\):'
        $Text | Should -Match '  B \| P = NotCoverd'
        (& $Script -Path $Fixture).OtherStatusApps | Should -BeNullOrEmpty
        (& $Script -Path $Fixture -Text) -join "`n" | Should -Not -Match 'unknown status'
    }

    It 'exits 2, not 1, for an unexpected error after the file is read' {
        # An exact name with an unclosed [ isn't a valid -like pattern, so the check throws.
        & $Script -Path $Fixture -UsedApps 'Contoso [x64' 2>$null | Out-Null
        $LASTEXITCODE | Should -Be 2
    }

    It 'writes its error to the error stream, so a caller can capture or discard it' {
        $Path = New-TestFile 'no-win32-stream.json' '{ "apps": [ { "AppName": "ContosoStore.App", "AppPublisher": "Contoso", "AppType": "UWP", "AppUsageStatus": "Used" } ] }'
        $Errors = $null
        & $Script -Path $Path -ErrorVariable Errors 2>$null | Out-Null
        $LASTEXITCODE | Should -Be 2
        ($Errors | Out-String) | Should -Match 'has no Win32 apps'
    }

    It 'exits 2 for a file with no Win32 apps' {
        $Path = New-TestFile 'no-win32.json' '{ "apps": [ { "AppName": "ContosoStore.App", "AppPublisher": "Contoso", "AppType": "UWP", "AppUsageStatus": "Used" } ] }'
        & $Script -Path $Path 2>$null | Out-Null
        $LASTEXITCODE | Should -Be 2
    }

    It 'exits 2 for a file that is not JSON' {
        $Path = New-TestFile 'not-json.json' 'this is not JSON {'
        & $Script -Path $Path 2>$null | Out-Null
        $LASTEXITCODE | Should -Be 2
    }

    It 'exits 2 for a file without an apps array or a missing file' {
        $Path = New-TestFile 'no-apps.json' '{ "exes": [] }'
        & $Script -Path $Path 2>$null | Out-Null
        $LASTEXITCODE | Should -Be 2
        & $Script -Path (Join-Path (Resolve-Path 'TestDrive:\').ProviderPath 'missing.json') 2>$null | Out-Null
        $LASTEXITCODE | Should -Be 2
    }
}

Describe 'Measure-AUCoverage from powershell.exe -File' {
    It 'splits a comma-joined -UsedApps value into patterns' {
        $Output = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Script -Path $Fixture -MinPercent 50 -UsedApps 'Contoso Alpha,ContosoStore.App' -Text 2>&1
        $LASTEXITCODE | Should -Be 0
        $Text = $Output | Out-String
        $Text | Should -Match "Used app check OK: 'Contoso Alpha'"
        $Text | Should -Match "Used app check OK: 'ContosoStore.App'"
    }

    It 'exits 2, not 1, for an unexpected error, and says why on stderr' {
        # A caller that stops on errors (a GitHub Actions step does) would turn the captured stderr
        # line into a terminating error in Windows PowerShell 5.1, before the exit code is read.
        $ErrorActionPreference = 'Continue'
        $Output = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Script -Path $Fixture -UsedApps 'Contoso [x64' 2>&1
        $LASTEXITCODE | Should -Be 2
        ($Output | Out-String) | Should -Match 'Measure-AUCoverage: unexpected error'
    }
}
