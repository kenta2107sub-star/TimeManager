# FR-26 セキュリティ差分監査の現状

**実施日:** 2026-10-27

**方式:** 正式Codex Security Plugin差分監査（offline・read-only・source review）

**Scan ID:** `a23aaba2-87fe-4a91-9053-f42c3bf6806b`

**基準コミット:** `06710bcc2bd8ee5c31e1be99b5b5a696208f494b`

**Snapshot digest:** `codex-security-snapshot/v1:sha256:8908674cabac581f1ae6a143c39abe01b5a52188eb2b9d8ec7b83c55c23b1082`

**結果:** completed／coverage complete／検出0件／deferred 0件。

対象は分離したFR-26作業ツリー差分25ファイル（ソースinventory 17件と追加8件）および直接の認証・Root・logger支援経路。私用CRUDと所有者境界、Home／Calendar、フォーム、配色、デモ・テスト注入、祝日CSV、build定義、HTMLプレビュー、関連設計を確認した。全リポジトリ・実行時・OS機能の安全性を保証する監査ではない。運用設定、AGENTS.md、`.grill/`、履歴混在のREADME／progressは差分対象から除外している。

## 正規成果物

このファイルはローカル状態の要約と参照先だけを記録する。以下のPlugin生成成果物を正とし、内容は書き換えていない。

- [正規レポート](/Users/hoshikenta/.codex/state/plugins/codex-security/scans/TimeManager/06710bcc2bd8ee5c31e1be99b5b5a696208f494b_20261027T070103Z_l8or6rdx/report.md)
- [scan-manifest.json](/Users/hoshikenta/.codex/state/plugins/codex-security/scans/TimeManager/06710bcc2bd8ee5c31e1be99b5b5a696208f494b_20261027T070103Z_l8or6rdx/scan-manifest.json)
- [findings.json](/Users/hoshikenta/.codex/state/plugins/codex-security/scans/TimeManager/06710bcc2bd8ee5c31e1be99b5b5a696208f494b_20261027T070103Z_l8or6rdx/findings.json)
- [coverage.json](/Users/hoshikenta/.codex/state/plugins/codex-security/scans/TimeManager/06710bcc2bd8ee5c31e1be99b5b5a696208f494b_20261027T070103Z_l8or6rdx/coverage.json)

## 検証境界と後続作業

承認済みライト`#6C496F`／ダーク`#D3A7D8`・淡色面上の固定濃紫は実装済み。新配色のnative buildは199.185秒・終了0、再接続後のUSB更新は11.609秒・終了0、hash一致を確認済み。ユーザー回答「両テーマ問題なし」は直前のHome見出し・追加・アイコンとCalendar 10/12追加→取消の両テーマ確認に対する操作報告として扱う。新しい画像や自動色測定は取得していない。XCTest133件、認可15項目、主要CRUD手動PASSを再利用し、正式コード再レビューは未解決の必須0・推奨0・任意0。今回の監査と文書同期では追加テスト・build・端末操作は行っていない。

本番の実効ルール・設定は監査時点では未確認だった。監査後のメインによる読取ではrelease／rulesetのGETが200で、`privateEvents`の許可は含まれていなかった。認証更新のPOSTのみ200、本番書込み0件・予定データアクセスなし・認証ファイル不変（[読取結果](.codex/eval/results/fr26-production-rules-read-2026-10-27/result.json)）。owner限定privateEventsルールの反映は未承認・未実施で、正規監査成果物は監査時点の記録として保持する。

本番現物は基準コミットの`firestore.rules`と完全一致し、ローカルとの差分はprivateEventsの本人限定allow 3行だけとメインが確認した。既存schedules／categories／records／scheduleExceptionsのルールに差分はない（[必要差分](.codex/eval/results/fr26-production-rules-read-2026-10-27/required.diff)）。読取は監査完了後の別作業で、正規scanのoffline scopeは変更しない。

実SDKエラー文の内容は未実測。DEBUGデモはFirebase構成を避ける一方、通常のXCTestホストは`FirebaseApp.configure()`を通り、私用CRUDだけ注入先を使う。Runner／SDK／署名問題の内部原因は未解決。本番反映には別の明示承認が必要。

---

# 過去記録: FR-25 セキュリティレビュー

以下はFR-25の記録であり、FR-26の判定とは分ける。

**実施日:** 2026-09-03  
**差分再確認日:** 2026-09-14  
**方式:** Codex Security差分監査  
**対象:** FR-25の製品実装差分と追加テスト  
**Scan ID:** `daa2d598-eef4-47af-a1d8-6ad4e0b83394`

## 結果

| 区分 | 件数 |
|---|---:|
| 要修正 | 0 |
| 要判断 | 0 |
| 参考 | 0 |

App Group永続化、DeviceActivity登録、Monitor Extensionのシールド操作、SwiftUI入力を確認した。
各時間帯枠は専用Storeに限定され、対象トークンやアプリ名をログ出力する追加コードはない。

`.grill/`はユーザー所有の未追跡ファイルのため監査対象から除外した。
TACアクセスは未付与だったが、差分監査は完了し、検出事項はなかった。

追加のテスト安全化はUserDefaultsの対象3キーを元の値へ戻す処理だけで、製品の攻撃面を変更しない。
HK上のXCTestは全124件・失敗0件で完走した。
