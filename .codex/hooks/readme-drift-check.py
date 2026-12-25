#!/usr/bin/env python3
"""progress.md と README の更新漏れがある commit を止める Codex hook。"""

from __future__ import annotations

import json
import re
import shlex
import subprocess
import sys
from pathlib import Path


TRIGGER = re.compile(
    r"^(design/.*\.md|package\.json|package-lock\.json|pnpm-lock\.yaml|"
    r"yarn\.lock|bun\.lockb?|requirements(?:-[^/]+)?\.txt|pyproject\.toml|"
    r"poetry\.lock|uv\.lock|Pipfile(?:\.lock)?|setup\.py|setup\.cfg|"
    r"\.env\.example|Gemfile(?:\.lock)?|go\.(?:mod|sum)|Cargo\.(?:toml|lock)|"
    r"manifest\.json|Dockerfile(?:\..*)?|(?:docker-)?compose[^/]*\.ya?ml|"
    r"\.devcontainer/.*|scripts/(?:setup|bootstrap)[^/]*|Makefile)$"
)
DRIFT_ENABLED = re.compile(r"^READMEドリフト検出：`有効`\s*$", re.MULTILINE)
UNSAFE_COMMIT_FLAGS = {"-a", "--all", "-o", "--only", "-i", "--include"}
COMMIT_OPTIONS_WITH_VALUE = {
    "-m",
    "--message",
    "-F",
    "--file",
    "--author",
    "--date",
    "--cleanup",
    "--trailer",
    "-c",
    "-C",
    "--fixup",
    "--squash",
    "-S",
    "--gpg-sign",
}
PROJECT_ROOT = Path(__file__).resolve().parents[2]
LAUNCHER_OPTIONS_WITH_VALUE = {
    "command": set(), "exec": {"-a"}, "env": {"-u", "--unset", "-C", "--chdir"},
    "rtk": set(), "nohup": set(), "sudo": {"-u", "-g", "-h", "-p", "-C", "-T", "-r", "-t"},
    "nice": {"-n", "--adjustment"}, "time": {"-f", "--format", "-o", "--output"},
    "timeout": {"-k", "--kill-after", "-s", "--signal"},
    "xargs": {"-n", "-P", "-I", "-L", "-s", "-E"},
}


def git_paths(cwd: Path, *args: str) -> set[str]:
    result = subprocess.run(
        ["git", *args, "-z"],
        cwd=cwd,
        text=True,
        encoding="utf-8",
        errors="surrogateescape",
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        return set()
    return {path for path in result.stdout.split("\0") if path}


def git_text(cwd: Path, object_name: str) -> str | None:
    result = subprocess.run(
        ["git", "show", object_name],
        cwd=cwd,
        text=True,
        encoding="utf-8",
        errors="surrogateescape",
        capture_output=True,
        check=False,
    )
    return result.stdout if result.returncode == 0 else None


def deny(reason: str) -> None:
    print(
        json.dumps(
            {
                "hookSpecificOutput": {
                    "hookEventName": "PreToolUse",
                    "permissionDecision": "deny",
                    "permissionDecisionReason": reason,
                }
            },
            ensure_ascii=False,
        )
    )


def shell_commands(command: str) -> tuple[list[list[str]], list[str], bool]:
    """Separate executable words from quoted data, comments and here-documents."""
    commands: list[list[str]] = []
    scripts: list[str] = []
    words: list[str] = []
    word = ""
    quote = ""
    heredocs: list[tuple[str, bool, bool, list[str]]] = []
    delimiter = None
    redirect = False
    compound = False
    header_start = 0
    pipe_after = None
    index = 0

    def finish_word() -> None:
        nonlocal word, delimiter, redirect, compound
        if not word:
            return
        value = shlex.split(word)[0]
        if delimiter is not None:
            # Retain the argv list so leading redirects also acquire their consumer.
            heredocs.append((value, delimiter, any(c in word for c in "'\"\\"), words))
            delimiter = None
        elif redirect:
            redirect = False
        elif not words and word == value and value in {"!", "if", "then", "elif", "else", "do", "while", "until"}:
            compound = True
        else:
            words.append(value)
        word = ""

    def substitution(start: int) -> int:
        """Collect executable substitutions without treating their output as argv."""
        backtick = command[start] == "`"
        cursor = start + (1 if backtick else 2)
        begin = cursor
        depth = 1
        inner_quote = ""
        while cursor < len(command):
            char = command[cursor]
            if char == "\\":
                cursor += 2
                continue
            if backtick and char == "`":
                scripts.append(command[begin:cursor])
                return cursor + 1
            if char in "'\"":
                if inner_quote == char:
                    inner_quote = ""
                elif not inner_quote:
                    inner_quote = char
            elif not inner_quote and not backtick:
                if char == "(":
                    depth += 1
                elif char == ")":
                    depth -= 1
                    if depth == 0:
                        scripts.append(command[begin:cursor])
                        return cursor + 1
            cursor += 1
        raise ValueError("unterminated command substitution")

    while index < len(command):
        char = command[index]
        if char == "\\" and quote != "'":
            if command[index:index + 2] != "\\\n":
                word += command[index:index + 2]
            index += 2
            continue
        if quote != "'" and (command.startswith("$(", index) or char == "`"):
            index = substitution(index)
            word += "__shell_output__"
            continue
        if char in "'\"":
            if not quote:
                quote = char
            elif quote == char:
                quote = ""
            word += char
        elif quote:
            word += char
        elif char == "#" and not word:
            end = command.find("\n", index)
            index = len(command) if end < 0 else end
            continue
        elif char in "<>":
            if word.isdigit():
                word = ""
            finish_word()
            operator = re.match(r"<<<|<<-|<<|>>|<>|>&|<&|>\||[<>]", command[index:])[0]
            compound = True
            if operator in {"<<", "<<-"}:
                delimiter = operator == "<<-"
            else:
                redirect = True
            index += len(operator)
            continue
        elif char.isspace() or char in ";&|(){}":
            finish_word()
            if char in ";&|(){}\n\r":
                compound = True
                if words:
                    commands.append(words)
                    words = []
                if char == "|" and not command.startswith("||", index) and command[index - 1:index] != "|":
                    pipe_after = len(commands)
            if char == "\n":
                # shortcut: unknown pipeline programs may execute stdin; refine with shell dataflow if false positives matter.
                pipe_input = pipe_after is not None and (
                    pipe_after == len(commands) or any(
                        Path(executable_words(part)[0]).name not in {"cat", "echo", "printf"}
                        for part in commands[header_start:]
                    )
                )
                header_start = len(commands)
                pipe_after = None
            if char == "\n" and heredocs:
                index += 1
                for marker, tabs, quoted, consumer in heredocs:
                    shell_input = pipe_input or Path(executable_words(consumer)[0]).name in {"bash", "sh", "zsh"}
                    begin = index
                    while index < len(command):
                        end = command.find("\n", index)
                        end = len(command) if end < 0 else end
                        line = command[index:end]
                        if (line.lstrip("\t") if tabs else line) == marker:
                            break
                        index = end + 1
                    else:
                        raise ValueError("unterminated here-document")
                    body_end = index
                    if shell_input:
                        scripts.append(command[begin:body_end])
                    elif not quoted:
                        cursor = begin
                        while cursor < body_end:
                            if command[cursor] == "\\":
                                cursor += 2
                            elif command.startswith("$(", cursor) or command[cursor] == "`":
                                cursor = substitution(cursor)
                            else:
                                cursor += 1
                    index = end + 1
                heredocs = []
                continue
        else:
            word += char
        index += 1
    if quote:
        raise ValueError("unterminated quote")
    finish_word()
    if delimiter is not None or heredocs or redirect:
        raise ValueError("unterminated redirect or here-document")
    if words:
        commands.append(words)
    return commands, scripts, compound


def executable_words(words: list[str]) -> list[str]:
    """Only unwrap command launchers; ordinary arguments are never commands."""
    cursor = 0
    while cursor < len(words):
        current = words[cursor]
        name = Path(current).name
        if re.match(r"^[A-Za-z_][A-Za-z_0-9]*=", current):
            cursor += 1
        elif name in LAUNCHER_OPTIONS_WITH_VALUE:
            cursor += 1
            if name == "rtk" and words[cursor:cursor + 1] == ["proxy"]:
                cursor += 1
            while cursor < len(words) and words[cursor].startswith("-"):
                option = words[cursor]
                if name == "command" and any(flag in option[1:] for flag in "vV"):
                    return [""]
                cursor += 2 if option in LAUNCHER_OPTIONS_WITH_VALUE[name] else 1
            if name == "timeout":
                cursor += 1
        else:
            break
    return words[cursor:] or [""]


def find_git_commits(command: str, cwd: Path, nested: bool = False) -> list[tuple[Path, list[str], bool, bool]]:
    commands, scripts, compound = shell_commands(command)
    commits = []
    for words in commands:
        tokens = executable_words(words)
        launchers = words[:len(words) - len(tokens)]
        indirect = any(Path(word).name in {"sudo", "nice", "time", "timeout", "xargs", "exec"} for word in launchers)
        indirect |= any(option == "-C" or option.startswith("--chdir") for option in launchers)
        name = Path(tokens[0]).name
        if name in {"bash", "sh", "zsh"}:
            for index, option in enumerate(tokens[1:], 1):
                if not option.startswith("-") or option == "--":
                    break
                if option.startswith("-") and not option.startswith("--") and "c" in option:
                    if index + 1 < len(tokens):
                        scripts.append(tokens[index + 1])
                    break
        if name != "git":
            continue
        git_cwd, relocated = cwd, False
        cursor = 1
        while cursor < len(tokens):
            current = tokens[cursor]
            if current == "commit":
                commits.append((git_cwd, tokens[cursor + 1:], nested or compound or indirect, relocated))
                break
            if current == "-C" or current.startswith("-C"):
                target = Path(tokens[cursor + 1] if current == "-C" else current[2:])
                git_cwd = (target if target.is_absolute() else git_cwd / target).resolve()
                cursor += 2 if current == "-C" else 1
            elif current in {"-c", "--namespace", "--git-dir", "--work-tree"}:
                relocated |= current in {"--git-dir", "--work-tree"}
                cursor += 2
            elif current.startswith(("--git-dir=", "--work-tree=")):
                relocated = True
                cursor += 1
            elif current.startswith("-"):
                cursor += 1
            else:
                break
    for script in scripts:
        commits.extend(find_git_commits(script, cwd, nested=True))
    return commits


def unsafe_commit_mode(args: list[str]) -> str | None:
    """Require explicit staging so the hook can inspect the exact commit set."""
    cursor = 0
    while cursor < len(args):
        current = args[cursor]
        if current in UNSAFE_COMMIT_FLAGS or any(
            current.startswith(f"{flag}=") for flag in {"--only", "--include"}
        ):
            return current
        if current.startswith("-") and not current.startswith("--"):
            for flag in current[1:]:
                if "-" + flag in COMMIT_OPTIONS_WITH_VALUE:
                    break
                if "-" + flag in UNSAFE_COMMIT_FLAGS:
                    return current
        if current == "--":
            return "pathspec"
        if current in COMMIT_OPTIONS_WITH_VALUE:
            cursor += 2
            continue
        if current.startswith(("-m", "-F", "-S")) and len(current) > 2:
            cursor += 1
            continue
        if current.startswith("-"):
            cursor += 1
            continue
        return "pathspec"
    return None


def readme_drift_state(root: Path) -> tuple[bool, bool] | None:
    """Return (HEAD state, staged state), or None if staged progress is missing."""
    staged = git_text(root, ":progress.md")
    if staged is None:
        return None
    previous = git_text(root, "HEAD:progress.md") or ""
    return bool(DRIFT_ENABLED.search(previous)), bool(DRIFT_ENABLED.search(staged))


def main() -> None:
    try:
        payload = json.load(sys.stdin)
    except (json.JSONDecodeError, TypeError):
        return

    command = payload.get("tool_input", {}).get("command", "")
    if not isinstance(command, str):
        return

    cwd = Path(payload.get("cwd") or ".").resolve()
    try:
        commits = find_git_commits(command, cwd)
    except (ValueError, IndexError, RecursionError):
        deny("Shell構文を解析できないため、git commitの有無を確認できません。")
        return
    if not commits:
        return
    if any(nested for _, _, nested, _ in commits) or len(commits) > 1:
        deny(
            "git commitは入れ子や他のコマンドとの連結を使わず、単独のBash操作として実行してください。"
        )
        return
    git_cwd, commit_args, _, relocated = commits[0]
    if relocated:
        deny("git commitで--git-dirまたは--work-treeは使用できません。")
        return
    root_result = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"],
        cwd=git_cwd,
        text=True,
        capture_output=True,
        check=False,
    )
    if root_result.returncode != 0:
        return

    root = Path(root_result.stdout.strip())
    if root.resolve() != PROJECT_ROOT:
        deny(
            "プロジェクト外または親リポジトリへのcommitは実行できません。\n"
            "このプロジェクトでgit initを完了し、プロジェクトルートから実行してください。"
        )
        return

    unsafe_mode = unsafe_commit_mode(commit_args)
    if unsafe_mode:
        deny(
            "品質ゲート判定のため、コミット対象を明示的にステージしてください。\n\n"
            f"使用できない指定: {unsafe_mode}\n"
            "git add で対象をステージした後、pathspec・-a・--only・--includeを付けずに"
            "git commitを実行してください。"
        )
        return

    changed = git_paths(
        root, "diff", "--cached", "--name-only", "--diff-filter=ACMRD"
    )
    if changed and "progress.md" not in changed:
        deny(
            "progress.mdがコミット対象に含まれていません。\n\n"
            "現在のフェーズ、決定事項、次のアクションを更新し、"
            "作業結果と同じコミットへ含めてください。"
        )
        return

    drift_state = readme_drift_state(root)
    if changed and drift_state is None:
        deny(
            "ステージ済みのprogress.mdを読み取れません。削除せず、"
            "作業結果と同じコミットへ含めてください。"
        )
        return
    if drift_state is None:
        return

    previously_enabled, staged_enabled = drift_state
    if previously_enabled and not staged_enabled:
        deny("READMEドリフト検出を有効から無効へ戻すことはできません。")
        return
    if not staged_enabled:
        return

    if not (root / "README.md").is_file():
        deny(
            "READMEドリフト検出が有効ですが、README.mdが存在しません。\n"
            "progress.mdの状態とPhase 8のREADME作成手順を確認してください。"
        )
        return

    if "README.md" in changed:
        return

    triggers = sorted(path for path in changed if TRIGGER.match(path))
    if not triggers:
        return

    listed = "\n".join(f"  - {path}" for path in triggers)
    deny(
        "README.md が未更新のため git commit を停止しました。\n\n"
        f"更新トリガー対象:\n{listed}\n\n"
        ".codex/flow.md の README 更新トリガー表を確認し、"
        "必要なセクションを更新してから再度コミットしてください。"
    )


if __name__ == "__main__":
    main()
