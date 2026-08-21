[CmdletBinding()]
param(
    [string]$ClaudeHome = (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.claude'),
    [switch]$SkipClaudeCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$markerStart = '<!-- SEAGULL-CLAUDE-ADAPTER:BEGIN -->'
$markerEnd = '<!-- SEAGULL-CLAUDE-ADAPTER:END -->'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$ClaudeHome = [IO.Path]::GetFullPath($ClaudeHome)
$statePath = Join-Path $ClaudeHome 'seagull-claude-adapter\state.json'
$instructionPath = Join-Path $ClaudeHome 'CLAUDE.md'
$failures = [Collections.Generic.List[string]]::new()

function Assert-Adapter {
    param(
        [Parameter(Mandatory)][bool]$Condition,
        [Parameter(Mandatory)][string]$Message
    )
    if ($Condition) {
        Write-Host "[PASS] $Message"
    }
    else {
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        $failures.Add($Message)
    }
}

function Get-FileHashValue {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-TextHash {
    param([Parameter(Mandatory)][string]$Text)

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
        return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

$sourceBody = (Get-Content -LiteralPath (Join-Path $root 'CLAUDE.md') -Raw -Encoding UTF8).Trim()
$expectedBlock = "$markerStart`n$sourceBody`n$markerEnd"

Assert-Adapter (Test-Path -LiteralPath $instructionPath -PathType Leaf) "User CLAUDE.md exists: $instructionPath"
if (Test-Path -LiteralPath $instructionPath -PathType Leaf) {
    $text = Get-Content -LiteralPath $instructionPath -Raw -Encoding UTF8
    Assert-Adapter ($text.Contains($markerStart) -and $text.Contains($markerEnd)) 'Managed instruction block is complete'
    $markerCount = [regex]::Matches($text, [regex]::Escape($markerStart)).Count
    Assert-Adapter ($markerCount -eq 1) 'Managed instruction block is not duplicated'

    $startIndex = $text.IndexOf($markerStart, [StringComparison]::Ordinal)
    $endIndex = $text.IndexOf($markerEnd, [StringComparison]::Ordinal)
    if ($startIndex -ge 0 -and $endIndex -ge $startIndex) {
        $actualBlock = $text.Substring($startIndex, $endIndex + $markerEnd.Length - $startIndex)
        Assert-Adapter ((Get-TextHash -Text $actualBlock) -eq (Get-TextHash -Text $expectedBlock)) 'Managed instruction block matches source'
    }
}

Assert-Adapter (Test-Path -LiteralPath $statePath -PathType Leaf) "State file exists: $statePath"
if (Test-Path -LiteralPath $statePath -PathType Leaf) {
    $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Adapter (-not [string]::IsNullOrWhiteSpace([string]$state.version)) 'State JSON has a version'
    Assert-Adapter ([string]$state.claude.managedBlockHash -eq (Get-TextHash -Text $expectedBlock)) 'State tracks the installed instruction hash'
    if ([bool]$state.claude.originalExists) {
        Assert-Adapter (Test-Path -LiteralPath ([string]$state.claude.originalBackup) -PathType Leaf) 'Original user CLAUDE.md backup exists'
    }

    foreach ($skill in @($state.skills)) {
        $target = [string]$skill.path
        $source = Join-Path $root ".claude\skills\$([string]$skill.name)\SKILL.md"
        Assert-Adapter (Test-Path -LiteralPath $target -PathType Leaf) "Skill exists: $([string]$skill.name)"
        if ((Test-Path -LiteralPath $target -PathType Leaf) -and (Test-Path -LiteralPath $source -PathType Leaf)) {
            Assert-Adapter ((Get-FileHashValue -Path $target) -eq (Get-FileHashValue -Path $source)) "Skill hash matches source: $([string]$skill.name)"
            $skillText = Get-Content -LiteralPath $target -Raw -Encoding UTF8
            Assert-Adapter ($skillText.StartsWith("---`n") -or $skillText.StartsWith("---`r`n")) "Skill frontmatter exists: $([string]$skill.name)"
        }
        if ([bool]$skill.originalExists) {
            Assert-Adapter (Test-Path -LiteralPath ([string]$skill.originalBackup) -PathType Leaf) "Original Skill backup exists: $([string]$skill.name)"
        }
    }
}

if (-not $SkipClaudeCheck) {
    $claude = Get-Command claude -ErrorAction SilentlyContinue
    Assert-Adapter ($null -ne $claude) 'Claude Code executable is available'
    if ($null -ne $claude) {
        $version = & claude --version
        Assert-Adapter ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace(($version | Out-String))) "Claude Code responds: $($version | Out-String)"
    }
}

if ($failures.Count -gt 0) {
    throw "Adapter validation failed with $($failures.Count) error(s)."
}

Write-Host 'All adapter checks passed.'
