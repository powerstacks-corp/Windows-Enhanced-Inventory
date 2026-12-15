# Dot-source this file from a Pester BeforeAll block. It loads only the APPUSAGE region of the
# inventory script (function definitions and $script: constants) into the caller's scope, so the
# tests never run the inventory itself.
$AUScriptPath = Join-Path $PSScriptRoot '..\..\Intune_Windows_Inventory.ps1'
$AUScriptText = [IO.File]::ReadAllText((Resolve-Path $AUScriptPath).Path, [Text.Encoding]::UTF8)
$AURegionMatch = [regex]::Match($AUScriptText, '(?ms)^#region APPUSAGE\r?\n(.*?)^#endregion APPUSAGE')
if (-not $AURegionMatch.Success) { throw "APPUSAGE region not found in $AUScriptPath" }
$AURegionText = $AURegionMatch.Groups[1].Value
# Region functions log with Write-CMTraceLog, which lives outside the region. Stand in a silent
# no-op that accepts any arguments, unless a test has already defined one.
if (-not (Get-Command Write-CMTraceLog -ErrorAction SilentlyContinue)) {
    function Write-CMTraceLog { }
}
. ([scriptblock]::Create($AURegionText))

# Test helpers for a ledger entry's counted records (Counted: for each SRUM epoch, the focus seconds
# counted for each AutoIncId).
# The records as text, '<epoch>|<AutoIncId>=<focus seconds>' in epoch order and ID order.
function Get-TestCounted([pscustomobject]$Entry)
{
    $Parts = foreach ($Epoch in @($Entry.Counted.Keys | Sort-Object))
    {
        foreach ($Id in @($Entry.Counted[$Epoch].Keys | Sort-Object)) { "$Epoch|$Id=$($Entry.Counted[$Epoch][$Id])" }
    }
    return (@($Parts) -join ' ')
}

# The same for the input seconds (CountedInput).
function Get-TestCountedInput([pscustomobject]$Entry)
{
    $Parts = foreach ($Epoch in @($Entry.CountedInput.Keys | Sort-Object))
    {
        foreach ($Id in @($Entry.CountedInput[$Epoch].Keys | Sort-Object)) { "$Epoch|$Id=$($Entry.CountedInput[$Epoch][$Id])" }
    }
    return (@($Parts) -join ' ')
}

# A CountedInput value for a Counted value: the same epochs and AutoIncIds, with 0 input seconds each.
function New-TestCountedInput([Collections.IDictionary]$Counted)
{
    $CountedInput = @{}
    foreach ($Epoch in $Counted.Keys)
    {
        $Table = [Collections.Generic.Dictionary[long, double]]::new()
        foreach ($Id in $Counted[$Epoch].Keys) { $Table[[long]$Id] = [double]0 }
        $CountedInput[$Epoch] = $Table
    }
    return $CountedInput
}

# A Counted value from @{ <epoch> = @{ <AutoIncId> = <focus seconds> } }.
function New-TestCounted([hashtable]$Epochs)
{
    $Counted = @{}
    foreach ($Epoch in $Epochs.Keys)
    {
        $Table = [Collections.Generic.Dictionary[long, double]]::new()
        foreach ($Id in $Epochs[$Epoch].Keys) { $Table[[long]$Id] = [double]$Epochs[$Epoch][$Id] }
        $Counted[$Epoch] = $Table
    }
    return $Counted
}
