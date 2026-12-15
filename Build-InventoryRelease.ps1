<#
.SYNOPSIS
    Builds the published Intune_Windows_Inventory.ps1: validates and embeds our mapping rules and
    strips comments from the function regions. PowerStacks runs it; customers never do.

.DESCRIPTION
    Steps, in order. The build stops at the first failure, and a failed build leaves nothing in the
    output folder: the script is written to a temporary file there and moved into place only after
    every check passes.
      1. Validates the PowerStacks mappings file with the inventory script's own Test-AUMappings
         -Kind PowerStacks, so the build checks exactly what devices check. Each error is printed
         with its rule ID.
      2. Removes comments from #region functions and #region APPUSAGE, using the PowerShell
         tokenizer: only Comment tokens, so nothing inside a string changes. It keeps every
         #region and #endregion line and the BEGIN and END APPUSAGE MAPPINGS markers. Everything
         outside those two regions, including the header help (version history and LEGAL
         DISCLAIMER) and #region initialize with the customer settings guidance, is unchanged.
      3. Writes $script:AppUsageMappingsEmbedded (Base64 of the GZip-compressed mappings file)
         between the BEGIN and END APPUSAGE MAPPINGS markers.
      4. Checks the output: it parses; apart from comments, blank lines, and the embedded value, its
         tokens equal the source's one for one (kind, flags, and text), so stripping can't change
         what the script does; it keeps its regions, markers, and the text before #region
         functions; its App Usage region loads and Get-AUMappings reads the embedded rules; and it
         is within the 524,288-byte limit Intune puts on a remediation script (Task 0.3).
      5. Moves the output into place as UTF-8 without a BOM, with the source's line endings, then
         copies the rest of the release artifact set next to it: Test-AppUsageMappings.ps1,
         customer-mappings.example.json, and Set-IntuneRemediationDetectionScript.ps1 (the Graph
         upload helper), from the source script's folder.

    It prints our rules version and the output size against the limit. The published file is
    signed after the build, and the signature block adds to the size, so measure the signed file
    too.

    It also writes, next to the built script (D56):
      - <OutFile's name>_Modular.ps1, the modular script. Its App Usage region holds only the core
        blocks (# BEGIN / # END APPUSAGE CORE), and it loads the rest from the module. It must be
        200,000 bytes or less, the limit of the Intune admin center's file picker.
      - PowerStacks.Intune.AppUsage\<version>\, the module: the App Usage region plus
        AppUsage\AppUsage.Module.ps1, and the manifest from the AppUsage folder.
    The built script itself, the built-in script, has no module settings and an empty loader region.

    It never reads a customer mappings file: the only mappings it reads is the file named
    powerstacks-mappings.json, and a PowerStacks file can't hold a customer section.

    Relative paths are relative to the current PowerShell location.

    Exit codes:
      0  Built.
      1  The mappings file has errors, or the output is over the size limit.
      2  A file is missing or unusable (the source script, its regions or markers, the mappings
         file, or an artifact), or a check of the output failed.

.PARAMETER SourceScript
    The source Intune_Windows_Inventory.ps1, with an empty embedded value between the markers.

.PARAMETER MappingsPath
    Our mappings file. It must be named powerstacks-mappings.json.

.PARAMETER OutFile
    Where to write the built script, for example .\release\Intune_Windows_Inventory.ps1. It can't be
    the source script.

.PARAMETER ModuleSigner
    Who signs the PowerStacks.Intune.AppUsage module: a certificate thumbprint, or the ID of an
    Artifact Signing certificate profile. The build writes it as $AppUsageModuleSigner in the
    modular script. Without it the modular script keeps the placeholder and trusts no module.

    For a PowerStacks release, pass the ID of the PowerStacks certificate profile:
    1.3.6.1.4.1.311.97.759273147.622674762.985930130.612854526
    Every file PowerStacks signs carries this ID in the Enhanced Key Usage list of its signing
    certificate, whose signer name is PowerStacks Corporation. The ID isn't a secret.

.EXAMPLE
    .\Build-InventoryRelease.ps1 -SourceScript .\Intune_Windows_Inventory.ps1 -MappingsPath .\powerstacks-mappings.json -OutFile .\release\Intune_Windows_Inventory.ps1

.EXAMPLE
    .\Build-InventoryRelease.ps1 -SourceScript .\Intune_Windows_Inventory.ps1 -MappingsPath .\powerstacks-mappings.json -OutFile .\release\Intune_Windows_Inventory.ps1 -ModuleSigner 1.3.6.1.4.1.311.97.759273147.622674762.985930130.612854526

    A PowerStacks release build: the modular script trusts only a module signed with the PowerStacks certificate profile.
#>
param (
    [Parameter(Mandatory = $true)]
    [string]$SourceScript,

    [Parameter(Mandatory = $true)]
    [string]$MappingsPath,

    [Parameter(Mandatory = $true)]
    [string]$OutFile,

    [string]$ModuleSigner
)

$ErrorActionPreference = 'Stop'
$SizeLimit = 524288
$StripRegions = @('functions', 'APPUSAGE', 'APPUSAGELOADER')
# The modular script (D56): the limit of the Intune admin center's file picker, and its settings block.
$ModularLimit = 200000
$SettingsBegin = '# BEGIN APPUSAGE MODULE SETTINGS'
$SettingsEnd = '# END APPUSAGE MODULE SETTINGS'
$SignerLine = "`$AppUsageModuleSigner = '<stamped by the build>'"
$BeginMarker = '# BEGIN APPUSAGE MAPPINGS'
$EndMarker = '# END APPUSAGE MAPPINGS'
$EmptyAssignment = "`$script:AppUsageMappingsEmbedded = ''"
# The module (D56). Core blocks are the parts of the App Usage code the inventory needs when no
# module is loaded; the markers stay through the comment stripping and are then taken out.
$CoreBegin = '# BEGIN APPUSAGE CORE'
$CoreEnd = '# END APPUSAGE CORE'
$ModuleName = 'PowerStacks.Intune.AppUsage'
$ModuleCodeFile = 'AppUsage.Module.ps1'
$Companions = @('Test-AppUsageMappings.ps1', 'customer-mappings.example.json', 'Set-IntuneRemediationDetectionScript.ps1')
$StrictUtf8 = New-Object Text.UTF8Encoding($false, $true)
$RegionPattern = '(?ms)^#region APPUSAGE\r?\n(.*?)^#endregion APPUSAGE'
$script:TempFile = $null
$script:TempDir = $null
# The output folders this build created, deepest first, and the release files it wrote.
$script:CreatedDirs = New-Object 'System.Collections.Generic.List[string]'
$script:WrittenFiles = New-Object 'System.Collections.Generic.List[string]'
# Folders this build wrote whole (the module's version folder); a failed build removes them with their content.
$script:WrittenDirs = New-Object 'System.Collections.Generic.List[string]'

# Ends the build. A failed build removes its temporary file, the release files it wrote (the script
# and any companion, even a partial copy), and the output folders it made once they're empty, so
# nothing that looks like a release is left.
function Stop-Build([int]$Code, [string]$Message)
{
    try { if ($script:TempDir -and (Test-Path -LiteralPath $script:TempDir)) { [IO.Directory]::Delete($script:TempDir, $true) } } catch { Write-Output "Couldn't remove $($script:TempDir): $($_.Exception.Message)" }
    if ($Code -ne 0)
    {
        foreach ($Dir in $script:WrittenDirs)
        {
            try { if (Test-Path -LiteralPath $Dir) { [IO.Directory]::Delete($Dir, $true) } } catch { Write-Output "Couldn't remove ${Dir}: $($_.Exception.Message)" }
        }
        foreach ($File in @($script:TempFile) + @($script:WrittenFiles))
        {
            try { if ($File -and (Test-Path -LiteralPath $File)) { [IO.File]::Delete($File) } } catch { Write-Output "Couldn't remove ${File}: $($_.Exception.Message)" }
        }
        foreach ($Dir in $script:CreatedDirs)
        {
            try { if ((Test-Path -LiteralPath $Dir) -and -not (Get-ChildItem -LiteralPath $Dir -Force)) { [IO.Directory]::Delete($Dir) } } catch { Write-Output "Couldn't remove ${Dir}: $($_.Exception.Message)" }
        }
    }
    if ($Message) { Write-Output $Message }
    exit $Code
}

# Compares two script texts with comments, blank lines, and the embedded value left out. Returns
# $null when every other token matches in kind, flags, and text, or else the first difference.
function Compare-BuildTokens([string]$Before, [string]$After)
{
    $Lists = foreach ($Text in @($Before, $After))
    {
        $Tokens = $null
        $Errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$Tokens, [ref]$Errors)
        $Kept = New-Object 'System.Collections.Generic.List[object]'
        foreach ($Token in $Tokens)
        {
            if ($Token.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment) { continue }
            if ($Token.Kind -eq [System.Management.Automation.Language.TokenKind]::NewLine -and $Kept.Count -gt 0 -and
                $Kept[$Kept.Count - 1].Kind -eq [System.Management.Automation.Language.TokenKind]::NewLine) { continue }
            $Kept.Add($Token)
        }
        , $Kept
    }
    $Count = [Math]::Max($Lists[0].Count, $Lists[1].Count)
    for ($i = 0; $i -lt $Count; $i++)
    {
        if ($i -ge $Lists[0].Count -or $i -ge $Lists[1].Count) { return "the token count differs ($($Lists[0].Count) and $($Lists[1].Count))" }
        $A = $Lists[0][$i]
        $B = $Lists[1][$i]
        if ($A.Kind -ne $B.Kind -or $A.TokenFlags -ne $B.TokenFlags -or $A.Text -cne $B.Text)
        {
            return "source line $($A.Extent.StartLineNumber) ($($A.Kind) '$($A.Text)') became output line $($B.Extent.StartLineNumber) ($($B.Kind) '$($B.Text)')"
        }
    }
    return $null
}

# The commands a script text calls that it doesn't define and Windows PowerShell doesn't have, checked
# in a fresh runspace so nothing this build loaded counts. Provided: names the text may rely on its
# host for. Returns the names, or 'parse error: ...' in a one-item list.
function Get-BuildUnknownCommands([string]$Text, [string[]]$Provided = @())
{
    $Errors = $null
    $Ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$Errors)
    if ($Errors.Count -gt 0) { return @("parse error: $($Errors[0].Message) (line $($Errors[0].Extent.StartLineNumber))") }
    $Known = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($Name in $Provided) { [void]$Known.Add($Name) }
    foreach ($Function in $Ast.FindAll({ param ($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { [void]$Known.Add($Function.Name) }
    $Asked = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($Command in $Ast.FindAll({ param ($Node) $Node -is [System.Management.Automation.Language.CommandAst] }, $true))
    {
        $Name = $Command.GetCommandName()
        if ($Name -and -not $Known.Contains($Name)) { [void]$Asked.Add($Name) }
    }
    if ($Asked.Count -eq 0) { return @() }
    $Shell = [powershell]::Create()
    try
    {
        [void]$Shell.AddScript('param ([string[]]$Names) foreach ($Name in $Names) { if (-not (Get-Command -Name $Name -ErrorAction SilentlyContinue)) { $Name } }').AddArgument([string[]]@($Asked))
        return @($Shell.Invoke() | ForEach-Object { [string]$_ } | Sort-Object)
    }
    finally { $Shell.Dispose() }
}

# Inputs, relative to the current PowerShell location.
$Resolve = { param ([string]$Path) $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path) }
try
{
    $SourcePath = & $Resolve $SourceScript
    $MappingsFull = & $Resolve $MappingsPath
    $OutPath = & $Resolve $OutFile
}
catch { Stop-Build 2 "A path couldn't be resolved: $($_.Exception.Message)" }
if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) { Stop-Build 2 "The source script wasn't found: $SourcePath" }
if (-not (Test-Path -LiteralPath $MappingsFull -PathType Leaf)) { Stop-Build 2 "The mappings file wasn't found: $MappingsFull" }
if ([IO.Path]::GetFileName($MappingsFull) -ne 'powerstacks-mappings.json')
{
    Stop-Build 2 "The mappings file must be powerstacks-mappings.json; the build never reads any other mappings file: $MappingsFull"
}
$SourcePath = [IO.Path]::GetFullPath($SourcePath)
$OutPath = [IO.Path]::GetFullPath($OutPath)
if ([string]::Equals($OutPath, $SourcePath, [StringComparison]::OrdinalIgnoreCase)) { Stop-Build 2 "The output can't be the source script: $OutPath" }
$SourceDir = Split-Path -Parent $SourcePath
$OutDir = Split-Path -Parent $OutPath
$ModuleSourceDir = Join-Path $SourceDir 'AppUsage'
$ModuleCodePath = Join-Path $ModuleSourceDir $ModuleCodeFile
$ManifestPath = Join-Path $ModuleSourceDir "$ModuleName.psd1"
foreach ($File in @($ModuleCodePath, $ManifestPath))
{
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { Stop-Build 2 "The module file wasn't found: $File. The AppUsage folder must be next to the source script." }
}

try
{
    $SourceBytes = [IO.File]::ReadAllBytes($SourcePath)
    $Skip = 0
    if ($SourceBytes.Length -ge 3 -and $SourceBytes[0] -eq 0xEF -and $SourceBytes[1] -eq 0xBB -and $SourceBytes[2] -eq 0xBF) { $Skip = 3 }
    $Source = $StrictUtf8.GetString($SourceBytes, $Skip, $SourceBytes.Length - $Skip)
    $MappingsText = [IO.File]::ReadAllText($MappingsFull, $StrictUtf8)
    if ($MappingsText.Length -gt 0 -and $MappingsText[0] -eq [char]0xFEFF) { $MappingsText = $MappingsText.Substring(1) }
}
catch { Stop-Build 2 "A file couldn't be read as UTF-8: $($_.Exception.Message)" }

# The validator comes from the source script's App Usage region, loaded the way the tests and
# Test-AppUsageMappings.ps1 load it. Nothing in the inventory itself runs.
$Region = [regex]::Match($Source, $RegionPattern)
if (-not $Region.Success) { Stop-Build 2 "$SourcePath has no #region APPUSAGE." }
if (-not (Get-Command Write-CMTraceLog -ErrorAction SilentlyContinue))
{
    function Write-CMTraceLog { }
}
. ([scriptblock]::Create($Region.Groups[1].Value))
if (-not (Get-Command Test-AUMappings -ErrorAction SilentlyContinue)) { Stop-Build 2 "$SourcePath has no Test-AUMappings." }
# The signer for the modular script, checked with the script's own rule.
$StampSigner = ''
if ($PSBoundParameters.ContainsKey('ModuleSigner'))
{
    $SignerCheck = Test-AUSettings -Settings @{ CollectAppMetering = $true; AppUsageModuleSigner = $ModuleSigner } -Names @('CollectAppMetering', 'AppUsageModuleSigner')
    if (@($SignerCheck.Tokens).Count -gt 0) { Stop-Build 2 '-ModuleSigner must be a certificate thumbprint (40 characters, 0 to 9 and A to F) or the ID of one Artifact Signing certificate profile.' }
    $StampSigner = [string]$SignerCheck.Values['AppUsageModuleSigner']
}

# 1. Validate our rules.
try { $Mappings = $MappingsText | ConvertFrom-Json }
catch { Stop-Build 1 "$MappingsFull isn't valid JSON: $(Format-AUErrorText $_.Exception.Message)" }
$Problems = Test-AUMappings $Mappings -Kind PowerStacks
if ($Problems.Count -gt 0)
{
    Write-Output "$MappingsFull has errors, so nothing was built:"
    foreach ($Problem in $Problems) { Write-Output "  $Problem" }
    Stop-Build 1
}
$Identity = @($Mappings.powerStacks.identityRules | Where-Object { $null -ne $_ }).Count
$Classification = @($Mappings.powerStacks.classificationRules | Where-Object { $null -ne $_ }).Count
$Component = @($Mappings.powerStacks.componentRules | Where-Object { $null -ne $_ }).Count
Write-Output "PowerStacks mappings version $($Mappings.powerStacks.version): $Identity identity rules, $Classification classification rules, and $Component component rules."

# 2. Strip comments in the function regions.
$Tokens = $null
$ParseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$Tokens, [ref]$ParseErrors)
if ($ParseErrors.Count -gt 0) { Stop-Build 2 "$SourcePath doesn't parse: $($ParseErrors[0].Message) (line $($ParseErrors[0].Extent.StartLineNumber))" }

$Spans = @()
foreach ($Name in $StripRegions)
{
    $Starts = [regex]::Matches($Source, "(?m)^#region $Name\r?$")
    $Ends = [regex]::Matches($Source, "(?m)^#endregion $Name\r?$")
    if ($Starts.Count -ne 1 -or $Ends.Count -ne 1 -or $Ends[0].Index -lt $Starts[0].Index)
    {
        Stop-Build 2 "$SourcePath needs exactly one #region $Name followed by one #endregion $Name."
    }
    $Spans += , @(($Starts[0].Index + $Starts[0].Length), $Ends[0].Index)
}

$Removals = New-Object 'System.Collections.Generic.List[object]'
foreach ($Token in $Tokens)
{
    if ($Token.Kind -ne [System.Management.Automation.Language.TokenKind]::Comment) { continue }
    $Start = $Token.Extent.StartOffset
    $InSpan = $false
    foreach ($Span in $Spans) { if ($Start -ge $Span[0] -and $Token.Extent.EndOffset -le $Span[1]) { $InSpan = $true } }
    if (-not $InSpan) { continue }
    $Text = $Token.Text
    if ($Text -match '^#(end)?region\b' -or $Text -ceq $BeginMarker -or $Text -ceq $EndMarker -or $Text -ceq $CoreBegin -or $Text -ceq $CoreEnd) { continue }
    $Removals.Add($Token.Extent)
}

# Line by line. A removed comment becomes a space, so code on both sides stays apart. When the last
# removal on a line reaches its end, the spaces before it go too, unless that would leave a
# backtick at the end of the line (a new line continuation). A line a removal leaves blank goes
# with its line break, except after a line that ends in a backtick: there the line break ends the
# continued command, so the line stays as a blank line. The token comparison in step 4 checks all
# of this.
$Lines = New-Object Text.StringBuilder($Source.Length)
$Next = 0
$LineStart = 0
$PreviousContent = ''
while ($LineStart -lt $Source.Length)
{
    $Break = $Source.IndexOf("`n", $LineStart)
    $LineEnd = if ($Break -ge 0) { $Break + 1 } else { $Source.Length }
    $ContentEnd = $LineEnd
    if ($Break -ge 0) { $ContentEnd = $Break; if ($ContentEnd -gt $LineStart -and $Source[$ContentEnd - 1] -eq "`r") { $ContentEnd-- } }
    while ($Next -lt $Removals.Count -and $Removals[$Next].EndOffset -le $LineStart) { $Next++ }
    if ($Next -ge $Removals.Count -or $Removals[$Next].StartOffset -ge $ContentEnd)
    {
        [void]$Lines.Append($Source, $LineStart, $LineEnd - $LineStart)
        $PreviousContent = $Source.Substring($LineStart, $ContentEnd - $LineStart)
    }
    else
    {
        $Kept = New-Object Text.StringBuilder
        $At = $LineStart
        $k = $Next
        $ReachesEnd = $false
        while ($k -lt $Removals.Count -and $Removals[$k].StartOffset -lt $ContentEnd)
        {
            $From = [Math]::Max($Removals[$k].StartOffset, $LineStart)
            if ($From -gt $At) { [void]$Kept.Append($Source, $At, $From - $At) }
            if ($Removals[$k].EndOffset -ge $ContentEnd)
            {
                $ReachesEnd = $true
                $At = $ContentEnd
                break
            }
            [void]$Kept.Append(' ')
            $At = $Removals[$k].EndOffset
            $k++
        }
        if ($At -lt $ContentEnd) { [void]$Kept.Append($Source, $At, $ContentEnd - $At) }
        $Text = $Kept.ToString()
        if ($ReachesEnd)
        {
            $Trimmed = $Text.TrimEnd()
            if ($Trimmed.EndsWith('`')) { $Trimmed += ' ' }
            $Text = $Trimmed
        }
        if ($Text.Trim() -ne '')
        {
            [void]$Lines.Append($Text).Append($Source, $ContentEnd, $LineEnd - $ContentEnd)
            $PreviousContent = $Text
        }
        elseif ($PreviousContent.EndsWith('`'))
        {
            [void]$Lines.Append($Source, $ContentEnd, $LineEnd - $ContentEnd)
            $PreviousContent = ''
        }
    }
    $LineStart = $LineEnd
}
$Stripped = $Lines.ToString()

# 3. Embed our rules.
$Bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($MappingsText)
$Compressed = New-Object IO.MemoryStream
$Zip = New-Object IO.Compression.GZipStream($Compressed, [IO.Compression.CompressionMode]::Compress)
$Zip.Write($Bytes, 0, $Bytes.Length)
$Zip.Dispose()
$Embedded = [Convert]::ToBase64String($Compressed.ToArray())
$Block = [regex]::Matches($Stripped, "(?m)^$([regex]::Escape($BeginMarker))\r?\n(?<line>[^\r\n]*)\r?\n$([regex]::Escape($EndMarker))\r?$")
if ($Block.Count -ne 1) { Stop-Build 2 "$SourcePath needs exactly one $BeginMarker line, then the assignment line, then one $EndMarker line." }
$Assignment = $Block[0].Groups['line']
if ($Assignment.Value -cne $EmptyAssignment) { Stop-Build 2 "The line between the APPUSAGE MAPPINGS markers must be $EmptyAssignment in the source." }
$Output = $Stripped.Substring(0, $Assignment.Index) + "`$script:AppUsageMappingsEmbedded = '$Embedded'" + $Stripped.Substring($Assignment.Index + $Assignment.Length)

# 4. Check the output.
$OutTokens = $null
$OutErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($Output, [ref]$OutTokens, [ref]$OutErrors)
if ($OutErrors.Count -gt 0) { Stop-Build 2 "The built script doesn't parse: $($OutErrors[0].Message) (line $($OutErrors[0].Extent.StartLineNumber))" }
# The written text with the embedded value put back to empty, against the source.
$EmbeddedLine = "`$script:AppUsageMappingsEmbedded = '$Embedded'"
$Difference = Compare-BuildTokens $Source $Output.Remove($Assignment.Index, $EmbeddedLine.Length).Insert($Assignment.Index, $EmptyAssignment)
if ($Difference) { Stop-Build 2 "Stripping comments would change the script, so nothing was built: $Difference" }
$RegionLines = { param ([string]$Text) @([regex]::Matches($Text, '(?m)^#(end)?region\b.*?\r?$') | ForEach-Object { $_.Value.TrimEnd("`r") }) }
if (((& $RegionLines $Source) -join "`n") -cne ((& $RegionLines $Output) -join "`n")) { Stop-Build 2 'The built script lost a #region or #endregion line.' }
$Head = $Source.Substring(0, $Spans[0][0])
if (-not $Output.StartsWith($Head, [StringComparison]::Ordinal)) { Stop-Build 2 'The built script changed text before #region functions.' }

# 4b. The module and the core blocks (D56). The App Usage region, as built, is the module's code;
# the module-only file is appended to it. Then the core markers come out of both.
$MarkedRegion = [regex]::Match($Output, $RegionPattern).Groups[1].Value
$CoreBlocks = [regex]::Matches($MarkedRegion, "(?ms)^$([regex]::Escape($CoreBegin))\r?\n(.*?)^$([regex]::Escape($CoreEnd))\r?$")
$BeginCount = [regex]::Matches($Output, "(?m)^$([regex]::Escape($CoreBegin))\r?$").Count
$EndCount = [regex]::Matches($Output, "(?m)^$([regex]::Escape($CoreEnd))\r?$").Count
if ($CoreBlocks.Count -eq 0 -or $BeginCount -ne $CoreBlocks.Count -or $EndCount -ne $CoreBlocks.Count)
{
    Stop-Build 2 "$SourcePath needs its core blocks inside #region APPUSAGE, each a $CoreBegin line followed by a $CoreEnd line ($BeginCount begin, $EndCount end, $($CoreBlocks.Count) pairs)."
}
$CoreText = (@($CoreBlocks | ForEach-Object { $_.Groups[1].Value }) -join '')
$MarkerLines = "(?m)^(?:$([regex]::Escape($CoreBegin))|$([regex]::Escape($CoreEnd)))\r?\n"
$Output = [regex]::Replace($Output, $MarkerLines, '')
$EngineText = [regex]::Replace($MarkedRegion, $MarkerLines, '')
try
{
    $ModuleCode = [IO.File]::ReadAllText($ModuleCodePath, $StrictUtf8)
    $ManifestBytes = [IO.File]::ReadAllBytes($ManifestPath)
    $ManifestData = Import-PowerShellDataFile -LiteralPath $ManifestPath -ErrorAction Stop
}
catch { Stop-Build 2 "A module file couldn't be read: $($_.Exception.Message)" }
if (-not $EngineText.EndsWith("`n")) { $EngineText += "`r`n" }
$ModuleText = $EngineText + "`r`n" + $ModuleCode

$CodeVersion = [regex]::Match($EngineText, "(?m)^\`$script:AUVersion = '([^']+)'\r?`$")
if (-not $CodeVersion.Success) { Stop-Build 2 "The App Usage code has no `$script:AUVersion line." }
$ModuleVersion = $CodeVersion.Groups[1].Value
$ParsedVersion = $null
if (-not [version]::TryParse($ModuleVersion, [ref]$ParsedVersion) -or $ModuleVersion -notmatch '^\d+\.\d+\.\d+$') { Stop-Build 2 "`$script:AUVersion must be three numbers, such as 20.1.0: $ModuleVersion" }
if ([string]$ManifestData.ModuleVersion -cne $ModuleVersion) { Stop-Build 2 "The manifest's ModuleVersion, $($ManifestData.ModuleVersion), isn't `$script:AUVersion, $ModuleVersion." }
if ([string]$ManifestData.RootModule -cne "$ModuleName.psm1") { Stop-Build 2 "The manifest's RootModule must be $ModuleName.psm1." }
foreach ($Key in @('ScriptsToProcess', 'NestedModules', 'RequiredAssemblies', 'RequiredModules', 'TypesToProcess', 'FormatsToProcess'))
{
    if ($ManifestData.ContainsKey($Key)) { Stop-Build 2 "The manifest can't have ${Key}: the module loads only its own .psm1." }
}

$Unknown = @(Get-BuildUnknownCommands $ModuleText)
if ($Unknown.Count -gt 0) { Stop-Build 2 "The App Usage code calls a command that it doesn't define and Windows PowerShell doesn't have, so nothing was built: $($Unknown -join ', ')" }
$Unknown = @(Get-BuildUnknownCommands $CoreText @('Write-CMTraceLog'))
if ($Unknown.Count -gt 0) { Stop-Build 2 "A core block calls a command that isn't in core, so nothing was built: $($Unknown -join ', ')" }
if (@([Text.Encoding]::UTF8.GetBytes($ModuleText) | Where-Object { $_ -gt 127 }).Count -gt 0) { Stop-Build 2 'The module code must be ASCII.' }

# 4c. The two scripts (D56). The modular script: the App Usage region holds only core, the settings
# block loses its marker lines, and the signer is stamped. The built-in script: no settings block and
# an empty loader region.
$SettingsPattern = "(?ms)^$([regex]::Escape($SettingsBegin))\r?\n.*?^$([regex]::Escape($SettingsEnd))\r?\n"
$LoaderPattern = '(?ms)^#region APPUSAGELOADER\r?\n(.*?)^#endregion APPUSAGELOADER\r?$'
$InventoryPattern = '(?ms)^# region APPINVENTORY\r?\n(.*?)^# end region APPINVENTORY\r?$'
if ([regex]::Matches($Output, $SettingsPattern).Count -ne 1) { Stop-Build 2 "$SourcePath needs exactly one $SettingsBegin line followed by one $SettingsEnd line." }
if ([regex]::Matches($Output, $LoaderPattern).Count -ne 1) { Stop-Build 2 "$SourcePath needs exactly one #region APPUSAGELOADER followed by one #endregion APPUSAGELOADER." }
if ([regex]::Matches($Output, $InventoryPattern).Count -ne 1) { Stop-Build 2 "$SourcePath needs exactly one # region APPINVENTORY followed by one # end region APPINVENTORY." }
$RegionNow = [regex]::Match($Output, $RegionPattern).Groups[1]
$Modular = $Output.Substring(0, $RegionNow.Index) + $CoreText + $Output.Substring($RegionNow.Index + $RegionNow.Length)
$Modular = [regex]::Replace($Modular, "(?m)^(?:$([regex]::Escape($SettingsBegin))|$([regex]::Escape($SettingsEnd)))\r?\n", '')
if ([regex]::Matches($Modular, [regex]::Escape($SignerLine)).Count -ne 1) { Stop-Build 2 "The settings block must have exactly one line that starts with $SignerLine." }
# The loader passes the Gallery worker to a child PowerShell as one command-line argument in
# double quotation marks, so the worker itself can't hold one.
$WorkerMatches = [regex]::Matches($Modular, "(?ms)^\`$script:AUGalleryWorker = @'\r?\n(.*?)^'@\r?$")
if ($WorkerMatches.Count -ne 1) { Stop-Build 2 "$SourcePath needs exactly one `$script:AUGalleryWorker here-string in the loader." }
if ($WorkerMatches[0].Groups[1].Value.Contains('"')) { Stop-Build 2 'The Gallery worker ($script:AUGalleryWorker) holds a double quotation mark. It is passed to a child PowerShell as one argument, so use single quotation marks only.' }
# As released, the modular script downloads nothing: the four install settings ship off or blank.
foreach ($ShippedLine in @('$AppUsageInstallModule = $false', '$AppUsageKeepModuleLatest = $false', '$AppUsageCustomerHostedModule = $false', "`$AppUsageHostedModuleUrl = ''"))
{
    $ShippedName = $ShippedLine.Substring(0, $ShippedLine.IndexOf(' '))
    $AsShipped = [regex]::Matches($Modular, '(?m)^' + [regex]::Escape($ShippedLine) + ' # ').Count
    $AnyValue = [regex]::Matches($Modular, '(?m)^' + [regex]::Escape($ShippedName) + '\b').Count
    if ($AsShipped -ne 1 -or $AnyValue -ne 1) { Stop-Build 2 "The settings block must have exactly one $ShippedName line, and it must be the line a release ships with ($ShippedLine), because a released modular script downloads nothing until the customer turns that on." }
}
# The source script holds both the App Usage code and the loader, and PowerShell keeps the later of
# two functions with one name. So a name can't be in both, whatever each built script ends up with.
$FunctionNames = {
    param ([string]$Text)
    $Ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$null)
    @($Ast.FindAll({ param ($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
}
$LoaderFunctions = @(& $FunctionNames ([regex]::Match($Output, $LoaderPattern).Groups[1].Value))
$EngineFunctions = @(& $FunctionNames $EngineText)
$InBoth = @($LoaderFunctions | Where-Object { $EngineFunctions -contains $_ } | Sort-Object -Unique)
if ($InBoth.Count -gt 0) { Stop-Build 2 "The loader defines a function that the App Usage code also defines, so nothing was built: $($InBoth -join ', '). Give the loader's function another name." }
if ($StampSigner) { $Modular = $Modular.Replace($SignerLine, "`$AppUsageModuleSigner = '$StampSigner'") }
$Output = [regex]::Replace($Output, $SettingsPattern, '')
$LoaderNow = [regex]::Match($Output, $LoaderPattern).Groups[1]
$Output = $Output.Remove($LoaderNow.Index, $LoaderNow.Length)

foreach ($Pair in @(@('built-in', $Output), @('modular', $Modular)))
{
    $OutErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($Pair[1], [ref]$null, [ref]$OutErrors)
    if ($OutErrors.Count -gt 0) { Stop-Build 2 "The $($Pair[0]) script doesn't parse: $($OutErrors[0].Message) (line $($OutErrors[0].Extent.StartLineNumber))" }
}
# What the modular script's own App Usage parts call must be in the script or among the module's exports.
$ModularAst = [System.Management.Automation.Language.Parser]::ParseInput($Modular, [ref]$null, [ref]$null)
$ModularFunctions = @($ModularAst.FindAll({ param ($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name })
$ModularParts = [regex]::Match($Modular, $RegionPattern).Groups[1].Value + "`r`n" + [regex]::Match($Modular, $LoaderPattern).Groups[1].Value + "`r`n" + [regex]::Match($Modular, $InventoryPattern).Groups[1].Value
$Unknown = @(Get-BuildUnknownCommands $ModularParts (@($ModularFunctions) + @($ManifestData.FunctionsToExport)))
if ($Unknown.Count -gt 0) { Stop-Build 2 "The modular script calls a command that neither it nor the module's exports have, so nothing was built: $($Unknown -join ', ')" }
$ModularBytes = (New-Object Text.UTF8Encoding($false)).GetBytes($Modular)
if ($ModularBytes.Length -gt $ModularLimit) { Stop-Build 1 "Modular script: $($ModularBytes.Length) bytes, $($ModularBytes.Length - $ModularLimit) bytes over the $ModularLimit-byte limit of the Intune admin center's file picker, so nothing was built." }
$ModularPath = Join-Path $OutDir ([IO.Path]::GetFileNameWithoutExtension($OutPath) + '_Modular' + [IO.Path]::GetExtension($OutPath))

foreach ($Name in $Companions)
{
    if (-not (Test-Path -LiteralPath (Join-Path $SourceDir $Name) -PathType Leaf)) { Stop-Build 2 "The release artifact $Name wasn't found next to the source script." }
}
if (-not (Test-Path -LiteralPath $OutDir -PathType Container))
{
    # Every level that isn't there yet, deepest first, so a failed build can remove them all.
    $Missing = $OutDir
    while ($Missing -and -not (Test-Path -LiteralPath $Missing))
    {
        $script:CreatedDirs.Add($Missing)
        $Missing = Split-Path -Path $Missing -Parent
    }
    try { [void](New-Item -ItemType Directory -Path $OutDir -Force) }
    catch { Stop-Build 2 "The output folder couldn't be created: $($_.Exception.Message)" }
}
if (Test-Path -LiteralPath (Join-Path $OutDir 'customer-mappings.json')) { Stop-Build 2 "The output folder holds a customer-mappings.json. A release never ships one; use an empty folder: $OutDir" }

$OutBytes = (New-Object Text.UTF8Encoding($false)).GetBytes($Output)
$script:TempFile = Join-Path $OutDir ('.build-' + [guid]::NewGuid().ToString('N') + '.tmp')
try { [IO.File]::WriteAllBytes($script:TempFile, $OutBytes) }
catch { Stop-Build 2 "The release couldn't be written, so nothing was left: $($_.Exception.Message)" }

# The written file's App Usage region, loaded the way _Import.ps1 loads it, in a fresh runspace:
# Get-AUMappings must read the embedded rules.
$Written = [IO.File]::ReadAllText($script:TempFile, $StrictUtf8)
$BuiltRegion = [regex]::Match($Written, $RegionPattern)
if (-not $BuiltRegion.Success) { Stop-Build 2 'The built script has no #region APPUSAGE.' }
$Shell = [powershell]::Create()
try
{
    [void]$Shell.AddScript("function Write-CMTraceLog { }`r`n" + $BuiltRegion.Groups[1].Value + "`r`nGet-AUMappings -Embedded `$script:AppUsageMappingsEmbedded -BesideDir '' -CustomerPath ''")
    $Loaded = @($Shell.Invoke())
    $LoadErrors = @($Shell.Streams.Error)
}
catch { $Loaded = @(); $LoadErrors = @($_) }
finally { $Shell.Dispose() }
if ($LoadErrors.Count -gt 0) { Stop-Build 2 "The built script's App Usage region didn't load: $($LoadErrors[0])" }
$Check = $Loaded | Select-Object -Last 1
if ($null -eq $Check -or $Check.Source -ne 'Embedded' -or @($Check.Errors).Count -gt 0 -or $Check.PowerStacksVersion -cne [string]$Mappings.powerStacks.version -or
    @($Check.Mappings.powerStacks.identityRules).Count -ne $Identity -or @($Check.Mappings.powerStacks.classificationRules).Count -ne $Classification -or
    @($Check.Mappings.powerStacks.componentRules).Count -ne $Component)
{
    Stop-Build 2 "The built script's Get-AUMappings didn't read the embedded rules: $(@($Check.Errors) -join ' | ')"
}

# The module, written to a temporary folder under its real names, then imported in a fresh
# runspace: it must load, export exactly what the manifest lists, and answer with its version.
$script:TempDir = Join-Path $OutDir ('.build-' + [guid]::NewGuid().ToString('N'))
$TempModuleDir = Join-Path (Join-Path $script:TempDir $ModuleName) $ModuleVersion
try
{
    [void](New-Item -ItemType Directory -Path $TempModuleDir -Force)
    [IO.File]::WriteAllBytes((Join-Path $TempModuleDir "$ModuleName.psm1"), [Text.Encoding]::ASCII.GetBytes($ModuleText))
    [IO.File]::WriteAllBytes((Join-Path $TempModuleDir "$ModuleName.psd1"), $ManifestBytes)
}
catch { Stop-Build 2 "The module couldn't be written, so nothing was left: $($_.Exception.Message)" }
$Shell = [powershell]::Create()
try
{
    [void]$Shell.AddScript('param ([string]$Manifest, [string]$Name) Import-Module $Manifest -Force -ErrorAction Stop; $Answer = Initialize-AUModule -Log { }; (@(Get-Command -Module $Name | Sort-Object Name | ForEach-Object { $_.Name }) -join ",") + "|" + $Answer.Version + "|" + (Get-Module $Name).Version').AddArgument((Join-Path $TempModuleDir "$ModuleName.psd1")).AddArgument($ModuleName)
    $ModuleLoaded = @($Shell.Invoke())
    $ModuleErrors = @($Shell.Streams.Error)
}
catch { $ModuleLoaded = @(); $ModuleErrors = @($_) }
finally { $Shell.Dispose() }
if ($ModuleErrors.Count -gt 0) { Stop-Build 2 "The module didn't load: $($ModuleErrors[0])" }
$ExpectedAnswer = (@($ManifestData.FunctionsToExport | Sort-Object) -join ',') + "|$ModuleVersion|$ModuleVersion"
if ([string]($ModuleLoaded | Select-Object -Last 1) -cne $ExpectedAnswer) { Stop-Build 2 "The module's exports or version aren't what the manifest lists: $($ModuleLoaded | Select-Object -Last 1) (expected $ExpectedAnswer)" }

$Removed = $SourceBytes.Length - $Skip - (New-Object Text.UTF8Encoding($false)).GetByteCount($Stripped)
Write-Output "Removed $($Removals.Count) comments ($Removed bytes) from #region functions and #region APPUSAGE."
Write-Output "Embedded mappings: $($Embedded.Length) characters; the built script reads $Identity identity, $Classification classification, and $Component component rules."
$Left = $SizeLimit - $OutBytes.Length
if ($Left -lt 0) { Stop-Build 1 "Output: $($OutBytes.Length) bytes, $(-$Left) bytes over the $SizeLimit-byte limit (Task 0.3). Intune refuses it, so nothing was built." }

# 5. Move the output into place, then the rest of the release artifact set. Any failure here
# removes what this build wrote, so the script never ships without its companions.
try
{
    # A move in one folder is a rename, so a failed one leaves any earlier file there as it was.
    Move-Item -LiteralPath $script:TempFile -Destination $OutPath -Force
    $script:TempFile = $null
    $script:WrittenFiles.Add($OutPath)
    $script:WrittenFiles.Add($ModularPath)
    [IO.File]::WriteAllBytes($ModularPath, $ModularBytes)
    foreach ($Name in $Companions)
    {
        $From = Join-Path $SourceDir $Name
        $To = Join-Path $OutDir $Name
        if (-not [string]::Equals([IO.Path]::GetFullPath($From), [IO.Path]::GetFullPath($To), [StringComparison]::OrdinalIgnoreCase))
        {
            $script:WrittenFiles.Add($To)
            Copy-Item -LiteralPath $From -Destination $To -Force
        }
    }
    # The module's version folder, replaced whole.
    $ModuleOutDir = Join-Path (Join-Path $OutDir $ModuleName) $ModuleVersion
    if (-not (Test-Path -LiteralPath (Join-Path $OutDir $ModuleName))) { $script:CreatedDirs.Insert(0, (Join-Path $OutDir $ModuleName)) }
    if (Test-Path -LiteralPath $ModuleOutDir) { [IO.Directory]::Delete($ModuleOutDir, $true) }
    $script:WrittenDirs.Add($ModuleOutDir)
    [void](New-Item -ItemType Directory -Path (Join-Path $OutDir $ModuleName) -Force)
    Move-Item -LiteralPath $TempModuleDir -Destination $ModuleOutDir
}
catch { Stop-Build 2 "The release artifacts couldn't be written, so none were left: $($_.Exception.Message)" }
$ModuleBytes = (Get-ChildItem -LiteralPath $ModuleOutDir -File | Measure-Object -Property Length -Sum).Sum
Write-Output "Module: $ModuleName $ModuleVersion in $ModuleOutDir, $ModuleBytes bytes in 2 files."
Write-Output "Modular script: $($ModularBytes.Length) bytes of the $ModularLimit-byte limit of the Intune admin center's file picker, in $([IO.Path]::GetFileName($ModularPath)). Signer: $(if ($StampSigner) { $StampSigner } else { 'not set (the placeholder)' })."
Write-Output "Release artifacts in ${OutDir}: $([IO.Path]::GetFileName($OutPath)), $($Companions -join ', ')."
Write-Output "Output: $($OutBytes.Length) bytes of the $SizeLimit-byte limit (Task 0.3), $Left bytes left for the signature block. Measure the signed file."
Stop-Build 0
