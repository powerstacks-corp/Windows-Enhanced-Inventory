<#
.SYNOPSIS
    Measures App Usage coverage in one device run: the share of Win32 apps with an executable mapped (the D53 bar).
.DESCRIPTION
    Not a Pester test. Reads a JSON object with the run's decoded InstalledApps array (property apps or
    InstalledApps, required) and, optionally, its ExeUsage array (property exes or ExeUsage, only counted).
    That is the shape Expand-AppUsageBlob.ps1 gives when a run is saved with
    [pscustomobject]@{ apps = $Run.InstalledApps; exes = $Run.ExeUsage } | ConvertTo-Json -Depth 6.
    Read-only: it never writes a file.

    Counting (Ruling 17):
    - Win32 apps are the apps with AppType Win32. Component apps are left out of the counted apps.
    - Mapped is Used, RanNotUsed, NotUsed, or Ambiguous.
    - The old token NotCovered counts as NoExeMapped. A null or empty status counts as Blank: not
      mapped, and listed in BlankApps.
    - Any other status value isn't one it knows: it counts as not mapped, gets its own StatusCounts
      entry, and is listed in OtherStatusApps, so a misspelled or new token can't lower coverage
      unseen.
    - A -UsedApps pattern is matched with -like against AppName over every app type. It's Ok when it
      matches at least one app and every match reads Used.
    - The bar is met when MappedPercent is at least MinPercent and every -UsedApps check is Ok.
.PARAMETER Path
    The run JSON file.
.PARAMETER UsedApps
    App names (wildcards allowed) the device's user uses; each must read Used. Commas separate
    patterns inside one value too, because powershell.exe -File passes 'a','b' as the one string 'a,b'.
.PARAMETER MinPercent
    The coverage bar, in percent. Default 80.
.PARAMETER Text
    Print report lines instead of returning the result object.
.OUTPUTS
    One object with Path, Win32Apps, ComponentApps, CountedApps, MappedApps, MappedPercent, MinPercent,
    BarMet, StatusCounts, UsedAppChecks, NoExeMappedApps, BlankApps, OtherStatusApps, and ExeRows; or
    report lines with -Text.
    Exit code 0 when the bar is met, 1 when it isn't, 2 when it couldn't measure: the file can't be
    read or has no Win32 apps, or an unexpected error stopped it. The reason goes to the error stream.
.EXAMPLE
    powershell.exe -NoProfile -File tests\AppUsage\coverage\Measure-AUCoverage.ps1 -Path .\run.json -UsedApps 'Microsoft Teams*', 'Telegram*' -Text
#>
param (
    [Parameter(Mandatory = $true)]
    [string]$Path,
    [string[]]$UsedApps = @(),
    [double]$MinPercent = 80,
    [switch]$Text
)

$ErrorActionPreference = 'Stop'

# Exit 2 always means it couldn't measure. The error stream, not the console, so a caller can capture
# or discard the reason.
function Stop-AUCoverage([string]$Message)
{
    Write-Error -Message "Measure-AUCoverage: $Message" -ErrorAction Continue
    exit 2
}

# Any other terminating error is also "couldn't measure", never exit 1 ("bar not met").
trap { Stop-AUCoverage "unexpected error: $($_.Exception.Message)" }

function Get-AUCoverageProperty($Object, [string[]]$Names)
{
    foreach ($Name in $Names)
    {
        $Property = $Object.PSObject.Properties[$Name]
        if ($null -ne $Property) { return , $Property }
    }
    return $null
}

try
{
    $Resolved = (Resolve-Path -LiteralPath $Path).ProviderPath
    $Json = [IO.File]::ReadAllText($Resolved, [Text.Encoding]::UTF8)
    $Run = $Json | ConvertFrom-Json
}
catch
{
    Stop-AUCoverage "can't read $Path as JSON: $($_.Exception.Message)"
}

if ($null -eq $Run -or $Run -is [array]) { Stop-AUCoverage "$Path isn't a JSON object" }
$AppsProperty = Get-AUCoverageProperty $Run @('apps', 'InstalledApps')
if ($null -eq $AppsProperty) { Stop-AUCoverage "$Path has no apps or InstalledApps array" }
$Apps = @($AppsProperty.Value | Where-Object { $null -ne $_ })
$ExesProperty = Get-AUCoverageProperty $Run @('exes', 'ExeUsage')
$ExeRows = if ($null -eq $ExesProperty) { 0 } else { @($ExesProperty.Value | Where-Object { $null -ne $_ }).Count }

$MappedStatuses = @('Used', 'RanNotUsed', 'NotUsed', 'Ambiguous')
$StatusOf = {
    param ($App)
    $Status = [string]$App.AppUsageStatus
    if ([string]::IsNullOrWhiteSpace($Status)) { return 'Blank' }
    if ($Status -eq 'NotCovered') { return 'NoExeMapped' }
    return $Status
}
$LabelOf = { param ($App) '{0} | {1}' -f $App.AppName, $App.AppPublisher }

$Win32 = @($Apps | Where-Object { $_.AppType -eq 'Win32' })
if ($Win32.Count -eq 0) { Stop-AUCoverage "$Path has no Win32 apps" }

$StatusCounts = [ordered]@{}
foreach ($Name in @('Used', 'RanNotUsed', 'Ambiguous', 'Component', 'NotUsed', 'NoExeMapped', 'Blank')) { $StatusCounts[$Name] = 0 }
$NoExeMapped = New-Object 'System.Collections.Generic.List[string]'
$Blank = New-Object 'System.Collections.Generic.List[string]'
$OtherApps = New-Object 'System.Collections.Generic.List[string]'
$Other = @{}
foreach ($App in $Win32)
{
    $Status = & $StatusOf $App
    if ($StatusCounts.Contains($Status)) { $StatusCounts[$Status]++ }
    else
    {
        $Other[$Status] = 1 + [int]$Other[$Status]
        $OtherApps.Add(('{0} = {1}' -f (& $LabelOf $App), $Status))
    }
    if ($Status -eq 'NoExeMapped') { $NoExeMapped.Add((& $LabelOf $App)) }
    elseif ($Status -eq 'Blank') { $Blank.Add((& $LabelOf $App)) }
}
foreach ($Name in @($Other.Keys | Sort-Object)) { $StatusCounts[$Name] = $Other[$Name] }

$ComponentApps = $StatusCounts['Component']
$CountedApps = $Win32.Count - $ComponentApps
$MappedApps = 0
foreach ($Name in $MappedStatuses) { $MappedApps += $StatusCounts[$Name] }
$MappedPercent = if ($CountedApps -gt 0) { [Math]::Round(100 * $MappedApps / $CountedApps, 1) } else { [double]0 }

$Patterns = @($UsedApps | ForEach-Object { ([string]$_).Split(',') } | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
$Checks = @(foreach ($Pattern in $Patterns)
    {
        $Matched = @($Apps | Where-Object { [string]$_.AppName -like $Pattern })
        $Statuses = @($Matched | ForEach-Object { & $StatusOf $_ })
        [pscustomobject]@{
            Pattern  = $Pattern
            Matches  = $Matched.Count
            Apps     = @($Matched | ForEach-Object { & $LabelOf $_ })
            Statuses = $Statuses
            Ok       = ($Matched.Count -gt 0 -and @($Statuses | Where-Object { $_ -ne 'Used' }).Count -eq 0)
        }
    })

$BarMet = ($MappedPercent -ge $MinPercent -and @($Checks | Where-Object { -not $_.Ok }).Count -eq 0)

$Result = [pscustomobject]@{
    Path            = $Resolved
    Win32Apps       = $Win32.Count
    ComponentApps   = $ComponentApps
    CountedApps     = $CountedApps
    MappedApps      = $MappedApps
    MappedPercent   = $MappedPercent
    MinPercent      = $MinPercent
    BarMet          = $BarMet
    StatusCounts    = $StatusCounts
    UsedAppChecks   = $Checks
    NoExeMappedApps = @($NoExeMapped | Sort-Object)
    BlankApps       = @($Blank | Sort-Object)
    OtherStatusApps = @($OtherApps | Sort-Object)
    ExeRows         = $ExeRows
}

if ($Text)
{
    "Run: $($Result.Path)"
    "Win32 apps: $($Result.Win32Apps); Component: $($Result.ComponentApps); counted: $($Result.CountedApps); executable rows: $($Result.ExeRows)"
    "Mapped: $($Result.MappedApps) of $($Result.CountedApps) ($($Result.MappedPercent)%); bar $($Result.MinPercent)%"
    'Status counts (Win32): ' + (($Result.StatusCounts.GetEnumerator() | ForEach-Object { "$($_.Key) $($_.Value)" }) -join ', ')
    foreach ($Check in $Result.UsedAppChecks)
    {
        $Verdict = if ($Check.Ok) { 'OK' } else { 'FAIL' }
        $Seen = if ($Check.Matches -eq 0) { 'no match' } else { @(for ($i = 0; $i -lt $Check.Matches; $i++) { "$($Check.Apps[$i]) = $($Check.Statuses[$i])" }) -join '; ' }
        "Used app check ${Verdict}: '$($Check.Pattern)': $Seen"
    }
    "NoExeMapped apps ($($Result.NoExeMappedApps.Count)):"
    foreach ($Label in $Result.NoExeMappedApps) { "  $Label" }
    if ($Result.BlankApps.Count -gt 0)
    {
        "Blank-status apps ($($Result.BlankApps.Count)):"
        foreach ($Label in $Result.BlankApps) { "  $Label" }
    }
    if ($Result.OtherStatusApps.Count -gt 0)
    {
        "Apps with an unknown status ($($Result.OtherStatusApps.Count)):"
        foreach ($Label in $Result.OtherStatusApps) { "  $Label" }
    }
    $Verdict = if ($Result.BarMet) { 'MET' } else { 'NOT MET' }
    "Bar: $Verdict"
}
else
{
    $Result
}

if ($BarMet) { exit 0 }
exit 1
