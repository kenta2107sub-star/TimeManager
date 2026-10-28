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

本番の実効ルール・設定は監査時点では未確認だった。監査後のメインによる読取ではrelease／rulesetのGETが200で、`privateEvents`の許可は含まれていなかった。認証更新のPOSTのみ200、本番書込み0件・予定データアクセスなし・認証ファイル不変（[読取結果](.codex/eval/results/fr26-production-rules-read-2026-10-27/result.json)）。この読取時点ではowner限定privateEventsルールの反映は未承認・未実施だった。正規監査成果物は監査時点の記録として保持する。

本番現物は基準コミットの`firestore.rules`と完全一致し、ローカルとの差分はprivateEventsの本人限定allow 3行だけとメインが確認した。既存schedules／categories／records／scheduleExceptionsのルールに差分はない（[必要差分](.codex/eval/results/fr26-production-rules-read-2026-10-27/required.diff)）。読取は監査完了後の別作業で、正規scanのoffline scopeは変更しない。

実SDKエラー文の内容は未実測。DEBUGデモはFirebase構成を避ける一方、通常のXCTestホストは`FirebaseApp.configure()`を通り、私用CRUDだけ注入先を使う。Runner／SDK／署名問題の内部原因は未解決。

## 監査後の承認済み本番反映（2026-10-27）

ユーザーの明示承認後、`time-manager-f4eaf`の`cloud.firestore`へ本人限定privateEventsのallow 3行を反映した。実行は16:31:19.918〜16:31:28.336 JST、8.418秒・native exit 0。旧現物と切替直前の参照一致をGETで確認し、RulesetのPOST作成1回・ReleaseのPATCH切替1回はいずれも200、反映後のrelease／ruleset GETも200で承認内容と完全一致した。既存4種のルールと認証ファイルは不変、予定データアクセスなし・書込み0件。

旧ruleset `c82cb597-8f7c-452d-a467-a29cf3fedd94`から新`b50e4e71-cb10-494c-84e4-9c76648eda9b`へ切り替え、新ルールのSHA-256は`3f06dc773d3a337289086ea7565ad668763f945f158f88efbd192ad34aff0fd7`。rollbackは不要で、旧参照と復旧計画を保全している。[反映結果](.codex/eval/results/fr26-production-rules-deploy-2026-10-27/result.json)、[承認済み差分](.codex/eval/results/fr26-production-rules-deploy-2026-10-27/approved.diff)、[反映後Release](.codex/eval/results/fr26-production-rules-deploy-2026-10-27/after-release.json)、[復旧計画](.codex/eval/results/fr26-production-rules-deploy-2026-10-27/rollback-plan.json)を参照。

この反映は正式監査後の別作業で、正規scanのoffline scopeと成果物は変更していない。既存133件XCTest・認可15項目・build・手動確認・再レビュー・監査結果を再利用し、追加build／Runner／端末操作／実製品経由の本番CRUDは未実施。反映後GETの設定一致だけをPASSとし、FR-25のLIMITEDと過去の内部原因未解明は維持する。実装は`fd42ba2`へローカルコミット済みで、今回の結果記録を別のローカルコミットにまとめる。Push／PR／mergeは行っていない。

## 監査後の製品版実機更新（2026-10-28）

`DesignTokens.swift`の固定色2行だけを同ファイルの既存`UIColor(hex:)`経由へ修復し、色値・文字色・表示・公開API・保存形式・依存を維持した。認証・認可・外部入力・DB・秘密情報・パス／プロセス実行の変更がないため、メインはSecurity再監査トリガー非該当と判定した。今回の独立コード再レビューも未解決の必須0・推奨0・任意0。10月27日の正規監査は当時の対象と結果のまま保持し、今回の再監査として扱わない。

製品版の署名buildは510.177秒・native exit 0、本体と3拡張の署名・entitlement・profile・端末適合、Firebase plist全値と祝日CSVの一致を確認した。iOS 27.2の既存ペアリング済みUSB端末へ`Upgrade`し、11.812秒・native exit 0・進捗100%、対象製品Bundle・version・Teamの一致を確認した。[導入時点の集計](.codex/eval/results/fr26-product-iphone-2026-10-27/attempt-3/verification-summary.json)は`INSTALLATION_PASS_RUNTIME_LIMITED`を保持する。

その後、通常起動・Homeの私用予定・Calendarの4フィルター・以前の予定を確認する案内に、ユーザーが「開けた。表示と以前の予定に問題なし」と回答した。通常起動・当該表示・以前の予定はユーザー操作報告としてPASS。新画像・自動UI測定・全sandbox内容の照合は行っていない。更新後のContainerメタデータのパスは変化し、GroupContainersは一致した。パス変化だけでデータ消失とは判定しない。

更新時のnative stderrは存在したが未保存で由来は未確定。終了0・100%・導入後lookup成功とは分けて保持する。追加XCTest／Runner／Simulator／本番CRUD、Portal・profile・認証ファイル変更は行っていない。iOS 27.2でのScreen Time・Live Activity・Sign in with Apple全経路、FR-25のLIMITED、過去のRunner内部原因は未解決・未検証のまま。本番反映結果は`b81a9a6`へ記録済みで、今回の2行修復と導入結果のローカルコミットは別作業とする。Push／PR／mergeは行っていない。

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
