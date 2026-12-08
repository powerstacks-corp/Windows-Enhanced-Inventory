# Module-only code of PowerStacks.Intune.AppUsage (D56). The release build appends this file to the
# App Usage code (the inventory script's #region APPUSAGE) to make the module's .psm1. It is never
# part of an inventory script. Keep this file ASCII.

# The inventory script's own Write-CMTraceLog, given to Initialize-AUModule. A module can't see the
# functions or variables of the script that imported it, so the script hands its logger over.
$script:AUHostLog = $null

function Initialize-AUModule
{
    <#
.SYNOPSIS
    Connects the module to the inventory script that imported it, and says which App Usage code this is.
.DESCRIPTION
    The script calls it once, right after Import-Module. Until it's called, the module logs nothing.
    Returns Version ($script:AUVersion) and Interface ($script:AUInterface), so the script can check
    that the code it loaded is the code the manifest named.
.PARAMETER Log
    The script's Write-CMTraceLog, as ${function:Write-CMTraceLog}. The module calls it with the
    same parameters the App Usage code passes to Write-CMTraceLog.
#>
    param (
        [scriptblock]$Log
    )

    $script:AUHostLog = $Log
    return [pscustomobject]@{ Version = [string]$script:AUVersion; Interface = [int]$script:AUInterface }
}#endfunction

function Write-CMTraceLog
{
    <#
.SYNOPSIS
    The module's stand-in for the inventory script's logger: passes every call to the script's own
    Write-CMTraceLog, and does nothing before Initialize-AUModule. It never throws.
#>
    param (
        [Parameter(Position = 0)]
        [string]$Message,
        [Parameter(Position = 1)]
        [string]$Path,
        [string]$Component,
        [int]$Type,
        [switch]$WarningMsg,
        [switch]$ErrorMsg
    )

    if ($null -eq $script:AUHostLog) { return }
    try { & $script:AUHostLog @PSBoundParameters } catch { }
}#endfunction

Export-ModuleMember -Function @(
    'Initialize-AUModule'
    'Invoke-AppUsage'
    'Add-AUAppFields'
    'ConvertTo-AUExeUsageJson'
    'Send-AUInventoryRun'
    'Format-AUInventoryResponse'
    'Test-AUPermanentStatus'
)
