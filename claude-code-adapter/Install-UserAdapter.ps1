[CmdletBinding()]
param(
    [string]$ClaudeHome = (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.claude'),
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$adapterVersion = '1.0.0'
$markerStart = '<!-- SEAGULL-CLAUDE-ADAPTER:BEGIN -->'
$markerEnd = '<!-- SEAGULL-CLAUDE-ADAPTER:END -->'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$sourceInstructions = Join-Path $root 'CLAUDE.md'
$sourceSkills = Join-Path $root '.claude\skills'
$ClaudeHome = [IO.Path]::GetFullPath($ClaudeHome)
$targetInstructions = Join-Path $ClaudeHome 'CLAUDE.md'
$targetSkills = Join-Path $ClaudeHome 'skills'
$stateRoot = Join-Path $ClaudeHome 'seagull-claude-adapter'
$statePath = Join-Path $stateRoot 'state.json'
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupRoot = Join-Path $ClaudeHome "backups\seagull-claude-adapter\$timestamp"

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

function Get-FileHashValue {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content
    )

    $parent = Split-Path -Parent $Path
    [IO.Directory]::CreateDirectory($parent) | Out-Null
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($false))
}

function Backup-File {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$RelativePath
    )

    $destination = Join-Path $backupRoot $RelativePath
    if (-not $DryRun) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
        Copy-Item -LiteralPath $Path -Destination $destination -Force
    }
    return $destination
}

if (-not (Test-Path -LiteralPath $sourceInstructions -PathType Leaf)) {
    throw "Missing instruction source: $sourceInstructions"
}
if (-not (Test-Path -LiteralPath $sourceSkills -PathType Container)) {
    throw "Missing Skill source: $sourceSkills"
}

$previousState = $null
if (Test-Path -LiteralPath $statePath -PathType Leaf) {
    $previousState = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
}

$instructionBody = (Get-Content -LiteralPath $sourceInstructions -Raw -Encoding UTF8).Trim()
$managedBlock = "$markerStart`n$instructionBody`n$markerEnd"
$existingText = ''
$instructionsExisted = Test-Path -LiteralPath $targetInstructions -PathType Leaf
if ($instructionsExisted) {
    $existingText = Get-Content -LiteralPath $targetInstructions -Raw -Encoding UTF8
}

$startIndex = $existingText.IndexOf($markerStart, [StringComparison]::Ordinal)
$endIndex = $existingText.IndexOf($markerEnd, [StringComparison]::Ordinal)
if (($startIndex -ge 0) -xor ($endIndex -ge 0)) {
    throw "Managed block markers are incomplete in $targetInstructions"
}

$legacyAdapter = $existingText.TrimStart().StartsWith('# User-Level Engineering Instructions') -and $startIndex -lt 0
if ($startIndex -ge 0) {
    if ($endIndex -lt $startIndex) {
        throw "Managed block markers are out of order in $targetInstructions"
    }
    $afterIndex = $endIndex + $markerEnd.Length
    $newInstructions = $existingText.Substring(0, $startIndex) + $managedBlock + $existingText.Substring($afterIndex)
}
elseif ($legacyAdapter) {
    $newInstructions = "$managedBlock`n"
}
elseif ([string]::IsNullOrWhiteSpace($existingText)) {
    $newInstructions = "$managedBlock`n"
}
else {
    $newInstructions = $existingText.TrimEnd() + "`n`n$managedBlock`n"
}

$originalClaudeExists = $instructionsExisted
$originalClaudeBackup = $null
if ($null -ne $previousState) {
    $originalClaudeExists = [bool]$previousState.claude.originalExists
    $originalClaudeBackup = [string]$previousState.claude.originalBackup
}
elseif ($instructionsExisted) {
    $originalClaudeBackup = Backup-File -Path $targetInstructions -RelativePath 'CLAUDE.md'
}

Write-Host "[$(if ($DryRun) { 'DRY-RUN' } else { 'INSTALL' })] $targetInstructions"
if (-not $DryRun) {
    Write-Utf8NoBom -Path $targetInstructions -Content $newInstructions
}

$previousSkills = @{}
if ($null -ne $previousState) {
    foreach ($item in @($previousState.skills)) {
        $previousSkills[[string]$item.name] = $item
    }
}

$skillStates = @()
foreach ($skillDirectory in @(Get-ChildItem -LiteralPath $sourceSkills -Directory | Sort-Object Name)) {
    $sourceSkill = Join-Path $skillDirectory.FullName 'SKILL.md'
    if (-not (Test-Path -LiteralPath $sourceSkill -PathType Leaf)) {
        throw "Skill is missing SKILL.md: $($skillDirectory.FullName)"
    }

    $targetDirectory = Join-Path $targetSkills $skillDirectory.Name
    $targetSkill = Join-Path $targetDirectory 'SKILL.md'
    $targetExisted = Test-Path -LiteralPath $targetSkill -PathType Leaf
    $originalExists = $targetExisted
    $originalBackup = $null

    if ($previousSkills.ContainsKey($skillDirectory.Name)) {
        $prior = $previousSkills[$skillDirectory.Name]
        $originalExists = [bool]$prior.originalExists
        $originalBackup = [string]$prior.originalBackup
    }
    elseif ($targetExisted) {
        $originalBackup = Backup-File -Path $targetSkill -RelativePath "skills\$($skillDirectory.Name)\SKILL.md"
    }

    Write-Host "[$(if ($DryRun) { 'DRY-RUN' } else { 'INSTALL' })] $targetSkill"
    if (-not $DryRun) {
        [IO.Directory]::CreateDirectory($targetDirectory) | Out-Null
        Copy-Item -LiteralPath $sourceSkill -Destination $targetSkill -Force
    }

    $skillStates += [ordered]@{
        name = $skillDirectory.Name
        path = $targetSkill
        installedHash = Get-FileHashValue -Path $sourceSkill
        originalExists = $originalExists
        originalBackup = $originalBackup
    }
}

$state = [ordered]@{
    version = $adapterVersion
    installedAt = (Get-Date).ToString('o')
    sourceRoot = $root
    claudeHome = $ClaudeHome
    claude = [ordered]@{
        path = $targetInstructions
        managedBlockHash = Get-TextHash -Text $managedBlock
        originalExists = $originalClaudeExists
        originalBackup = $originalClaudeBackup
        migratedLegacyAdapter = $legacyAdapter
    }
    skills = $skillStates
}

if (-not $DryRun) {
    [IO.Directory]::CreateDirectory($stateRoot) | Out-Null
    Write-Utf8NoBom -Path $statePath -Content (($state | ConvertTo-Json -Depth 8) + "`n")
    Write-Host "Installed Seagull Claude adapter $adapterVersion."
    Write-Host "State: $statePath"
    Write-Host "Backup: $backupRoot"
}
else {
    Write-Host 'Dry run complete; no files were changed.'
}
