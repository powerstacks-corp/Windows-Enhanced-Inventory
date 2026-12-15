BeforeAll {
    . "$PSScriptRoot\_Import.ps1"

    $script:T0 = [DateTime]::SpecifyKind([DateTime]'2026-11-10T09:00:00', [DateTimeKind]::Utc)
    $script:Local = 'S-1-5-21-1-2-3-1001'
    $script:Other = 'S-1-5-21-1-2-3-1002'
    $script:System = 'S-1-5-18'
    $script:UserTypes = @{ $script:Local = 'Local'; $script:Other = 'Local'; $script:System = 'System' }
    $script:Acro1 = '!!acrord32.exe!2025/01/01:10:00:00!1a2b!'
    $script:Acro2 = '!!acrord32.exe!2025/06/01:10:00:00!3c4d!'
    $script:Setup1 = '!!setup.exe!2024/03/01:10:00:00!aaaa!'
    $script:Setup2 = '!!setup.exe!2024/04/01:10:00:00!bbbb!'
    $script:Keeper = '!!keeper.exe!2025/02/01:10:00:00!cccc!'
    $script:Package = 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App'

    function New-Row([string]$Sid, [string]$ExeInfo, [long]$Id, [double]$Hours, [double]$Focus = 0, [double]$InputSeconds = 0)
    {
        return [pscustomobject]@{
            UserSid      = $Sid
            ExeInfo      = $ExeInfo
            AutoIncId    = $Id
            EndTimeUtc   = $script:T0.AddHours($Hours)
            FocusSeconds = $Focus
            InputSeconds = $InputSeconds
        }
    }

    function Invoke-Merge([pscustomobject]$Ledger, [object[]]$Rows, [string]$Epoch = 'E1', [double]$MinFocusSeconds = 1)
    {
        Merge-AUSrumRecords -Ledger $Ledger -Rows $Rows -Epoch $Epoch -UserTypes $script:UserTypes -MinFocusSeconds $MinFocusSeconds
    }

    function Get-TestEntry([pscustomobject]$Ledger, [string]$Sid, [string]$ExeInfo) { return $Ledger.Entries["$Sid|$ExeInfo"] }

    function New-EmptyLedger { return (Read-AULedger -Path (Join-Path $TestDrive 'absent-ledger.json')) }

    function New-TestFacts([string]$Company, [string]$Product)
    {
        return [pscustomobject]@{
            ExeName         = 'setup.exe'
            RunPath         = 'C:\Users\u\Downloads\setup.exe'
            LocationClass   = 'Download'
            FileDescription = "$Product Setup"
            FileProductName = $Product
            FileCompanyName = $Company
            FileVersion     = '1.2.3.4'
            ProductVersion  = '1.2'
            FactsVerified   = $true
            Subsystem       = 'GUI'
            MsiProductCode  = $null
            PackageFamily   = $null
            IsServiceBinary = $false
            UserSid         = $script:Local
        }
    }

    function New-TestStoredTarget([string]$Pattern = 'Adobe Acrobat Reader*')
    {
        $Target = [pscustomobject]@{
            TargetPattern   = $Pattern
            TargetPublisher = 'Adobe*'
            ResolvedAppName = 'Adobe Acrobat Reader (64-bit)'
            ProductCode     = '{AC76BA86-1033-FFFF-7760-BC15014EA700}'
            PackageFamily   = $null
            MatchSection    = 'PowerStacks'
            MatchRuleId     = 'ps-adobe-reader'
            RuleType        = 'identity'
            EvidenceUsed    = 'Verified'
            RetainedFrom    = $null
        }
        return (ConvertTo-AUStoredTarget $Target)
    }

    # Ages out every SRUM record of every entry except the keeper, by merging a run that holds only
    # the keeper's row.
    function Invoke-AgeOut([pscustomobject]$Ledger, [long]$Id = 900)
    {
        Invoke-Merge $Ledger @(New-Row $script:Local $script:Keeper $Id 50 1)
    }
}

Describe 'Merge-AUSrumRecords' {
    It 'adds an entry keyed UserSid|ExeInfo with its exe name and focus total' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10 2), (New-Row $script:Local $script:Acro1 2 1 5 1))
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.UserSid | Should -Be $script:Local
        $E.ExeInfo | Should -Be $script:Acro1
        $E.ExeName | Should -Be 'acrord32.exe'
        Get-TestCounted $E | Should -Be 'E1|1=10 E1|2=5'
        $E.FocusTotal | Should -Be 15
    }

    It 'keeps each epoch''s counted focus seconds in a table of its own, keyed by AutoIncId' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 7 0 10)
        $E = Get-TestEntry $L $script:Local $script:Acro1
        @($E.Counted.Keys) | Should -Be @('E1')
        $E.Counted['E1'][7] | Should -BeOfType [double]
        $E.Counted['E1'][7] | Should -Be 10
    }

    It 'starts an entry with no counted input seconds and no archived input' {
        $E = New-AULedgerEntry $script:Local $script:Acro1
        $E.CountedInput.Count | Should -Be 0
        $E.ArchivedInput | Should -BeOfType [double]
        $E.ArchivedInput | Should -Be 0
    }

    It 'keeps each counted record''s input seconds beside its focus seconds, in a table for the same epoch' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10 3), (New-Row $script:Local $script:Acro1 2 1 20 4))
        $E = Get-TestEntry $L $script:Local $script:Acro1
        @($E.CountedInput.Keys) | Should -Be @('E1')
        $E.CountedInput['E1'][1] | Should -BeOfType [double]
        Get-TestCountedInput $E | Should -Be 'E1|1=3 E1|2=4'
        Get-TestCounted $E | Should -Be 'E1|1=10 E1|2=20'
        $E.ArchivedInput | Should -Be 0
    }

    It 'replaces a record''s input seconds when the record is read again, and counts it once' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10 3)
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10 7)
        $E = Get-TestEntry $L $script:Local $script:Acro1
        Get-TestCountedInput $E | Should -Be 'E1|1=7'
        $E.ArchivedInput | Should -Be 0
    }

    It 'keeps 0 input seconds for a record whose input is negative, missing, or not a number' {
        $L = New-EmptyLedger
        $Rows = @((New-Row $script:Local $script:Acro1 1 0 10 -5), (New-Row $script:Local $script:Acro1 2 1 10 0), (New-Row $script:Local $script:Acro1 3 2 10 0))
        $Rows[1].InputSeconds = $null
        $Rows[2].InputSeconds = 'x'
        Invoke-Merge $L $Rows
        Get-TestCountedInput (Get-TestEntry $L $script:Local $script:Acro1) | Should -Be 'E1|1=0 E1|2=0 E1|3=0'
    }

    It 'moves the input seconds of an aged-out record into ArchivedInput, and drops the epoch''s table with its last record' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10 3), (New-Row $script:Local $script:Acro1 2 1 20 4), (New-Row $script:Local $script:Keeper 3 0 1 9))
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 2 1 20 4), (New-Row $script:Local $script:Keeper 3 0 1 9))
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.ArchivedInput | Should -Be 3
        Get-TestCountedInput $E | Should -Be 'E1|2=4'
        Invoke-AgeOut $L
        $E.ArchivedInput | Should -Be 7
        $E.CountedInput.Count | Should -Be 0
        $E.Counted.Count | Should -Be 0
        (Get-TestEntry $L $script:Local $script:Keeper).ArchivedInput | Should -Be 9
    }

    It 'moves an earlier epoch''s input seconds into ArchivedInput, and keeps them with -NoArchive' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10 3), (New-Row $script:Local $script:Acro1 2 1 20 4)) -Epoch 'E1'
        Merge-AUSrumRecords -Ledger $L -Rows @(New-Row $script:Local $script:Acro1 1 30 4 6) -Epoch 'E2' -UserTypes $script:UserTypes -MinFocusSeconds 1 -NoArchive
        $E = Get-TestEntry $L $script:Local $script:Acro1
        Get-TestCountedInput $E | Should -Be 'E1|1=3 E1|2=4 E2|1=6'
        $E.ArchivedInput | Should -Be 0
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 30 4 6) -Epoch 'E2'
        Get-TestCountedInput $E | Should -Be 'E2|1=6'
        $E.ArchivedInput | Should -Be 7
        $E.ArchivedFocus | Should -Be 30
    }

    It 'credits a record that has input seconds and no focus (D32)' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 2 0 5)
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.LastFocusOrInputTime | Should -Be $script:T0.AddHours(2)
        $E.FocusTotal | Should -Be 0
    }

    It 'counts a row whose AutoIncId is a whole number given as text' {
        $L = New-EmptyLedger
        $Row = New-Row $script:Local $script:Acro1 1 0 10
        $Row.AutoIncId = ' 7 '
        Invoke-Merge $L @($Row)
        Get-TestCounted (Get-TestEntry $L $script:Local $script:Acro1) | Should -Be 'E1|7=10'
    }

    It 'skips a row whose AutoIncId is not a number, and adds no entry for it' {
        $L = New-EmptyLedger
        $Row = New-Row $script:Local $script:Setup1 1 0 10
        $Row.AutoIncId = 'x7'
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), $Row)
        $L.Entries.Count | Should -Be 1
        Get-TestCounted (Get-TestEntry $L $script:Local $script:Acro1) | Should -Be 'E1|1=10'
    }

    It 'leaves FocusTotal unchanged when the same rows are merged twice (duplicate)' {
        $L = New-EmptyLedger
        $Rows = @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro1 2 1 5))
        Invoke-Merge $L $Rows
        Invoke-Merge $L $Rows
        (Get-TestEntry $L $script:Local $script:Acro1).FocusTotal | Should -Be 15
    }

    It 'adds only the difference when a record is updated' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 25)
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.FocusTotal | Should -Be 25
        Get-TestCounted $E | Should -Be 'E1|1=25'
    }

    It 'counts a late-arriving record older than every counted record, and moves last-time fields only forward' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 5 2 10)
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 5 2 10), (New-Row $script:Local $script:Acro1 3 -5 7))
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.FocusTotal | Should -Be 17
        $E.LastFocusOrInputTime | Should -Be $script:T0.AddHours(2)
        $E.LastRanTime | Should -Be $script:T0.AddHours(2)

        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 5 2 10), (New-Row $script:Local $script:Acro1 3 -5 7), (New-Row $script:Local $script:Acro1 9 4 1))
        $E.FocusTotal | Should -Be 18
        $E.LastFocusOrInputTime | Should -Be $script:T0.AddHours(4)
    }

    It 'counts two records with equal timestamps separately' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 5), (New-Row $script:Local $script:Acro1 2 0 6))
        (Get-TestEntry $L $script:Local $script:Acro1).FocusTotal | Should -Be 11
    }

    It 'moves an aged-out record into the archived totals without changing FocusTotal' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10 3), (New-Row $script:Local $script:Acro1 2 1 20 4))
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 2 1 20 4)
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.ArchivedFocus | Should -Be 10
        $E.ArchivedInput | Should -Be 3
        Get-TestCounted $E | Should -Be 'E1|2=20'
        Get-TestCountedInput $E | Should -Be 'E1|2=4'
        $E.FocusTotal | Should -Be 30
    }

    It 'ages out the records of an entry that has no rows in this run' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Keeper 2 0 1))
        Invoke-AgeOut $L
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.Counted.Count | Should -Be 0
        $E.ArchivedFocus | Should -Be 10
        $E.FocusTotal | Should -Be 10
    }

    It 'keeps counting a key of this epoch that one run missed, so it is never counted twice when it returns' {
        $L = New-EmptyLedger
        $All = @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro1 2 1 20), (New-Row $script:Local $script:Acro1 3 2 30))
        Invoke-Merge $L $All
        Invoke-Merge $L @($All[0], $All[2])
        $E = Get-TestEntry $L $script:Local $script:Acro1
        Get-TestCounted $E | Should -Be 'E1|1=10 E1|2=20 E1|3=30'
        $E.ArchivedFocus | Should -Be 0
        $E.FocusTotal | Should -Be 60
        Invoke-Merge $L $All
        $E.FocusTotal | Should -Be 60
        $E.ArchivedFocus | Should -Be 0
    }

    It 'archives nothing with -NoArchive, even a missing key below the lowest ID' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro1 2 1 20), (New-Row $script:Local $script:Acro1 3 2 30))
        Merge-AUSrumRecords -Ledger $L -Rows @((New-Row $script:Local $script:Acro1 2 1 20), (New-Row $script:Local $script:Acro1 3 2 30)) -Epoch 'E1' -UserTypes $script:UserTypes -MinFocusSeconds 1 -NoArchive
        $E = Get-TestEntry $L $script:Local $script:Acro1
        Get-TestCounted $E | Should -Be 'E1|1=10 E1|2=20 E1|3=30'
        $E.ArchivedFocus | Should -Be 0
        $E.FocusTotal | Should -Be 60
    }

    It 'keeps an earlier epoch''s records with -NoArchive, apart from this epoch''s' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro1 2 1 20)) -Epoch 'E1'
        Merge-AUSrumRecords -Ledger $L -Rows @(New-Row $script:Local $script:Acro1 1 30 4) -Epoch 'E2' -UserTypes $script:UserTypes -MinFocusSeconds 1 -NoArchive
        $E = Get-TestEntry $L $script:Local $script:Acro1
        Get-TestCounted $E | Should -Be 'E1|1=10 E1|2=20 E2|1=4'
        $E.ArchivedFocus | Should -Be 0
        $E.FocusTotal | Should -Be 34
    }

    It 'archives a key below the lowest ID in this run once, and never again' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro1 2 1 20), (New-Row $script:Local $script:Acro1 3 2 30))
        $Later = @((New-Row $script:Local $script:Acro1 2 1 20), (New-Row $script:Local $script:Acro1 3 2 30))
        Invoke-Merge $L $Later
        Invoke-Merge $L $Later
        $E = Get-TestEntry $L $script:Local $script:Acro1
        Get-TestCounted $E | Should -Be 'E1|2=20 E1|3=30'
        $E.ArchivedFocus | Should -Be 10
        $E.FocusTotal | Should -Be 60
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 3 2 30), (New-Row $script:Local $script:Acro1 4 3 5))
        $E.ArchivedFocus | Should -Be 30
        $E.FocusTotal | Should -Be 65
    }

    It 'archives every old-epoch key on a new epoch and counts the new-epoch rows once' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro1 2 1 20)) -Epoch 'E1'
        $NewRows = @((New-Row $script:Local $script:Acro1 1 30 4), (New-Row $script:Local $script:Acro1 2 31 6))
        Invoke-Merge $L $NewRows -Epoch 'E2'
        Invoke-Merge $L $NewRows -Epoch 'E2'
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.ArchivedFocus | Should -Be 30
        Get-TestCounted $E | Should -Be 'E2|1=4 E2|2=6'
        $E.FocusTotal | Should -Be 40
    }

    It 'sets FirstSeen once, to the earliest end time of the merge that created the entry' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 2 3 1), (New-Row $script:Local $script:Acro1 1 1 1))
        $E = Get-TestEntry $L $script:Local $script:Acro1
        $E.FirstSeen | Should -Be $script:T0.AddHours(1)
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 2 3 1), (New-Row $script:Local $script:Acro1 1 1 1), (New-Row $script:Local $script:Acro1 3 -10 1))
        $E.FirstSeen | Should -Be $script:T0.AddHours(1)
    }

    It 'sets WatchingSince on the first merge only, to the earliest end time in its rows (F9)' {
        $L = New-EmptyLedger
        $L.WatchingSince | Should -BeNullOrEmpty
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 5 1), (New-Row $script:Other $script:Setup1 2 -2 0), (New-Row $script:Local $script:Keeper 3 1 0))
        $L.WatchingSince | Should -Be $script:T0.AddHours(-2)
        $L.WatchingSince.Kind | Should -Be 'Utc'
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 4 -48 1)
        $L.WatchingSince | Should -Be $script:T0.AddHours(-2)
    }

    It 'updates only LastRanTime for a SYSTEM row, even with focus (F6)' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:System $script:Acro1 1 2 30 30)
        $E = Get-TestEntry $L $script:System $script:Acro1
        $E.LastRanTime | Should -Be $script:T0.AddHours(2)
        $E.LastInteractiveRunTime | Should -BeNullOrEmpty
        $E.LastFocusOrInputTime | Should -BeNullOrEmpty
    }

    It 'treats a SID missing from UserTypes as not interactive' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row 'S-1-5-21-9-9-9-500' $script:Acro1 1 2 30)
        $E = Get-TestEntry $L 'S-1-5-21-9-9-9-500' $script:Acro1
        $E.LastRanTime | Should -Be $script:T0.AddHours(2)
        $E.LastInteractiveRunTime | Should -BeNullOrEmpty
        $E.LastFocusOrInputTime | Should -BeNullOrEmpty
    }

    It 'sets LastFocusOrInputTime for a focus-1 row by a Local user with -MinFocusSeconds 1, and not for a focus-0 row (F3)' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 1 1), (New-Row $script:Local $script:Setup1 2 1 0)) -MinFocusSeconds 1
        $Focused = Get-TestEntry $L $script:Local $script:Acro1
        $Focused.LastFocusOrInputTime | Should -Be $script:T0.AddHours(1)
        $Background = Get-TestEntry $L $script:Local $script:Setup1
        $Background.LastFocusOrInputTime | Should -BeNullOrEmpty
        $Background.LastInteractiveRunTime | Should -Be $script:T0.AddHours(1)
        $Background.LastRanTime | Should -Be $script:T0.AddHours(1)
    }

    It 'keys a Store package entry by its ExeInfo, with ExeName $null' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Package 1 0 3)
        $E = Get-TestEntry $L $script:Local $script:Package
        $E | Should -Not -BeNullOrEmpty
        $E.ExeName | Should -BeNullOrEmpty
        $E.FocusTotal | Should -Be 3
    }

    It 'changes nothing when there are no rows, so a failed read never archives counted keys (F10)' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Merge-AUSrumRecords -Ledger $L -Rows @() -Epoch 'E1' -UserTypes $script:UserTypes -MinFocusSeconds 1
        $E = Get-TestEntry $L $script:Local $script:Acro1
        Get-TestCounted $E | Should -Be 'E1|1=10'
        $E.ArchivedFocus | Should -Be 0
    }

    It 'finds entries ignoring case' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        $L.Entries["$($script:Local.ToLowerInvariant())|$($script:Acro1.ToUpperInvariant())"] | Should -Not -BeNullOrEmpty
    }

    It 'writes nothing to the output stream' {
        $L = New-EmptyLedger
        $Output = @(Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10))
        $Output.Count | Should -Be 0
    }
}

Describe 'Write-AULedger and Read-AULedger' {
    BeforeEach {
        $script:Path = Join-Path $TestDrive "AppUsage_SER$([guid]::NewGuid().ToString('N').Substring(0, 8)).json"
    }

    It 'reads a missing file as an empty ledger with no status' {
        $L = Read-AULedger -Path $script:Path
        $L.Entries.Count | Should -Be 0
        $L.WatchingSince | Should -BeNullOrEmpty
        @($L.Status).Count | Should -Be 0
        $L.Writable | Should -BeTrue
    }

    It 'round-trips every field, with Utc dates, and a repeat merge leaves FocusTotal unchanged (F7)' {
        $L = New-EmptyLedger
        $Rows = @(
            (New-Row $script:Local $script:Acro1 11 1 12.5 3),
            (New-Row $script:Local $script:Acro1 12 2 7 0),
            (New-Row $script:Local $script:Package 13 3 0 0)
        )
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 10 -1 40 5), $Rows[0], $Rows[1], $Rows[2])
        Invoke-Merge $L $Rows
        $A = Get-TestEntry $L $script:Local $script:Acro1
        $A.Facts = New-TestFacts 'Adobe Inc.' 'Adobe Acrobat Reader'
        $A.FactsVerified = $true
        $A.StoredTarget = New-TestStoredTarget
        # A fractional-second date, to check that all seven fraction digits survive.
        $A.LastRanTime = $script:T0.AddHours(2).AddTicks(1234567)
        $P = Get-TestEntry $L $script:Local $script:Package

        Get-TestCounted $A | Should -Be 'E1|11=12.5 E1|12=7'
        $A.ArchivedFocus | Should -Be 40
        $A.ArchivedInput | Should -Be 5
        $A.LastFocusOrInputTime | Should -Not -BeNullOrEmpty
        $A.LastInteractiveRunTime | Should -Not -BeNullOrEmpty

        Write-AULedger -Ledger $L -Path $script:Path
        $R = Read-AULedger -Path $script:Path

        @($R.Status).Count | Should -Be 0
        $R.WatchingSince | Should -Be $L.WatchingSince
        $R.WatchingSince.Kind | Should -Be 'Utc'
        $R.Entries.Count | Should -Be 2
        foreach ($Original in @($A, $P))
        {
            $Copy = Get-TestEntry $R $Original.UserSid $Original.ExeInfo
            $Copy | Should -Not -BeNullOrEmpty
            foreach ($Name in @('UserSid', 'ExeInfo', 'ExeName', 'ArchivedFocus', 'ArchivedInput', 'FactsVerified', 'FocusTotal'))
            {
                $Copy.$Name | Should -Be $Original.$Name -Because $Name
            }
            foreach ($Name in @('FirstSeen', 'LastFocusOrInputTime', 'LastInteractiveRunTime', 'LastRanTime'))
            {
                if ($null -eq $Original.$Name) { $Copy.$Name | Should -BeNullOrEmpty -Because $Name; continue }
                $Copy.$Name | Should -BeOfType [datetime]
                $Copy.$Name.Kind | Should -Be 'Utc' -Because $Name
                $Copy.$Name.Ticks | Should -Be $Original.$Name.Ticks -Because $Name
            }
            Get-TestCounted $Copy | Should -Not -BeNullOrEmpty
            Get-TestCounted $Copy | Should -Be (Get-TestCounted $Original)
            Get-TestCountedInput $Copy | Should -Be (Get-TestCountedInput $Original)
        }

        $CopyA = Get-TestEntry $R $script:Local $script:Acro1
        $FactNames = @($A.Facts.PSObject.Properties.Name)
        @($CopyA.Facts.PSObject.Properties.Name) | Should -Be $FactNames
        foreach ($Name in $FactNames) { $CopyA.Facts.$Name | Should -Be $A.Facts.$Name -Because "Facts.$Name" }
        $TargetNames = @($A.StoredTarget.PSObject.Properties.Name)
        @($CopyA.StoredTarget.PSObject.Properties.Name) | Should -Be $TargetNames
        foreach ($Name in $TargetNames) { $CopyA.StoredTarget.$Name | Should -Be $A.StoredTarget.$Name -Because "StoredTarget.$Name" }
        $CopyA.StoredTarget.Section | Should -Be 'PowerStacks'

        $CopyP = Get-TestEntry $R $script:Local $script:Package
        $CopyP.Facts | Should -BeNullOrEmpty
        $CopyP.StoredTarget | Should -BeNullOrEmpty

        $R.Entries["$($script:Local.ToLowerInvariant())|$($script:Acro1.ToUpperInvariant())"] | Should -Not -BeNullOrEmpty

        Invoke-Merge $R $Rows
        (Get-TestEntry $R $script:Local $script:Acro1).FocusTotal | Should -Be $A.FocusTotal
        (Get-TestEntry $R $script:Local $script:Acro1).FocusTotal | Should -Be 59.5
    }

    It 'reads a packaged entry''s ExeName from its ExeInfo, healing a name the earlier build split as a path, and keeps a Win32 entry''s stored ExeName (D53 a)' {
        $Teams = 'MSTeams_26304.1207.5384.858_x64__8wekyb3d8bbwe!MSTeams!msedgewebview2.exe!2026/11/13:11:35:07!45a984!'
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $Teams 1 0 30), (New-Row $script:Local $script:Acro1 2 0 10))
        # As the earlier build stored them: the packaged ID split on the / of its date. A Win32 record's
        # stored ExeName is read as it is, without parsing its ExeInfo.
        (Get-TestEntry $L $script:Local $Teams).ExeName = '13:11:35:07!45a984!'
        (Get-TestEntry $L $script:Local $script:Acro1).ExeName = 'stored-name.exe'
        Write-AULedger -Ledger $L -Path $script:Path
        [IO.File]::ReadAllText($script:Path) | Should -Match ([regex]::Escape('"ExeName":"13:11:35:07!45a984!"'))

        $R = Read-AULedger -Path $script:Path
        @($R.Status).Count | Should -Be 0
        (Get-TestEntry $R $script:Local $Teams).ExeName | Should -BeExactly 'msedgewebview2.exe'
        (Get-TestEntry $R $script:Local $Teams).FocusTotal | Should -Be 30
        (Get-TestEntry $R $script:Local $script:Acro1).ExeName | Should -BeExactly 'stored-name.exe'
    }

    It 'writes UTF-8 JSON without a BOM: schema version 3, Entries as an array, one Counted group for the epoch, and absent dates as null' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        (Get-TestEntry $L $script:Local $script:Acro1).LastFocusOrInputTime | Should -Not -BeNullOrEmpty
        Invoke-Merge $L @(New-Row $script:System $script:Setup1 2 0 0)
        Write-AULedger -Ledger $L -Path $script:Path
        $Bytes = [IO.File]::ReadAllBytes($script:Path)
        $Bytes[0] | Should -Be ([byte][char]'{')
        $Text = [IO.File]::ReadAllText($script:Path)
        $Text | Should -Match '^\{"SchemaVersion":3,'
        $Text | Should -Match '"Entries":\['
        # The epoch once, then its AutoIncIds, their focus seconds, and their input seconds as three
        # arrays, each an array even with one record. The second merge's lowest ID is 2, so record 1 is
        # archived by now.
        $Text | Should -Match ([regex]::Escape('"Counted":[{"Epoch":"E1","Ids":[2],"Focus":[0],"Input":[0]}]'))
        $Text | Should -Match ([regex]::Escape('"Counted":[],"ArchivedFocus":10,"ArchivedInput":0,'))
        $Text | Should -Match '"LastFocusOrInputTime":null'
        $Text | Should -Not -Match '"LastFocusOrInputTime":""'
        $Text | Should -Match ([regex]::Escape('"FirstSeen":"2026-11-10T09:00:00.0000000Z"'))
        Test-Path "$($script:Path).tmp" | Should -BeFalse
    }

    It 'reads back a single entry with a single counted record' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Write-AULedger -Ledger $L -Path $script:Path
        $R = Read-AULedger -Path $script:Path
        @($R.Status).Count | Should -Be 0
        Get-TestCounted (Get-TestEntry $R $script:Local $script:Acro1) | Should -Be 'E1|1=10'
    }

    It 'writes one Counted group per epoch, in epoch order and ID order, and reads them back' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 20 0 10 2), (New-Row $script:Local $script:Acro1 3 1 0 9)) -Epoch 'E2'
        Merge-AUSrumRecords -Ledger $L -Rows @(New-Row $script:Local $script:Acro1 7 2 4.5 1.5) -Epoch 'E1' -UserTypes $script:UserTypes -MinFocusSeconds 1 -NoArchive
        Write-AULedger -Ledger $L -Path $script:Path
        # ID 20 was merged before ID 3: each input value stays with its ID when the IDs are put in order.
        [IO.File]::ReadAllText($script:Path) | Should -Match ([regex]::Escape('"Counted":[{"Epoch":"E1","Ids":[7],"Focus":[4.5],"Input":[1.5]},{"Epoch":"E2","Ids":[3,20],"Focus":[0,10],"Input":[9,2]}]'))
        $R = Read-AULedger -Path $script:Path
        @($R.Status).Count | Should -Be 0
        $E = Get-TestEntry $R $script:Local $script:Acro1
        Get-TestCounted $E | Should -Be 'E1|7=4.5 E2|3=0 E2|20=10'
        Get-TestCountedInput $E | Should -Be 'E1|7=1.5 E2|3=9 E2|20=2'
        $E.FocusTotal | Should -Be 14.5
    }

    It 'writes an entry with nothing counted as an empty Counted array, and reads it back with its archived focus' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10 6), (New-Row $script:Local $script:Keeper 2 0 1))
        Invoke-AgeOut $L
        Write-AULedger -Ledger $L -Path $script:Path
        [IO.File]::ReadAllText($script:Path) | Should -Match ([regex]::Escape('"ExeName":"acrord32.exe","FirstSeen":"2026-11-10T09:00:00.0000000Z","Counted":[],"ArchivedFocus":10,"ArchivedInput":6,'))
        $R = Read-AULedger -Path $script:Path
        @($R.Status).Count | Should -Be 0
        $E = Get-TestEntry $R $script:Local $script:Acro1
        $E.Counted.Count | Should -Be 0
        $E.CountedInput.Count | Should -Be 0
        $E.FocusTotal | Should -Be 10
        $E.ArchivedInput | Should -Be 6
    }

    Context 'A ledger of schema version 1 is carried over' {
        BeforeAll {
            # What a version 1 build wrote: Counted as { K, F, I, T }, K being <epoch>|<AutoIncId>.
            function New-TestV1Ledger([string]$Counted, [string]$Archived = '"ArchivedFocus":7.0,"ArchivedInput":2.0')
            {
                return '{"SchemaVersion":1,"WatchingSince":"2026-11-01T00:00:00.0000000Z","Entries":[{"UserSid":"S-1-5-21-1-2-3-1001","ExeInfo":"!!acrord32.exe!2025/01/01:10:00:00!1a2b!","ExeName":"acrord32.exe","FirstSeen":"2026-11-10T09:00:00.0000000Z","Counted":[' + $Counted + '],' + $Archived + ',"LastFocusOrInputTime":"2026-11-10T11:00:00.0000000Z","LastInteractiveRunTime":"2026-11-10T12:00:00.0000000Z","LastRanTime":"2026-11-10T13:00:00.0000000Z","Facts":null,"FactsVerified":false,"StoredTarget":null}]}'
            }
            $script:V1Counted = '{"K":"E1|5","F":4.0,"I":0.0,"T":"2026-11-10T10:00:00.0000000Z"},{"K":"E1|1","F":10.0,"I":6.0,"T":"2026-11-10T09:00:00.0000000Z"},{"K":"E0|9","F":3.0,"I":1.0,"T":"2026-11-09T09:00:00.0000000Z"}'
        }

        It 'reads its counted records, with their input seconds, and its archived totals, with no LedgerReset' {
            [IO.File]::WriteAllText($script:Path, (New-TestV1Ledger $script:V1Counted))
            $L = Read-AULedger -Path $script:Path
            @($L.Status).Count | Should -Be 0
            $L.Writable | Should -BeTrue
            $L.WatchingSince | Should -Be ([DateTime]::SpecifyKind([DateTime]'2026-11-01T00:00:00', [DateTimeKind]::Utc))
            $L.Entries.Count | Should -Be 1
            $E = Get-TestEntry $L $script:Local $script:Acro1
            Get-TestCounted $E | Should -Be 'E0|9=3 E1|1=10 E1|5=4'
            Get-TestCountedInput $E | Should -Be 'E0|9=1 E1|1=6 E1|5=0'
            $E.ArchivedFocus | Should -Be 7
            $E.ArchivedInput | Should -Be 2
            $E.FocusTotal | Should -Be 24
            $E.FirstSeen | Should -Be $script:T0
            $E.LastFocusOrInputTime | Should -Be $script:T0.AddHours(2)
            $E.LastInteractiveRunTime | Should -Be $script:T0.AddHours(3)
            $E.LastRanTime | Should -Be $script:T0.AddHours(4)
        }

        It 'leaves the version 1 file in place until the ledger is written, and moves nothing aside' {
            $Old = New-TestV1Ledger $script:V1Counted
            [IO.File]::WriteAllText($script:Path, $Old)
            $null = Read-AULedger -Path $script:Path
            [IO.File]::ReadAllText($script:Path) | Should -Be $Old
            $Base = [IO.Path]::GetFileNameWithoutExtension($script:Path)
            @(Get-ChildItem -Path $TestDrive -Filter "$Base.corrupt-*.json").Count | Should -Be 0
        }

        It 'is written back in this schema, the same file a build of this schema writes for the same history' {
            [IO.File]::WriteAllText($script:Path, (New-TestV1Ledger $script:V1Counted))
            $L = Read-AULedger -Path $script:Path
            Write-AULedger -Ledger $L -Path $script:Path
            $Text = [IO.File]::ReadAllText($script:Path)
            $Text | Should -Match '^\{"SchemaVersion":3,'
            $Text | Should -Match ([regex]::Escape('"Counted":[{"Epoch":"E0","Ids":[9],"Focus":[3],"Input":[1]},{"Epoch":"E1","Ids":[1,5],"Focus":[10,4],"Input":[6,0]}],"ArchivedFocus":7,"ArchivedInput":2,'))
            $R = Read-AULedger -Path $script:Path
            @($R.Status).Count | Should -Be 0
            $E = Get-TestEntry $R $script:Local $script:Acro1
            Get-TestCounted $E | Should -Be 'E0|9=3 E1|1=10 E1|5=4'
            Get-TestCountedInput $E | Should -Be 'E0|9=1 E1|1=6 E1|5=0'
        }

        It 'counts a carried record once when SRUM returns it again, and archives it when it ages out' {
            [IO.File]::WriteAllText($script:Path, (New-TestV1Ledger $script:V1Counted))
            $L = Read-AULedger -Path $script:Path
            # Record 5 is read again with new values; record 1 is below the lowest ID, and epoch E0 is earlier.
            Invoke-Merge $L @((New-Row $script:Local $script:Acro1 5 1 4 3), (New-Row $script:Local $script:Acro1 6 2 8 5))
            $E = Get-TestEntry $L $script:Local $script:Acro1
            Get-TestCounted $E | Should -Be 'E1|5=4 E1|6=8'
            Get-TestCountedInput $E | Should -Be 'E1|5=3 E1|6=5'
            $E.ArchivedFocus | Should -Be 20
            $E.ArchivedInput | Should -Be 9
            $E.FocusTotal | Should -Be 32
            $L.WatchingSince | Should -Be ([DateTime]::SpecifyKind([DateTime]'2026-11-01T00:00:00', [DateTimeKind]::Utc))
            $E.FirstSeen | Should -Be $script:T0
        }

        It 'keeps the focus and input of a record whose ID is not a whole number in the archived totals' {
            # Version 1 took any ID text. This schema tracks whole numbers only, and skips such a SRUM row.
            [IO.File]::WriteAllText($script:Path, (New-TestV1Ledger '{"K":"E1|1","F":10.0,"I":6.0,"T":null},{"K":"E1|x7","F":5.0,"I":4.0,"T":null},{"K":"lone","F":2.0,"I":1.0,"T":null}'))
            $L = Read-AULedger -Path $script:Path
            @($L.Status).Count | Should -Be 0
            $E = Get-TestEntry $L $script:Local $script:Acro1
            Get-TestCounted $E | Should -Be 'E1|1=10'
            Get-TestCountedInput $E | Should -Be 'E1|1=6'
            $E.ArchivedFocus | Should -Be 14
            $E.ArchivedInput | Should -Be 7
            $E.FocusTotal | Should -Be 24
        }

        It 'reads an entry with nothing counted' {
            [IO.File]::WriteAllText($script:Path, (New-TestV1Ledger ''))
            $L = Read-AULedger -Path $script:Path
            @($L.Status).Count | Should -Be 0
            $E = Get-TestEntry $L $script:Local $script:Acro1
            $E.Counted.Count | Should -Be 0
            $E.CountedInput.Count | Should -Be 0
            $E.FocusTotal | Should -Be 7
        }

        It 'logs that the history was carried over, once, without the file''s text' {
            [IO.File]::WriteAllText($script:Path, (New-TestV1Ledger $script:V1Counted))
            $script:Lines = [Collections.Generic.List[string]]::new()
            function Write-CMTraceLog { param ([string]$Message, [string]$Component, [int]$Type) }
            Mock Write-CMTraceLog { $script:Lines.Add([string]$Message) }
            $null = Read-AULedger -Path $script:Path
            $Hits = @($script:Lines | Where-Object { $_ -match 'schema version 1' })
            $Hits.Count | Should -Be 1
            $Hits[0] | Should -Match 'carried'
            $Hits[0] | Should -Not -Match 'acrord32'
        }

        It 'treats a version 1 ledger that is not well formed as unreadable, and moves it aside intact: <Case>' -ForEach @(
            @{ Case = 'a counted record with no key'; Counted = '{"K":" ","F":1.0,"I":0.0,"T":null}' }
            @{ Case = 'the same record twice'; Counted = '{"K":"E1|1","F":1.0,"I":0.0,"T":null},{"K":"e1|1","F":1.0,"I":0.0,"T":null}' }
            @{ Case = 'focus that is not a number'; Counted = '{"K":"E1|1","F":"x","I":0.0,"T":null}' }
            @{ Case = 'input that is not a number'; Counted = '{"K":"E1|1","F":1.0,"I":"x","T":null}' }
        ) {
            $Old = New-TestV1Ledger $Counted
            [IO.File]::WriteAllText($script:Path, $Old)
            $L = Read-AULedger -Path $script:Path
            @($L.Status) | Should -Contain 'LedgerReset'
            $L.Entries.Count | Should -Be 0
            Test-Path $script:Path | Should -BeFalse
            $Base = [IO.Path]::GetFileNameWithoutExtension($script:Path)
            $Aside = @(Get-ChildItem -Path $TestDrive -Filter "$Base.corrupt-*.json")
            $Aside.Count | Should -Be 1
            [IO.File]::ReadAllText($Aside[0].FullName) | Should -Be $Old
        }
    }

    It 'moves a ledger of schema version 2, which kept no input seconds, aside and starts over with LedgerReset' {
        $Old = '{"SchemaVersion":2,"WatchingSince":"2026-11-01T00:00:00.0000000Z","Entries":[{"UserSid":"S-1-5-21-1-2-3-1001","ExeInfo":"!!acrord32.exe!2025/01/01:10:00:00!1a2b!","ExeName":"acrord32.exe","FirstSeen":"2026-11-10T09:00:00.0000000Z","Counted":[{"Epoch":"E1","Ids":[1],"Focus":[10]}],"ArchivedFocus":0,"LastFocusOrInputTime":null,"LastInteractiveRunTime":null,"LastRanTime":"2026-11-10T09:00:00.0000000Z","Facts":null,"FactsVerified":false,"StoredTarget":null}]}'
        [IO.File]::WriteAllText($script:Path, $Old)
        $L = Read-AULedger -Path $script:Path
        @($L.Status) | Should -Contain 'LedgerReset'
        $L.Entries.Count | Should -Be 0
        $L.Writable | Should -BeTrue
        Test-Path $script:Path | Should -BeFalse
        $Base = [IO.Path]::GetFileNameWithoutExtension($script:Path)
        $Aside = @(Get-ChildItem -Path $TestDrive -Filter "$Base.corrupt-*.json")
        $Aside.Count | Should -Be 1
        [IO.File]::ReadAllText($Aside[0].FullName) | Should -Be $Old
    }

    It 'treats a Counted group that is not well formed as unreadable: <Case>' -ForEach @(
        @{ Case = 'more IDs than focus values'; From = '"Ids":[1,2],"Focus":[10,20]'; To = '"Ids":[1,2],"Focus":[10]' }
        @{ Case = 'an ID that appears twice'; From = '"Ids":[1,2]'; To = '"Ids":[1,1]' }
        @{ Case = 'an ID that is not a whole number'; From = '"Ids":[1,2]'; To = '"Ids":[1,2.5]' }
        @{ Case = 'an ID that is text'; From = '"Ids":[1,2]'; To = '"Ids":[1,"2"]' }
        @{ Case = 'no epoch'; From = '"Epoch":"E1"'; To = '"Epoch":" "' }
        @{ Case = 'the same epoch twice'; From = '{"Epoch":"E1","Ids":[1,2],"Focus":[10,20],"Input":[0,0]}'; To = '{"Epoch":"E1","Ids":[1],"Focus":[10],"Input":[0]},{"Epoch":"e1","Ids":[2],"Focus":[20],"Input":[0]}' }
        @{ Case = 'more IDs than input values'; From = '"Input":[0,0]'; To = '"Input":[0]' }
        @{ Case = 'no input values'; From = ',"Input":[0,0]'; To = '' }
        @{ Case = 'an input value that is not a number'; From = '"Input":[0,0]'; To = '"Input":[0,"x"]' }
    ) {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro1 2 1 20))
        Write-AULedger -Ledger $L -Path $script:Path
        $Text = [IO.File]::ReadAllText($script:Path)
        $Text | Should -Match ([regex]::Escape($From))
        @((Read-AULedger -Path $script:Path).Status).Count | Should -Be 0
        [IO.File]::WriteAllText($script:Path, $Text.Replace($From, $To))
        $R = Read-AULedger -Path $script:Path
        @($R.Status) | Should -Contain 'LedgerReset'
        $R.Entries.Count | Should -Be 0
    }

    It 'replaces an existing ledger file' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Write-AULedger -Ledger $L -Path $script:Path
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Setup1 2 0 4))
        Write-AULedger -Ledger $L -Path $script:Path
        (Read-AULedger -Path $script:Path).Entries.Count | Should -Be 2
    }

    It 'moves a corrupt file aside with its bytes intact and reports LedgerReset' {
        $Bytes = [Text.Encoding]::UTF8.GetBytes('{"SchemaVersion":3,"Entries":[{"UserSid":')
        [IO.File]::WriteAllBytes($script:Path, $Bytes)
        $L = Read-AULedger -Path $script:Path
        $L.Entries.Count | Should -Be 0
        $L.WatchingSince | Should -BeNullOrEmpty
        @($L.Status) | Should -Contain 'LedgerReset'
        Test-Path $script:Path | Should -BeFalse
        $Base = [IO.Path]::GetFileNameWithoutExtension($script:Path)
        $Aside = @(Get-ChildItem -Path $TestDrive -Filter "$Base.corrupt-*.json")
        $Aside.Count | Should -Be 1
        $Aside[0].Name | Should -Match ('^' + [regex]::Escape($Base) + '\.corrupt-\d{14}\.json$')
        [IO.File]::ReadAllBytes($Aside[0].FullName) | Should -Be $Bytes
    }

    It 'treats a file in another format (the prototype array) as unreadable' {
        [IO.File]::WriteAllText($script:Path, '[{"Key":"S-1-5-21-1|x.exe","InFocusSeconds":5}]')
        $L = Read-AULedger -Path $script:Path
        @($L.Status) | Should -Contain 'LedgerReset'
        $L.Entries.Count | Should -Be 0
        Test-Path $script:Path | Should -BeFalse
    }

    It 'treats a date that is not a Utc ledger date as unreadable' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Write-AULedger -Ledger $L -Path $script:Path
        $Text = [IO.File]::ReadAllText($script:Path).Replace('2026-11-10T09:00:00.0000000Z', '2026-11-10T09:00:00.0000000+02:00')
        [IO.File]::WriteAllText($script:Path, $Text)
        $R = Read-AULedger -Path $script:Path
        @($R.Status) | Should -Contain 'LedgerReset'
        $R.Entries.Count | Should -Be 0
    }

    It 'writes a fresh ledger after a reset without touching the corrupt copy' {
        [IO.File]::WriteAllText($script:Path, 'not json')
        $L = Read-AULedger -Path $script:Path
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Write-AULedger -Ledger $L -Path $script:Path
        $Base = [IO.Path]::GetFileNameWithoutExtension($script:Path)
        $Aside = @(Get-ChildItem -Path $TestDrive -Filter "$Base.corrupt-*.json")
        [IO.File]::ReadAllText($Aside[0].FullName) | Should -Be 'not json'
        (Read-AULedger -Path $script:Path).Entries.Count | Should -Be 1
    }

    It 'never overwrites an unreadable file it could not move aside' {
        [IO.File]::WriteAllText($script:Path, '{"SchemaVersion":3,"Entries":[]}')
        $Before = [IO.File]::ReadAllBytes($script:Path)
        $Stream = [IO.File]::Open($script:Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        try
        {
            $L = Read-AULedger -Path $script:Path
            @($L.Status) | Should -Contain 'LedgerReset'
            $L.Writable | Should -BeFalse
            Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
            { Write-AULedger -Ledger $L -Path $script:Path } | Should -Not -Throw
        }
        finally { $Stream.Dispose() }
        [IO.File]::ReadAllBytes($script:Path) | Should -Be $Before
    }

    It 'leaves the original bytes unchanged when the swap fails, and removes the temp file (F8)' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Write-AULedger -Ledger $L -Path $script:Path
        $Before = [IO.File]::ReadAllBytes($script:Path)
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Setup1 2 0 4))

        Mock Move-AUFileAtomic { throw 'swap failed' }
        { Write-AULedger -Ledger $L -Path $script:Path } | Should -Throw
        Should -Invoke Move-AUFileAtomic -Times 1 -Exactly

        [IO.File]::ReadAllBytes($script:Path) | Should -Be $Before
        Test-Path "$($script:Path).tmp" | Should -BeFalse
    }
}

Describe 'Move-AUFileAtomic' {
    It 'replaces an existing target' {
        $Source = Join-Path $TestDrive 'swap-source.json'
        $Target = Join-Path $TestDrive 'swap-target.json'
        [IO.File]::WriteAllText($Source, 'new')
        [IO.File]::WriteAllText($Target, 'old')
        Move-AUFileAtomic -Source $Source -Target $Target
        [IO.File]::ReadAllText($Target) | Should -Be 'new'
        Test-Path $Source | Should -BeFalse
    }

    It 'moves the source when the target is absent' {
        $Source = Join-Path $TestDrive 'move-source.json'
        $Target = Join-Path $TestDrive 'move-target.json'
        [IO.File]::WriteAllText($Source, 'new')
        Move-AUFileAtomic -Source $Source -Target $Target
        [IO.File]::ReadAllText($Target) | Should -Be 'new'
        Test-Path $Source | Should -BeFalse
    }
}

Describe 'Invoke-AULedgerFold' {
    It 'never folds a build whose SRUM rows are still counted (F9)' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro2 2 1 10))
        foreach ($Exe in @($script:Acro1, $script:Acro2)) { (Get-TestEntry $L $script:Local $Exe).StoredTarget = New-TestStoredTarget }
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 2
    }

    It 'folds an aged-out build into a live build with the same target' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro2 2 1 6))
        foreach ($Exe in @($script:Acro1, $script:Acro2)) { (Get-TestEntry $L $script:Local $Exe).StoredTarget = New-TestStoredTarget }
        Invoke-Merge $L @(New-Row $script:Local $script:Acro2 2 1 6)
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 1
        $E = Get-TestEntry $L $script:Local $script:Acro2
        $E.ArchivedFocus | Should -Be 10
        Get-TestCounted $E | Should -Be 'E1|2=6'
        $E.FocusTotal | Should -Be 16
    }

    It 'folds two aged-out acrord32.exe builds with the same target, keeping the earliest FirstSeen, the latest last-time fields, and the summed archive' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10 1), (New-Row $script:Local $script:Acro2 2 1 20 2), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        $Old = Get-TestEntry $L $script:Local $script:Acro1
        $New = Get-TestEntry $L $script:Local $script:Acro2
        foreach ($E in @($Old, $New)) { $E.StoredTarget = New-TestStoredTarget }
        $Old.FirstSeen = $script:T0.AddDays(-30)
        $New.FirstSeen = $script:T0.AddDays(-10)
        $Old.LastFocusOrInputTime = $script:T0.AddDays(-5)
        $New.LastFocusOrInputTime = $script:T0.AddDays(-2)
        $Old.LastInteractiveRunTime = $script:T0.AddDays(-1)
        $New.LastInteractiveRunTime = $script:T0.AddDays(-2)
        $Old.LastRanTime = $script:T0.AddDays(-1)
        $New.LastRanTime = $script:T0.AddDays(1)

        Invoke-AULedgerFold -Ledger $L

        $L.Entries.Count | Should -Be 2
        $Kept = @($L.Entries.Values | Where-Object { $_.ExeName -eq 'acrord32.exe' })
        $Kept.Count | Should -Be 1
        $Kept[0].ExeInfo | Should -Be $script:Acro2
        $Kept[0].FirstSeen | Should -Be $script:T0.AddDays(-30)
        $Kept[0].LastFocusOrInputTime | Should -Be $script:T0.AddDays(-2)
        $Kept[0].LastInteractiveRunTime | Should -Be $script:T0.AddDays(-1)
        $Kept[0].LastRanTime | Should -Be $script:T0.AddDays(1)
        $Kept[0].ArchivedFocus | Should -Be 30
        $Kept[0].ArchivedInput | Should -Be 3
        $Kept[0].FocusTotal | Should -Be 30
    }

    It 'never folds two setup.exe builds for one user with different verified CompanyNames' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Setup1 1 0 10), (New-Row $script:Local $script:Setup2 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        $First = Get-TestEntry $L $script:Local $script:Setup1
        $First.Facts = New-TestFacts 'Contoso Ltd' 'Installer'
        $First.FactsVerified = $true
        $Second = Get-TestEntry $L $script:Local $script:Setup2
        $Second.Facts = New-TestFacts 'Fabrikam Inc' 'Installer'
        $Second.FactsVerified = $true
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 3
    }

    It 'folds two unmatched aged-out builds with the same verified CompanyName and ProductName' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Setup1 1 0 10), (New-Row $script:Local $script:Setup2 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        foreach ($Exe in @($script:Setup1, $script:Setup2))
        {
            $E = Get-TestEntry $L $script:Local $Exe
            $E.Facts = New-TestFacts 'Contoso Ltd' 'Installer'
            $E.FactsVerified = $true
        }
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 2
    }

    It 'never folds builds with no target and no verified facts' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Setup1 1 0 10), (New-Row $script:Local $script:Setup2 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        $Unverified = Get-TestEntry $L $script:Local $script:Setup2
        $Unverified.Facts = New-TestFacts 'Contoso Ltd' 'Installer'
        $Unverified.Facts.FactsVerified = $false
        $Unverified.FactsVerified = $false
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 3
    }

    It 'never folds unmatched builds whose verified facts have no CompanyName or ProductName' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Setup1 1 0 10), (New-Row $script:Local $script:Setup2 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        foreach ($Exe in @($script:Setup1, $script:Setup2))
        {
            $E = Get-TestEntry $L $script:Local $Exe
            $E.Facts = New-TestFacts '' ''
            $E.FactsVerified = $true
        }
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 3
    }

    It 'never folds a matched build into an unmatched one, or builds with different targets' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Local $script:Acro2 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        $First = Get-TestEntry $L $script:Local $script:Acro1
        $First.StoredTarget = New-TestStoredTarget
        $Second = Get-TestEntry $L $script:Local $script:Acro2
        $Second.Facts = New-TestFacts 'Adobe Inc.' 'Adobe Acrobat Reader'
        $Second.FactsVerified = $true
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 3

        $Second.StoredTarget = New-TestStoredTarget 'Adobe Acrobat DC*'
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 3
    }

    It 'never folds builds of different users' {
        $L = New-EmptyLedger
        Invoke-Merge $L @((New-Row $script:Local $script:Acro1 1 0 10), (New-Row $script:Other $script:Acro2 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        (Get-TestEntry $L $script:Local $script:Acro1).StoredTarget = New-TestStoredTarget
        (Get-TestEntry $L $script:Other $script:Acro2).StoredTarget = New-TestStoredTarget
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 3
    }

    It 'never folds Store package entries, which have no exe name' {
        $L = New-EmptyLedger
        $Package2 = 'Microsoft.WindowsCalculator_11.2401.0.0_x64__8wekyb3d8bbwe'
        Invoke-Merge $L @((New-Row $script:Local $script:Package 1 0 10), (New-Row $script:Local $Package2 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
        Invoke-AgeOut $L
        foreach ($Exe in @($script:Package, $Package2)) { (Get-TestEntry $L $script:Local $Exe).StoredTarget = New-TestStoredTarget }
        Invoke-AULedgerFold -Ledger $L
        $L.Entries.Count | Should -Be 3
    }

    Context 'Packaged SRUM IDs (D53 a)' {
        BeforeAll {
            function New-TestStoreTarget([string]$Name, [string]$Family)
            {
                return (ConvertTo-AUStoredTarget ([pscustomobject]@{
                            TargetPattern = $Name; TargetPublisher = 'Microsoft Corporation'; ResolvedAppName = $Name; ProductCode = $null; PackageFamily = $Family
                            MatchSection = 'PowerStacks'; MatchRuleId = 'ps-own-store'; RuleType = 'ownership'; EvidenceUsed = 'Verified'; RetainedFrom = $null
                        }))
            }
        }

        It 'folds an aged-out msedgewebview2.exe build of an older MSTeams package into the newer package''s build with the same ps-own-store target' {
            $Old = 'MSTeams_26288.2010.5326.3016_x64__8wekyb3d8bbwe!MSTeams!msedgewebview2.exe!2026/11/07:17:26:52!458403!'
            $New = 'MSTeams_26304.1207.5384.858_x64__8wekyb3d8bbwe!MSTeams!msedgewebview2.exe!2026/11/13:11:35:07!45a984!'
            $L = New-EmptyLedger
            Invoke-Merge $L @((New-Row $script:Local $Old 1 0 10), (New-Row $script:Local $New 2 1 6))
            foreach ($Exe in @($Old, $New)) { (Get-TestEntry $L $script:Local $Exe).StoredTarget = New-TestStoreTarget 'MSTeams' 'MSTeams_8wekyb3d8bbwe' }
            Invoke-Merge $L @(New-Row $script:Local $New 2 1 6)
            Invoke-AULedgerFold -Ledger $L
            $L.Entries.Count | Should -Be 1
            $E = Get-TestEntry $L $script:Local $New
            $E.ExeName | Should -BeExactly 'msedgewebview2.exe'
            $E.ArchivedFocus | Should -Be 10
            $E.FocusTotal | Should -Be 16
        }

        It 'never folds RuntimeBroker.exe builds of two different packages' {
            $Teams = 'MSTeams_26304.1207.5384.858_x64__8wekyb3d8bbwe!runtimebroker07f4358a809ac99a64a67c1!RuntimeBroker.exe!2059/09/25:22:12:04!25e3e!'
            $Claude = 'Claude_6.6395.0.0_x64__pzs8sxrjxfjjc!runtimebroker07f4358a809ac99a64a67c1!RuntimeBroker.exe!2059/09/25:22:12:04!25e3e!'
            $L = New-EmptyLedger
            Invoke-Merge $L @((New-Row $script:Local $Teams 1 0 10), (New-Row $script:Local $Claude 2 1 10), (New-Row $script:Local $script:Keeper 3 0 1))
            Invoke-AgeOut $L
            (Get-TestEntry $L $script:Local $Teams).StoredTarget = New-TestStoreTarget 'MSTeams' 'MSTeams_8wekyb3d8bbwe'
            (Get-TestEntry $L $script:Local $Claude).StoredTarget = New-TestStoreTarget 'Claude' 'Claude_pzs8sxrjxfjjc'
            Invoke-AULedgerFold -Ledger $L
            $L.Entries.Count | Should -Be 3
            (Get-TestEntry $L $script:Local $Teams).ExeName | Should -BeExactly 'runtimebroker.exe'
            (Get-TestEntry $L $script:Local $Claude).ExeName | Should -BeExactly 'runtimebroker.exe'
        }
    }
}

Describe 'Ledger file access (D18)' {
    BeforeAll {
        function Assert-ProtectedAcl([string]$Path)
        {
            $Acl = Get-Acl -LiteralPath $Path
            $Acl.AreAccessRulesProtected | Should -BeTrue
            $Rules = @($Acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
            $Rules.Count | Should -Be 2
            @($Rules | ForEach-Object { $_.IdentityReference.Value } | Sort-Object) | Should -Be @('S-1-5-18', 'S-1-5-32-544')
            foreach ($Rule in $Rules)
            {
                $Rule.AccessControlType | Should -Be 'Allow'
                $Rule.FileSystemRights | Should -Be ([Security.AccessControl.FileSystemRights]::FullControl)
                $Rule.IsInherited | Should -BeFalse
            }
        }
    }

    BeforeEach {
        $script:Path = Join-Path $TestDrive "AppUsage_ACL$([guid]::NewGuid().ToString('N').Substring(0, 8)).json"
    }

    It 'gives a new ledger file a protected DACL for SYSTEM and Administrators only' {
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Write-AULedger -Ledger $L -Path $script:Path
        Assert-ProtectedAcl $script:Path
    }

    It 'protects an existing ledger that had an inherited DACL when it replaces it' {
        [IO.File]::WriteAllText($script:Path, '{"SchemaVersion":3,"WatchingSince":null,"Entries":[]}')
        (Get-Acl -LiteralPath $script:Path).AreAccessRulesProtected | Should -BeFalse
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        Write-AULedger -Ledger $L -Path $script:Path
        Assert-ProtectedAcl $script:Path
        (Read-AULedger -Path $script:Path).Entries.Count | Should -Be 1
    }

    It 'logs only the reason and counts for an unreadable ledger, never its text: <Case>' -ForEach @(
        @{ Case = 'invalid JSON'; Reason = "it isn't valid JSON"; Text = '{"SchemaVersion":3,"WatchingSince":null,"Entries":[{"UserSid":"S-1-5-21-1-2-3-1001","ExeInfo":"\Device\HarddiskVolume3\Users\alice\AppData\Local\Secret\secret.exe","Counted":' }
        @{ Case = 'a repeated entry'; Reason = 'entry 2 of 2 repeats an earlier one'; Text = 'DUPLICATE' }
        @{ Case = 'a malformed entry'; Reason = "entry 1 of 1 isn't valid"; Text = 'BADDATE' }
    ) {
        function Write-CMTraceLog { param ([string]$Message, [string]$Component, [int]$Type) }
        $script:Logged = [Collections.Generic.List[string]]::new()
        Mock Write-CMTraceLog { $script:Logged.Add([string]$Message) }
        $Exe = '\Device\HarddiskVolume3\Users\alice\AppData\Local\Secret\secret.exe'
        if ($Text -eq 'DUPLICATE' -or $Text -eq 'BADDATE')
        {
            $L = New-EmptyLedger
            Invoke-Merge $L @(New-Row $script:Local $Exe 1 0 10)
            Write-AULedger -Ledger $L -Path $script:Path
            $Data = [IO.File]::ReadAllText($script:Path) | ConvertFrom-Json
            if ($Text -eq 'DUPLICATE') { $Data.Entries = @($Data.Entries[0], $Data.Entries[0]) }
            else { $Data.Entries[0].FirstSeen = 'C:\Users\alice\AppData\Local\Secret\secret.exe' }
            $Text = $Data | ConvertTo-Json -Depth 8 -Compress
        }
        [IO.File]::WriteAllText($script:Path, $Text)
        @((Read-AULedger -Path $script:Path).Status) | Should -Contain 'LedgerReset'
        $Line = @($script:Logged | Where-Object { $_ -like '*is unreadable*' })
        $Line.Count | Should -Be 1
        $Line[0] | Should -BeLike ("*($Reason; *characters)*")
        foreach ($Private in @('secret', 'alice', 'S-1-5-21')) { $Line[0] | Should -Not -BeLike "*$Private*" -Because $Private }
    }

    It 'protects the moved-aside copy of an unreadable ledger' {
        [IO.File]::WriteAllText($script:Path, 'not json')
        $null = Read-AULedger -Path $script:Path
        $Base = [IO.Path]::GetFileNameWithoutExtension($script:Path)
        $Aside = @(Get-ChildItem -Path $TestDrive -Filter "$Base.corrupt-*.json")
        $Aside.Count | Should -Be 1
        Assert-ProtectedAcl $Aside[0].FullName
    }

    It 'still writes the ledger when the DACL cannot be set' {
        Mock Set-AUProtectedAcl { throw 'acl failed' }
        $L = New-EmptyLedger
        Invoke-Merge $L @(New-Row $script:Local $script:Acro1 1 0 10)
        { Write-AULedger -Ledger $L -Path $script:Path } | Should -Not -Throw
        Should -Invoke Set-AUProtectedAcl -Times 1
        (Get-TestEntry (Read-AULedger -Path $script:Path) $script:Local $script:Acro1).FocusTotal | Should -Be 10
        Test-Path "$($script:Path).tmp" | Should -BeFalse
    }
}
