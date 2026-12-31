#!/bin/bash
# ホームの7つの絵（FR-33）が、見本（ui-preview/promise-2026-12/scenes.js）と同じ図形・位置・大きさ・色になることを確かめる（1分ほど）。
#
# 使い方: /bin/bash Tools/check/scene-check.sh [絵の番号,...]   番号は 0=列車 から 6=季節。省くと全部
#
# 時刻・約束の数・遅れ・季節・押した直後などを変えた条件を、絵ごとに400通り作る。数字は 0.001 まで比べる。
# node が要る。途中のファイルは DerivedData/checks/scenes に置く。終了コードは、違いがあれば1。
set -u
HERE="$(cd "$(dirname "$0")" && /bin/pwd -P)"; REPO="$(cd "$HERE/../.." && /bin/pwd -P)"
OUT="$REPO/DerivedData/checks/scenes"; mkdir -p "$OUT/mc"
NODE="$(command -v node || echo /usr/local/bin/node)"
[ -x "$NODE" ] || { echo "node がありません"; exit 2; }
"$NODE" "$HERE/scene-check.js" cases "${1:-0,1,2,3,4,5,6}" > "$OUT/cases.json" || exit 2
DEV=/Applications/Xcode.app/Contents/Developer
"$DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" -sdk "$DEV/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" -O -swift-version 5 -module-cache-path "$OUT/mc" -parse-as-library "$REPO"/TimeManager/Scenes/*.swift "$HERE/scene-dump.swift" -o "$OUT/dump" 2>&1 \
  | grep -E 'error|警告|warning: unused' | sort -u | head -30
[ "${PIPESTATUS[0]}" = 0 ] || { echo "組み立てに失敗しました"; exit 1; }
"$OUT/dump" "$OUT/cases.json" "$OUT/shapes.txt" || exit 1
"$NODE" "$HERE/scene-check.js" compare "$OUT/cases.json" "$OUT/shapes.txt"
