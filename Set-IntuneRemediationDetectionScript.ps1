#Requires -Version 5.1
<#
.SYNOPSIS
  Uploads a detection script to an existing Intune remediation through Microsoft Graph.

.DESCRIPTION
  The Intune admin center only accepts remediation scripts up to 200,000 bytes, through its
  file picker. Microsoft Graph accepts detection scripts up to 524,288 bytes. Use this script
  to put a larger detection script, such as the PowerStacks inventory script version 20, on a
  remediation you already created.

  The script:
    1. Checks the file: it must exist, be 524,288 bytes or less, and parse as PowerShell
       without errors.
    2. Signs in to Microsoft Graph with the DeviceManagementScripts.ReadWrite.All
       permission, and finds the remediation by ID or by name.
    3. Stops without changes when the remediation already has the same detection script.
    4. Saves the current detection script to a backup file.
    5. Replaces the detection script. Nothing else on the remediation changes: the
       remediation script, run-as account, 64-bit setting, signature check, assignments
       and schedules stay as they are.
    6. Reads the remediation back and checks that the stored script is identical to the file.

  The script never prints script content. A detection script can hold settings such as
  keys, so keep the backup files as safe as the script itself.

  Devices pick up the new script the next time the Intune Management Extension syncs, and
  run it at the next scheduled time.

  Requires the Microsoft.Graph.Authentication module
  (Install-Module Microsoft.Graph.Authentication -Scope CurrentUser) and an account that can
  manage remediations, for example an Intune Administrator.

.PARAMETER Path
  Path of the detection script file to upload.

.PARAMETER RemediationId
  ID of the remediation. It's the GUID after /id/ in the remediation's admin center URL.

.PARAMETER RemediationName
  Display name of the remediation. Use it instead of -RemediationId. The name must match
  exactly one remediation.

.PARAMETER TenantId
  Tenant ID or primary domain to sign in to. When omitted, Graph uses your account's home tenant.

.PARAMETER Description
  New description for the remediation. When omitted, the description doesn't change.

.PARAMETER BackupDirectory
  Folder for the backup file. Defaults to the folder that holds the file in -Path.

.EXAMPLE
  .\Set-IntuneRemediationDetectionScript.ps1 -Path .\Intune_Windows_Inventory.ps1 -RemediationId <remediation ID> -WhatIf

.EXAMPLE
  .\Set-IntuneRemediationDetectionScript.ps1 -Path .\Intune_Windows_Inventory.ps1 -RemediationName "PowerStacks Inventory" -TenantId contoso.onmicrosoft.com

.NOTES
  ########### LEGAL DISCLAIMER ###########
  This script is provided "as is" without warranty of any kind, either express or implied, including but not limited
  to the implied warranties of merchantability and/or fitness for a particular purpose. The author shall not be
  liable for any damages arising from the use of this script.
#>

[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'ById')]
param(
  [Parameter(Mandatory)]
  [string]$Path,

  [Parameter(Mandatory, ParameterSetName = 'ById')]
  [ValidatePattern('^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')]
  [string]$RemediationId,

  [Parameter(Mandatory, ParameterSetName = 'ByName')]
  [string]$RemediationName,

  [string]$TenantId,

  [string]$Description,

  [string]$BackupDirectory
)

$ErrorActionPreference = 'Stop'
$GraphLimitBytes = 524288
$Base = 'https://graph.microsoft.com/beta/deviceManagement/deviceHealthScripts'

function Get-Sha256([byte[]]$Bytes) {
  $hasher = [Security.Cryptography.SHA256]::Create()
  try { return -join ($hasher.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) }
  finally { $hasher.Dispose() }
}

function Stop-Script([string]$Message) {
  Write-Host "ERROR: $Message" -ForegroundColor Red
  exit 1
}

# 1. Check the file.
if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Stop-Script "File not found: $Path" }
$fullPath = (Resolve-Path -LiteralPath $Path).ProviderPath
$bytes = [IO.File]::ReadAllBytes($fullPath)
if ($bytes.Length -eq 0) { Stop-Script "The file is empty: $fullPath" }
if ($bytes.Length -gt $GraphLimitBytes) {
  Stop-Script "The file is $($bytes.Length) bytes. Intune accepts detection scripts up to $GraphLimitBytes bytes."
}
$tokens = $null; $parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($fullPath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors -and $parseErrors.Count) {
  Stop-Script "The file has $($parseErrors.Count) PowerShell parse error(s); the first is on line $($parseErrors[0].Extent.StartLineNumber): $($parseErrors[0].Message)"
}
$newHash = Get-Sha256 $bytes
Write-Host "File: $fullPath"
Write-Host "  $($bytes.Length) bytes, SHA-256 $newHash"

# 2. Sign in and find the remediation.
if (-not (Get-Module -ListAvailable -Name Microsoft.Graph.Authentication)) {
  Stop-Script 'Install the Microsoft.Graph.Authentication module first: Install-Module Microsoft.Graph.Authentication -Scope CurrentUser'
}
# -WhatIf applies to the remediation change only, not to loading the module or signing in.
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module Microsoft.Graph.Authentication
$connect = @{ Scopes = 'DeviceManagementScripts.ReadWrite.All'; NoWelcome = $true }
if ($TenantId) { $connect.TenantId = $TenantId }
Connect-MgGraph @connect
$WhatIfPreference = $whatIf
$ctx = Get-MgContext
Write-Host "Signed in as $($ctx.Account) (tenant $($ctx.TenantId))"

if ($PSCmdlet.ParameterSetName -eq 'ByName') {
  $escaped = $RemediationName.Replace("'", "''")
  $filter = [uri]::EscapeDataString("displayName eq '$escaped'")
  $found = @((Invoke-MgGraphRequest GET "$($Base)?`$filter=$filter&`$select=id,displayName").value)
  if ($found.Count -eq 0) { Stop-Script "No remediation is named '$RemediationName'." }
  if ($found.Count -gt 1) { Stop-Script "$($found.Count) remediations are named '$RemediationName'. Use -RemediationId instead." }
  $RemediationId = $found[0].id
}

try {
  $current = Invoke-MgGraphRequest GET "$Base/$RemediationId"
} catch {
  Stop-Script "Couldn't read remediation $($RemediationId): $($_.Exception.Message)"
}
if ($current.isGlobalScript) { Stop-Script "'$($current.displayName)' is a Microsoft remediation and can't be changed." }
$oldBytes = if ($current.detectionScriptContent) { [Convert]::FromBase64String($current.detectionScriptContent) } else { [byte[]]@() }
$oldHash = Get-Sha256 $oldBytes
Write-Host "Remediation: $($current.displayName) ($RemediationId)"
Write-Host "  Current detection script: $($oldBytes.Length) bytes, SHA-256 $oldHash, version $($current.version)"

# 3. Nothing to do when the script is already current.
if ($oldHash -eq $newHash -and -not $Description) {
  Write-Host 'The remediation already has this detection script. Nothing changed.' -ForegroundColor Green
  exit 0
}

if (-not $PSCmdlet.ShouldProcess("$($current.displayName) ($RemediationId)", 'Replace the detection script')) { exit 0 }

# 4. Back up the current detection script.
if (-not $BackupDirectory) { $BackupDirectory = Split-Path -Parent $fullPath }
if (-not (Test-Path -LiteralPath $BackupDirectory)) { New-Item -ItemType Directory -Path $BackupDirectory | Out-Null }
$backup = Join-Path $BackupDirectory ("backup-{0}-{1}-detection.ps1" -f (Get-Date).ToUniversalTime().ToString('yyyyMMddHHmmss'), $RemediationId)
[IO.File]::WriteAllBytes($backup, $oldBytes)
Write-Host "  Backed up the current detection script to $backup"

# 5. Replace the detection script.
$patch = @{ detectionScriptContent = [Convert]::ToBase64String($bytes) }
if ($Description) { $patch.description = $Description }
try {
  Invoke-MgGraphRequest PATCH "$Base/$RemediationId" -Body ($patch | ConvertTo-Json) -ContentType 'application/json' | Out-Null
} catch {
  Stop-Script "The update failed: $($_.Exception.Message) $($_.ErrorDetails.Message)"
}

# 6. Read it back and compare.
$after = Invoke-MgGraphRequest GET "$Base/$RemediationId"
$storedBytes = [Convert]::FromBase64String($after.detectionScriptContent)
$storedHash = Get-Sha256 $storedBytes
Write-Host "  Stored detection script: $($storedBytes.Length) bytes, SHA-256 $storedHash, version $($after.version)"
if ($storedHash -ne $newHash) {
  Stop-Script "The stored script doesn't match the file. To put the previous script back, run this script with -Path `"$backup`"."
}
$same = ($after.runAsAccount -eq $current.runAsAccount) -and ($after.runAs32Bit -eq $current.runAs32Bit) -and
        ($after.enforceSignatureCheck -eq $current.enforceSignatureCheck) -and
        ($after.remediationScriptContent -eq $current.remediationScriptContent)
if (-not $same) { Write-Warning 'Another setting on the remediation changed during the update. Check it in the Intune admin center.' }
Write-Host 'Done. Devices run the new script after their next Intune sync, at the next scheduled time.' -ForegroundColor Green
exit 0
