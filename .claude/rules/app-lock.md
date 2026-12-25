---
paths:
  - "TimeManager/**/ScreenTime*.swift"
  - "TimeManager/**/AppLock*.swift"
  - "TimeManager/**/ScheduledLock*.swift"
  - "TimeManagerScreenTimeMonitor/**"
  - "TimeManagerActivityReport/**"
---

# アプリロック（契約は詳細設計 13-5）

- **監視を登録し直すと、OS は使用時間を0から数え直す。** 区間の途中の登録では `intervalDidStart` も直ちに呼ばれる。登録するかどうかは `AppLockMonitoring.action` だけで決め、判断を変えるときは先に `AppLockMonitoringTests` を書く。
- **`startMonitoring` の前に、拡張が読む登録内容を書く。** 失敗したら登録内容を消し、画面に出して、次の復帰でやり直す。
- **上限の知らせは届かないことがある。** そのため予備の知らせも登録している（`eventOffsets`）。
- 許容時間0分は、知らせを待たずに直接ロックする。
- 監視・ロック・残り時間の3か所は、アプリ・カテゴリ・ウェブサイトの3種類を同じ選択から作る。
- 登録内容はアプリ本体だけが書き、上限に達した記録は監視の拡張が書く。
- `AppLockMonitoring.swift` は `project.yml` で拡張2つにも入れている。ここから参照する型を増やすときは、拡張の側にも入れる。

監視の数は、アプリと拡張の合計で20件まで。
シミュレータではロックが掛からない。変更したら、`progress.md` に実機で確かめる項目を書く。
