#!/bin/bash
# シミュレータの全件テストを、時間の制限なしで1回動かす。
#
# 使い方（VS Code の中ではなく、Mac の「ターミナル」で、本人が実行する）:
#   /bin/bash Tools/check/full-test.sh [テストのターゲット/クラス[/メソッド] ...]
#
# ios-build.sh の test と同じオプションで動かす。違うのは、45分で打ち切らないことと、組み立てた部品を残すこと。
#   部品とログ: DerivedData/checks/full-test（Git の対象外。再起動しても消えない。2回目からは短く済む）
# 専用のシミュレータを1台作り、終わったらその1台だけを消す。ほかの xcodebuild が動いていれば、終わるまで待つ。
# 終わるまで、Swift・project.yml・project.pbxproj・LocalPackages を変えず、充電器につないだままにする。
# 終了コードは xcodebuild と同じ。テストが0件なら3。
set -u
HERE="$(cd "$(dirname "$0")" && /bin/pwd -P)"; REPO="$(cd "$HERE/../.." && /bin/pwd -P)"
[ "$(uname)" = Darwin ] || { echo "Mac でだけ動きます"; exit 2; }
BIN="${TM_BIN:-/usr/bin}"   # 動作の確認のときだけ、代役のコマンドの場所に差し替える
WAIT="${TM_WAIT:-30}"
OUT="$REPO/DerivedData/checks/full-test"
LOG="$OUT/last.log"; LOCK="$OUT/lock"; SIM=""; XCB=""

run() { /usr/bin/env -i HOME="$HOME" USER="$(id -un)" PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=en_US.UTF-8 "$@"; }
cleanup() {
  trap '' INT TERM HUP
  if [ -n "$XCB" ] && kill -0 "$XCB" 2>/dev/null; then kill "$XCB"; wait "$XCB" 2>/dev/null; fi
  if [ -n "$SIM" ]; then
    run "$BIN/xcrun" simctl shutdown "$SIM" >/dev/null 2>&1
    run "$BIN/xcrun" simctl delete "$SIM" || echo "シミュレータ $SIM を消せませんでした"
  fi
  rmdir "$LOCK" 2>/dev/null
}

ONLY=()
for t in "$@"; do
  case "$t" in ''|-*|*[[:space:]]*) echo "テスト名に使えない形です: $t"; exit 2 ;; esac
  ONLY+=("-only-testing:$t")
done
[ -f "$REPO/TimeManager/Resources/GoogleService-Info.plist" ] || { echo "TimeManager/Resources/GoogleService-Info.plist がありません"; exit 2; }
mkdir -p "$OUT" || exit 2
mkdir "$LOCK" 2>/dev/null || { echo "full-test.sh がもう動いているか、前回が強制終了されています。動いていなければ、次のフォルダを消してからやり直してください: $LOCK"; exit 2; }
trap cleanup EXIT
trap 'echo "中断しました"; exit 130' INT TERM HUP

while "$BIN/pgrep" -x xcodebuild >/dev/null; do
  echo "$(date +%H:%M) ほかの xcodebuild が終わるのを待っています"
  sleep "$WAIT"
done

state() { git -C "$REPO" rev-parse HEAD; git -C "$REPO" status --porcelain -- . ':(exclude)*.md'; git -C "$REPO" diff HEAD -- . ':(exclude)*.md' | shasum; }
BEFORE="$(state)"
SIM="$(run "$BIN/xcrun" simctl create "tm-full-test-$$" "iPhone 15" com.apple.CoreSimulator.SimRuntime.iOS-17-2)"
case "$SIM" in
  *[!0-9A-F-]*|'') echo "シミュレータを作れません: $SIM"; SIM=""; exit 2 ;;
esac

rm -rf "${OUT:?}/result.xcresult"
echo "$(date '+%m/%d %H:%M') 全件テストを始めます。ログ: $LOG"
T0=$SECONDS
/usr/bin/caffeinate -i -w $$ &
run "$BIN/xcodebuild" test \
  -project "$REPO/TimeManager.xcodeproj" -scheme TimeManager -configuration Debug \
  -derivedDataPath "$OUT/dd" -clonedSourcePackagesDirPath "$OUT/SourcePackages" \
  -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
  -resultBundlePath "$OUT/result.xcresult" \
  -destination "id=$SIM" -parallel-testing-enabled NO ${ONLY[@]+"${ONLY[@]}"} \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO > "$LOG" 2>&1 &
XCB=$!
wait "$XCB"; CODE=$?; XCB=""

echo "--- エラーと、失敗したテスト（最初の30件） ---"
grep -aE '(^|[^a-zA-Z])error:|^Test Case .* failed|Restarting after unexpected exit' "$LOG" | awk '!s[$0]++' | head -30
# スイートごとに何度も出るので、いちばん多い件数の行を全体とみなす
LINE="$(grep -aE 'Executed [0-9]+ tests?,' "$LOG" | awk '{for(i=1;i<NF;i++) if($i=="Executed" && $(i+1)+0>=m){m=$(i+1)+0; l=$0}} END{print l}')"
COUNT="$(printf '%s' "$LINE" | sed -nE 's/.*Executed ([0-9]+) tests?,.*/\1/p')"
echo "--- 結果 ---"
echo "コミット: $(git -C "$REPO" rev-parse --short HEAD)"
echo "未コミットの件数: $(git -C "$REPO" status --porcelain | wc -l | tr -d ' ')"
echo "所要: $(( (SECONDS - T0) / 60 ))分"
echo "終了コード: $CODE"
echo "テスト件数: ${LINE:-なし}"
[ "$(state)" = "$BEFORE" ] || echo "注意: テストの間にコードが変わりました。この結果は、今のコードの合格とは言えません"
if [ "$CODE" = 0 ] && [ "${COUNT:-0}" -eq 0 ]; then echo "テストが1件も動いていません"; CODE=3; fi
exit "$CODE"
