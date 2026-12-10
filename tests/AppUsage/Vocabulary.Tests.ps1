BeforeAll {
    $Root = Join-Path $PSScriptRoot '..\..'
    $Text = [IO.File]::ReadAllText((Join-Path $Root 'Intune_Windows_Inventory.ps1'))
    $script:Region = [regex]::Match($Text, '(?ms)^#region APPUSAGE\r?\n(.*?)^#endregion APPUSAGE').Groups[1].Value
    $script:Docs = @('docs\app-usage.md', 'README.md', 'customer-mappings.example.json') | ForEach-Object { [IO.File]::ReadAllText((Join-Path $Root $_)) }
}

Describe 'Mapping vocabulary (D52)' {
    It 'the App Usage code has no old status tokens' {
        [regex]::Matches($script:Region, "['""](NotCovered|Unmatched)['""]").Count | Should -Be 0
    }

    It 'the customer files say mapped and unmapped' {
        foreach ($Doc in $script:Docs) {
            [regex]::Matches($Doc, '(?i)\bunmatched\b|NotCovered|\bMatchSection\b|\bMatchRuleId\b|AppMatchedExeCount|\bmatched to\b').Count | Should -Be 0
        }
    }
}
