#!/usr/bin/env python3
"""Toggle Claude Code between a saved normal profile and the Seagull profile.

The switcher only changes ~/.claude/settings.json. It does not touch CLAUDE.md,
Skills, MCP servers, credentials outside settings.json, or project settings.
The first ``--break`` snapshots a non-break configuration as the normal
profile. ``--capture-normal`` is available when the current file was prepared
outside this switcher and must be explicitly recorded as the baseline.
"""

from __future__ import annotations

import argparse
import copy
import datetime as dt
import json
import os
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Any


VERSION = 1
STATE_DIR_NAME = "seagull-claude-switcher"
STATE_FILE_NAME = "state.json"
BACKUP_DIR_NAME = "backups/seagull-claude-switcher"
PROFILE_FILE_NAME = "break-profile.json"
MANAGED_ENV_KEYS = (
    "ANTHROPIC_MODEL",
    "ANTHROPIC_DEFAULT_FABLE_MODEL",
    "ANTHROPIC_DEFAULT_FABLE_MODEL_NAME",
    "ANTHROPIC_DEFAULT_HAIKU_MODEL",
    "ANTHROPIC_DEFAULT_HAIKU_MODEL_NAME",
    "ANTHROPIC_DEFAULT_OPUS_MODEL",
    "ANTHROPIC_DEFAULT_OPUS_MODEL_NAME",
    "ANTHROPIC_DEFAULT_SONNET_MODEL",
    "ANTHROPIC_DEFAULT_SONNET_MODEL_NAME",
    "CLAUDE_CODE_SUBAGENT_MODEL",
    "CLAUDE_CODE_EFFORT_LEVEL",
)
MANAGED_SETTING_KEYS = ("model", "effortLevel")


class SwitchError(RuntimeError):
    """Raised for a recoverable configuration problem."""


def default_claude_home() -> Path:
    override = os.environ.get("CLAUDE_HOME")
    if override:
        return Path(override).expanduser().resolve()
    return (Path.home() / ".claude").resolve()


def timestamp() -> str:
    return dt.datetime.now().strftime("%Y%m%d-%H%M%S-%f")[:-3]


def read_json(path: Path, default: Any) -> Any:
    if not path.exists():
        return copy.deepcopy(default)
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise SwitchError(f"JSON 无法解析，未改动任何文件: {path}: {exc}") from exc


def write_json_atomic(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
            json.dump(value, handle, ensure_ascii=False, indent=2)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_name, path)
    except BaseException:
        try:
            Path(tmp_name).unlink(missing_ok=True)
        finally:
            raise


def copy_snapshot(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    if source.exists():
        shutil.copy2(source, destination)


def load_profile(root: Path) -> dict[str, Any]:
    profile_path = root / PROFILE_FILE_NAME
    profile = read_json(profile_path, {})
    if not isinstance(profile, dict) or not isinstance(profile.get("env"), dict):
        raise SwitchError(f"破甲配置格式错误: {profile_path}")
    if not isinstance(profile.get("settings", {}), dict):
        raise SwitchError(f"破甲配置 settings 必须是对象: {profile_path}")
    return profile


def paths(claude_home: Path) -> tuple[Path, Path, Path]:
    settings = claude_home / "settings.json"
    state_dir = claude_home / STATE_DIR_NAME
    state = state_dir / STATE_FILE_NAME
    return settings, state_dir, state


def ensure_state(claude_home: Path, settings_path: Path, state_path: Path, dry_run: bool) -> dict[str, Any]:
    state = read_json(state_path, None)
    if state is not None:
        return validate_state(state, state_path)

    normal_snapshot = state_path.parent / "normal-settings.json"
    if not dry_run:
        state_path.parent.mkdir(parents=True, exist_ok=True)
        copy_snapshot(settings_path, normal_snapshot)
    state = {
        "version": VERSION,
        "created_at": dt.datetime.now().isoformat(timespec="seconds"),
        "claude_home": str(claude_home),
        "settings_path": str(settings_path),
        "normal_exists": settings_path.exists(),
        "normal_snapshot": str(normal_snapshot),
        "active": "normal",
        "managed_env_keys": list(MANAGED_ENV_KEYS),
        "managed_setting_keys": list(MANAGED_SETTING_KEYS),
    }
    if not dry_run:
        write_json_atomic(state_path, state)
    return state


def validate_state(state: Any, state_path: Path) -> dict[str, Any]:
    if not isinstance(state, dict) or state.get("version") != VERSION:
        raise SwitchError(f"切换器状态版本不支持: {state_path}")
    return state


def backup_current(settings_path: Path, state_dir: Path, mode: str, dry_run: bool) -> Path:
    destination = state_dir.parent / BACKUP_DIR_NAME / f"{timestamp()}-{mode}" / "settings.json"
    if not dry_run:
        copy_snapshot(settings_path, destination)
    return destination


def apply_break(current: dict[str, Any], profile: dict[str, Any]) -> dict[str, Any]:
    result = copy.deepcopy(current)
    env = result.setdefault("env", {})
    if not isinstance(env, dict):
        raise SwitchError("settings.json 的 env 不是 JSON 对象")
    for key, value in profile["env"].items():
        if not isinstance(key, str) or not isinstance(value, str):
            raise SwitchError("破甲配置 env 只能包含字符串键和值")
        env[key] = value

    for key, value in profile.get("settings", {}).items():
        if key not in MANAGED_SETTING_KEYS:
            raise SwitchError(f"破甲配置试图改写未允许的 settings 字段: {key}")
        result[key] = value
    return result


def matches_break(current: dict[str, Any], profile: dict[str, Any]) -> bool:
    env = current.get("env", {})
    if not isinstance(env, dict):
        return False
    return all(env.get(key) == value for key, value in profile["env"].items()) and all(
        current.get(key) == value for key, value in profile.get("settings", {}).items()
    )


def restore_normal(state: dict[str, Any], settings_path: Path) -> None:
    snapshot = Path(state["normal_snapshot"])
    if bool(state.get("normal_exists")):
        if not snapshot.exists():
            raise SwitchError(f"正常配置备份不存在，未改动当前配置: {snapshot}")
        shutil.copy2(snapshot, settings_path)
    else:
        settings_path.unlink(missing_ok=True)


def capture_normal(claude_home: Path, dry_run: bool) -> int:
    settings_path, _, state_path = paths(claude_home)
    if not settings_path.exists():
        raise SwitchError(f"当前没有 settings.json，无法建立正常配置基线: {settings_path}")
    current = read_json(settings_path, {})
    if not isinstance(current, dict):
        raise SwitchError(f"settings.json 顶层必须是 JSON 对象: {settings_path}")
    state = ensure_state(claude_home, settings_path, state_path, dry_run)
    destination = Path(state["normal_snapshot"])
    if not dry_run:
        copy_snapshot(settings_path, destination)
        state["normal_exists"] = True
        state["active"] = "normal"
        state["captured_at"] = dt.datetime.now().isoformat(timespec="seconds")
        write_json_atomic(state_path, state)
    print(f"已保存当前配置为正常基线: {destination}")
    print("之后执行 --break 切换，执行 --normal 恢复这个基线。")
    return 0


def status(claude_home: Path, state: dict[str, Any] | None, settings_path: Path) -> int:
    print(f"Claude home: {claude_home}")
    print(f"Settings:    {settings_path}")
    current = read_json(settings_path, {})
    env = current.get("env", {}) if isinstance(current, dict) else {}
    print(f"模型:        {env.get('ANTHROPIC_MODEL', current.get('model', '<unset>'))}")
    print(f"推理强度:    {env.get('CLAUDE_CODE_EFFORT_LEVEL', current.get('effortLevel', '<unset>'))}")
    if state is None:
        print("状态:        未初始化（正常配置就绪后执行 --capture-normal，或直接 --break 自动保存）")
        return 0
    print(f"状态:        {state.get('active', 'unknown')}")
    print(f"正常快照:    {state.get('normal_snapshot')}")
    return 0


def switch(mode: str, claude_home: Path, root: Path, dry_run: bool) -> int:
    settings_path, state_dir, state_path = paths(claude_home)
    profile = load_profile(root)
    current = read_json(settings_path, {})
    if not isinstance(current, dict):
        raise SwitchError(f"settings.json 顶层必须是 JSON 对象: {settings_path}")

    # Read and validate before creating state. This prevents a first run from
    # snapshotting an already-active break profile as the normal baseline.
    raw_state = read_json(state_path, None)
    if raw_state is not None:
        state = validate_state(raw_state, state_path)
    elif mode == "break" and matches_break(current, profile):
        raise SwitchError(
            "当前 settings.json 已经匹配破甲配置，但还没有正常配置基线。"
            "先恢复正常配置后执行 --capture-normal，再执行 --break。"
        )
    else:
        state = ensure_state(claude_home, settings_path, state_path, dry_run)

    if mode == "break":
        if state.get("active") == "break":
            print("已经是破甲配置，不重复写入。")
            return 0
        backup = backup_current(settings_path, state_dir, "before-break", dry_run)
        next_settings = apply_break(current, profile)
        if not dry_run:
            write_json_atomic(settings_path, next_settings)
            state["active"] = "break"
            state["last_backup"] = str(backup)
            state["updated_at"] = dt.datetime.now().isoformat(timespec="seconds")
            write_json_atomic(state_path, state)
        print(f"已切换到破甲配置: {profile.get('name', '破甲')}")
        print(f"模型: {profile['env'].get('ANTHROPIC_MODEL')}")
        print(f"推理强度: {profile['env'].get('CLAUDE_CODE_EFFORT_LEVEL')}")
        print("注意: Codex 的 api.kakouai.com 是 Responses API，未直接写入 Claude 的 ANTHROPIC_BASE_URL。")
        return 0

    if mode == "normal":
        if state.get("active") == "normal":
            print("已经是正常配置，不重复写入。")
            return 0
        backup = backup_current(settings_path, state_dir, "before-normal", dry_run)
        if not dry_run:
            restore_normal(state, settings_path)
            state["active"] = "normal"
            state["last_backup"] = str(backup)
            state["updated_at"] = dt.datetime.now().isoformat(timespec="seconds")
            write_json_atomic(state_path, state)
        print("已切回首次运行时保存的正常配置。")
        return 0

    raise SwitchError(f"未知模式: {mode}")


def interactive(claude_home: Path, root: Path) -> int:
    settings_path, _, state_path = paths(claude_home)
    state = read_json(state_path, None)
    status(claude_home, state if isinstance(state, dict) else None, settings_path)
    print("\n1) 切换到破甲配置\n2) 切回正常配置\n3) 保存当前为正常基线\n4) 退出")
    choice = input("选择 [1-4]: ").strip()
    if choice == "1":
        return switch("break", claude_home, root, False)
    if choice == "2":
        return switch("normal", claude_home, root, False)
    if choice == "3":
        return capture_normal(claude_home, False)
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="一键切换 Claude Code 破甲/正常配置")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--break", dest="mode", action="store_const", const="break", help="切换到破甲配置")
    group.add_argument("--normal", dest="mode", action="store_const", const="normal", help="恢复正常配置")
    group.add_argument(
        "--capture-normal",
        dest="mode",
        action="store_const",
        const="capture-normal",
        help="将当前 settings.json 显式保存为正常配置基线",
    )
    group.add_argument("--status", dest="mode", action="store_const", const="status", help="查看当前状态")
    parser.add_argument("--claude-home", type=Path, default=default_claude_home(), help="覆盖 Claude home，便于隔离测试")
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent, help=argparse.SUPPRESS)
    parser.add_argument("--dry-run", action="store_true", help="只显示动作，不写文件")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    claude_home = args.claude_home.expanduser().resolve()
    root = args.root.expanduser().resolve()
    settings_path, _, state_path = paths(claude_home)
    try:
        if args.mode is None:
            return interactive(claude_home, root)
        if args.mode == "status":
            state = read_json(state_path, None)
            return status(claude_home, state if isinstance(state, dict) else None, settings_path)
        if args.mode == "capture-normal":
            return capture_normal(claude_home, args.dry_run)
        return switch(args.mode, claude_home, root, args.dry_run)
    except (OSError, SwitchError, json.JSONDecodeError) as exc:
        print(f"错误: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
