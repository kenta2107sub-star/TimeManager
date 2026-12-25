# 2026-12-22　個人iPhone通常版の強化代替レビュー

**17:26 JST 追記。依存監査を完了し、ユーザー判断で更新保留。** 通常版限定の実機確認を更新直後に行う案は17:12に承認された。その後、依存の要判断⑥について17:21に更新保留と最小構成調査が選択された。直前の判断はこちらを優先する。

独立報告末尾と `DerivedData/FR28Ship-1221/dependency-review/compatibility-ja.md` を参照。OSV公開情報との照合と固定ソースの修正履歴7件の照合を実施。実機用Abseilの共通ヘッダー286件は[修正版](https://github.com/abseil/abseil-cpp/releases/tag/20240722.1)の前の版と一致。変更された共通ヘッダー2件も旧版と一致した。署名や低い更新番号だけで実行コードの影響は確定できない。未特定の内包版と、通常版でのみ確認可能な項目は引き続き未確認。現候補は転送に用いない。

## 依存監査の追加前の中間判定

**フォールバック実施。総合判定 LIMITED、Step G 保留。** この実行環境ではCodex Securityで実アプリの脆弱性探索を実施できない。独立担当の防御策と試験証拠の照合結果は `DerivedData/FR28Ship-1221/security_report.md`。修正が必要と確定した指摘0件、要判断5件、参考3件。旧⑤はアプリで全期間を照合し、サーバーの形式変更を別件とする既決事項により解消した。

- 対象は同ディレクトリの ui-scope.json 130件。コード再レビュー必須・推奨0、製品286件、隔離画面5件、利用者変更4件、圏外保留1件の成功を確認。現行ルールの内容は隔離試験23件の版と一致。管理用の模擬手順は19件成功。
- Releaseは本体を再コンパイル、3拡張は前回検証済みの実行コードと一致。増分ビルドのため全4件のコンパイル記録を要求する検査単体はFAILのまま。補足照合、署名、権限と申告は合格。依存13リビジョン、9バイナリのチェックサム設定を照合。さらに check-dependencies22b.py で通信制限下の codesign --verify --strict が9件成功。配布元からの再取得、包括的な依存監査、本番の通信は確認していない。
- ① 反映担当が承認済みの既定ルール1件と直前の有効版、反映後の内容を照合し、不一致時は停止する。反映自体の問題には承認済みの旧版復旧と再照合を適用。②〜④・⑥ 通常版の保留と利用者切替、通知・ライブ表示、アプリとSDKのログ、実際の通信は未確認。利用者をまたぐ表示・送信、個人情報の露出、意図しない通信や成果物の不一致があれば停止する。通常版の実機試験時期についてユーザー判断待ち。本番未変更。

# 2026-12-17　保存スケジュールの強化代替レビュー（統合判定）

> 以下の12月17日の判定は履歴。現候補では除外期間の全件確認を追加し、12月22日に独立再レビューを実施した。

**19:50 JST　強化代替レビューの総合判定はLIMITED。申告不足1件は修正・再検証済み。独立レビューの要判断6区分は下表で管理する。** 要判断④のうち、UserDefaultsの申告、開発署名Releaseの権限・SDKの申告維持は確認を終えた。通常版での切替、配布環境でのみ確認できる項目、除外期間の全要素検証を含め、未確認を合格には数えない。Step Gの進行と提出は保留。今後の制約はCodex Security未実施自体ではない。

### 申告追加後のRelease成果物

ユーザーが4製品への申告追加を承認。本体は `TimeManager/Resources/PrivacyInfo.xcprivacy`、各拡張はターゲット直下に配置。既存 `project.yml` の自動収集を利用し、生成されたプロジェクトで各製品1件、テスト0件。申告以外の既存設定とコードを保持した。実装・検査担当の利用上限到達後、メインが保存済み成果物を照合して再ビルドと判定を引き継いだ。独立レビューは追加前の結果で、申告追加後の確認はメインが担当。

| 対象 | 変更前 → 変更後 | 判定 |
| --- | --- | --- |
| 本体と拡張3本の利用理由 | 0/4 → 4/4。各バンドル直下でソースと同じ内容を読戻し | PASS |
| SDK由来の申告 | 18件 → 同じ18件。全ファイルのパス・ハッシュ一致。総数は22件 | PASS |
| 権限と構成 | 署名検証成功、4製品の権限・Info.plist・App Group・通信制限の設定不変、Firebase設定値も一致 | PASS |
| Release実行コード | 初回コンパイル時に4製品の最適化とarm64を確認。差分ビルド後の4製品の機械語領域が初回と一致 | PASS |

対象は開発署名のReleaseビルド。配布署名、App Store上のプライバシー回答や審査合格は未判定。変更前の証拠は `DerivedData/FR28ReleaseReview.JtgklM/pre-manifest-baseline/`、比較は `DerivedData/FR28Review-1217.Xx3mkT/check-release-result.log` と `incremental-release.json`。初回の検査スクリプトの判定差は `test_report.md` 冒頭に記録した。

**フォールバック実施**。対象は `66f9546` に対するFR-27・FR-28の未コミット・未追跡の変更と関連する利用者分離・通知・共有領域。Codex Securityはこのセッションで探索を実行できず、設定のみ確認した。独立担当の照合に、メインが自動試験と製品ビルドの結果を統合した。未知の脆弱性探索、外部送信を伴う検査、全項目の認証は実施していない。

## 検査表と残る判断

追加で、アプリのログ処理を使ったiOS 17.2 Simulatorの最適化ビルドでも3件の出力が期待と一致した。証跡は `DerivedData/FR28Review-1217.Xx3mkT/sim-log-check.log`。本体・SDK全体を起動していない。

対象の一覧とハッシュは `DerivedData/FR28Review-1217.Xx3mkT/scope.json`。基準は[OWASP MASVS](https://github.com/OWASP/masvs)の関連領域、製品の詳細設計12-4、NF-04。下の独立レビューの番号を継承する。

| 領域・対応番号 | 期待した保護と得られた証拠 | 判断・担当と停止条件 |
| --- | --- | --- |
| AUTH・NETWORK ① | 本人だけが4パスを読み書きできること。今回の候補ルールは追加7群と既存のSDK試験7件、切替4件に成功。更新番号を含む同時確定と再送後の状態も確認 | ローカルPASS。以前の本番反映は別版。反映担当は公開前に承認されたルールの同一性と本番反映記録を照合する。不一致・未確認なら公開保留 |
| STORAGE・AUTH ② | 別の利用者や未ログイン時に保留記録を引き継がないこと。WidgetRecordSyncTests 6件、Macの受渡し6件、検証版build 33の本人確認 | 検証版PASS。通常版の共有領域と認証経路を組み合わせた切替・復帰・同期、ロック中の保留記録は未確認。担当は試験データを分離して実機確認。所有者不明の旧記録は自動送信しない |
| PLATFORM・PRIVACY ③ | 旧利用者の表示や通知が残らないこと。build 32で予約と配信済みが各1→0。ライブ表示と通知の受信も本人確認 | 検証版PASS。実際の認証切替と発火が重なる場合の消去、ライブ表示の自動終了は未確認。通常版で確認するまで同条件の保証は保留 |
| CRYPTO・PRIVACY ④ | NF-04のログ保護。短縮SHA-256は同じ人のログを関連付けられる。Mac内で3件に元のID・予定名・カテゴリ名・エラー本文が含まれないことを確認 | アプリ側の限定試験。短縮値を完全匿名とは扱わない。SDKを含む配布版のログは別途確認 |
| CODE ⑤ | 詳細設計12-4は読み取り時にも全要素と期間の整合性を求める。保存行は `SavedSchedulePlan.swift:54–65`、適用履歴は同101–127行で各要素を確認。除外期間の型定義と利用は `Schedule.swift:50–62`、`SavedSchedulePlan.swift:393` | 先頭・末尾のルール照合だけで全要素の妥当性を保証できない。既存の推奨4を継承。Swift読込時の除外期間の整合性と不正値の扱いの確認を優先。サーバーのデータ形式変更は未承認 |
| CODE・NETWORK ⑥ | 依存固定と通信設定。13件の固定版・リビジョン一致、9件のチェックサム設定、OSV SwiftURLの公開68件に対し13リポジトリのURL一致なし | 限定確認。別名・内包バイナリ・未収録分は判定外。公開前に配布版の依存差分と通信先を照合。本番TLSの実測は行っていない |
| RESILIENCE | 署名と配布物の整合性を確認する。改ざん耐性の専用機能は今回のスケジュール変更に追加されておらず、当該機能の検査は対象外 | 開発署名と配布署名を区別し、提出担当が最終成果物と権限を再確認する |

### 修正前の利用理由の申告（④、上記で修正済み）

開発署名のDebug版で、SDKの申告18件を読めた一方、本体と3つの拡張の直下には `PrivacyInfo.xcprivacy` がない。アプリ内設定を `ScreenTimeService.swift:60,82`、共有設定を `WidgetDataBridge.swift:33`、`TodayScheduleWidget.swift:43`、`DeviceActivityMonitorExtension.swift:22`、`RemainingScreenTimeReport.swift:24` から使用。後者2つは `ScreenTimeSettings.swift:42` を経由する。

[Appleの実行ファイルごとの申告要件](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)と[利用理由一覧](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype)を照合。本体はアプリ専用の `CA92.1` とApp Groupの `1C8F.1`、3拡張は共有用途の `1C8F.1` が対象。これはUserDefaultsの申告範囲で、データ収集や他のAPIの利用に関する最終申告を含まない。

---

# 2026-12-17　FR-27・FR-28 強化フォールバックの独立証拠レビュー

**判定はLIMITED。要修正0件、要判断6件、参考6件。** 既存対策と試験証拠を照合した範囲の集計。Codex Securityは当セッションで探索を実行できず、正式スキャン・MASVS適合性・Phase 7 Step F全体の判定は未実施。

**対象と方式**　実行方式はフォールバック。HEAD `66f9546` と並行作業中のローカル差分を対象に、`security-and-hardening` の認可・保存・プラットフォーム・ログ・依存関係の観点を適用。`progress.md` 16–21、39–66行、既存の本報告書、`test_report.md` 3–79、100–111行、要件FR-27・FR-28／NF-04、基本設計10.2–10.6、アーキテクチャ8、詳細設計12・1-7と照合した。

## 参考（確認済みの対策と証拠）

1. **MASVS-AUTH｜保存・適用と利用者切替。** `FirestoreService.swift` 1000–1047、1112–1183行で操作元UIDとセッション世代を確認し、元のUID配下に保存・適用する。適用は予定・操作記録・リビジョンを一括で確定し、操作IDとダイジェストで再送を照合する。`SavedScheduleApplyViewModel.swift` 264–305、358–373行で別利用者への結果反映を抑止。隔離SDK試験7/7と確定前後の切替4/4を実行ログで確認。切替用4行を除く検証ソース17/17とSDK試験の検証ソース17/17を現行Swiftと照合した。切替4件で利用者Bの対象書込みは0件で、Aには確定後の操作だけが残った。合成アカウントと挿入した切替時点での結果。実画面の結果バナーは目視対象外。 [切替・SDK試験記録](test_report.md#書き込み中の利用者切替pass-44)
2. **MASVS-AUTH／STORAGE｜保留記録と共有領域。** `WidgetScheduleEntry.swift` 36–88、92–136行で作成元UIDを持つ保留記録を共有領域に保存し、古い所有者不明の記録は元のキーに保持する。`WidgetRecordSyncService.swift` 19–47行で現在の所有者の記録だけを同期し、切替・失敗時は保持、成功した完了分だけ削除する。`FirestoreService.swift` 48–57、762–783行の書込み直前のUID照合と、`TodayScheduleWidget.swift` 41–57行、`LiveActivityRecordIntents.swift` 39–43、69–72、109–112行の所有者照合を確認。`native2.log` 630–643行のXCTest 6件と `widget-check/results.log` のMac内6件が成功。XCTestは書込を注入し、Mac試験は共有領域を代替。build 33の実機本人報告は検証専用の領域での表示・記録、別利用者への切替後の非表示まで。 [Widget試験記録](test_report.md#予定のwidget検証-build-33)
3. **MASVS-PLATFORM／PRIVACY｜通知とライブ表示。** `AuthViewModel.swift` 10–27行から `FirestoreService.swift` 308–320行を経由し、`NotificationService.swift` 45–83行で旧更新を取り消し、予定通知の予約分・配信済み分を消去する。更新時は所有者を再照合する。`ScheduleNotificationTests.swift` 16、31行の2件は日跨ぎ・祝日、完了済み回の追跡通知を確認済み（`native2.log` 464–470行）。build 32の実機本人報告で予約・配信済みが各1→0。検証用切替ボタンが製品の消去メソッドを呼び、Live Activity終了は試験が明示要求した。 [通知試験記録](test_report.md#通知ライブ表示の隔離アプリ-build-32)
4. **MASVS-PRIVACY｜ログの最小化。** `FirestoreService.swift` 282–294行、`AppLogger.swift` 11行の処理は固定操作名・数値エラーコード・短縮UIDハッシュ等を記録する。Mac内の最適化済み隔離プロセス3例で生UID・予定名・カテゴリ名・エラー本文が出ない結果を確認した既存記録がある。短縮ハッシュはNF-04の記録方針に沿い、同じハッシュのログは関連付けられる。 [ログ試験記録](test_report.md#ログの出力内容と依存関係mac内)
5. **MASVS-AUTH／CODE｜Firestore候補ルール。** `firestore.rules` 7–9、99–152行で本人に限定し、保存元と操作結果の更新・削除を許可せず、適用行の更新キーとリビジョンを制限する。試験環境のルール写しは現行ファイルとバイト一致。既存SDK試験で未認証・別利用者の読取り拒否、保存名の更新拒否、操作の再送と確定結果の一貫性を確認。別のルール試験4群は `test_report.md` 110行に成功記録があり、記載先の一時ログは今回の参照時に不在。 [SDK試験記録](test_report.md#ローカルでのfirebase再検証)
6. **MASVS-CODE／NETWORK｜依存関係と接続範囲。** `project.yml` 29–31行でFirebase 11.9.0を固定。共有の `Package.resolved` と `pins-1217.log` で13件の版・リビジョンの一致と、バイナリ9件の宣言済みチェックサム・格納先、開発署名版18件のプライバシーマニフェストの読込み結果を確認。Google設定ファイルのGit除外は `.gitignore` 8行とGitで再確認。SDKの成功ログはローカルEmulatorと合成アカウントでの結果。 [依存・SDK試験記録](test_report.md#ログの出力内容と依存関係mac内)

## 要判断（残る確認と対応案）

| 項目 | 証拠の限界と対応案 |
| --- | --- |
| 1. 本番ルール（AUTH／NETWORK） | `firebase.json` 3行、`firestore.rules` 99–152行の候補と隔離試験を確認。本番で有効なルールと現候補の同一性は未確認。公開判断時に承認済みの本番反映記録と対象ルールのハッシュを照合する。 |
| 2. 通常版の利用者切替と保留記録（AUTH／STORAGE／PLATFORM） | 参考1・2の試験は合成アカウント、注入書込、専用領域に限定。通常版と同じ署名・共有領域・認証構成で、切替後のWidget再描画、Aに戻した際の復元・同期、端末ロック中のキュー保護と所有者不明の旧データの保管方針を確認する。 |
| 3. 通常版の通知とLive Activity（PLATFORM／PRIVACY） | `NotificationService.swift` 76–82、103–131行。予定名を含む通知は、通常版の実際のログアウトと発火が重なる場合の表示を未確認。ライブ表示の自動終了も未確認。通常版の認証切替を通し、予約・配信済み通知とライブ表示の残留を確認する。 |
| 4. Releaseのログ・プライバシー（PRIVACY） | 参考4・6の証拠は隔離プロセスと開発署名版。配布署名・権限、通常のRelease実ログ（SDKを含む）、マニフェスト宣言と実際のデータ利用の一致は未確認。別担当の最終成果物から該当証拠を回収する。 |
| 5. Firestoreの配列検証（CODE） | `firestore.rules` 47–51、121–123行は除外条件・保存行の先頭と末尾を検証する。保存行のSwift検証は全件（`SavedSchedulePlan.swift` 54–59行）。既存ルール試験4群から配列の全要素に同じ保証は得られない。詳細設計12-4が要求する保証範囲を確認し、全要素へのサーバー検証が必要なら保存形式・制約の対応を決める。 |
| 6. 依存監査と本番通信（CODE／NETWORK） | 参考6の整合確認は固定版とローカル成果物まで。現在の脆弱性情報、配布バイナリの再ハッシュ、本番のTLS／ATSと接続先は未確認。配布判断時に既存の依存監査結果と最終版の通信設定の証拠を回収する。 |

**今回実行したローカルコマンド**　`rtk proxy git status --short --branch`、`git rev-parse --short HEAD`、`git ls-files`、`git check-ignore`、`git diff --check -- security_report.md`、`rg / sed / nl` による読取り、`cmp` と読取り専用 `python3` による試験ソース・候補ルールのバイト比較。ビルド・試験・監査ツールの実行は別担当との分担と依頼範囲により省略。探索、攻撃経路の調査、外部接続・送信、本番操作も実施範囲外。

---

# 2026-12-17　保存スケジュールのデータ保護確認

**Widgetの利用者分離**　build 33で本人が予定の表示・記録に問題がなく、別の利用者に予定が残らないと報告。専用の共有領域を経由した実機での表示結果を確認した。切替先の表示から消えることと、元の利用者の記録を端末から消去することは別の動作。通常版の認証やクラウド同期はこの試験に含めていない。

**実機の検証版**　同日09:36に本人のiPhoneへ「予定のWidget検証」build 33を追加した。アプリ本体と拡張の署名・プロファイルは検証用のApp Group 1件だけを使用。端末に導入した本体の権限も同じ1件と照合した。実データ、通常版の共有コンテナ、Firebaseは使っていない。通常版のApp Groupに対する判定は別に扱う。

**フォールバック実施（既存対策の照合に限定、Step Fは未完了）**。Codex Securityでローカル対象の設定確認まで成功。スキャンは開始していない。旧版の監査結果は今回に転用していない。

- **対象**　66f9546の作業ツリー。アプリ、拡張3本、XCTestの設定と実装、Firestoreの候補ルール、依存関係、既存の隔離試験。詳細はローカルの `DerivedData/FR28Device-1215.WGmC1k/controls-1217.md`。
- **参考**　開発署名済みの4製品の署名を検証し、各ターゲットで定義した権限の値が署名に含まれることを照合した（`controls-signature-1217.log`）。Firebase iOS SDK 11.9.0の固定と設定ファイルのGit除外を確認。保存・適用の確定前後の利用者切替4件、WidgetのMac内試験6件、検証版の通知消去の結果は `test_report.md` を参照。
- **ログの判断を更新**　短縮ハッシュは要件FR-19共通ルール5・NF-04と詳細設計§1-7で記録を指定している。前回の「要判断」は仕様との照合により「参考」に変更。ハッシュが同じ場合にログを関連付けられる点は残る。今回の差分でFirestoreのエラー全文を数値コードに絞っており、詳細設計の `String(describing: error)` の例とは異なる。今回、製品コードやログ方針は変更していない。
- **ログの実測**　確認した呼出元20か所の操作名は固定文字列。Macの最適化ビルドでログ識別名だけを試験専用に置換し、アプリのログ処理と同一の2メソッドで生成したOSLog 3件を同じプロセスから読み戻した。想定の文字列と一致し、生のUID、エラー本文、ダミーの予定名・カテゴリ名は含まれなかった（`log-check/run-local.log`）。iPhoneのRelease版やSDKが出すログにはこの判定を適用しない。
- **依存と配布物の照合**　ローカルの13パッケージのバージョン・Gitリビジョンはロックファイルと一致し、各作業ツリーに差分なし。SwiftPMが記録したバイナリ9件のチェックサムが各パッケージ定義に含まれ、格納先が存在することを確認した。元の圧縮ファイルがないためハッシュ再計算は未実施。通常版の開発署名ビルドに含まれるプライバシーマニフェスト18件を辞書形式で読み込めた（`pins-1217.log`）。各宣言が実際のデータ利用と一致するかは未判定。
- **正式検査の要修正の有無は未判定**。配布署名、Release実ログ、通常版の共有領域、通常版の認証切替と通知発火が重なる場合、本番ルール、依存の正式監査は未確認。今回の保存スケジュール変更を対象とするスキャン結果は本報告書に存在しない。以下は過去の別範囲の記録。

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

## 2026-11-15 日時指定ロックとホーム・カレンダーの差分監査

- Codex Security Pluginの静的差分監査は完了。基準は `66f9546aac92c0c0f0e24d0adf33e3a62da6de01`、対象は分離した作業ツリーのSwift差分16ファイル。要修正・要判断・参考・保留は各0件。 [正規レポート](/Users/hoshikenta/.codex/state/plugins/codex-security/scans/source/66f9546aac92c0c0f0e24d0adf33e3a62da6de01_20261115T104413Z_ur_s2sig/report.md)
- 監査後の4ファイルの修正（開始時の競合、表示中の期限整理、対応テスト）をメインが追加でソース確認した。期限処理は対象枠の監視と名前付きStoreだけを解除し、曜日枠の下書きを昇格させない。新しい権限・外部送信はない。
- iPhoneでのDeviceActivity監視登録と、開始・終了コールバックでの実ロック・解除は未検証。


## 2026-12-08 保存スケジュールの差分監査
固定したGit差分をCodex Securityが認識できず、プロジェクト指定のフォールバックレビューを実施した。対象は保存・適用、Firestoreアクセス、通知と隔離デモ。配信済み通知の消去とSDKエラーのログ最小化を修正し、静的再点検で未解消の要修正0件。旧版との競合、入力配列の上限、読込失敗時の予約保持の3件は通常版リリース時の要判断。実機の通知配信・アカウント切替時の消去は未検証。詳細は `DerivedData/FR27Device/security-review.md`。
