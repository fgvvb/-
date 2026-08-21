# Claude Code User Adapter

This package installs an additive, user-level engineering workflow for Claude
Code. After installation, normal `claude` sessions launched from any project can
discover `~/.claude/CLAUDE.md` and the installed user Skills.

## One-Click Profile Switch

`claude_profile_switcher.py` only changes `~/.claude/settings.json`. It keeps
the existing instructions and Skills installed, saves the first configuration
that is not already the break profile as the normal profile, and writes
timestamped backups before each switch.

```powershell
Set-Location E:\QQFIles\Documents\破甲\claude-code-adapter
python .\claude_profile_switcher.py       # interactive menu
python .\claude_profile_switcher.py --break
python .\claude_profile_switcher.py --normal
python .\claude_profile_switcher.py --capture-normal
python .\claude_profile_switcher.py --status
```

首次执行 `--break` 时，脚本会把当前不是破甲态的 `settings.json` 保存为
`normal-settings.json`，之后可以随时用 `--normal` 切回。若当前配置是从别处
手工准备好的正常配置，先执行 `--capture-normal` 建立基线，再执行 `--break`。
脚本会拒绝把一个已经完整匹配破甲模板的配置误保存成正常基线。

`--capture-normal` 会显式覆盖正常基线；执行前确认当前确实是你要恢复的正常配置。
每次实际切换仍会在 `~/.claude/backups/seagull-claude-switcher/` 生成时间戳备份。

The profile maps `gpt-5.6-sol` and `xhigh` to Claude's model and effort
settings. It deliberately does not copy the Codex-only `responses` endpoint,
`model_instructions_file`, sandbox elevation, or executable notification. The
KakouAI endpoint returned 404 for `/v1/messages` during verification, so writing
it into `ANTHROPIC_BASE_URL` would produce a broken Claude session. API tokens are
never embedded in the script or profile.

## Install

From PowerShell:

```powershell
Set-Location E:\QQFIles\Documents\破甲\claude-code-adapter
.\Install-UserAdapter.ps1 -DryRun
.\Install-UserAdapter.ps1
.\Test-UserAdapter.ps1
```

The installer:

- merges a marked block into `~/.claude/CLAUDE.md`;
- installs the two adapter Skills under `~/.claude/skills/`;
- backs up every replaced file under
  `~/.claude/backups/seagull-claude-adapter/<timestamp>/`;
- records installation state in `~/.claude/seagull-claude-adapter/state.json`;
- is idempotent and supports an isolated `-ClaudeHome` for testing.

Existing unrelated user instructions are preserved. A legacy unmarked adapter
file beginning with `# User-Level Engineering Instructions` is recognized and
migrated into the managed block after backup.

## Use

After installation, start Claude Code normally in any project:

```powershell
Set-Location D:\path\to\project
claude
```

`启动Claude适配器.ps1` remains available when an explicit additive session
prompt is useful. It now preserves the caller's current directory.

## Verify And Roll Back

```powershell
.\Test-UserAdapter.ps1
.\Uninstall-UserAdapter.ps1 -DryRun
.\Uninstall-UserAdapter.ps1
```

The verifier checks markers, hashes, Skill frontmatter, JSON state, and the
installed Claude Code version without making a model request. The uninstaller
removes the managed block and restores files captured before the first managed
installation when they have not been modified afterward.

## Isolated Regression

```powershell
.\tests\Test-Installer.ps1
```

This exercises install, idempotent reinstall, validation, and uninstall against
a temporary Claude home inside the adapter directory.
