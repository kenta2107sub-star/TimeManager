#!/usr/bin/env python3
"""git commit の直前に、Codex と同じ検査（.codex/hooks/readme-drift-check.py）を Claude Code でも動かす。

検査の中身は向こうを正とする。ここが決めるのは、どのコマンドを、どの作業場所の検査へ渡すかだけ。
- コミットの有無は、向こうの find_git_commits で調べる
- コミット先のリポジトリ（worktree を含む）に検査があれば、それを使う。無ければ何もしない
- コミットを含みうるコマンドで検査が落ちたときは、黙って通さずに止める
"""
import importlib.util
import json
import os
import re
import subprocess
import sys
from pathlib import Path

CHECK = ".codex/hooks/readme-drift-check.py"
MENTION = re.compile(r"\bgit\b[\s\S]*\bcommit\b")
# 解析できないコマンドを止めるのは、行かコマンドの先頭に git commit があるときだけ
AT_START = re.compile(r"(?:^|[\n;&|])\s*git\s+(?:-\S+\s+)*commit(?![\w-])")
NOT_A_COMMIT = {"--dry-run", "--help", "-h"}
HOW_TO = (
    "\n\n通る書き方: git add <ファイル> を先に別の呼び出しで打ち、その後 git commit -m '件名と本文' だけを打つ。"
    "本文は、シングルクォートの中でそのまま改行する（<<EOF・$(...)・&&・リダイレクトは付けない）。"
    "別の場所のリポジトリへは git -C <絶対パス> commit で打つ。"
)


def deny(reason):
    sys.stdout.buffer.write(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": reason + HOW_TO,
    }}, ensure_ascii=False).encode("utf-8"))


def load_parser():
    spec = importlib.util.spec_from_file_location("readme_drift_check", Path(__file__).resolve().parents[2] / CHECK)
    module = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(module)
    return module.find_git_commits


def reason_to_stop(raw, command, cwd):
    try:
        commits = load_parser()(command, cwd)
    except (ValueError, IndexError, RecursionError):
        return "Shell構文を解析できないため、git commitの有無を確認できません。" if AT_START.search(command) else None
    for place in {found[0] for found in commits if not NOT_A_COMMIT & set(found[1])}:
        top = subprocess.run(["git", "-C", str(place), "rev-parse", "--show-toplevel"], capture_output=True, encoding="utf-8")
        if top.returncode != 0:
            if place != cwd:
                return f"コミット先を特定できません: {place}"
            continue
        check = Path(top.stdout.strip()) / CHECK
        if not check.is_file():
            continue
        result = subprocess.run([sys.executable, str(check)], input=raw, capture_output=True,
                                env={**os.environ, "PYTHONUTF8": "1"})
        if result.returncode != 0:
            raise RuntimeError(result.stderr.decode("utf-8", "replace").strip()[-200:])
        if result.stdout.strip():
            return json.loads(result.stdout)["hookSpecificOutput"]["permissionDecisionReason"]
    return None


def main():
    raw = sys.stdin.buffer.read()
    try:
        payload = json.loads(raw)
        command, cwd = payload["tool_input"]["command"], Path(payload["cwd"]).resolve()
    except (ValueError, KeyError, TypeError):
        return
    if not isinstance(command, str) or not MENTION.search(command):
        return
    try:
        reason = reason_to_stop(raw, command, cwd)
    except (Exception, SystemExit) as error:  # 理由を問わず、検査できなかったコミットは通さない
        reason = f"コミット前の検査がエラーで終わりました: {error!r}"
    if reason:
        deny(reason)


main()
