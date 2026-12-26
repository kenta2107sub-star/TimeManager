#!/bin/bash
# 全ターゲットの Swift の型を検査する。アプリは作らない。
#
# 使い方: /bin/bash Tools/check/typecheck.sh [all|app|module|tests|widget|monitor|report ...]
#   all は app と module を先に、残りを後に、それぞれ並列で動かす。tests は module の結果を使う。
#
# Firebase などは、過去のシミュレータ向けビルドの部品を読み取りだけで使う。
#   部品の場所を変えるときは TM_BUILD=<...>/Build を付ける。部品が無ければ終了コード2で止まる。
# #Preview は Claude のサンドボックスでマクロを展開できないため、外した写しを検査する。
# 途中のファイルとログは DerivedData/checks/types に置く。
set -u
# 日本語のパスは、呼び方で内部の文字の表し方が変わる。変わるとモジュールの控えが使えなくなるので、OSの返す形にそろえる
HERE="$(cd "$(dirname "$0")" && /bin/pwd -P)"; REPO="$(cd "$HERE/../.." && /bin/pwd -P)"
[ "$(uname)" = Darwin ] || { echo "Mac でだけ動きます"; exit 2; }
B="${TM_BUILD:-$REPO/DerivedData/FR28Device-1215.WGmC1k/SimData/Build}"
P="$B/Products/Debug-iphonesimulator"
MAPS="$B/Intermediates.noindex/GeneratedModuleMaps-iphonesimulator"
OUT="$REPO/DerivedData/checks/types"
DEV=/Applications/Xcode.app/Contents/Developer
PLAT="$DEV/Platforms/iPhoneSimulator.platform/Developer"

if [ "${TM_PREPARED:-}" != 1 ]; then
  [ -d "$MAPS" ] && [ -d "$P" ] || { echo "ビルドの部品がありません: $B"; exit 2; }
  mkdir -p "$OUT/maps" "$OUT/mod" "$OUT/mc"
  python3 -I "$HERE/strip-previews.py" "$REPO" "$OUT/src" || exit 2
  for m in "$MAPS"/*; do   # 部品の中の絶対パスを、このリポジトリの場所へ向け直す
    sed -E -e "s#\"/[^\"]*/SourcePackages/checkouts/#\"$REPO/LocalPackages/#" \
           -e "s#\"/[^\"]*/GeneratedModuleMaps-iphonesimulator/#\"$OUT/maps/#" "$m" > "$OUT/maps/${m##*/}"
  done
  export TM_PREPARED=1
  [ $# -gt 0 ] || set -- all
  if [ "$1" = all ]; then
    rc=0
    /bin/bash "$0" app & a=$!; /bin/bash "$0" module & b=$!
    wait $a || rc=1; wait $b || rc=1
    [ $rc = 0 ] || exit 1
    pids=()
    for t in tests widget monitor report; do /bin/bash "$0" $t & pids+=($!); done
    for p in "${pids[@]}"; do wait "$p" || rc=1; done
    exit $rc
  fi
fi

F=(-swift-version 5 -D DEBUG -sdk "$PLAT/SDKs/iPhoneSimulator.sdk" -target "$(uname -m)-apple-ios16.2-simulator"
   -module-cache-path "$OUT/mc" -I "$OUT/mod" -I "$P" -F "$P" -F "$P/PackageFrameworks")
for m in "$OUT"/maps/*.modulemap; do F+=(-Xcc "-fmodule-map-file=$m"); done
while IFS= read -r i; do F+=(-Xcc "-I$REPO/$i"); done < "$HERE/include-paths.txt"
# ターゲットに入るファイルは project.yml から読む
sources() {
  /usr/bin/ruby -ryaml -e '
    YAML.load_file(ARGV[1])["targets"][ARGV[0]]["sources"].each { |s|
      p = s.is_a?(String) ? s : s["path"]; ex = s.is_a?(Hash) ? (s["excludes"] || []) : []
      puts((File.directory?(p) ? Dir.glob("#{p}/**/*.swift").sort : [p]).select { |f| f.end_with?(".swift") && !ex.include?(File.basename(f)) }) }' "$1" "$REPO/project.yml"
}

cd "$OUT/src" || exit 2
RC=0
for T in "$@"; do
  case "$T" in
    app)     M=TimeManager; X=(-emit-sil -wmo -o /dev/null) ;;
    module)  M=TimeManager; X=(-enable-testing -emit-module -emit-module-path "$OUT/mod/TimeManager.swiftmodule") ;;
    tests)   M=TimeManagerTests; X=(-typecheck -F "$PLAT/Library/Frameworks" -I "$PLAT/usr/lib") ;;
    widget)  M=TimeManagerWidget; X=(-typecheck -application-extension) ;;
    monitor) M=TimeManagerScreenTimeMonitor; X=(-typecheck -application-extension) ;;
    report)  M=TimeManagerActivityReport; X=(-typecheck -application-extension) ;;
    *) echo "名前が違います: $T"; exit 2 ;;
  esac
  S=(); while IFS= read -r x; do S+=("$x"); done < <(sources "$M")
  [ ${#S[@]} -gt 0 ] || { echo "$T: ファイルが0件"; exit 2; }
  "$DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" "${F[@]}" "${X[@]}" -module-name "$M" "${S[@]}" > "$OUT/$T.log" 2>&1
  R=$?; [ $R = 0 ] || RC=1
  echo "$T: ファイル ${#S[@]}件 終了 $R エラー $(grep -c 'error:' "$OUT/$T.log")件"
  grep 'error:' "$OUT/$T.log" | sort -u | sed "s#$OUT/src/##" | head -25
done
exit $RC
