$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$promptPath = Join-Path $root "claude-append-prompt.txt"
$prompt = Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8

# Keep the caller's current directory so Claude operates on the intended project.
& claude --append-system-prompt $prompt @args
exit $LASTEXITCODE
