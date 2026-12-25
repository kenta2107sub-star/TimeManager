---
paths:
  - "TimeManager/TimeManagerApp.swift"
  - "TimeManager/Views/RootView.swift"
  - "TimeManager/Views/MainTabView.swift"
  - "TimeManager/ViewModels/*.swift"
  - "TimeManager/Services/*ForegroundRefresh.swift"
  - "TimeManager/Services/LiveActivityService.swift"
  - "TimeManager/Services/NotificationService.swift"
  - "TimeManager/Utilities/TodayFollower.swift"
---

# 起動・復帰・日付変更（契約は詳細設計 13-4）

起動直後の予定と記録は空で、少し後に届く。空のまま処理すると、完了済みの予定に理由を聞く、Live Activity が始まらない、ロックの上限がずれる、という不具合になる。

- **起動・復帰のたびに動かす処理は、`ForegroundRefresh.Actions` に足す。** `AppForegroundRefresh.swift` で実際のサービスにつなぐ。画面の `onAppear` や `scenePhase` から直接は動かさない。
- 順序は、ウィジェットの記録の反映 → `timeManagerDataRefreshed` の通知 → Live Activity → 通知とウィジェット → Screen Time。Screen Time はサーバーの結果を最大10秒待つ。
- 画面の側は、データがそろった後に動くものは `timeManagerDataRefreshed`、日付だけに関わるものは `timeManagerDayMayHaveChanged` を受ける。
- 「今日」を持つ ViewModel は、`TodayFollower` で日付の変化に追従させる。
- 待った後（`await` の後）は、利用者が替わっていないかを確かめてから書く。
