[CmdletBinding()]
param(
    [string]$ClaudeHome = (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.claude'),
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$markerStart = '<!-- SEAGULL-CLAUDE-ADAPTER:BEGIN -->'
$markerEnd = '<!-- SEAGULL-CLAUDE-ADAPTER:END -->'
$ClaudeHome = [IO.Path]::GetFullPath($ClaudeHome)
$statePath = Join-Path $ClaudeHome 'seagull-claude-adapter\state.json'

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content
    )
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

function Get-FileHashValue {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) {
    throw "Adapter state not found: $statePath"
}

$state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
$targetInstructions = [string]$state.claude.path
if (Test-Path -LiteralPath $targetInstructions -PathType Leaf) {
    $current = Get-Content -LiteralPath $targetInstructions -Raw -Encoding UTF8
    $startIndex = $current.IndexOf($markerStart, [StringComparison]::Ordinal)
    $endIndex = $current.IndexOf($markerEnd, [StringComparison]::Ordinal)
    if ($startIndex -ge 0 -and $endIndex -ge $startIndex) {
        $afterIndex = $endIndex + $markerEnd.Length
        $remaining = ($current.Substring(0, $startIndex) + $current.Substring($afterIndex)).Trim()
        Write-Host "[$(if ($DryRun) { 'DRY-RUN' } else { 'UNINSTALL' })] $targetInstructions"
        if (-not $DryRun) {
            if ([string]::IsNullOrWhiteSpace($remaining) -and [bool]$state.claude.originalExists -and
                (Test-Path -LiteralPath ([string]$state.claude.originalBackup) -PathType Leaf)) {
                Copy-Item -LiteralPath ([string]$state.claude.originalBackup) -Destination $targetInstructions -Force
            }
            elseif ([string]::IsNullOrWhiteSpace($remaining)) {
                Remove-Item -LiteralPath $targetInstructions -Force
            }
            else {
                Write-Utf8NoBom -Path $targetInstructions -Content ($remaining + "`n")
            }
        }
    }
    else {
        Write-Warning "Managed instruction block is absent; leaving $targetInstructions unchanged."
    }
}

foreach ($skill in @($state.skills)) {
    $target = [string]$skill.path
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        continue
    }

    $currentHash = Get-FileHashValue -Path $target
    if ($currentHash -ne [string]$skill.installedHash) {
        Write-Warning "Skill changed after installation; leaving it unchanged: $target"
        continue
    }

    Write-Host "[$(if ($DryRun) { 'DRY-RUN' } else { 'UNINSTALL' })] $target"
    if (-not $DryRun) {
        $backup = [string]$skill.originalBackup
        if ([bool]$skill.originalExists -and -not [string]::IsNullOrWhiteSpace($backup) -and
            (Test-Path -LiteralPath $backup -PathType Leaf)) {
            Copy-Item -LiteralPath $backup -Destination $target -Force
        }
        else {
            Remove-Item -LiteralPath $target -Force
            $parent = Split-Path -Parent $target
            if ((Test-Path -LiteralPath $parent -PathType Container) -and
                (Get-ChildItem -LiteralPath $parent -Force | Measure-Object).Count -eq 0) {
                Remove-Item -LiteralPath $parent -Force
            }
        }
    }
}

if (-not $DryRun) {
    Remove-Item -LiteralPath $statePath -Force
    $stateDirectory = Split-Path -Parent $statePath
    if ((Get-ChildItem -LiteralPath $stateDirectory -Force | Measure-Object).Count -eq 0) {
        Remove-Item -LiteralPath $stateDirectory -Force
    }
    Write-Host 'Seagull Claude adapter uninstalled.'
}
else {
    Write-Host 'Dry run complete; no files were changed.'
}
