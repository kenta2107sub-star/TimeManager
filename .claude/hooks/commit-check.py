#!/usr/bin/env python3
"""git commit の直前に、Codex と同じ検査（.codex/hooks/readme-drift-check.py）を Claude Code でも動かす。

検査の中身は向こうを正とする。ここが決めるのは、どのコマンドを、どの作業場所について検査するかだけ。
- コミットの有無は、向こうの find_git_commits で調べる
- コミット先がこのリポジトリ（worktree を含む）のときだけ検査する。別のリポジトリには何もしない
- 動かすのは、このフックと同じ作業場所にある検査だけ。コミット先に置かれたスクリプトは実行しない
- コミットを含みうるコマンドで検査が落ちたときは、黙って通さずに止める
"""
import contextlib
import importlib.util
import io
import json
import re
import subprocess
import sys
from pathlib import Path

CHECK = Path(__file__).resolve().parents[2] / ".codex/hooks/readme-drift-check.py"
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


def load_check():
    spec = importlib.util.spec_from_file_location("readme_drift_check", CHECK)
    module = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(module)
    return module


def repository(place):
    """(作業場所の先頭, 本体の .git)。worktree どうしは本体の .git が同じになる。リポジトリでなければ None"""
    found = subprocess.run(["git", "-C", str(place), "rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir"],
                           capture_output=True, encoding="utf-8")
    if found.returncode != 0:
        return None
    top, common = found.stdout.splitlines()
    return Path(top).resolve(), Path(common).resolve()


def run_check(check, top, payload):
    """検査の main() を、作業場所だけを差し替えて動かし、止める理由を返す"""
    check.PROJECT_ROOT = top
    output, stdin = io.StringIO(), sys.stdin
    sys.stdin = io.StringIO(json.dumps(payload))
    try:
        with contextlib.redirect_stdout(output):
            check.main()
    finally:
        sys.stdin = stdin
    return json.loads(output.getvalue())["hookSpecificOutput"]["permissionDecisionReason"] if output.getvalue().strip() else None


def reason_to_stop(payload, command, cwd):
    check = load_check()
    try:
        commits = check.find_git_commits(command, cwd)
    except (ValueError, IndexError, RecursionError):
        return "Shell構文を解析できないため、git commitの有無を確認できません。" if AT_START.search(command) else None
    own = repository(CHECK.parent)
    if own is None:
        raise RuntimeError("このフックのリポジトリを特定できません")
    # 引数が --dry-run などだけのときに限り、コミットではないとみなす（-m --dry-run は本物のコミット）
    for place in {found[0] for found in commits if not found[1] or not set(found[1]) <= NOT_A_COMMIT}:
        target = repository(place)
        if target is None:
            if place != cwd:
                return f"コミット先を特定できません: {place}"
        elif target[1] == own[1]:
            reason = run_check(check, target[0], payload)
            if reason:
                return reason
    return None


def main():
    try:
        payload = json.loads(sys.stdin.buffer.read())
        command, cwd = payload["tool_input"]["command"], Path(payload["cwd"]).resolve()
    except (ValueError, KeyError, TypeError):
        return
    if not isinstance(command, str) or not MENTION.search(command):
        return
    try:
        reason = reason_to_stop(payload, command, cwd)
    except (Exception, SystemExit) as error:  # 理由を問わず、検査できなかったコミットは通さない
        reason = f"コミット前の検査がエラーで終わりました: {error!r}"
    if reason:
        deny(reason)


main()
