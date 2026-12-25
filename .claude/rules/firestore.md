---
paths:
  - "firestore.rules"
  - "TimeManager/Services/FirestoreService.swift"
  - "TimeManager/Services/FirebaseAuthService.swift"
  - "TimeManager/Services/ServerWrite.swift"
  - "TimeManager/Services/SavedSchedulePlan.swift"
  - "TimeManager/Services/RecordOperationRunner.swift"
  - "TimeManager/Services/WidgetRecordSyncService.swift"
  - "TimeManager/Models/Schedule*.swift"
  - "TimeManager/Models/Record.swift"
  - "Tools/check/rules-check.py"
---

# Firestore の読み書き（契約は詳細設計 13-1〜13-3）

- **圏外では、書込みの完了通知が返らない。** 端末には保存されている。`FirestoreService` の中では `accept(...)`、ほかのファイルでは `ServerWrite.submit(...)` を通す。圏外では待たず、通信時も最大3秒だけ待つ。`commit()` を直接 `await` すると、保存画面が閉じなくなる（通信が前提のログイン処理だけは例外）。
- **トランザクションは通信が必須。** 圏外でも使う操作はバッチで書く。
- **後から断られた書込みは、画面に出す。** `accept` の `lateFailure` に、本人へ見せる文を渡す。
- **予定・例外・記録・適用行の書込みは、同じバッチで更新番号を進める**（`advanceScheduleRevision`）。カテゴリを指す書込みは `requireCategory` も同じバッチに入れる。`firestore.rules` が検査するのは一部の書込みだけなので、抜けても断られず、古い内容との照合が黙って狂う。
- **「今後すべて」の変更は、過去を書き換えない。** 変更前の内容は `pastVersions`、終わった日は `endedFrom` に残す。画面で変えた項目だけを書く（`ScheduleHistory.swift` の `ScheduleEdit`）。

書込みの形を変えたら、`Tools/check/rules-check.py` に通る形と断られる形を足して動かす。
`firestore.rules` の変更と本番への反映は、それぞれ先に本人の承認を得る。
