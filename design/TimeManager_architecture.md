# アーキテクチャ設計書

> **プロジェクト名**：TimeManager
> **対象フェーズ**：Phase 1（MVP）のみ
> **このドキュメントの用途**：Claude Codeでの実装に使用する。技術スタック・システム構成・ディレクトリ構成・環境変数（Xcode設定）を記載している。
> **関連ドキュメント**：
> - `TimeManager_requirements.md`（機能要件・非機能要件）
> - `TimeManager_setup.md`（開発着手前チェックリスト・各種設定手順 ※このファイルの後に作成）
> - `TimeManager_basic_design.md`（画面仕様・モック実装指示 ※このファイルの後に作成。技術スタック・ディレクトリ構成をSection 0に転記する）

---

## 1. 技術スタック

| カテゴリ | 採用技術 | 選定理由 |
|---|---|---|
| プラットフォーム | iOSネイティブアプリ（Web/サーバーなし） | requirements.mdでiOSのみに決定。Flutterではなくネイティブを選ぶことで、Live Activity（ActivityKit）・Time Sensitive通知・Sign in with Appleをプラットフォーム標準APIで直接扱え、プラグイン経由の実装コスト・不具合リスクを避けられる |
| UIフレームワーク | SwiftUI | iOS 16.2以降を最小対応バージョンとするため、SwiftUIの機能が十分に成熟している。宣言的UIによりViewModelとの状態同期が素直に書ける |
| アーキテクチャパターン | MVVM | SwiftUIの`@Published`/`@StateObject`と自然に対応する。個人開発の1人体制でも見通しが良く、View・ビジネスロジックの責務分離ができる |
| 言語 | Swift（Xcode最新安定版に対応するバージョン） | iOSネイティブ開発の標準言語 |
| 認証 | Sign in with Apple（`AuthenticationServices`）→ Firebase Authentication（`OAuthProvider`経由でリンク） | requirements.md NF-02で確定。個人開発でパスワード管理を持たずに済む |
| BaaS / DB | Firebase（Cloud Firestore + Authentication） | requirements.mdで確定。無料枠が大きく、iOS SDKがオフラインキャッシュ・自動同期を標準サポートするため個人開発に適する |
| 依存関係管理 | Swift Package Manager（Firebase iOS SDK `11.9.0`をローカル参照） | Firestoreをソースからビルドし、修正版Abseilを組み込む。9パッケージの固定方法は4.2節を参照 |
| ローカル通知 | `UserNotifications`フレームワーク（`UNUserNotificationCenter`） | FR-06〜FR-08のリマインド・事前・フォローアップ通知はすべて端末内スケジューリングで完結し、サーバー・FCMは不要 |
| ロック画面常時表示 | `ActivityKit` + `WidgetKit`（Widget Extension） | FR-13のLive Activity実装に必須。Widget Extensionターゲットの追加が必要 |
| アプリ利用制限（FR-22・FR-25・NF-07） | Apple標準フレームワーク `FamilyControls`（権限リクエスト・`FamilyActivityPicker`）／`ManagedSettings`（`ManagedSettingsStore`でのシールド適用）／`DeviceActivity`（FR-22の`DeviceActivityEvent`しきい値監視、FR-25の`DeviceActivitySchedule`開始・終了監視。既存`DeviceActivityMonitor`拡張を使用） | 時間帯ロックは曜日繰り返し・日時指定ともに1枠1監視で合計最大10件。Xcode SDK同梱のシステムフレームワークで、監視・シールドは実機で確認する。曜日枠の実機スパイクと日時指定の検証範囲は2.3を参照 |
| AI連携 | Gemini API（Firebase AI Logic経由） | requirements.md NF-06で確定。FR-12（自然言語スケジュール登録）・FR-16（言い訳フィードバック）・FR-17（弱点分析レポート）・FR-18（誓いカード）で使用。Firebase AI Logicのプロキシ機能を使うことで、Gemini APIキーをアプリ内に埋め込まずに済む |
| APIキー保護 | Firebase App Check（App Attestプロバイダ） | Gemini APIへのリクエストが正規のアプリインストールからのものであることを検証する。2026年7月からApp Checkの強制適用がFirebase側で標準化されている |
| 最小対応OSバージョン | iOS 16.2以上（2026-07-30：16.1から引き上げ） | Live Activity（ActivityKit）の`Activity.request`自体はiOS 16.1以降で使えるが、FR-13実装時に`Activity.update(_:)`・`Activity.end(_:dismissalPolicy:)`が実機Xcodeのコンパイルエラーで**iOS 16.2以降限定**と判明したため、これが実質的な最小バージョンを決定する（Firebase iOS SDKの要求はiOS 15以上、Sign in with Appleはより古いバージョンから対応しており、いずれもボトルネックにならない） |
| 配布方法 | App Store（TestFlightで検証後、本番リリース） | 個人開発iOSアプリの標準的な配布経路 |

> 技術的実現可能性・エンティトルメント要件はrequirements.md NF-02で調査済み（Time Sensitive通知・Live Activityともに Apple個別審査は不要）。Gemini APIのデータ利用ポリシー・料金はNF-06で調査済み（Phase 1は無料枠を使用）。

---

## 2. システム構成図

TimeManagerはサーバーを持たず、iOSアプリからFirebaseへ直接アクセスするクライアント完結型構成。

```
[SwiftUI View]
      | ユーザー操作（タップ・入力）
      ↓
[ViewModel（ObservableObject／@Published）]
      |
      ├─────────────────┬─────────────────┬─────────────────────┬─────────────────────┐
      ↓                 ↓                 ↓                     ↓                     ↓
[FirebaseAuthService] [FirestoreService] [NotificationService] [LiveActivityService] [GeminiClient
 Sign in with Apple    Firestore CRUD     UNUserNotification     ActivityKit           （+個別Service）]
 → Auth.auth()         users/{uid}/...    Center（ローカル通知）  （Live Activity）      FirebaseAI経由
      |                 |                 |                     |                     |
      ↓                 ↓                 ↓                     ↓                     ↓
[Firebase Authentication] [Cloud Firestore] [端末内スケジューラ] [Widget Extension    [Firebase App Check
                                                                  （ロック画面UI）]     → Gemini API（構造化出力）]
      |                 |                                                             |
      └─────────────────┴─────────────────────────────────────────────────────────────┘
      ↓
[ViewModelが@Publishedプロパティを更新]
      ↓
[SwiftUI Viewが再描画]
```

> Gemini API呼び出し（GeminiClient経由）は他の3経路（Auth/Firestore/Notification）と独立しており、失敗してもアプリの基本機能（スケジュール管理・通知・Live Activity）には影響しない（NF-06）。

### 処理の補足

| 処理（対応FR） | 使用API / メソッド | 認証方式 |
|---|---|---|
| ログイン・初回起動（FR-01） | `ASAuthorizationAppleIDProvider` → `OAuthProvider.credential` → `Auth.auth().signIn(with:)` | Sign in with Apple + Firebase Authentication |
| オンボーディング（FR-02） | ローカルUI遷移のみ（Firestore書込みはFR-03/FR-11に委譲） | Firebase Authenticationセッション |
| スケジュール登録（FR-03） | `FirestoreService.addSchedule()` → `db.collection("users").document(uid).collection("schedules").addDocument(data:)` | Firestoreセキュリティルール（`request.auth.uid == uid`） |
| 参照・編集・削除（FR-04） | `FirestoreService.fetchSchedules()` / `updateSchedule()` / `deleteSchedule()`、`scheduleExceptions`コレクションへのCRUD | 同上 |
| カレンダー表示（FR-05） | `FirestoreService.fetchSchedules()` の結果をローカルで月表示・日表示に変換 | 同上 |
| リマインド通知（FR-06） | `NotificationService.rescheduleNotifications()` → `UNUserNotificationCenter.add()`（`interruptionLevel: .timeSensitive`） | 端末内処理（認証不要） |
| 事前通知（FR-07） | 同上（`interruptionLevel: .active`） | 端末内処理 |
| フォローアップ通知（FR-08） | 同上（`interruptionLevel: .timeSensitive`） | 端末内処理 |
| 実施記録（FR-09。2026-07-29改訂：開始・終了2段階。2026-07-30：実績のやり直し追加） | `FirestoreService.startRecord()`（`actualStartAt`記録・`status: inProgress`・`actualEndAt`削除）／`stopRecord()`（`actualEndAt`記録・`status: done`）／`cancelRecord()`（進行中→未着手の取り消し）→ いずれも`db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)").setData(merge:true)`（詳細はdetailed_design.md 2-3参照）。完了後の「実績のやり直し」は`startRecord()`を再利用する（旧`resetRecord()`は呼び出し元がなくなり2026-07-30に削除）。遅れ時間`delayMinutes`の算出式は`Models/Record.swift`に共通関数として定義し、`GardenViewModel`（FR-10/FR-24）・`ScreenTimeService`（FR-22）双方から呼び出す | Firestoreセキュリティルール |
| 振り返り表示（FR-10。2026-07-29：表示先をSCR-10下部に変更） | `FirestoreService.fetchRecords()` の結果を`GardenViewModel`内で集計（旧`ReviewViewModel`を統合。詳細はdetailed_design.md 3-2参照） | 同上 |
| カテゴリ管理（FR-11） | `FirestoreService.addCategory()` / `updateCategory()` / `deleteCategory()` | 同上 |
| 自然言語でのスケジュール登録（FR-12） | ⚠️2026-08-12保留・`ScheduleParserService.swift`削除済み（フロント・バックとも撤去。理由・再開条件はrequirements.md FR-12参照） | - |
| Live Activity常時表示（FR-13） | `LiveActivityService.start()` → `Activity<TimeManagerAttributes>.request(attributes:content:)` / `.end()` | 端末内処理（`ActivityAuthorizationInfo`で有効判定） |
| ストリーク表示（FR-14） | `HomeViewModel`内で`FirestoreService.fetchRecords()`結果をもとにローカル計算 | Firestoreセキュリティルール |
| 未達成時の言い訳記録（FR-15） | `FirestoreService.fetchUnrecordedFollowUps()` → `ExcuseViewModel` → `setExcuse(reason:reasonNote:)`（2026-07-29修正：旧`setRecord(reason:reasonNote:)`表記を実際のメソッド名に修正） | 同上 |
| 言い訳へのAIフィードバック（FR-16） | `AIFeedbackService.generateExcuseComment()` → `GeminiClient`（構造化出力：`comment`フィールド） | Firebase App Check |
| 弱点分析レポート（FR-17） | `AIFeedbackService.generateWeeklyReport()` → `GeminiClient`（構造化出力：`weakestDay`/`weakestCategory`/`summary`/`suggestion`） | Firebase App Check |
| 自分への誓いカード（FR-18） | `PledgeService.generatePledge(motivationText:)` → `GeminiClient` → 結果を`FirestoreService`で`schedules`ドキュメントに保存 | Firebase App Check + Firestoreセキュリティルール |
| 通知再スケジューリング（FR-19共通ルール#7） | `NotificationService.rescheduleNotifications(for:)`（FR-03/FR-04保存後、およびアプリのフォアグラウンド復帰時に呼び出す） | 端末内処理 |
| アプリ利用制限（FR-22。2026-07-28追加。2026-08-05：複数「枠」対応） | `ScreenTimeService.requestAuthorizationIfNeeded()` → `AuthorizationCenter.requestAuthorization(for: .individual)`。`ScreenTimeService.recalculateAndReschedule()` → 枠（`AppLockFrame`）ごとに`DeviceActivityCenter.startMonitoring(_:during:events:)`（アプリのフォアグラウンド復帰時に呼び出す。下記2.1参照） | Family Controls entitlement（Development） |
| 時間帯アプリロック（FR-25） | `ScheduledLockService`が同じApp Group設定を使い、曜日枠のdraft→active昇格と日時指定の登録・取消・終了済み照合を扱う。既存の`TimeManagerScreenTimeMonitor`が枠ごとのStoreを適用・解除する（2.3参照） | Family Controls entitlement（Development） |

### 2.1 Screen Time連携の処理フロー（FR-22。2026-07-28追加。2026-08-05：複数「枠」対応で全面改訂）

他のFRと異なり、①アプリのフォアグラウンド復帰時にメインアプリ側で行う「枠ごとの予算再計算・監視登録」と、
②OSが独立したプロセス（App Extension）を起動して呼び出す「しきい値到達時のシールド適用」の
2つの経路を持つ。`TimeManagerScreenTimeMonitor`拡張はメインアプリと別プロセスで動作し、
Firebase非依存（`TimeManagerWidget`と同じ制約）のためFirestoreへ直接アクセスできない。

> ⚠️ 2026-08-05：ロック対象を単一設定から、独立した複数の「枠」（`AppLockFrame`。最大10件）へ
> 全面改訂した。枠ごとに専用の`DeviceActivityName`／名前付き`ManagedSettingsStore.Name`
> （いずれも`"appLockFrame_\(frame.id.uuidString)"`）を割り当て、監視・シールドを完全に独立させる
> （詳細はdetailed_design.md 2-10・7-1〜7-3参照）。

```
[アプリのフォアグラウンド復帰]（RootView.onChange(scenePhase)）
      ↓
[ScreenTimeService.recalculateAndReschedule()]
      ├─ activeDateKeyが今日と異なればdraft→active昇格（新規追加のみ即時反映の例外あり。下記参照）
      ├─ FirestoreServiceのschedules/recordsから前日の delayMinutes 合計を枠ごとに算出（Models/Record.swift）
      ├─ 枠ごとの今日の許容時間 = max(0, baseBudgetMinutes − 前日の遅れ合計〔timeLimitWithDelayのみ〕)
      ├─ 枠配列・枠ごとの今日の許容時間を App Group（group.com.hoshikenta.timemanager）へ書き出す
      └─ 枠ごとに DeviceActivityCenter.stopMonitoring → startMonitoring(.forFrame(id), ...) で
          しきい値イベントを（再）登録（同じ日には1回だけ。2026-08-18：再登録前のstopMonitoring追加）
                                                            ↓
                                        （ここから先はOSが監視。アプリのプロセスとは独立して動作）
                                                            ↓
                                [TimeManagerScreenTimeMonitor拡張（別プロセス）]
                                DeviceActivityMonitor.eventDidReachThreshold(_:activity:)
                                                            ↓
                                発火元activityから対象の枠idを復元し、App Groupから
                                その枠の FamilyActivitySelection を読み込み
                                                            ↓
                                その枠専用の ManagedSettingsStore.shield.applications に適用
                                                            ↓
                                [iOS標準のシールド画面が対象アプリの起動をブロック（枠単位）]
```

> 監視の停止（`DeviceActivityCenter.stopMonitoring`）とシールドの解除（`ManagedSettingsStore`）は
> 独立したライフサイクルであり、片方の操作だけではもう片方は変化しない。`ScreenTimeService`が
> 監視を停止する箇所では必ずシールド解除も同時に呼び出すこと（worktree-desktopブランチのスパイクで
> 実際に発生した不具合。詳細はprogress.md 2026-07-28参照）。
>
> ⚠️ 2026-08-18：日をまたぐたびに同じ`DeviceActivityName`へ`startMonitoring`を無条件に呼び直して
> いた点が、Appleフレームワーク側の既知の不安定さ（再登録によりしきい値発火が効かなくなる報告が
> 複数のApple Developer Forumsスレッドにある）を誘発している疑いが持たれたため、`startMonitoring`の
> 直前に`stopMonitoring`を挟むよう修正した（詳細はprogress.md 2026-08-18参照。Apple非公開の内部
> 実装に起因するため、確実に直る保証のないベストエフォートの対応である点に注意）。

### 2.2 ライブ残り時間表示の処理フロー（FR-22拡張。2026-07-29追加）

2.1の`TimeManagerScreenTimeMonitor`（`DeviceActivityMonitor`拡張）とは別に、`DeviceActivityReport`
拡張型の新規ターゲット`TimeManagerActivityReport`を追加する。この拡張は「計算結果の数値を
持ち出す」のではなく「計算結果を描画したView自体をホストアプリの画面に埋め込む」ために使う点が
2.1の拡張と根本的に異なる（requirements.md FR-22技術前提の2026-07-29追記参照）。

```
[AppLockView（ホストアプリ側）]
      ├─ TimelineView(.periodic(from:by: 60秒)) で60秒ごとに DeviceActivityFilter を再構築
      │    （segment.end を現在時刻に更新し、Viewの再描画を明示的にトリガー）
      └─ DeviceActivityReport(context: .remainingScreenTime, filter: filter) を埋め込む
                                                            ↓
                                （ここから先は拡張のサンドボックス内で描画。値は外へ出ない）
                                                            ↓
                        [TimeManagerActivityReport拡張（DeviceActivityReportScene）]
                        makeConfiguration(representing: DeviceActivityResults<DeviceActivityData>)
                              ├─ App Groupから ScreenTimeSettings.todayAllowanceMinutes を読み込む
                              │    （メインアプリ→拡張の方向のみ。この方向はApple制約の対象外）
                              ├─ DeviceActivityResults から本日の対象アプリ・カテゴリの
                              │    実使用時間（分）を集計する
                              └─ 残り時間 = max(0, todayAllowanceMinutes − 本日の実使用時間)
                                                            ↓
                              残り時間を円形ゲージとして描画したSwiftUI Viewを返す
                                                            ↓
                        [AppLockViewの画面内にそのまま表示される（数値としては取得できない）]
```

> `DeviceActivityReport`は自動更新される保証がないため、ホストアプリ側（`AppLockView`）の
> `TimelineView`によるフィルタ再構築が必須（requirements.md FR-22技術前提参照）。また拡張の描画が
> 空白のまま表示される既知の不具合（Feedback ID `FB10754858`）があり、ホスト側から検知・回避する
> 手段はない（既知の制約として受け入れる）。

### 2.3 時間帯指定ロックの処理フロー（FR-25。2026-08-24追加、2026-08-26スパイク反映。製品実装前）

**2026-11-15承認仕様（日時指定）**　以下の毎日反復、開始曜日判定、翌日昇格は曜日繰り返しに適用する。日時指定には本段落を優先し、同じApp GroupとMonitor拡張で指定した`Date`区間を扱う。UTCの年月日・時分秒を使った`repeats: false`の1枠1監視とし、未来区間を`nextInterval`で照合する。現在状態は保存した`Date`区間で判定し、監視が欠落して解除を保証できない場合はシールドを追加しない。取消は即時、終了済みは照合で整理し、停止・解除の対象を当該枠に限定する。空の`stopMonitoring`は全監視を止めるため呼ばない。FR-22との分離と合計20監視の上限は維持する。

Mac Catalystでは将来の日またぎ区間を計算でき、進行中の年月日付き区間で`nextInterval`が`nil`になることを実測した。iPhoneでの日時指定の監視登録・適用・解除は未確認。 [Appleの `nextInterval` 仕様](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/nextinterval)・[Appleの `stopMonitoring` 仕様](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/stopmonitoring(_:))

FR-25はFR-22の利用上限枠とデータ、監視名、名前付きStoreを共有しない。`ScheduledLockSettings`を
App Groupの`scheduledLockSettings`キーへ保存し、既存`ScreenTimeSettings`を変更しない。
各`ScheduledLockFrame`は専用の`scheduledLockFrame_<UUID>`という`DeviceActivityName`と
`ManagedSettingsStore.Name`を持つ。両方のStoreが同じ対象をシールドしている場合は、いずれかの
Storeが有効な間ロックが継続する。

```text
[アプリロック画面]
      ├─ 「利用上限」タブ：既存FR-22
      └─ 「時間帯ロック」タブ
             ├─ 新規：候補枠の監視を登録
             │        ↓ 登録成功後にactiveとdraftへ保存
             │        メインプロセスで現在状態を即時照合
             └─ 編集・削除：draftだけを更新
                                        ↓
[フォアグラウンド復帰]（RootView.onChange(scenePhase)）
      ↓
[ScheduledLockService.reconcileOnForeground()]
      ├─ activeDateKeyが今日と異なればdraftを次のactive候補として保持
      ├─ registeredTimeZoneIdentifierが変化していれば時間帯監視を再登録
      ├─ activeとDeviceActivityCenter.activitiesの差分を計算
      │    ├─ 削除済み時間帯枠：stopMonitoring → 当該StoreだけclearAllSettings()
      │    └─ 削除済みFR-22枠：stopMonitoring → 当該StoreだけclearAllSettings()
      ├─ 時間帯枠ごとに毎日反復のDeviceActivityScheduleを1件だけ登録
      │    （weekdayなし、startMonitoringのeventsは空辞書）
      ├─ 現在時刻を照合
           ├─ 時間帯内かつ論理的な開始曜日が対象：当該Storeだけシールド
           └─ 上記以外：当該Storeだけ解除
      └─ 監視差分と照合が成功した場合だけcandidate→activeを確定し、日付・世代・タイムゾーンを保存
                                        ↓
                    [TimeManagerScreenTimeMonitor拡張]
                    ├─ intervalDidStart(for:)
                    │    └─ scheduledLockFrame_<UUID>なら開始日曜日を判定して
                    │       対象日のみ当該Storeへシールドを適用
                    └─ intervalDidEnd(for:)
                         └─ scheduledLockFrame_<UUID>なら当該Storeだけ解除
```

- 日跨ぎは`endTime < startTime`で判定する。月曜22:00〜火曜07:00は、月曜が対象曜日のときだけ
  開始し、火曜07:00に同じStoreを解除する。フォアグラウンド照合中も0:00〜終了時刻は前日を
  論理的な開始日として曜日判定する。
- 1枠1件の毎日反復監視であるため、時間帯ロックの監視数は曜日選択数によらず最大10件に固定される。
  FR-22の最大10件と合計して20件を超えない。
- `DeviceActivitySchedule`の開始・終了コールバックは端末使用時に呼ばれ、時刻どおりの実行は保証されない。
  `reconcileOnForeground()`はこの遅延・不発を補正する経路であり、完全な時刻保証ではない。
- `startMonitoring`のエラーは`try?`で破棄しない。`excessiveActivities`、`intervalTooShort`または
  `invalidDateComponents`、`unauthorized`、その他をFR-25のERR-24〜ERR-27へ変換し、
  `AppLockViewModel`の画面エラーバナーへ公開する。
- 翌日昇格の途中で監視登録または保存に失敗した場合は、保存済みの旧`active`を正として
  旧監視を再登録し、次回フォアグラウンド復帰で再試行する。部分適用を確定状態として保存しない。
- 2026-08-26のHK実機スパイクでは、15分区間は18:46:38に適用し19:01に解除、進行中区間への
  即時追加は19:04:16に開始コールバック・登録・フォアグラウンド補正を記録し19:14:00に解除した。
  同一対象の重複StoreはStore Aのみの解除後もロックを維持し、Store Bの解除後に利用可能となることを
  2アプリで目視確認した。監視上限は20件の登録に成功し、21件目で`MonitoringError`を得た後、
  既存FR-22監視を復元した。
- 日跨ぎは2026-08-25 23:50:03に火曜日を論理的な開始日として適用するMonitorコールバック、
  翌00:10:02に解除コールバックを実測した。ロック・解除の目視は未実測であり、ユーザー判断で
  問題なし扱いとした。この点は測定成功ではない。
- スパイク終了時の`cleanupAndRecovery`は2026-08-26T10:21:36Zに、手動実行・エラーなし・
  `applicationCount=2`で成功した。スパイク監視・Storeの解除とFR-22監視の復元は完了扱いとする。
- 署名付きHK実機ビルド、インストール、起動とスパイク後の`xcodegen generate`は成功した。一方、
  Simulator buildはPackage resolution/Swift toolchainで停止し、成功済みDerivedDataでの増分buildも
  無出力で停止した。XCTestもtest runner停止により未実行である。Xcode 15.2とiOS 26.6は公式対応外であり、
  日跨ぎ目視も未実測のため、製品実装前検証の総合判定は`LIMITED`とする。

---

## 3. ディレクトリ構成

> ⚠️ 2026-07-28：以下のツリーは実装済みコードとの棚卸しを行い、実際のファイル構成に合わせて全面的に
> 更新した（Phase 7の実装過程で追加・削除・移動されたファイルが多数あり、旧版とはかなり差分がある）。
> `TimeManager/`はXcodeプロジェクトのアプリターゲットのフォルダであり、プロジェクトルートそのものでは
> ない点も合わせて修正した（`firestore.rules`・`.gitignore`は`TimeManager/`の外、プロジェクトルート直下）。

```
TimeManager-worktree/                       # プロジェクトルート
├── project.yml                             # XcodeGenの設定ファイル。ターゲット・依存関係・署名設定を定義
├── TimeManager.xcodeproj/                  # project.ymlから`xcodegen generate`で自動生成（Gitにコミットする）
├── TimeManager/                            # メインアプリターゲット
│   ├── TimeManagerApp.swift                # Appのエントリポイント。FirebaseApp.configure()の呼び出し
│   ├── TimeManager.entitlements            # Sign in with Apple・Time Sensitive通知・Live Activity・
│   │                                        #   App Groups・Family Controls（2026-07-28追加）
│   ├── Models/
│   │   ├── Schedule.swift                  # schedulesドキュメントのCodableモデル（FR-03/FR-04）
│   │   ├── ScheduleException.swift         # scheduleExceptionsドキュメントのCodableモデル（FR-04「この回のみ」）
│   │   ├── Category.swift                  # categoriesドキュメントのCodableモデル（FR-11）
│   │   ├── Record.swift                    # recordsドキュメントのCodableモデル（FR-09/FR-15。2026-07-28：
│   │   │                                    #   actualStartAt/actualEndAt追加、共通delayMinutes算出関数を保持）
│   │   ├── UserProfile.swift               # users/{uid}ドキュメントのCodableモデル（FR-01）
│   │   ├── Weekday.swift                   # 曜日のenum（FR-03の繰り返し曜日指定・FR-22の対象曜日で共用。
│   │   │                                    #   2026-08-19追記：Schedule.swift内の定義から独立ファイルへ切り出し済み）
│   │   ├── WidgetScheduleEntry.swift       # App Group共有用のウィジェット表示エントリ・共有キー定義（FR-20）
│   │   ├── LiveActivityRecordIntents.swift # Live Activity内のスタート/ストップボタンのAppIntent実装
│   │   │                                    #   （FR-13。iOS17以降限定。2026-08-19追記）
│   │   ├── ScreenTimeSettings.swift        # App Group共有UserDefaults用のCodable値型（restrictedSelection・
│   │   │                                    #   baseBudgetMinutes・missedPenaltyMinutes・todayAllowanceMinutes）。
│   │   │                                    #   DeviceActivityName/DeviceActivityEvent.Name/
│   │   │                                    #   DeviceActivityReport.Context.remainingScreenTimeの固定値も
│   │   │                                    #   保持する（FR-22。2026-07-29追加。TimeManagerScreenTimeMonitor・
│   │   │                                    #   TimeManagerActivityReport両拡張とも共有。2026-07-30：
│   │   │                                    #   remainingScreenTime識別子を追加）
│   │   ├── ScheduledLockSettings.swift     # FR-25用のApp Group共有Codable値型（実装予定）。
│   │   │                                    #   ScheduledLockFrame、active/draft、activeDateKey、登録世代、
│   │   │                                    #   登録タイムゾーン、scheduledLockFrame_<UUID>の名前変換を保持。
│   │   │                                    #   別キー`scheduledLockSettings`でメインとMonitor拡張が共有する
│   │   └── TimeManagerActivityAttributes.swift  # Live Activity（FR-13）のActivityAttributes。
│   │                                        #   TimeManagerとTimeManagerWidget両ターゲットで共有するため
│   │                                        #   Models/に配置（2026-07-30追加。実機ビルドで
│   │                                        #   TimeManagerWidget/TimeManagerLiveActivity.swiftにのみ
│   │                                        #   定義されておりLiveActivityServiceから参照できない不具合が
│   │                                        #   発覚したため移動）
│   ├── Views/
│   │   ├── RootView.swift                  # 起動時ルーティングとscenePhase監視。フォアグラウンド復帰時に
│   │   │                                    #   FR-19/20/22とFR-25の追いつき処理を起動する
│   │   ├── MainTabView.swift               # タブバー（ホーム/カレンダー/振り返り/アプリロック/設定。2026-07-29改訂：
│   │   │                                    #   「庭」→「振り返り」にラベル変更、「振り返り」の位置は新設の
│   │   │                                    #   「アプリロック」に置換）とTabRouter
│   │   ├── SettingsView.swift              # 設定画面。カテゴリ管理への導線のみ（FR-11の起点。2026-07-29：
│   │   │                                    #   一時的に保持していたFR-22セクションはAppLock/へ完全移動し撤去）
│   │   ├── Login/
│   │   │   └── LoginView.swift             # SCR-01 ログイン画面（FR-01）
│   │   ├── Onboarding/
│   │   │   └── OnboardingView.swift        # SCR-02 オンボーディング画面（FR-02）
│   │   ├── Home/
│   │   │   ├── HomeView.swift              # SCR-03 ホーム画面（FR-04一覧・FR-09実施記録）
│   │   │   └── IllustrationBloomOverlay.swift  # ホーム挿絵内の3D花演出（SceneKit、FR-09完了時）
│   │   ├── Schedule/
│   │   │   └── ScheduleFormView.swift      # SCR-04 スケジュール登録・編集画面（FR-03/FR-04。2026-07-22：
│   │   │                                    #   SCR-08廃止に伴い削除・編集導線もここに統合済み）
│   │   ├── Calendar/
│   │   │   └── CalendarView.swift          # SCR-05 カレンダー画面（FR-05）
│   │   ├── Category/
│   │   │   └── CategoryManagementView.swift # SCR-07 カテゴリ管理画面（FR-11）
│   │   ├── Excuse/
│   │   │   └── ExcuseRecordView.swift      # SCR-09 言い訳記録画面（FR-15）
│   │   ├── Garden/                          # SCR-10 振り返り画面。タブラベル「振り返り」（2026-07-29改訂）。
│   │   │                                    #   ⚠️2026-08-01：旧SCR-10「誓いの庭」本体の3Dシーン（FR-21）は
│   │   │                                    #   ユーザー要望により全面廃止し、FR-24（実施率・ワーストランキング
│   │   │                                    #   等の集計ダッシュボード）に置き換えた（詳細は
│   │   │                                    #   design/TimeManager_basic_design.md SCR-10参照）。
│   │   │                                    #   FR-14ストリークに加えFR-10/16/17（旧SCR-06 振り返り画面）を
│   │   │                                    #   統合。~~Review/ReviewView.swift~~（2026-07-29廃止・削除）
│   │   │   ├── GardenView.swift            # 画面本体。ダッシュボード（実施率・ストリーク・未実施回数・
│   │   │   │                                #   ワーストランキング・平均遅れ時間・言い訳傾向）＋
│   │   │   │                                #   振り返りセクション（AIコメント・週次レポート）を`List`で表示
│   │   │   └── GardenBuilder.swift         # ⚠️2026-08-01の2度の廃止（誓いの庭本体・SCR-03空状態のミニ庭）
│   │   │                                    #   後に残った、SCR-03完了お祝いの挿絵内の花（`IllustrationBloom`）
│   │   │                                    #   のみを組み立てるSceneKitコード（UIKit非依存）
│   │   ├── AppLock/                         # SCR-12。FR-22利用上限とFR-25時間帯ロックを
│   │   │                                    #   上部セグメントで切り替える画面
│   │   │   └── AppLockView.swift           # 権限リクエスト、利用上限枠・時間帯ロック枠の一覧、
│   │   │                                    #   追加・編集シート、FR-22のライブ残り時間表示を担う
│   │   └── Components/                      # 画面横断で使う共通部品
│   │       ├── JournalVisuals.swift        # 見た目のみの部品（DayPhase・SkyScene・TapedPicture・OathMark）。
│   │       │                                #   TimeManagerWidgetとソース共有するためHaptics非依存
│   │       ├── JournalComponents.swift     # 操作系部品（タブ切替等。Haptics依存。2026-08-12：マスコット「朱筆先生」は廃止）
│   │       ├── InkComponents.swift         # 手描き風シェイプ（罫線・円相・墨線）。Widgetとも共有
│   │       │                                #   （⚠️2026-08-19：`InkPotIcon.swift`〔3Dインク壺アイコン〕と
│   │       │                                #   `InkPotRenderer.swift`〔そのSceneKit描画基盤・163行〕は削除済み。
│   │       │                                #   2026-07-30〜08-01にカテゴリ色の表現を3Dインク壺から
│   │       │                                #   フラットな色ドットへ変更した際にInkPotIconが削除され、
│   │       │                                #   InkPotRendererは呼び出し元のないデッドコードとして
│   │       │                                #   残っていたものを整合性チェックで発見し撤去した）
│   │       ├── WeekdaySelector.swift       # 7つの丸トグルチップ（2026-08-07：ScheduleFormView内の
│   │       │                                #   privateな部品からSCR-04・SCR-12共用の部品として切り出し）
│   │       └── EmptyScheduleIllustration.swift  # 予定0件時の手描き風イラスト（Canvas/Path）
│   ├── ViewModels/
│   │   ├── AuthViewModel.swift             # FR-01ログイン状態管理・初回ログイン判定
│   │   ├── HomeViewModel.swift             # FR-04一覧取得・FR-09実施記録操作
│   │   ├── ScheduleFormViewModel.swift     # FR-03登録・FR-04編集・FR-18誓いカード生成呼び出し・バリデーション
│   │   │                                    #   （⚠️2026-08-12：FR-12自然言語解析呼び出しは撤去済み）
│   │   ├── CalendarViewModel.swift         # FR-05月表示・日表示の切り替えロジック
│   │   ├── CategoryViewModel.swift         # FR-11カテゴリCRUD
│   │   ├── ExcuseViewModel.swift           # FR-15未記録分の抽出・記録ロジック
│   │   ├── GardenViewModel.swift           # FR-14ストリーク計算・FR-10実施率集計・FR-16言い訳フィードバック・
│   │   │                                    #   FR-17週次レポート生成に加え、FR-24（未実施回数・ワースト
│   │   │                                    #   ランキング・平均遅れ時間・言い訳傾向）を統合（2026-07-29：旧
│   │   │                                    #   ReviewViewModelを吸収。⚠️2026-08-01：旧FR-21〔誓いの庭〕は
│   │   │                                    #   廃止済みで、periodTypeは現在FR-24と共通化している）
│   │   └── AppLockViewModel.swift          # FR-22とFR-25の画面状態を管理する。利用上限枠と
│   │                                        #   ScheduledLockFrameの表示・入力検証、監視登録エラーの公開、
│   │                                        #   「利用上限」「時間帯ロック」のタブ切替を担当する
│   ├── Services/
│   │   ├── FirebaseAuthService.swift       # Sign in with Apple → Firebase Authサインインのシングルトン（FR-01）
│   │   ├── FirestoreService.swift          # schedules/categories/records/scheduleExceptionsのCRUD共通処理
│   │   ├── NotificationService.swift       # FR-19共通ルール#7 通知再スケジューリング処理（FR-06/FR-07/FR-08）
│   │   ├── LiveActivityService.swift       # FR-13 Live Activity開始・終了処理
│   │   ├── GeminiClient.swift              # FirebaseAIの初期化・GenerativeModelのシングルトン管理
│   │                                        #   （⚠️2026-08-12：FR-12〔自然言語解析〕は保留のため
│   │                                        #   `ScheduleParserService.swift`は削除済み。GeminiClient自体は
│   │                                        #   FR-16/17/18が引き続き利用するため維持）
│   │   ├── AIFeedbackService.swift         # FR-16言い訳フィードバック・FR-17週次弱点分析レポートの生成
│   │   ├── PledgeService.swift             # FR-18 誓いの言葉（pledge）の生成
│   │   ├── AppLogger.swift                 # FR-19共通ルール#5 エラーログ出力（匿名化uidのハッシュのみ記録）
│   │   ├── BackgroundTaskRunner.swift      # バックグラウンド遷移時もFirestore書込み・通知処理を完了させる保護ヘルパー
│   │   ├── WidgetDataBridge.swift          # FR-20 当日分のスケジュールをApp Group経由でWidgetへ渡す
│   │   ├── WidgetRecordSyncService.swift   # FR-20拡張・FR-13。ウィジェット／Live Activity内で記録した
│   │   │                                    #   未同期分をフォアグラウンド復帰時にFirestoreへ反映する
│   │   │                                    #   （2026-08-19追記）
│   │   ├── ScreenTimeService.swift         # FR-22。権限リクエスト・前日delayMinutes合計の算出・
│   │   │                                    #   DeviceActivityCenterへの監視登録・FamilyActivitySelectionの
│   │   │                                    #   App Group書き出しを担当（2026-07-28追加）
│   │   └── ScheduledLockService.swift      # FR-25用（実装予定）。別設定の保存、active/draft昇格、
│   │                                        #   監視差分、タイムゾーン変更、現在状態照合、当該Storeだけの
│   │                                        #   シールド適用・解除、MonitoringError変換を担当する
│   ├── Extensions/
│   │   ├── Date+TimeManager.swift          # 曜日判定・時刻計算等の共通拡張（`repeatDays`判定等で使用）
│   │   ├── Color+Hex.swift                 # カラーコード文字列からColorを生成する拡張
│   │   └── View+DesignSystem.swift         # ボタンスタイル・ハプティック・共通モディファイア
│   └── Resources/
│       ├── GoogleService-Info.plist        # Firebase設定ファイル（Gitにコミットしない。.gitignoreに追加）
│       ├── DesignTokens.swift              # デザインシステムのトークン定義（色・角丸・スペーシング）
│       ├── MockData.swift                  # 初期データ・固定AIレスポンス（実データはFirestoreServiceが保持）
│       └── garden_daisy.usdz               # ⚠️2026-08-01のFR-21廃止で18点削除・1点のみ残置。
│                                            #   SCR-03完了お祝いの挿絵（`GardenBuilder.IllustrationBloom`）
│                                            #   専用（旧FR-21本体の3Dモデル一式ではない）
├── TimeManagerWidget/                       # Widget Extensionターゲット（Live Activity・ホーム画面ウィジェット）
│   ├── TimeManagerWidgetBundle.swift       # WidgetBundle定義（Live Activity・ホーム画面ウィジェット双方を含める）
│   ├── TimeManagerLiveActivity.swift       # Live ActivityのUI定義（FR-13。ActivityAttributes自体は
│   │                                        #   2026-07-30よりModels/TimeManagerActivityAttributes.swiftへ移動）
│   ├── TodayScheduleWidget.swift           # WG-01 ホーム画面ウィジェット本体（FR-20。Medium/Large対応）
│   ├── WidgetRecordIntents.swift           # ウィジェット内のスタート/ストップボタンのAppIntent実装
│   │                                        #   （FR-20拡張。iOS17以降限定。2026-08-19追記）
│   ├── TimeManagerWidget.entitlements      # App Groupsエンティトルメント
│   └── Info.plist
├── TimeManagerScreenTimeMonitor/            # DeviceActivityMonitor拡張（FR-22・FR-25）
│   ├── DeviceActivityMonitorExtension.swift  # FR-22のeventDidReachThresholdと、FR-25の
│   │                                          #   intervalDidStart/intervalDidEndを処理する。
│   │                                          #   scheduledLockFrame_<UUID>では開始日曜日を判定して
│   │                                          #   当該Storeだけをシールド・解除する。Firebase非依存
│   ├── TimeManagerScreenTimeMonitor.entitlements  # Family Controls・App Groupsエンティトルメント
│   └── Info.plist                          # NSExtensionPointIdentifier: com.apple.deviceactivity.monitor-extension
├── TimeManagerActivityReport/                # DeviceActivityReport拡張ターゲット（FR-22拡張。2026-07-29追加。
│   │                                          #   TimeManagerScreenTimeMonitorとは別種の拡張。2.2節参照）
│   ├── RemainingScreenTimeReport.swift      # `DeviceActivityReportScene`準拠。App Groupから
│   │                                          #   todayAllowanceMinutesを読み込み、DeviceActivityResultsから
│   │                                          #   集計した本日の実使用時間との差分（残り時間）を
│   │                                          #   円形ゲージのSwiftUI Viewとして描画するmakeConfigurationを実装
│   ├── TimeManagerActivityReportExtension.swift  # 拡張のエントリポイント（`@main`の
│   │                                          #   `DeviceActivityReportExtension`。2026-08-19追記）
│   ├── TimeManagerActivityReport.entitlements  # Family Controls・App Groupsエンティトルメント
│   └── Info.plist                          # NSExtensionPointIdentifier: com.apple.deviceactivityui.report-extension
│                                              #   （2026-07-30訂正。deviceactivity.ではなくdeviceactivityui.が正しい）
├── Tools/
│   ├── prepare_firebase.py                   # 固定したFirebaseソース依存の生成・照合
│   └── firebase-source-lock.json              # 取得元とSHA-256、生成内容の固定情報
├── LocalPackages/                            # 生成した9パッケージ（Git管理対象外）
├── firestore.rules                          # Firestoreセキュリティルール（NF-02。Firebase CLIでデプロイ）
├── .gitignore
└── README.md                                # デプロイ前（Phase 8）にreadme-writerスキルで作成予定。現時点では未作成
```

### 各ファイルの責務

| ファイル | 責務 |
|---|---|
| `TimeManagerApp.swift` | アプリ起動時に`FirebaseApp.configure()`を呼び出し、`UNUserNotificationCenter`の通知許可リクエストとフォアグラウンド復帰時のFR-19通知再スケジューリング処理をトリガーする |
| `Services/FirebaseAuthService.swift` | Sign in with AppleとFirebase Authenticationの連携をシングルトンで管理する。ViewModelから認証状態を監視できるようにする |
| `Services/FirestoreService.swift` | Firestoreへの読み書きを1箇所に集約する。View・ViewModelがFirestore SDKを直接呼ばないようにし、オフラインキャッシュ・エラーハンドリング（FR-19共通ルール#3）を一元化する |
| `Services/NotificationService.swift` | FR-19共通ルール#7の「7日先までの個別通知スケジューリング」ロジックを実装する（iOSのローカル通知保留上限64件のため60日から短縮。2026-07-22）。`scheduleExceptions`の反映もここで行う |
| `Services/LiveActivityService.swift` | `ActivityKit`の`Activity`ライフサイクル（開始・更新・終了）を管理する。`isProtectedTime`スケジュールの開始・終了タイミングで呼び出される |
| `Services/GeminiClient.swift` | `FirebaseAI`（Firebase AI Logic）の`GenerativeModel`をシングルトンで初期化する。Gemini APIキーはアプリ内に持たず、Firebase AI Logicのプロキシ経由でリクエストする。他のGemini関連Serviceはすべてこのクライアントを利用する（⚠️2026-08-12：FR-12用に使っていた`ScheduleParserService.swift`は削除済み。FR-16/17/18は引き続き利用） |
| `Services/AIFeedbackService.swift` | FR-16（言い訳コメント）・FR-17（週次弱点分析）用。`FirestoreService`から取得した`records`データを整形してプロンプトを組み立て、`GeminiClient`経由で構造化出力を取得する |
| `Services/PledgeService.swift` | FR-18用。`motivationText`を`GeminiClient`に渡し20文字程度の`pledge`を生成する。失敗時は`motivationText`をそのまま返すフォールバックを行う |
| `Services/AppLogger.swift` | FR-19共通ルール#5用。`OSLog`の`Logger`のみを使い、エラー種別・発生時刻・匿名化uid（SHA256ハッシュ先頭12文字）のみを記録する。スケジュールタイトル等のユーザー入力データは一切記録しない |
| `Services/BackgroundTaskRunner.swift` | アプリがバックグラウンドに回った直後でもFirestore書込み・通知の再スケジューリング／取消を中断されず完了させる`beginBackgroundTask`ラッパー。済マーク操作・カテゴリCRUD・スケジュール保存等、非構造化`Task`で書込みを行う箇所すべてで使用する |
| `Services/WidgetDataBridge.swift` | FR-20用。当日分のスケジュールをApp Group共有コンテナ（`group.com.hoshikenta.timemanager`）へ書き出し、`WidgetCenter.reloadTimelines`でウィジェットの再読み込みを要求する |
| `Services/ScreenTimeService.swift`（2026-07-28追加） | FR-22用。`AuthorizationCenter`への権限リクエスト、前日`delayMinutes`合計算出、利用上限監視の登録・停止、App Group書き出しを担当する。FR-25導入時は、`active.frames`から削除された`appLockFrame_`監視の停止と対応Store解除を必ず行い、不要な監視で上限20件を圧迫しない。登録エラーを`try?`で破棄しない |
| `Services/ScheduledLockService.swift`（FR-25。実装予定） | `ScheduledLockSettings`を`scheduledLockSettings`キーへ保存する。新規追加の即時反映、編集・削除の翌日初回起動時昇格、1枠1件の毎日反復監視、削除済み監視の停止、タイムゾーン変更、現在のシールド状態の補正を担当する。監視・Store名は`scheduledLockFrame_<UUID>`に固定し、他のStoreを解除しない |
| `Models/ScheduledLockSettings.swift`（FR-25。実装予定） | `ScheduledLockFrame`と`ScheduledLockSettings`を定義する。既存`ScreenTimeSettings`とは別のCodable値型・App Groupキーとし、利用上限設定を移行・リセットしない |
| `Views/RootView.swift` | 起動時ルーティング（未ログイン→SCR-01、初回ログイン→SCR-02、それ以外→メインタブ）を`AuthViewModel`の状態から分岐する。`scenePhase`監視によるFR-19通知再スケジューリング、FR-20ウィジェット更新、FR-22利用上限再計算、FR-25のdraft昇格・監視差分・タイムゾーン変更・現在状態補正のトリガーもここが起点 |
| `Views/Garden/GardenBuilder.swift` | ⚠️2026-08-01：FR-21（誓いの庭本体の3Dシーン）は全面廃止済み（FR-24へ置き換え）。現在はSCR-03完了お祝いの挿絵内の花（`IllustrationBloom`）のみをSceneKit・UIKit非依存で構築する縮小版として残置。macOS上のスクリプトから同じコードでオフスクリーンレンダリングし構図を検証できる設計は維持している |
| `TimeManagerWidget/TimeManagerLiveActivity.swift` | Live Activityのロック画面・Dynamic Island UIを定義する。`ActivityAttributes`型（`Models/TimeManagerActivityAttributes.swift`）はメインアプリと共有する。`pledge`（FR-18）の表示にも対応する |
| `TimeManagerWidget/TodayScheduleWidget.swift` | FR-20用。`TimelineProvider`が`WidgetDataBridge`の書き出したApp Groupデータを読み込み、`TimelineEntry`を1件返す（`policy: .never`。更新はメインアプリからの`reloadTimelines`呼び出しにのみ依存）。Medium/Large両サイズに対応 |
| `TimeManagerScreenTimeMonitor/DeviceActivityMonitorExtension.swift`（2026-07-28追加、FR-25拡張予定） | `DeviceActivityMonitor`のサブクラス。FR-22では`eventDidReachThreshold`で利用上限シールドを適用する。FR-25では`intervalDidStart`で開始日曜日が対象の時間帯枠だけをシールドし、`intervalDidEnd`で同じ`scheduledLockFrame_<UUID>` Storeだけを解除する。Firebase非依存であり、App Groupの設定だけを読む |
| `TimeManagerActivityReport/RemainingScreenTimeReport.swift`（2026-07-29追加） | `DeviceActivityReportScene`準拠。`makeConfiguration(representing:)`でApp Groupから`ScreenTimeSettings.todayAllowanceMinutes`を読み込み、渡された`DeviceActivityResults`から本日の対象アプリ・カテゴリの実使用時間を集計、`残り時間 = max(0, todayAllowanceMinutes − 実使用時間)`を算出して円形ゲージのSwiftUI Viewとして返す。計算結果の数値はこのプロセスの外へは一切持ち出さない（Firebase非依存。2.2節参照） |
| `Models/*.swift` | 各Firestoreコレクションのドキュメント構造をCodableで表現する。`Record.swift`は`delayMinutes`算出の共通関数を持つ。`ScreenTimeSettings.swift`はFR-22専用、`ScheduledLockSettings.swift`はFR-25専用のApp Group共有UserDefaults値型であり、両者は保存キー・モデル・監視名前空間を共有しない |
| `Tools/prepare_firebase.py`・`Tools/firebase-source-lock.json` | 固定した公開アーカイブを照合し、通常版が参照する9パッケージを`LocalPackages/`に生成・照合する |
| `firestore.rules` | `users/{uid}`配下の全ドキュメントについて、リクエスト元の`uid`と一致する場合のみ読み書きを許可するルールを定義する（NF-02） |

---

## 4. 環境変数・Xcodeプロジェクト設定

> この一覧は `TimeManager_setup.md` のチェックリストA（APIキー・認証情報の取得）に転記する。
> Webアプリの`.env`に相当するものとして、iOSアプリでは以下の設定ファイル・Xcode設定項目を用いる。

### 4.1 設定ファイル・Capability一覧

| 項目 | 内容 | 用途 |
|---|---|---|
| `GoogleService-Info.plist` | Firebase Console からダウンロードする設定ファイル | Firebase Authentication・Firestoreへの接続情報。`Resources/`に配置し**Gitにコミットしない** |
| Bundle Identifier | 例：`com.hoshikenta.timemanager`（Xcodeプロジェクト設定） | Apple Developer Portal・Firebase Console双方でアプリを一意に識別する |
| Apple Developer Team ID | Apple Developer Portal → Membership で確認 | Xcodeの署名設定（Signing & Capabilities）に使用 |
| Sign in with Apple Capability | Xcode → Signing & Capabilities → 「+ Capability」→ Sign in with Apple | FR-01の認証に必須。App ID設定にも自動反映される |
| Time Sensitive Notifications Capability | Xcode → Signing & Capabilities → 「+ Capability」→ Time Sensitive Notifications（`com.apple.developer.usernotifications.time-sensitive`） | FR-06/FR-08。Apple個別審査は不要（NF-02） |
| Live Activities対応 | Live ActivitiesはXcode Signing & Capabilitiesに独立したCapability項目として存在しない。メインアプリのInfo.plistに `NSSupportsLiveActivities = YES` を設定し、ActivityKitを使うWidget Extensionターゲットを追加するだけで有効になる（本プロジェクトはproject.ymlの`INFOPLIST_KEY_NSSupportsLiveActivities: YES`で管理） | FR-13。Apple個別審査は不要（NF-02） |
| Widget Extensionターゲット | Xcode → File → New → Target → Widget Extension（「Include Live Activity」を有効化） | FR-13のLive Activity UIを実装するために必須のターゲット追加 |
| App Groups Capability（2026-07-22追加） | Xcode → Signing & Capabilities → 「+ Capability」→ App Groups → `group.com.hoshikenta.timemanager`を`TimeManager`・`TimeManagerWidget`両ターゲットに追加（Apple Developer Portalでの登録が必要。自動署名で初回ビルド時に登録される想定） | FR-20（ホーム画面ウィジェット）。Widget ExtensionはFirebase非依存のため、メインアプリとの共有コンテナ経由でデータを渡すために必須 |
| Family Controls Capability（2026-07-28追加、FR-25設計追加） | Xcode → Signing & Capabilities → 「+ Capability」→ Family Controls（`com.apple.developer.family-controls`）を`TimeManager`・`TimeManagerScreenTimeMonitor`・`TimeManagerActivityReport`の3ターゲットに追加する。FR-25は既存のメインアプリ・Monitor拡張を使い、新規Extensionターゲットは追加しない。2026-08-26にHK実機スパイクを実施したが、Xcode 15.2とiOS 26.6は公式対応外で、日跨ぎの最終目視も未実測のため判定は`LIMITED` | FR-22・FR-25。個人利用のみのPhase 1ではDevelopment扱いのまま進める |
| App Groups Capability（Screen Time連携向け。FR-25設計追加） | 既存の`group.com.hoshikenta.timemanager`を`TimeManagerScreenTimeMonitor`・`TimeManagerActivityReport`で共有する。FR-25はメインアプリとMonitor拡張が`scheduledLockSettings`を読み書きする。同じApp Group内でもFR-22の`ScreenTimeSettings`の保存キー・値は変更しない | FR-22・FR-25。監視名・Store名は`appLockFrame_`と`scheduledLockFrame_`で分離する |
| DeviceActivityReport Extensionターゲット（2026-07-29追加） | Xcode → File → New → Target → Device Activity Report Extension | FR-22拡張。ライブ残り時間表示用の`TimeManagerActivityReport`ターゲット追加に必須（2.2節参照） |
| `firestore.rules` | Firebase CLI（`firebase deploy --only firestore:rules`）でデプロイ | NF-02のFirestoreセキュリティルール |
| App Check（App Attestプロバイダ） | Xcode → Signing & Capabilities は不要（コード側で`AppCheck.setAppCheckProviderFactory()`を設定）。実機ではApp Attest、シミュレータ・開発中はDebug Providerを使用 | Gemini API（FR-12/FR-16/FR-17/FR-18）へのリクエストを保護する（NF-06） |
| Gemini API（Firebase AI Logic）の有効化 | Firebase Console → 構築 → AI Logic から有効化 | Firebase無料枠でのGemini API利用を開始する（NF-06：Phase 1は無料枠を使用） |

### 4.2 Firebaseパッケージ（Swift Package Manager）

通常版の `project.yml` は `LocalPackages/firebase-ios-sdk` をSwift Package Managerのローカルパッケージとして参照する。Firebase iOS SDK `11.9.0` のFirestoreをソースからビルドする。Abseilは上流の修正版 `20240722.2` のソースとSwiftPM用の互換ヘッダーを組み合わせる。gRPC iOS `1.69.0`、BoringSSL SwiftPM `0.32.1` なども固定する。Firestoreのソース切り替えは `LocalPackages/` の生成時に `Package.swift` へ反映する。[Firebase 11.9.0のパッケージ定義](https://github.com/firebase/firebase-ios-sdk/blob/11.9.0/Package.swift#L1320-L1412)・[Abseil 20240722.2](https://github.com/abseil/abseil-cpp/releases/tag/20240722.2)

Firestoreが接続先の確認に使うルート証明書の一覧だけは、公式の修正版 `12.19.3` のファイルに差し替える。`11.9.0` の一覧は、2026年10月に鍵の漏えいが公表されたeMudhraの中間認証局につながるためである。`12.19.3` に残る `emSign Root CA - G1` も除き、98件とする。SDK全体の更新はXcode 15.2ではできない。ビルドしたアプリは `.codex/eval/check_root_certificates.py` で検査し、除いた証明書が残っていれば不合格にする。[Firebaseの公式案内](https://firebase.google.com/support/guides/compromised-emudhra-intermediate-ca)

`Tools/firebase-source-lock.json` は公開アーカイブ11件のコミット、サイズ、SHA-256と、生成する9パッケージの `Package.swift` およびディレクトリ全体のSHA-256、証明書一覧の件数と除く証明書を固定する。`Tools/prepare_firebase.py` は照合に合格したパッケージを `LocalPackages/` に配置し、生成済みの内容も照合できる。照合に失敗したら停止し、旧バイナリ版への自動復帰は行わない。旧 `Package.resolved` は新しい依存の固定に使わない。コマンドは [セットアップガイドの4節](TimeManager_setup.md#4-ローカル開発動作確認手順) を参照。

アプリ本体がリンクするプロダクトは `FirebaseCore`（`TimeManagerApp.init()` の `FirebaseApp.configure()` で使用）、`FirebaseAuth`、`FirebaseFirestore`（Codableサポートを含む）。Widget・利用制限監視・利用状況レポートの各拡張はFirebaseに依存しない。

`11.9.0` の採用根拠は旧構成での実ビルド結果にある。このプロジェクトのXcode 15.2（Swift 5.9）では、`FirebaseSharedSwift` が `nonisolated(unsafe)` を使う11.10.0以降の構成と、`swift-tools-version:6.0` を要求する12.0.0の構成でビルドできなかった。

2026-12-23の隔離試験では最終構成で300件が合格し、iPhone向け未署名Releaseも本体・3拡張のビルドに成功した。Swiftのデバッグ情報を省いた初回構成は不合格で、原因は未特定。通常版の署名・実機動作・本番接続は未確認（`DerivedData/FR28Abseil-1222/Product/result23-ja.md`）。

> ⚠️ **`FirebaseAI`・`FirebaseAppCheck`は現時点では追加しない（FR-12/FR-16/FR-17/FR-18は保留中）。** `FirebaseAI`は`FirebaseSharedSwift`に依存しており同じ理由でビルドできない。加えて`FirebaseAI`はGemini Developer API無料枠に対応した11.13.0以降でしか提供されず、11.9.0（本プロジェクトの固定バージョン）にはそもそも存在しない。またユーザーが保有するGemini API課金アカウントはGoogle AI Studio発行のGemini Developer API用であり、このMacでビルド可能な旧SDK（`FirebaseVertexAI`、Vertex AI Gemini API専用）では利用できないことも確認済み。Gemini関連4機能（FR-12/16/17/18）は、①macOS/Xcodeアップデート、②Vertex AI用GCPプロジェクトの新規セットアップ、のいずれかの環境整備が完了してから再開する（ユーザー承認済み。2026-07-21）。詳細はprogress.mdの決定事項を参照。

### 4.3 取得場所テーブル

| 設定項目 | 取得場所 |
|---|---|
| `GoogleService-Info.plist` | Firebase Console → プロジェクトを作成 → 「iOSアプリを追加」→ Bundle IDを入力してダウンロード |
| Apple Developer Team ID | [Apple Developer Portal](https://developer.apple.com/account) → Membership |
| Sign in with Apple Capability | Xcode → プロジェクト → Signing & Capabilities（Apple Developer Programへの登録が必要） |
| Time Sensitive Notifications Capability | Xcode → プロジェクト → Signing & Capabilities |
| Live Activities Capability | Xcode → プロジェクト → Signing & Capabilities |
| App Groups Capability（2026-07-22追加） | Xcode → プロジェクト → Signing & Capabilities（Apple Developer Portalでの登録が必要） |
| Family Controls Capability（2026-07-28追加） | Xcode → プロジェクト → Signing & Capabilities（Development扱いは外部ポータルでの登録・申請不要。Xcode内で完結する） |
| Firebase Authentication の Sign in with Apple 有効化 | Firebase Console → Authentication → Sign-in method → Apple を有効化 |
| Firestoreセキュリティルール | Firebase Console → Firestore Database → ルール（`firestore.rules`の内容をデプロイ） |
| Gemini API（Firebase AI Logic）有効化 | Firebase Console → 構築 → AI Logic → 「使ってみる」から有効化（無料枠のGemini Developer APIを選択） |
| App Check（App Attest）登録 | Firebase Console → Build → App Check → アプリを登録 → プロバイダにApp Attestを選択 |

> ⚠️ `GoogleService-Info.plist` はSign in with AppleがFirebase Authentication側でも有効化されて初めて正しく動作する。Firebase Console側の設定を忘れずに行うこと。
> ⚠️ Gemini APIは無料枠を使用するため、送信内容（自然言語入力・言い訳理由等）がGoogleの製品改善に利用され得る点をユーザーに開示する必要がある（NF-06、FR-16 Step 6の初回説明ダイアログで対応）。

---

## 5. FR-26 プライベート予定・祝日表示の構成（2026-09-30追加）

`Schedule`を拡張せず、時間を持たない`PrivateEvent`をFirestoreの別コレクションとして扱う。時間付きの既存予定へダミー時刻を入れる設計は、通知・実施記録・Screen Timeの既存処理へ誤って流入するため採用しない。

```
Sign in with Apple / Firebase Auth
          │ uid
          ▼
Firestore users/{uid}/privateEvents ──► FirestoreService.$privateEvents
          │                                      │
          └── 所有者uid一致のsecurity rule       ├── HomeViewModel（専用カードA）
                                                 └── CalendarViewModel（週の連続帯・日別2カード）

Resources/JapaneseHolidays.csv ──► JapaneseHolidayProvider ──► CalendarView（月セルの祝日名・赤字）
```

| 層 | 追加・変更 | 責務 |
|---|---|---|
| `Models/` | `PrivateEvent.swift` | 開始日と任意終了日／色を持つCodableモデル。旧データは単日／既定紫、Scheduleと相互変換しない |
| `Services/` | `FirestoreService`、`JapaneseHolidayProvider.swift` | privateEventsリスナーとCRUD、バンドルCSVの一度だけの読み込み |
| `ViewModels/` | `PrivateEventFormViewModel.swift`、`HomeViewModel`、`CalendarViewModel` | 期間／色の入力検証、独立Home表示日、月の私用帯と日別の別カード |
| `Views/` | `PrivateEventFormSheet.swift`、`PrivateEventCard.swift`、`CalendarView` | 期間専用フォーム、共通色選択、祝日を含むカレンダー。4フィルター・未来次1件・文字追加を廃止 |
| `Resources/` | `JapaneseHolidays.csv` | 内閣府公開CSVから取り込む1955-01-01〜2027-11-23の静的データ |
| `firestore.rules` | `privateEvents`の子コレクションルール | `request.auth.uid == uid`の場合だけ読書きを許可 |

- 新規ライブラリ、Capability、環境変数、ネットワーク要求、OS権限は追加しない。（2026-12-31：FR-30でカメラの使用だけを追加した。9章）
- 祝日はバンドルファイルだけを読む。CSVの範囲外は未登録日として扱い、オンライン更新や算出はしない。
- `FirestoreService`のリスナー集約状態（`isOffline`／`loadError`）へprivateEventsを加える。既存4コレクションの結果を置き換えない。
- `stopListening()`、`retryListening()`、サインイン後の`startListening(uid:)`にprivateEventsを同じ順で加える。端末間同期の認可は既存Firebase Auth UIDで一貫させる。
- privateEventsの本人限定ruleは既存実装・反映済み。今回の任意endDate／colorHex追加は認可境界を変えず、ルール変更・本番デプロイを要しない。

## 6. 承認済み時間軸と翌日終了の責務（2026-10-28同期）

range版と追加timeline版の操作承認を関連設計へ反映する。製品実装・ネイティブUI／OS連携の確認は後続工程であり、HTMLの38件PASSとは分ける。仕様はrequirementsの2026-10-28追加節、画面はbasic_design Section 8、内部型と検証はdetailed_design Section 10を正とする。

```text
既存Schedule HH:mm＋開始日／繰り返し＋開始日の例外
    │ FirestoreService.schedules(on:)：開始日所属、集計契約を維持
    ▼
ScheduleTiming.interval：実開始／実終了、終了＜開始は翌日、同時刻拒否
    ├── 通知／Record遅れ／Live Activity／Widget／未実施／Screen Time
    └── ScheduleOccurrence（元ID＋元開始日）
            └── 日別の[開始,終了)交差segment → 共通ScheduleTimelineView
                                                    ├── Home表示日
                                                    └── Calendar選択日
```

| 配置 | 責務と依存 |
|---|---|
| `Utilities/ScheduleTiming.swift` | FoundationだけでHH:mm検証・翌暦日・実終了日時を解決。本体とWidgetで共有。Firebase／SwiftUIへ依存しない |
| `Models/`のoccurrence／segment | 元ID・元開始日・実区間と、表示日へ切った区間を分離。保存モデルを増やさず、表示の重複を集計へ渡さない |
| `FirestoreService` | 開始日抽出を維持したまま、表示日＋前日の回から表示用occurrenceを得る。開始日の例外・削除・作成日前除外を共有する |
| Home／Calendar VM | Home表示日とCalendar選択日を独立管理。非当日の実績は参照だけ。追加は表示日、継続帯編集は元開始日を渡す |
| 共通時間軸View／配置計算 | 0〜24時・90pt/時相当、実時間高のカテゴリ色面、操作付き最小56pt／その他44pt。重なりは16ptずつ最大48ptずらし、横スクロールなし。時刻列の重複マークから全件へアクセス。2026-10-31承認版の寸法・記録UIはSection 7を適用 |
| 共通`EventColorPicker`／`Color+Hex` | 既存8色＋標準`UIColorPickerViewController`（`supportsAlpha = false`）。自由色は共通ポップアップ内の仮選択を×で取消、確定／外側タップで親へ1回反映。不透明sRGBの大文字6桁`#RRGGBB`保存。帯文字は相対輝度で黒白4.5:1以上。DesignTokensへ新たなColor+Hex依存を追加しない |
| OS連携／Widget橋渡し | 共通の実終了日時と元開始日キーを伝える。午前0時に継続中の未完了を確定しない。開始遅れ判定とFR-25のロック枠は維持する |

- `project.yml`を正として共有sourceの対象を定義する。新しいFoundation時間helperはWidgetへ明示includeし、WidgetModelsディレクトリは既存の自動includeを使う。生成pbxprojだけを編集しない。
- DesignTokensはActivityReportにも共有されるため、Color+Hexがない同拡張を壊す参照を追加しない。本体＋Widget＋DeviceActivityMonitor＋ActivityReportをビルド範囲にする。
- iOS 16.2以上、Firebase SDK 11.9.0固定、既存通知／Activity／Widget／Screen Timeの権限・制約を維持する。新規依存、環境変数、外部API、スキーマ移行、本番自動CRUDは不要。
- Foundationロジックは実製品sourceのMac隔離harness、UIは本番非接続iPhone fixtureで検証する。既存133件は未変更範囲のみ再利用する。正式レビュー／Security差分監査、同Bundle USB上書きとユーザー確認、今回限定ローカルコミットは親が順に扱う。

自由色のSwiftUI側の入口とUIKit橋渡しは`Views/Components/EventColorPicker.swift`内で共通化する。親向けの`Binding<String>`と既存8色の直接選択を保ち、自由色だけは開いた時点の親色から仮選択を開始する。選択中は親bindingを変更しない。×／Escape／VoiceOver escapeは破棄、確定／外側タップは最新色を1回反映し、色ポップアップだけを閉じる。終了済みフラグで重複反映を防ぎ、再表示は確定色から開始する。私用／カテゴリで状態を共有せず、親の保存以前にはDBへ書き込まない（詳細設計Section 10-3）。

共通コンテナを[`.overFullScreen`](https://developer.apple.com/documentation/uikit/uimodalpresentationstyle/overfullscreen)で表示し、[Apple UIColorPickerViewController](https://developer.apple.com/documentation/uikit/uicolorpickerviewcontroller)を[公開containment手順](https://developer.apple.com/documentation/uikit/creating-a-custom-container-view-controller)で子として配置する。`supportsAlpha = false`で透明度選択を無効にし、選色本体は標準UIを使う。×／確定／外側`UIControl`はコンテナが管理し、private API・内部view探索・標準pickerの追加モーダルは使わない。2026-10-28にApple公式資料とSDK 17.2ヘッダーで公開APIを、Apple公式資料でcontainment手順を確認した。iOS 14以降で提供されるAPIを使い、採用済みiOS 16.2下限・Firebase SDK 11.9.0は変更しない。翌日計算は引き続き[Calendarの日付加算](https://developer.apple.com/documentation/foundation/calendar/date(byadding:value:to:wrappingcomponents:))を使う。

色操作版HTML（SHA-256 `5c6dd96ecc172a8625092d404080f1a9a81f39b640b09db685907d7136286d4f`）の承認と、UIKit独立native proofの署名build・同検証Bundle version2導入後のユーザー目視確認を根拠に、この表示構成を採用する。実機確認済みは状態4/4、×1つ、×取消で元色／反映0回、確定1回、外側2回・カテゴリ側0回まで（`progress.md`の2026-10-28記録）。proofは製品sourceを使わず、新画像・自動計測の結果でもない。SwiftUI実フォーム接続、キーボード、文字拡大、横向き、Escape／VoiceOver、他OS実機の検証を代替しない。観測用カウンタ・HEX状態・4assert UIを製品に追加しない。

## 7. 承認済み小型共通計測パネルの責務（2026-10-31）

最終HTMLのSHA-256 `34a4b865f2f6178b7d86c7b232f387168956fa91489b275baa36fdc1ec7ac474`とユーザーの「問題ない。それでいこう。プラン不要」を根拠に、基本設計Section 8の累積最終版を製品へ同期する。既存FR/ERR、DB/API、保存形式、認証、Firebase 11.9.0固定、iOS 16.2下限は変更しない。

| 配置 | 責務 |
|---|---|
| `Views/MainTabView.swift`の`MainTabView` | 既存`HomeViewModel`を共有所有し、既存の`HomeView(viewModel:)`へ渡す。`RootView`は呼出元。Calendarの独立した選択日・`CalendarViewModel`は維持する。計測対象の選択をタブの再生成で失わない |
| 共有`HomeViewModel` | `service.records`の`inProgress`全件から元日付の予定と`ScheduleOccurrence`を復元し、パネルの対象と選択を管理する。今日のsegmentだけから対象を作らない。新規開始は今日の既存条件、停止・取消は対象キーの計測中判定へ入口のguardを分け、記録の副作用本体を共用する |
| Home／CalendarのNavigation領域 | 同じ描画部品へ対象・状態・now・操作callbackを渡す。下部メニュー直上8ptと実高に追随する下余白を両画面で確保する。画面ごとにRecordやタイマーを複製しない |
| 共通時間軸／重複一覧 | 重ね帯・時刻列マーク・右操作を共通化し、Homeだけに開始／再計測を出す。Home実績カードは非表示にし、データを削除しない |
| 既存記録service／OS連携 | 元ID＋元日付で既存開始・停止・取消、保存、通知・Live Activity等へつなぐ。検証用メモリ、保護対象、認証のguardを維持する。新しい書込み経路やOS権限を設けない |
| 隔離fixture | 共通パネルへ独立Record所有storeから状態と操作を渡す。実VMのメモリ書込み禁止を解除せず、表示・対象選択の証拠と実VM副作用の証拠を分ける |

全`inProgress` Recordを元日の`schedules(on:)`が返す有効予定へ結合し、occurrenceを復元できるものをパネルに表示する。前日開始や予定終了後も計測中なら、元日の予定を解決して継続表示する。既存の予定削除はRecordを保持し、削除例外は`isDeleted = true`で有効予定から外れる。Recordには予定名・時刻のsnapshotがなく、既存Live Activityも有効予定が不在なら対象を飛ばす。同じ境界を踏襲し、孤立Recordは削除・補正せず、raw scheduleからの新しいfallbackや別対象・表示日への付替えを加えない。

共有所有はAppleの[StateObject](https://developer.apple.com/documentation/SwiftUI/StateObject)と[ObservedObject](https://developer.apple.com/documentation/SwiftUI/ObservedObject)の公式資料を2026-10-31に確認し、既存ObservableObject方式を維持する。新しいObservation方式や依存ライブラリへ移行しない。Xcode 15.2での本体・拡張buildと実機の文字・スワイプ・VoiceOver・Dynamic Type検証は後続工程とし、HTMLのPASSを流用しない。

### 左右スライドの責務追加（2026-11-02操作承認済み）

`sliding-stopwatch-20261102&review=final`へのユーザーの「承認」と、HTMLのSHA-256 `c996ef6ebe8c804523b8aaeee39d5af6ada89a9c60eb580ee22c34743040fcc1`に基づき、上記の共有所有を保ったまま切替動作を更新する。従来製品のドラッグ終了時即時切替は更新前の履歴とする。

- 既存`Views/Components/RunningRecordDockView.swift`が、背景・枠を含むカード全体の左右移動、指追従、弱いドラッグの戻り、1件への吸着、端の非ループを担う。左で旧カードが左・次が右から入り、右は逆。秒数更新でページ送り部分のView識別やドラッグ・フォーカス・スクロールを失わない。通常72pt、文字拡大時の可変高、メニュー上8pt、操作44×44pt以上を維持する。
- 共有`HomeViewModel`が既存どおりRecord・元日付キー・`selectedID`と選択規則を管理し、Viewは既存initializerとcallbackで接続する。非選択カードの操作・読み上げ除外、タップとドラッグの分離、左右キー・VoiceOver・動きを減らす設定を描画側で扱う。新しい記録store・汎用ページ送り基盤・依存・権限を追加せず、既存guard・保存・通知・OS副作用は変えない。
- 実装方式はiOS 16.2下限の実SDKと標準ページ送りの適合を確認して最小選択する。製品と既存隔離fixtureの共通View呼出元を維持し、必要な署名build・本番非接続の実機確認へ進む。Webの24群・先行16表示条件・IAB左右／7操作PASSと、最終keyboard guard補正後のIAB再確認LIMITEDを区別する。UI承認は最終ブラウザ再実測やSwiftUI・物理タッチ・OS検証のPASSではない（詳細設計10-7）。

## 8. FR-27・FR-28 保存スケジュールと繰り返しの責務（2026-12-06承認同期）

基本設計第9節に加え、第10節と承認済みの `ui-preview/saved-schedule-apply` を優先する。ホーム・カレンダーの日別では「保存・適用 ⌄」から保存または表示日への適用を開く。設定では指定日と毎週を選べる。`SavedScheduleApplyViewModel` が編集用コピーと確認状態を持ち、`SavedSchedulePlanner` が適用方法と対象回を判定する。`FirestoreService` が指定日分を単発予定、毎週分を曜日別の行として保存し、既存予定のうち上書き対象の回だけを除外する。保存・適用の結果は共通バナーで知らせる。

- **保存と適用**　利用者の `savedSchedules` に保存元、`appliedScheduleRows` に保存元・行・曜日で識別する有効期間を保存する。適用は `savedScheduleOperations` の操作結果および `scheduleWriteState/current` のリビジョンと一緒にトランザクションで確定する。履歴は同じ予定・元開始日で参照し、手動予定と別保存元は独立に扱う。
- **手動予定への切替**　ホームから適用済み行の曜日集合・繰り返し種別を変更すると、`FirestoreService` が対象行の有効期間の終了・新規 `schedules` 文書の作成・リビジョンの増分を同時に確定する。旧IDは履歴用に維持し、新規文書には保存元をひも付けない。
- **発生回と配信先**　同梱CSVを読む `JapaneseHolidayProvider` と共通の曜日判定を時間・私用予定で共有する。Home／Calendarとウィジェット、Live Activity、通知は同じ時間予定の発生回を利用する。私用の「今回だけ」の移動、同日・日またぎの計測、既存の記録と例外の参照は各元開始日のキーで扱う。
- **認可と運用**　新規の4パスは既存のUID分離に合わせて個別に認可し、保存元・操作結果は作成後の更新を認めない。既存Firestore文書は任意キーの追加で読み続ける。隔離Firestoreでのルール・原子性、端末での通知と拡張の確認は詳細設計12-4に従う。新規パスを使う製品の公開前にルール反映が必要。

データ型、競合時の処理、例外および画面への接続は [詳細設計第12節](TimeManager_detailed_design.md#12-fr-27fr-28-保存スケジュールと曜日条件2026-12-06承認同期) に定める。

## 9. FR-29〜FR-33 約束を時間どおりに始めるための構成（2026-12-30承認）

| 要素 | 役割 | 置き場所 |
|---|---|---|
| 明日からの変更の判断、催促の時刻、読み取りの照合、監視のまとめ | 画面・Firebase・Screen Timeに触れない計算 | `Utilities/`・`Models/` |
| AVFoundation | バーコードの読み取り。外部の部品は足さない | `Services/`・`Views/` |
| DeviceActivity・ManagedSettings | 約束の時間のアプリ休み。FR-25の監視と拡張を使う | `Services/`・`TimeManagerScreenTimeMonitor/` |
| IBM Plex Sans JP（SIL OFL 1.1） | 本体・ウィジェット・残り時間の拡張の書体 | `Resources/Fonts/` |

Firebaseの版、`firestore.rules`、通信先は変えない。費用は増えない。データの形と処理は詳細設計15章に置く。
