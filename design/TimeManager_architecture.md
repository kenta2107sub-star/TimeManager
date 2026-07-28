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
| UIフレームワーク | SwiftUI | iOS 16.1以降を最小対応バージョンとするため、SwiftUIの機能が十分に成熟している。宣言的UIによりViewModelとの状態同期が素直に書ける |
| アーキテクチャパターン | MVVM | SwiftUIの`@Published`/`@StateObject`と自然に対応する。個人開発の1人体制でも見通しが良く、View・ビジネスロジックの責務分離ができる |
| 言語 | Swift（Xcode最新安定版に対応するバージョン） | iOSネイティブ開発の標準言語 |
| 認証 | Sign in with Apple（`AuthenticationServices`）→ Firebase Authentication（`OAuthProvider`経由でリンク） | requirements.md NF-02で確定。個人開発でパスワード管理を持たずに済む |
| BaaS / DB | Firebase（Cloud Firestore + Authentication） | requirements.mdで確定。無料枠が大きく、iOS SDKがオフラインキャッシュ・自動同期を標準サポートするため個人開発に適する |
| 依存関係管理 | Swift Package Manager（Xcode標準機能） | CocoaPodsより追加ツール不要でメンテナンスが容易。Firebase公式が新規プロジェクトに推奨する方式 |
| ローカル通知 | `UserNotifications`フレームワーク（`UNUserNotificationCenter`） | FR-06〜FR-08のリマインド・事前・フォローアップ通知はすべて端末内スケジューリングで完結し、サーバー・FCMは不要 |
| ロック画面常時表示 | `ActivityKit` + `WidgetKit`（Widget Extension） | FR-13のLive Activity実装に必須。Widget Extensionターゲットの追加が必要 |
| AI連携 | Gemini API（Firebase AI Logic経由） | requirements.md NF-06で確定。FR-12（自然言語スケジュール登録）・FR-16（言い訳フィードバック）・FR-17（弱点分析レポート）・FR-18（誓いカード）で使用。Firebase AI Logicのプロキシ機能を使うことで、Gemini APIキーをアプリ内に埋め込まずに済む |
| APIキー保護 | Firebase App Check（App Attestプロバイダ） | Gemini APIへのリクエストが正規のアプリインストールからのものであることを検証する。2026年7月からApp Checkの強制適用がFirebase側で標準化されている |
| 最小対応OSバージョン | iOS 16.1以上 | Live Activity（ActivityKit）がiOS 16.1以降のみ対応のため、これが実質的な最小バージョンを決定する（Firebase iOS SDKの要求はiOS 15以上、Sign in with Appleはより古いバージョンから対応しており、いずれもボトルネックにならない） |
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
| 実施記録（FR-09） | `FirestoreService.setRecord()` → `db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)").setData(merge:true)` | Firestoreセキュリティルール |
| 振り返り表示（FR-10） | `FirestoreService.fetchRecords()` の結果を`ReviewViewModel`内で集計 | 同上 |
| カテゴリ管理（FR-11） | `FirestoreService.addCategory()` / `updateCategory()` / `deleteCategory()` | 同上 |
| 自然言語でのスケジュール登録（FR-12） | `ScheduleParserService.parse(inputText:)` → `GeminiClient`（`FirebaseAI`の`GenerativeModel.generateContent()`、構造化出力） → 結果をFR-03の保存処理に渡す | Firebase App Check（Gemini APIリクエスト保護） |
| Live Activity常時表示（FR-13） | `LiveActivityService.start()` → `Activity<TimeManagerAttributes>.request(attributes:content:)` / `.end()` | 端末内処理（`ActivityAuthorizationInfo`で有効判定） |
| ストリーク表示（FR-14） | `HomeViewModel`内で`FirestoreService.fetchRecords()`結果をもとにローカル計算 | Firestoreセキュリティルール |
| 未達成時の言い訳記録（FR-15） | `FirestoreService.fetchUnrecordedFollowUps()` → `ExcuseViewModel` → `setRecord(reason:reasonNote:)` | 同上 |
| 言い訳へのAIフィードバック（FR-16） | `AIFeedbackService.generateExcuseComment()` → `GeminiClient`（構造化出力：`comment`フィールド） | Firebase App Check |
| 弱点分析レポート（FR-17） | `AIFeedbackService.generateWeeklyReport()` → `GeminiClient`（構造化出力：`weakestDay`/`weakestCategory`/`summary`/`suggestion`） | Firebase App Check |
| 自分への誓いカード（FR-18） | `PledgeService.generatePledge(motivationText:)` → `GeminiClient` → 結果を`FirestoreService`で`schedules`ドキュメントに保存 | Firebase App Check + Firestoreセキュリティルール |
| 通知再スケジューリング（FR-19共通ルール#7） | `NotificationService.rescheduleNotifications(for:)`（FR-03/FR-04保存後、およびアプリのフォアグラウンド復帰時に呼び出す） | 端末内処理 |

---

## 3. ディレクトリ構成

```
TimeManager/
├── TimeManagerApp.swift                  # Appのエントリポイント。FirebaseApp.configure()の呼び出し、通知許可リクエスト
├── Models/
│   ├── Schedule.swift                    # schedulesドキュメントのCodableモデル（FR-03/FR-04）
│   ├── ScheduleException.swift           # scheduleExceptionsドキュメントのCodableモデル（FR-04「この回のみ」）
│   ├── Category.swift                    # categoriesドキュメントのCodableモデル（FR-11）
│   ├── Record.swift                      # recordsドキュメントのCodableモデル（FR-09/FR-15、reason/reasonNote含む）
│   └── UserProfile.swift                 # users/{uid}ドキュメントのCodableモデル（FR-01）
├── Views/
│   ├── Login/
│   │   └── LoginView.swift               # SCR-01 ログイン画面（FR-01）
│   ├── Onboarding/
│   │   └── OnboardingView.swift          # SCR-02 オンボーディング画面（FR-02）
│   ├── Home/
│   │   ├── HomeView.swift                # SCR-03 ホーム画面（FR-04一覧・FR-14ストリーク表示）
│   │   └── StreakBadgeView.swift         # ストリーク表示の部品（FR-14）
│   ├── Schedule/
│   │   ├── ScheduleFormView.swift        # SCR-04 スケジュール登録・編集画面（FR-03/FR-04）
│   │   └── ScheduleDetailView.swift      # SCR-08 スケジュール詳細画面（FR-04/FR-09）
│   ├── Calendar/
│   │   └── CalendarView.swift            # SCR-05 カレンダー画面（FR-05）
│   ├── Review/
│   │   └── ReviewView.swift              # SCR-06 振り返り画面（FR-10）
│   ├── Category/
│   │   └── CategoryManagementView.swift  # SCR-07 カテゴリ管理画面（FR-11）
│   └── Excuse/
│       └── ExcuseRecordView.swift        # SCR-09 言い訳記録画面（FR-15）
├── ViewModels/
│   ├── AuthViewModel.swift               # FR-01ログイン状態管理・初回ログイン判定
│   ├── HomeViewModel.swift               # FR-04一覧取得・FR-14ストリーク計算
│   ├── ScheduleFormViewModel.swift       # FR-03登録・FR-04編集・FR-12自然言語解析呼び出し・FR-18誓いカード生成呼び出し・バリデーション
│   ├── CalendarViewModel.swift           # FR-05月表示・日表示の切り替えロジック
│   ├── ReviewViewModel.swift             # FR-10実施率集計・FR-16言い訳フィードバック・FR-17週次レポート生成ロジック
│   ├── CategoryViewModel.swift           # FR-11カテゴリCRUD
│   └── ExcuseViewModel.swift             # FR-15未記録分の抽出・記録ロジック
├── Services/
│   ├── FirebaseAuthService.swift         # Sign in with Apple → Firebase Authサインインのシングルトン（FR-01）
│   ├── FirestoreService.swift            # schedules/categories/records/scheduleExceptionsのCRUD共通処理
│   ├── NotificationService.swift         # FR-19共通ルール#7 通知再スケジューリング処理（FR-06/FR-07/FR-08）
│   ├── LiveActivityService.swift         # FR-13 Live Activity開始・終了処理
│   ├── GeminiClient.swift                # FirebaseAIの初期化・GenerativeModelのシングルトン管理（構造化出力スキーマの共通設定）
│   ├── ScheduleParserService.swift       # FR-12 自然言語テキスト→スケジュール構造化データの解析
│   ├── AIFeedbackService.swift           # FR-16言い訳フィードバック・FR-17週次弱点分析レポートの生成
│   └── PledgeService.swift               # FR-18 誓いの言葉（pledge）の生成
├── Extensions/
│   └── Date+TimeManager.swift            # 曜日判定・時刻計算等の共通拡張（`repeatDays`判定等で使用）
├── Resources/
│   └── GoogleService-Info.plist          # Firebase設定ファイル（Gitにコミットしない。.gitignoreに追加）
├── TimeManager.entitlements               # Sign in with Apple・Time Sensitive通知・Live Activityのエンティトルメント
├── TimeManagerWidget/                     # Widget Extensionターゲット（Live Activity UI、FR-13）
│   ├── TimeManagerWidgetBundle.swift     # WidgetBundle定義（Live Activityを含める）
│   ├── TimeManagerLiveActivity.swift     # Live ActivityのUI・ActivityAttributes定義
│   └── Info.plist
├── firestore.rules                        # Firestoreセキュリティルール（NF-02。Firebase CLIでデプロイ）
├── .gitignore
└── README.md
```

### 各ファイルの責務

| ファイル | 責務 |
|---|---|
| `TimeManagerApp.swift` | アプリ起動時に`FirebaseApp.configure()`を呼び出し、`UNUserNotificationCenter`の通知許可リクエストとフォアグラウンド復帰時のFR-19通知再スケジューリング処理をトリガーする |
| `Services/FirebaseAuthService.swift` | Sign in with AppleとFirebase Authenticationの連携をシングルトンで管理する。ViewModelから認証状態を監視できるようにする |
| `Services/FirestoreService.swift` | Firestoreへの読み書きを1箇所に集約する。View・ViewModelがFirestore SDKを直接呼ばないようにし、オフラインキャッシュ・エラーハンドリング（FR-19共通ルール#3）を一元化する |
| `Services/NotificationService.swift` | FR-19共通ルール#7の「7日先までの個別通知スケジューリング」ロジックを実装する（iOSのローカル通知保留上限64件のため60日から短縮。2026-07-22）。`scheduleExceptions`の反映もここで行う |
| `Services/LiveActivityService.swift` | `ActivityKit`の`Activity`ライフサイクル（開始・更新・終了）を管理する。`isProtectedTime`スケジュールの開始・終了タイミングで呼び出される |
| `Services/GeminiClient.swift` | `FirebaseAI`（Firebase AI Logic）の`GenerativeModel`をシングルトンで初期化する。Gemini APIキーはアプリ内に持たず、Firebase AI Logicのプロキシ経由でリクエストする。他のGemini関連Serviceはすべてこのクライアントを利用する |
| `Services/ScheduleParserService.swift` | FR-12用。`GeminiClient`に自然言語テキストを渡し、JSON Schemaで指定した構造化出力（title/startTime/endTime/repeatType/repeatDays/categoryName）を受け取る。失敗時は呼び出し元にエラーを返しフォールバックを促す |
| `Services/AIFeedbackService.swift` | FR-16（言い訳コメント）・FR-17（週次弱点分析）用。`FirestoreService`から取得した`records`データを整形してプロンプトを組み立て、`GeminiClient`経由で構造化出力を取得する |
| `Services/PledgeService.swift` | FR-18用。`motivationText`を`GeminiClient`に渡し20文字程度の`pledge`を生成する。失敗時は`motivationText`をそのまま返すフォールバックを行う |
| `TimeManagerWidget/TimeManagerLiveActivity.swift` | Live Activityのロック画面・Dynamic Island UIを定義する。メインアプリと`ActivityAttributes`の型を共有する。`pledge`（FR-18）の表示にも対応する |
| `Models/*.swift` | 各Firestoreコレクションのドキュメント構造をCodableで表現する。`FirebaseFirestore`のCodableサポート（`FirebaseFirestoreSwift`は10.17.0以降`FirebaseFirestore`に統合済み）を利用してデコードする |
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
| `firestore.rules` | Firebase CLI（`firebase deploy --only firestore:rules`）でデプロイ | NF-02のFirestoreセキュリティルール |
| App Check（App Attestプロバイダ） | Xcode → Signing & Capabilities は不要（コード側で`AppCheck.setAppCheckProviderFactory()`を設定）。実機ではApp Attest、シミュレータ・開発中はDebug Providerを使用 | Gemini API（FR-12/FR-16/FR-17/FR-18）へのリクエストを保護する（NF-06） |
| Gemini API（Firebase AI Logic）の有効化 | Firebase Console → 構築 → AI Logic から有効化 | Firebase無料枠でのGemini API利用を開始する（NF-06：Phase 1は無料枠を使用） |

### 4.2 Firebaseパッケージ（Swift Package Manager）

```
リポジトリURL：https://github.com/firebase/firebase-ios-sdk
Dependency Rule：Exact Version、11.9.0固定
追加するプロダクト（現時点）：
- FirebaseCore（`FirebaseApp.configure()`をアプリ起動時（`TimeManagerApp.init()`）に呼び出すために必要）
- FirebaseAuth
- FirebaseFirestore（Codableサポートを含む。FirebaseFirestoreSwiftは統合済みのため追加不要）
```

> ⚠️ **バージョンは`11.9.0`に完全固定する（範囲指定ではなくExact Version）。** 理由は2つあり、いずれも実ビルドで確認済み：
> 1. firebase-ios-sdk 12.0.0以降は`swift-tools-version:6.0`以降を要求し、このプロジェクトの開発環境（Xcode 15.2／macOS 13.7.8）のSwift 5.9ツールチェーンでは解決できない（Xcode 16以降が必要だがmacOS 14.5以降必須のため今は導入不可）。
> 2. **`FirebaseFirestore`は常に`FirebaseSharedSwift`（third_party/FirebaseDataEncoder.swift）に依存しており**、11.10.0以降は同ファイルがSwift 5.10限定構文`nonisolated(unsafe)`を使用するためXcode 15.2ではビルド不可。11.9.0以前は同構文を含まないため唯一ビルドできる。したがって「Up to Next Major Version」等の範囲指定では常に最新の11.x（＝ビルド不可なバージョン）が解決されてしまうため、Exact Versionでの固定が必須。
>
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
| Firebase Authentication の Sign in with Apple 有効化 | Firebase Console → Authentication → Sign-in method → Apple を有効化 |
| Firestoreセキュリティルール | Firebase Console → Firestore Database → ルール（`firestore.rules`の内容をデプロイ） |
| Gemini API（Firebase AI Logic）有効化 | Firebase Console → 構築 → AI Logic → 「使ってみる」から有効化（無料枠のGemini Developer APIを選択） |
| App Check（App Attest）登録 | Firebase Console → Build → App Check → アプリを登録 → プロバイダにApp Attestを選択 |

> ⚠️ `GoogleService-Info.plist` はSign in with AppleがFirebase Authentication側でも有効化されて初めて正しく動作する。Firebase Console側の設定を忘れずに行うこと。
> ⚠️ Gemini APIは無料枠を使用するため、送信内容（自然言語入力・言い訳理由等）がGoogleの製品改善に利用され得る点をユーザーに開示する必要がある（NF-06、FR-16 Step 6の初回説明ダイアログで対応）。
