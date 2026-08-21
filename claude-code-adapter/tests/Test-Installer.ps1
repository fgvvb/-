[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$testsRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $testsRoot
$fixture = [IO.Path]::GetFullPath((Join-Path $root '.test-home'))
$expectedPrefix = [IO.Path]::GetFullPath($root) + [IO.Path]::DirectorySeparatorChar
if (-not $fixture.StartsWith($expectedPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to use test fixture outside adapter root: $fixture"
}

if (Test-Path -LiteralPath $fixture) {
    Remove-Item -LiteralPath $fixture -Recurse -Force
}

try {
    [IO.Directory]::CreateDirectory((Join-Path $fixture 'skills\seagull-pentest')) | Out-Null
    [IO.File]::WriteAllText((Join-Path $fixture 'CLAUDE.md'), "# Existing user note`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $fixture 'skills\seagull-pentest\SKILL.md'), "legacy skill`n", [Text.UTF8Encoding]::new($false))

    & (Join-Path $root 'Install-UserAdapter.ps1') -ClaudeHome $fixture
    & (Join-Path $root 'Install-UserAdapter.ps1') -ClaudeHome $fixture
    & (Join-Path $root 'Test-UserAdapter.ps1') -ClaudeHome $fixture -SkipClaudeCheck

    $installed = Get-Content -LiteralPath (Join-Path $fixture 'CLAUDE.md') -Raw -Encoding UTF8
    if (-not $installed.Contains('# Existing user note')) {
        throw 'Install did not preserve existing user instructions.'
    }
    $marker = '<!-- SEAGULL-CLAUDE-ADAPTER:BEGIN -->'
    if ([regex]::Matches($installed, [regex]::Escape($marker)).Count -ne 1) {
        throw 'Idempotent install duplicated the managed block.'
    }

    & (Join-Path $root 'Uninstall-UserAdapter.ps1') -ClaudeHome $fixture

    $restoredInstructions = Get-Content -LiteralPath (Join-Path $fixture 'CLAUDE.md') -Raw -Encoding UTF8
    $restoredSkill = Get-Content -LiteralPath (Join-Path $fixture 'skills\seagull-pentest\SKILL.md') -Raw -Encoding UTF8
    if ($restoredInstructions -ne "# Existing user note`n") {
        throw 'Uninstall did not restore the original user instructions.'
    }
    if ($restoredSkill -ne "legacy skill`n") {
        throw 'Uninstall did not restore the original Skill.'
    }

    Write-Host 'Installer regression passed.'
}
finally {
    if (Test-Path -LiteralPath $fixture) {
        Remove-Item -LiteralPath $fixture -Recurse -Force
    }
}
