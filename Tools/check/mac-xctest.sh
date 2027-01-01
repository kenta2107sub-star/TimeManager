#!/bin/bash
# 計算と保存のテストを、シミュレータを使わずに Mac の XCTest で動かす（1組1分ほど。store だけは組み立てに5分以上かかる）。
#
# 使い方: /bin/bash Tools/check/mac-xctest.sh all      全部の組を並列で動かす
#         /bin/bash Tools/check/mac-xctest.sh <offline|history|applock|guidance|store> ...
#
#   offline  圏外の保存、ウィジェットの記録、起動・復帰の順序、Live Activityの文字列化
#   history  「今後すべて」の履歴、私用の日付の移動、約束の変更は明日から
#   applock  アプリロックの監視の判断（サービスを通すテストは含まない）
#   store    FirestoreService（メモリ上の経路）、通知の内容、画面のViewModel。代役は linux-stubs/ を使う
#   guidance 残り時間、ウィジェットに出す回、予定の長さ、未実施の減点、重なる予定の並べ方
#
# 製品コードとテストの写しを DerivedData/checks/mac に作って動かす。元のファイルは変えない。
# 写しでだけ変えること: Claude のサンドボックスで失敗する .atomic を外す、一時フォルダと Bundle.main を差し替える、
#   Mac に無い ActivityKit の読込みを外す（代役は stubs/ActivityStub.swift）。
# テストか製品のファイルが増えたら、下の組に足す。終了コードは、失敗があるか0件なら1。
set -u
# 日本語のパスは、呼び方で内部の文字の表し方が変わる。変わるとモジュールの控えが使えなくなるので、OSの返す形にそろえる
HERE="$(cd "$(dirname "$0")" && /bin/pwd -P)"; REPO="$(cd "$HERE/../.." && /bin/pwd -P)"
[ "$(uname)" = Darwin ] || { echo "Mac でだけ動きます"; exit 2; }
BASE="$REPO/DerivedData/checks/mac"
DEV=/Applications/Xcode.app/Contents/Developer
FW="$DEV/Platforms/MacOSX.platform/Developer/Library/Frameworks"
LIB="$DEV/Platforms/MacOSX.platform/Developer/usr/lib"

COMMON=(Models/Schedule Models/PromiseSupport Models/PromiseChange Models/Record Models/Weekday Models/WeeklyDayCondition Models/PrivateEvent
        Models/PrivateEventRecurrence Models/ScheduleHistory Services/JapaneseHolidayProvider
        Utilities/ScheduleTiming Extensions/Date+TimeManager)

if [ "${1:-all}" = all ]; then set -- offline history applock guidance store; fi
if [ $# -gt 1 ]; then
  pids=(); rc=0
  for n in "$@"; do /bin/bash "$0" "$n" & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p" || rc=1; done
  exit $rc
fi

NAME="$1"; TESTS=(); SOURCES=(); STUBS=(); MODULE=T; OPT=-Onone
case "$NAME" in
  offline)
    TESTS=(OfflineWriteTests WidgetRecordSyncTests ForegroundRefreshTests)
    SOURCES=("${COMMON[@]}" Services/ServerWrite Services/RecordOperationRunner Services/BackgroundTaskLease
             Services/WidgetRecordSyncService Services/ForegroundRefresh Services/LateFailureMessage
             Models/WidgetScheduleEntry Models/TimeManagerActivityAttributes Utilities/TodayFollower Utilities/StreakCalculator)
    STUBS=(FirestoreStub ActivityStub) ;;
  history)
    TESTS=(ScheduleHistoryTests PrivateEventDateShiftTests PromiseChangeTests)
    SOURCES=("${COMMON[@]}" Models/ScheduleException Services/SavedSchedulePlan)
    STUBS=(ResolveStub) ;;
  applock)
    TESTS=(AppLockMonitoringTests)
    SOURCES=(Models/AppLockMonitoring) ;;
  guidance)
    TESTS=(RecordGuidanceTests DelayPenaltyTests TimelineBandTests StartCheckTests PromiseLockPlanTests PromiseFlowTests DayBandTests LockListTests WeekReviewTests HomeSceneTests)
    SOURCES=("${COMMON[@]}" Models/PromiseLockPlan Models/Category Utilities/PromiseFlow Utilities/DayBand Utilities/LockList Utilities/WeekReview Utilities/HomePictureState
             Scenes/PictureNode Scenes/PicturePath Scenes/PicturePainter Scenes/RailPicture Scenes/CatPicture Scenes/TankPicture
             Scenes/MarblePicture Scenes/TowerPicture Scenes/BalloonPicture Scenes/SeasonPicture Models/WidgetScheduleEntry Models/StartRequest Utilities/StartCheck Utilities/RemainingTime Utilities/DelayPenalty) ;;
  store)
    MODULE=TimeManager   # テストの中に TimeManager.型名 と書いた所がある
    OPT=-O               # 最適化なしだと、async の関数が待ち続けて止まることがある（Swift 5.9.2。linux-xctest.py と同じ）
    TESTS=(FirestoreServiceScheduleMatchingTests HomeViewModelTests PrivateEventRecurrenceTests PrivateEventTests RangeTimelineViewModelTests
           SavedScheduleOccurrenceTests SavedScheduleRegressionTests SavedDayTests ScheduleFormOperationTests ScheduleNotificationTests GardenViewModelTests
           RecordTests ScheduleTests PromiseStoreTests PromiseLockServiceTests)
    SOURCES=(Extensions/Date+TimeManager Resources/MockData Views/Components/OperationResultBanner)
    for f in "$REPO"/TimeManager/{Models,Utilities,Services,ViewModels,Scenes}/*.swift; do
      f="${f#$REPO/TimeManager/}"; f="${f%.swift}"
      case "${f##*/}" in   # 画面・Screen Time・ログインに触れるものは、代役か対象外
        LiveActivityRecordIntents|ScheduledLockSettings|ScreenTimeSettings|TimeManagerActivityAttributes) ;;
        AppForegroundRefresh|DevicePromiseLockSystem|FirebaseAuthService|LiveActivityService|ScheduledLockService|ScreenTimeService|AppLockViewModel|AuthViewModel) ;;
        *) SOURCES+=("$f") ;;
      esac
    done ;;
  *) echo "組の名前が違います: $NAME"; exit 2 ;;
esac

W="$BASE/$NAME"
rm -rf "${W:?}/src" "${W:?}/T.xctest" "${W:?}/tmp"
mkdir -p "$W/src" "$W/tmp" "$W/T.xctest/Contents/MacOS" "$W/T.xctest/Contents/Resources" "$BASE/mc-$NAME"
for t in "${TESTS[@]}"; do
  sed -e '/^@testable import TimeManager/d' \
      -e 's/FileManager\.default\.temporaryDirectory/URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"]!)/' \
      "$REPO/TimeManagerTests/$t.swift" > "$W/src/$t.swift" || exit 1
done
if [ "$NAME" = applock ]; then   # DeviceActivity・FamilyControls を使う後半は、Mac では組み立てられない
  sed -i '' -e '/^import DeviceActivity/d' -e '/^import FamilyControls/d' \
      -e '/^\/\/\/ サービスを通して、監視の登録/,$d' "$W/src/AppLockMonitoringTests.swift"
fi
for s in "${SOURCES[@]}"; do
  sed -e '/^import ActivityKit/d' -e 's/, options: \.atomic//' -e 's/Bundle\.main/Bundle(for: HarnessMarker.self)/' \
      "$REPO/TimeManager/$s.swift" > "$W/src/${s##*/}.swift" || exit 1
done
if [ "$NAME" = store ]; then
  for s in FirebaseStub AppleStub; do cp "$HERE/linux-stubs/$s.swift" "$W/src/" || exit 1; done
  # App Groupの置き場所を、写しの一時フォルダへ向ける
  cat > "$W/src/GroupStub.swift" <<'EOF'
import Foundation
extension FileManager {
    func containerURL(forSecurityApplicationGroupIdentifier id: String) -> URL? {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"]!).appendingPathComponent(id)
        try? createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
EOF
  sed -i '' -E -e '/^import (FirebaseFirestore|FirebaseAuth|OSLog|UIKit|UserNotifications|WidgetKit|SwiftUI|DeviceActivity|FamilyControls|ManagedSettings)$/d' "$W"/src/*.swift
  sed -i '' -e '/^struct OperationAppearance/,$d' "$W/src/OperationResultBanner.swift"   # 画面の部品と同じファイルの、知らせの部分だけを使う
  for f in "$W"/src/*.swift; do grep -q '^import Foundation' "$f" || printf 'import Foundation\n%s\n' "$(cat "$f")" > "$f.new" && [ -f "$f.new" ] && mv "$f.new" "$f"; done
fi
for s in ${STUBS[@]+"${STUBS[@]}"}; do cp "$HERE/stubs/$s.swift" "$W/src/" || exit 1; done
printf 'final class HarnessMarker {}\n' > "$W/src/HarnessMarker.swift"
find "$REPO/TimeManager" -name JapaneseHolidays.csv -exec cp {} "$W/T.xctest/Contents/Resources/" \;
cat > "$W/T.xctest/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>T</string><key>CFBundleIdentifier</key><string>local.t</string><key>CFBundlePackageType</key><string>BNDL</string></dict></plist>
EOF

if ! "$DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" -swift-version 5 "$OPT" -D DEBUG \
  -sdk "$DEV/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "$BASE/mc-$NAME" -module-name "$MODULE" -F "$FW" -I "$LIB" -L "$LIB" -framework XCTest \
  -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB" \
  -emit-library -Xlinker -bundle -o "$W/T.xctest/Contents/MacOS/T" "$W"/src/*.swift > "$W/build.log" 2>&1; then
  echo "[$NAME] ビルド失敗（$W/build.log）"
  grep 'error:' "$W/build.log" | sort -u | sed "s#$W/src/##" | head -20
  exit 1
fi

TMPDIR="$W/tmp" "$DEV/usr/bin/xctest" "$W/T.xctest" > "$W/run.log" 2>&1 &
P=$!; I=0
while kill -0 $P 2>/dev/null && [ $I -lt 90 ]; do sleep 1; I=$((I+1)); done
kill $P 2>/dev/null && echo "[$NAME] 90秒で打ち切り"
wait $P 2>/dev/null; RC=$?
grep -E 'error:|Fatal' "$W/run.log" | sed "s#$W/src/##" | cut -c1-300 | head -30
SUM="$(grep -E 'Executed [0-9]+ test' "$W/run.log" | tail -1 | sed 's/^[[:space:]]*//')"
echo "[$NAME] ${SUM:-結果なし（$W/run.log）}"
case "$SUM" in ''|'Executed 0 '*) exit 1 ;; esac
[ $RC = 0 ]
