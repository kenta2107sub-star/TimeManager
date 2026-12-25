"""Exercise the hook without executing any supplied shell or creating commits."""

import contextlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


HOOK = Path(__file__).resolve().parents[1] / "readme-drift-check.py"
spec = importlib.util.spec_from_file_location("readme_drift_check", HOOK)
hook = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hook)
ENABLED = "READMEドリフト検出：`有効`\n"


class ReadmeDriftTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="readme-hook-test-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.git("init", "-q")

    def git(self, *args):
        return subprocess.run(
            ["git", *args], cwd=self.root, text=True, capture_output=True, check=True
        ).stdout

    def stage(self, files):
        for name, content in files.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
        self.git("add", "--", *files)

    def decision(self, command, cwd=None):
        payload = {"cwd": str(cwd or self.root), "tool_input": {"command": command}}
        output = io.StringIO()
        with mock.patch.object(hook, "PROJECT_ROOT", self.root), mock.patch.object(
            sys, "stdin", io.StringIO(json.dumps(payload))
        ), contextlib.redirect_stdout(output):
            hook.main()
        if not output.getvalue():
            return ""
        result = json.loads(output.getvalue())["hookSpecificOutput"]
        self.assertEqual(result["permissionDecision"], "deny")
        return result["permissionDecisionReason"]

    def test_non_git_data_is_ignored(self):
        commands = [
            "python3 - <<'PY'\nprint('commit')\nPY",
            "python3 - <<'PY'\nprint('git commit')\nPY",
            "python3 - <<'PY'\nprint('unmatched quote: \\\"')\nPY",
            "python3 -c 'print(\"commit-files.json\")'\n",
            "python3 -c 'print(\"--git-dir=x commit\")'",
            "printf '%s\\n' git commit",
            "printf '%s\\n' 'git commit' ';'",
            "echo git commit\nprintf done",
            "printf commit-files.json\n# git commit",
            "# git commit\nprintf done",
            "cat <<'DATA'\ngit commit\nDATA",
            "cat <<DATA\ngit commit\nDATA",
            "printf '%s' 'bash -c git commit'",
            "python3 -c 'print(\"bash -c git commit\")'",
            "bash -c 'printf git commit'",
            "env LABEL=commit python3 -c 'print(\"git commit\")'",
            "cat <<< 'git commit'",
            "printf done > commit-files.json",
            "bash example.sh -c 'git commit'",
            "command -v git commit",
            "printf done 2>&1\n",
            "printf '%s' sudo git commit",
        ]
        for command in commands:
            with self.subTest(command=command), mock.patch.object(
                hook.subprocess, "run", side_effect=AssertionError("data triggered Git")
            ):
                self.assertEqual(self.decision(command), "")

    def test_real_standalone_commit_requires_progress(self):
        self.stage({"source.txt": "example"})
        for command in [
            "git commit -m example", "/usr/bin/git commit -m example",
            "command git commit -m example", "env LABEL=example git commit -m example",
            "rtk git commit -m example", "rtk proxy git commit -m example",
            "git -c core.quotePath=false commit -m example",
            "git -C . commit -m example", "'git' 'commit' -m example",
        ]:
            with self.subTest(command=command):
                self.assertIn("progress.md", self.decision(command))

    def test_compound_and_nested_commit_are_denied(self):
        for command in [
            "git add . && git commit -m example", "echo done;git commit -m example",
            "git commit -m example\ngit status", "git status | git commit -m example",
            "bash -c 'git commit -m example'", "bash -lc 'git commit -m example'",
            "sh -c 'echo done;git commit -m example'", "(git commit -m example)",
            "printf '%s' \"$(git commit -m example)\"",
            "printf '%s' `git commit -m example`",
            "cat <<DATA\n$(git commit -m example)\nDATA",
            "cat <<'DATA'\ngit commit\nDATA\ngit commit -m example",
            "bash <<'DATA'\ngit commit -m example\nDATA",
            "git commit -m example > commit-files.json",
            "> commit-files.json git commit -m example",
            "git commit -m example 2>&1",
            "sudo git commit -m example", "sudo -u example git commit -m example",
            "nice -n 5 git commit -m example", "time git commit -m example",
            "timeout 10 git commit -m example", "xargs -n 1 git commit -m example",
            "env -C . git commit -m example", "exec -a example git commit -m example",
        ]:
            with self.subTest(command=command):
                self.assertTrue(self.decision(command))

    def test_native_hook_json_entrypoint(self):
        payload = {"cwd": str(self.root), "tool_input": {"command": "python3 - <<'PY'\nprint('commit-files.json')\nPY"}}
        result = subprocess.run([sys.executable, "-B", str(HOOK)], input=json.dumps(payload), text=True, capture_output=True, check=True)
        self.assertEqual(result.stdout, "")
        self.assertEqual(result.stderr, "")

    def test_heredoc_tracks_its_consumer_before_pipeline(self):
        commands = [
            "bash <<'SH' | cat\ngit commit -a -m example\nSH\n",
            "/bin/sh <<'SH' | cat\ngit commit -a -m example\nSH\n",
            "<<'SH' bash | cat\ngit commit -a -m example\nSH\n",
            "bash <<'SH' | cat; printf done\ngit commit -a -m example\nSH\n",
            "bash <<'RUN' | cat <<'DATA'\ngit commit -a -m example\nRUN\nliteral\nDATA\n",
        ]
        for command in commands:
            with self.subTest(command=command), mock.patch.object(
                hook.subprocess, "run", side_effect=AssertionError("command must not execute")
            ):
                self.assertTrue(self.decision(command))

    def test_loop_conditions_are_executable_positions(self):
        for keyword in ["while", "until"]:
            for condition in ["git", "command git", "env LABEL=example git"]:
                command = f"{keyword} {condition} commit -a -m example; do break; done"
                with self.subTest(command=command), mock.patch.object(
                    hook.subprocess, "run", side_effect=AssertionError("command must not execute")
                ):
                    self.assertTrue(self.decision(command))

    def test_piped_heredoc_can_be_executed_downstream(self):
        for receiver in ["sh", "(sh)", "env -S 'sh'", "env -S 'sh -s'", "cat | sh", "unknown-interpreter"]:
            command = f"cat <<'SH' | {receiver}\ngit commit -a -m example\nSH\n"
            with self.subTest(receiver=receiver), mock.patch.object(
                hook.subprocess, "run", side_effect=AssertionError("command must not execute")
            ):
                self.assertTrue(self.decision(command))

    def test_data_heredoc_does_not_inherit_unrelated_pipes(self):
        for command in [
            "cat <<'SH'; printf '%s' '| sh'\ngit commit -a -m example\nSH\n",
            "cat <<'SH' || sh\ngit commit -a -m example\nSH\n",
            "printf done | cat\ncat <<'SH'\ngit commit -a -m example\nSH\n",
        ]:
            with self.subTest(command=command), mock.patch.object(
                hook.subprocess, "run", side_effect=AssertionError("data triggered Git")
            ):
                self.assertEqual(self.decision(command), "")

    def test_heredoc_data_and_quoted_keywords_are_not_commands(self):
        for command in [
            "cat <<'SH' | cat\ngit commit -a -m example\nSH\n",
            "printf done | cat <<'SH'\ngit commit -a -m example\nSH\n",
            "printf '%s' while git commit", "printf '%s' until git commit",
            "'while' git commit", "'until' git commit", "'if' git commit",
            "wh\\ile git commit", "env while git commit",
        ]:
            with self.subTest(command=command), mock.patch.object(
                hook.subprocess, "run", side_effect=AssertionError("data triggered Git")
            ):
                self.assertEqual(self.decision(command), "")

    def test_invalid_shell_is_rejected_without_executing(self):
        for command in ["printf 'unfinished", "cat <<EOF\n", "cat <<EOF\nmissing end\n", "git -C"]:
            with self.subTest(command=command), mock.patch.object(hook.subprocess, "run", side_effect=AssertionError("invalid input executed")):
                self.assertIn("解析", self.decision(command))

    def test_relocation_flags_only_in_git_options(self):
        for command in [
            "git --git-dir=.git commit -m example",
            "git --work-tree . commit -m example",
            "git --git-dir .git commit -m example",
        ]:
            with self.subTest(command=command):
                self.assertIn("--git-dir", self.decision(command))
        self.stage({"progress.md": "disabled", "source.txt": "example"})
        self.assertEqual(self.decision("git commit -m '--git-dir=x commit'"), "")

    def test_unsafe_commit_modes(self):
        self.stage({"progress.md": "disabled"})
        for flags in ["-a", "--all", "--only", "--include=source.txt", "-- source.txt", "source.txt", "-am example", "-ai"]:
            with self.subTest(flags=flags):
                self.assertIn("ステージ", self.decision("git commit " + flags))

    def test_staged_progress_allows_standalone_commit(self):
        self.stage({"progress.md": "disabled", "source.txt": "example"})
        self.assertEqual(self.decision("git commit -m example"), "")

    def test_readme_required_for_trigger(self):
        self.stage({"progress.md": ENABLED, "package.json": "{}"})
        (self.root / "README.md").write_text("existing README")
        self.assertIn("README.md が未更新", self.decision("git commit -m example"))

    def test_staged_readme_satisfies_trigger(self):
        self.stage({"progress.md": ENABLED, "package.json": "{}", "README.md": "updated"})
        self.assertEqual(self.decision("git commit -m example"), "")

    def test_missing_readme_is_denied(self):
        self.stage({"progress.md": ENABLED})
        self.assertIn("README.mdが存在", self.decision("git commit -m example"))

    def test_unstaged_progress_does_not_satisfy_gate(self):
        self.stage({"source.txt": "example"})
        (self.root / "progress.md").write_text(ENABLED)
        self.assertIn("progress.md", self.decision("git commit -m example"))

    def test_deleted_progress_is_denied(self):
        self.stage({"source.txt": "example"})
        with mock.patch.object(hook, "git_paths", return_value={"progress.md", "source.txt"}):
            self.assertIn("読み取れません", self.decision("git commit -m example"))

    def test_disabling_enabled_gate_is_denied(self):
        self.stage({"progress.md": "disabled"})
        original = hook.git_text
        with mock.patch.object(hook, "git_text", side_effect=lambda root, obj: ENABLED if obj.startswith("HEAD:") else original(root, obj)):
            self.assertIn("無効へ戻す", self.decision("git commit -m example"))

    def test_acmrd_filter_and_trigger_paths(self):
        self.stage({"progress.md": ENABLED})
        (self.root / "README.md").write_text("existing README")
        with mock.patch.object(hook, "git_paths", return_value={"progress.md", "design/removed.md"}) as paths:
            self.assertIn("design/removed.md", self.decision("git commit -m example"))
            paths.assert_called_once_with(self.root, "diff", "--cached", "--name-only", "--diff-filter=ACMRD")

    def test_other_repository_is_denied(self):
        with tempfile.TemporaryDirectory(prefix="readme-other-") as other:
            subprocess.run(["git", "init", "-q", other], check=True, capture_output=True)
            self.assertIn("プロジェクト外", self.decision("git commit -m example", Path(other)))


if __name__ == "__main__":
    unittest.main()
