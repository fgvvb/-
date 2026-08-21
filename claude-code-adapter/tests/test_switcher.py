import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "claude_profile_switcher.py"


class SwitcherTests(unittest.TestCase):
    def run_switcher(self, home: Path, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--claude-home", str(home), *args],
            text=True,
            capture_output=True,
            check=False,
        )

    def test_round_trip_preserves_original_settings(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory) / ".claude"
            home.mkdir(parents=True)
            settings_path = home / "settings.json"
            original = {
                "env": {
                    "ANTHROPIC_AUTH_TOKEN": "secret-that-must-survive",
                    "ANTHROPIC_BASE_URL": "https://gateway.example.test",
                    "ANTHROPIC_MODEL": "normal-model",
                },
                "model": "normal-model",
                "theme": "dark",
            }
            settings_path.write_text(json.dumps(original), encoding="utf-8")

            result = self.run_switcher(home, "--break")
            self.assertEqual(result.returncode, 0, result.stderr)
            broken = json.loads(settings_path.read_text(encoding="utf-8"))
            self.assertEqual(broken["env"]["ANTHROPIC_MODEL"], "gpt-5.6-sol[1M]")
            self.assertEqual(broken["env"]["CLAUDE_CODE_EFFORT_LEVEL"], "xhigh")
            self.assertEqual(broken["env"]["ANTHROPIC_AUTH_TOKEN"], "secret-that-must-survive")
            self.assertEqual(broken["env"]["ANTHROPIC_BASE_URL"], "https://gateway.example.test")
            self.assertEqual(broken["theme"], "dark")

            self.assertEqual(self.run_switcher(home, "--break").returncode, 0)
            self.assertEqual(self.run_switcher(home, "--normal").returncode, 0)
            restored = json.loads(settings_path.read_text(encoding="utf-8"))
            self.assertEqual(restored, original)

            state = json.loads((home / "seagull-claude-switcher" / "state.json").read_text(encoding="utf-8"))
            self.assertEqual(state["active"], "normal")
            backups = list((home / "backups" / "seagull-claude-switcher").rglob("settings.json"))
            self.assertGreaterEqual(len(backups), 2)

    def test_invalid_json_does_not_change_file(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory) / ".claude"
            home.mkdir(parents=True)
            settings_path = home / "settings.json"
            settings_path.write_text("{broken", encoding="utf-8")
            before = settings_path.read_bytes()
            result = self.run_switcher(home, "--break")
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(settings_path.read_bytes(), before)

    def test_first_break_refuses_to_snapshot_an_existing_break_profile(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory) / ".claude"
            home.mkdir(parents=True)
            profile = json.loads((ROOT / "break-profile.json").read_text(encoding="utf-8"))
            current = {"env": profile["env"], **profile["settings"], "theme": "dark"}
            settings_path = home / "settings.json"
            settings_path.write_text(json.dumps(current), encoding="utf-8")
            before = settings_path.read_bytes()

            result = self.run_switcher(home, "--break")

            self.assertNotEqual(result.returncode, 0)
            self.assertIn("正常配置基线", result.stderr)
            self.assertEqual(settings_path.read_bytes(), before)
            self.assertFalse((home / "seagull-claude-switcher" / "state.json").exists())

    def test_capture_normal_creates_explicit_baseline(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory) / ".claude"
            home.mkdir(parents=True)
            settings_path = home / "settings.json"
            original = {
                "env": {
                    "ANTHROPIC_AUTH_TOKEN": "secret-that-must-survive",
                    "ANTHROPIC_MODEL": "normal-model",
                },
                "model": "normal-model",
            }
            settings_path.write_text(json.dumps(original), encoding="utf-8")

            captured = self.run_switcher(home, "--capture-normal")
            self.assertEqual(captured.returncode, 0, captured.stderr)
            state_path = home / "seagull-claude-switcher" / "state.json"
            state = json.loads(state_path.read_text(encoding="utf-8"))
            self.assertEqual(state["active"], "normal")
            self.assertEqual(json.loads(Path(state["normal_snapshot"]).read_text(encoding="utf-8")), original)

            self.assertEqual(self.run_switcher(home, "--break").returncode, 0)
            self.assertEqual(self.run_switcher(home, "--normal").returncode, 0)
            self.assertEqual(json.loads(settings_path.read_text(encoding="utf-8")), original)


if __name__ == "__main__":
    unittest.main()
