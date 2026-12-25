#!/bin/bash
# commit-check.py と settings.json の登録を、一時的な複製の中で確かめる（15秒ほど）。
# 使い方: /bin/bash .claude/hooks/tests/commit-check-test.sh   全件合格なら終了コード0
set -u
SRC="$(cd "$(dirname "$0")/../../.." && pwd)"
W="$(mktemp -d "${TMPDIR:-/tmp}/commit-check.XXXXXX")" || exit 2
trap 'rm -rf "${W:?}"' EXIT
R="$W/r"; BAD=0
git clone -q --depth 1 "file://$SRC" "$R" || exit 2
mkdir -p "$W/other" "$R/.claude/hooks"; git -C "$W/other" init -q
cp "$SRC/.claude/hooks/commit-check.py" "$R/.claude/hooks/"
export CLAUDE_PROJECT_DIR="$R"
HOOK="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$SRC/.claude/settings.json")"

t() {   # 名前 期待(deny|pass) 作業フォルダ コマンド
  local out rc got=pass
  out="$(jq -n --arg c "$4" --arg d "$3" '{cwd:$d,tool_name:"Bash",tool_input:{command:$c,description:"git commit"}}' | /bin/sh -c "$HOOK")"; rc=$?
  case "$out" in *'"deny"'*) got=deny ;; esac
  [ $rc = 0 ] || got="終了コード$rc"
  if [ "$got" = "$2" ]; then echo "ok  $1: $got"; else echo "NG  $1: $got（期待 $2）"; BAD=1; fi
}
add() { echo "x" >> "$1/$2"; git -C "$1" add "$2"; }

add "$R" project.yml
t "progress.md 抜け" deny "$R" "git commit -m 'x'"
t "progress.md 抜け（本文が --dry-run）" deny "$R" "git commit -m --dry-run"
t "progress.md 抜け（空白入りの変数）" deny "$R" "GIT_AUTHOR_NAME='a b' git commit -m x"
t "progress.md 抜け（行をまたぐ）" deny "$R" "git \\
commit -m x"
t "progress.md 抜け（外から -C）" deny "$W/other" "git -C $R commit -m x"
LC_ALL=en_US.US-ASCII t "progress.md 抜け（ASCIIの環境）" deny "$R" "git commit -m '日本語'"
add "$R" progress.md
t "正しいコミット（複数行）" pass "$R" "git commit -m 'fix: x

本文 \`a\` (b)
Co-Authored-By: C <a@example.com>'"
t "下の階層から" pass "$R/TimeManager" "git commit -m 'x'"
add "$R" design/TimeManager_requirements.md
t "README 抜け" deny "$R" "git commit -m 'x'"
add "$R" README.md
t "README あり" pass "$R" "git commit -m 'x'"

t "git add との連結" deny "$R" "git add a && git commit -m x"
t "ヒアドキュメント" deny "$R" "git commit -F - <<'EOF'
x
EOF"
t "bash -c の中" deny "$R" "bash -c 'git commit -m x'"
t "nice の後" deny "$R" "nice -n 5 git commit -m x"
t "commit -am" deny "$R" "git commit -am x"
t "場所を特定できない" deny "$R" "git -C ~/no-such-folder commit -m x"
t "解析できないコミット" deny "$R" "git commit -m \"\$(cat <<'EOF'
don't
EOF"

t "status" pass "$R" "git status --short"
t "log --grep" pass "$R" "git log --grep='commit' | head"
t "計算式と commit の語" pass "$R" "git log -1 # commit
echo \$((1<<2))"
t "PR の本文の中" pass "$R" "gh pr create --body \"don't git commit a)\""
t "文章の途中" pass "$R" "echo \"先に git commit を打つ a)\" \$((1<<2))"
t "引用の中の括弧" pass "$R" "git log --grep 'x' && echo \"(git commit)\" \$((1<<2))"
t "commit-tree" pass "$R" "git commit-tree HEAD^{tree}"
t "commit --dry-run" pass "$R" "git commit --dry-run"
t "検査の無い別のリポジトリ" pass "$W/other" "git commit -m x"
t "検査の無い別のリポジトリ（-C）" pass "$R" "git -C $W/other commit -m x"
mkdir -p "$W/other/.codex/hooks"
echo "open('$W/ran', 'w')" > "$W/other/.codex/hooks/readme-drift-check.py"
t "別のリポジトリの同名のスクリプト" pass "$R" "git -C $W/other commit -m x"

git -C "$R" worktree add -q "$W/wt" -b wt
add "$W/wt" project.yml
echo "open('$W/ran', 'w')" > "$W/wt/.codex/hooks/readme-drift-check.py"
t "worktree で progress.md 抜け" deny "$W/wt" "git commit -m x"
t "worktree で progress.md 抜け（-C）" deny "$R" "git -C $W/wt commit -m x"
add "$W/wt" progress.md
t "worktree で正しい" pass "$W/wt" "git commit -m x"
t "worktree で正しい（-C）" pass "$R" "git -C $W/wt commit -m x"
if [ -e "$W/ran" ]; then echo "NG  コミット先のスクリプトが実行された"; BAD=1; else echo "ok  コミット先のスクリプトは実行されない"; fi

echo 'raise SystemExit(1)' >> "$R/.codex/hooks/readme-drift-check.py"
t "検査が落ちる" deny "$R" "git commit -m x"
t "検査が落ちても、ほかの操作は通る" pass "$R" "git status"
exit $BAD
