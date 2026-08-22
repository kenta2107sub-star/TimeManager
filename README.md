# TimeManager

> 「朝の読書を続けたい」「就寝時刻を守りたい」——自分で決めた生活習慣を、時間管理×カレンダー×通知×アプリ利用制限で守るためのiOSネイティブアプリ。

---

## 目次

- [概要](#概要)
- [機能](#機能)
- [技術スタック](#技術スタック)
- [セットアップ](#セットアップ)
- [使い方](#使い方)
- [ディレクトリ構成](#ディレクトリ構成)
- [設定ファイル・Xcodeプロジェクト設定](#設定ファイルxcodeプロジェクト設定)
- [よくある問題](#よくある問題)

---

## 概要

TimeManagerは、開発者本人が抱える「自分で決めた生活習慣を守れない」という課題を解決するために作られた個人開発のiOSアプリです。

1日のタイムスケジュールを登録すると、開始前のリマインド・事前通知・未実施時のフォローアップ通知が届き、ロック画面には常時Live Activityで残り時間が表示されます。実施記録は開始・終了の2段階で記録し、遅れた分だけ翌日のアプリ利用時間をScreen Time APIで自動的に制限する「アプリロック」機能も備えています。

**現在の開発状況**：Phase 1（MVP）実装済み・個人利用フェーズです。Gemini APIを使うAI機能（自然言語でのスケジュール登録・言い訳へのAIフィードバック・週次弱点分析レポート・自分への誓いカード生成）は、開発環境の制約（後述）により一時保留中です。サーバーは持たず、iOSアプリからFirebaseへ直接アクセスするクライアント完結型構成です。

---

## 機能

- **タイムスケジュール管理**：時刻・繰り返し（毎日／曜日指定／単発）・カテゴリを指定してスケジュールを登録・編集・削除する
- **カレンダー表示**：月表示・日表示の切り替え、予定フィルターに対応
- **3段階の通知**：開始時刻のリマインド・「守るべき時刻」の事前通知（分前を複数指定可）・未実施時のフォローアップ通知
- **実施記録（開始・終了の2段階）**：スタート/ストップで実際の開始・終了時刻を記録し、予定との遅れを自動算出する
- **Live Activity常時表示**：ロック画面・Dynamic Islandに残り時間をリアルタイム表示し、その場でスタート/ストップも可能
- **ホーム画面ウィジェット**：当日の予定一覧をホーム画面に表示（iOS 17以降はウィジェットからの記録操作にも対応）
- **振り返りダッシュボード**：完了率／オンタイム率、連続達成日数（ストリーク）、未実施回数、カテゴリ別・予定別のワーストランキング、平均遅れ時間の推移、未達成理由（言い訳）の傾向を集計表示する
- **未達成時の言い訳記録**：フォローアップ通知を全回送信しても未実施だった予定について、理由を記録する
- **アプリロック（Screen Time連携）**：最大10件の独立した「枠」ごとに対象アプリ・1日の利用許容時間を設定し、しきい値に達すると自動でシールド（利用ブロック）をかける。「時間制限−遅れ時間」モードでは、前日の予定の遅れ分だけ当日の許容時間を自動的に減らす
- **カテゴリ管理**：スケジュールに紐づけるカテゴリを色付きで管理する
- **Sign in with Apple**：パスワードレスでのログイン・初回オンボーディング

以下は現在保留中です（Gemini API利用に必要な開発環境が未整備のため。詳細は[よくある問題](#よくある問題)参照）。

- 自然言語でのスケジュール登録
- 言い訳へのAIフィードバック
- 週次弱点分析レポート
- 自分への誓いカード生成

---

## 技術スタック

| カテゴリ | 採用技術 |
|---|---|
| プラットフォーム | iOSネイティブアプリ（サーバーなし。最小対応OS：iOS 16.2以上） |
| UIフレームワーク | SwiftUI |
| アーキテクチャ | MVVM |
| 言語 | Swift |
| 認証 | Sign in with Apple（`AuthenticationServices`）→ Firebase Authentication |
| BaaS / DB | Firebase（Cloud Firestore + Authentication） |
| 依存関係管理 | Swift Package Manager |
| ローカル通知 | `UserNotifications`（`UNUserNotificationCenter`） |
| ロック画面常時表示 | `ActivityKit` + `WidgetKit`（Widget Extension） |
| アプリ利用制限 | `FamilyControls` / `ManagedSettings` / `DeviceActivity`（`DeviceActivityMonitor`・`DeviceActivityReport`の2拡張ターゲット） |
| AI連携（保留中） | Gemini API（Firebase AI Logic経由） |
| プロジェクト管理 | XcodeGen（`project.yml`からXcodeプロジェクトを生成） |

技術選定の理由は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) を参照してください。

---

## セットアップ

### 前提条件

- Xcode最新安定版（`xcodebuild -version`で確認）
- Apple Developer Program登録済みの個人開発者アカウント（年間$99）
- Firebaseプロジェクト（無料のSparkプランで十分）
- Firebase CLI（`firebase --version`で確認。未導入なら`npm install -g firebase-tools`）
- XcodeGen（`brew install xcodegen`）

### インストール

```bash
# 1. リポジトリのクローン
git clone <このリポジトリのURL>
cd TimeManager-worktree

# 2. XcodeGenでXcodeプロジェクトを生成
xcodegen generate

# 3. Firebase Consoleでプロジェクトを作成し、GoogleService-Info.plistを
#    TimeManager/Resources/ に配置する（詳細は下記「外部サービスの設定」参照）

# 4. Firebase CLIでログインし、Firestoreセキュリティルールをデプロイ
firebase login
firebase deploy --only firestore:rules

# 5. Xcodeでプロジェクトを開き、シミュレータまたは実機を選択してビルド・起動
open TimeManager.xcodeproj
# ⌘+R
```

### 外部サービスの設定

1. **Apple Developer Portal**：Bundle IDでApp IDを作成し、Sign In with Apple・Time Sensitive Notificationsの2つのCapabilityを有効化する
2. **Firebase Console**：iOSアプリを追加して`GoogleService-Info.plist`を取得し、Authentication（Appleプロバイダ）とFirestore Databaseを有効化する
3. **Xcode Signing & Capabilities**：Sign in with Apple・Time Sensitive Notifications・App Groups・Family Controls（アプリ利用制限機能用）を、対象ターゲットごとに追加する

> ⚠️ アプリ利用制限（Screen Time連携）・Live Activityの動作確認は**シミュレータでは行えません**。実機ビルドが必須です。

> 詳細な手順・確認チェックリストは [`design/TimeManager_setup.md`](design/TimeManager_setup.md) を参照してください。

---

## 使い方

### スケジュールを登録する

ホーム画面右上の「＋」からタイトル・時刻・繰り返し・カテゴリを指定して保存する。「守るべき時刻」に指定すると、Live Activity・事前通知・アプリロックの対象になる。

### 実施を記録する

予定の時刻になったら「スタート」をタップすると実際の開始時刻が記録され、経過時間のカウントアップが始まる。終わったら「ストップ」で終了時刻を記録する。予定より遅れた場合は自動で遅れ時間が算出される。

### 振り返りを見る

「振り返り」タブで、完了率・連続達成日数・ワーストランキング・平均遅れ時間の推移などを確認できる。

### アプリの利用を制限する

「アプリロック」タブで権限をリクエストし、対象アプリと1日の許容時間を設定した「枠」を追加する。しきい値に達すると自動的にそのアプリが使えなくなる。前日の予定を守れなかった分だけ、翌日の許容時間を自動的に減らすモードも選べる。

---

## ディレクトリ構成

```
TimeManager-worktree/
├── project.yml                      # XcodeGenの設定（ターゲット・依存関係・署名設定）
├── TimeManager.xcodeproj/           # project.ymlから自動生成（Gitにコミットする）
├── TimeManager/                     # メインアプリターゲット
│   ├── Models/                      # Firestoreドキュメントに対応するCodableモデル
│   ├── Views/                       # SwiftUI画面（Login/Onboarding/Home/Schedule/Calendar/
│   │                                 #   Category/Excuse/Garden〔振り返り〕/AppLock/Components）
│   ├── ViewModels/                  # 画面ごとのビジネスロジック（MVVM）
│   ├── Services/                    # Firebase・通知・Live Activity・Screen Time等の外部連携層
│   ├── Extensions/                  # 共通拡張（日付計算・カラー・デザインシステム）
│   └── Resources/                   # デザイントークン・GoogleService-Info.plist（Git管理外）
├── TimeManagerWidget/                # Widget Extension（Live Activity・ホーム画面ウィジェット）
├── TimeManagerScreenTimeMonitor/     # DeviceActivityMonitor拡張（アプリ利用制限のしきい値監視）
├── TimeManagerActivityReport/        # DeviceActivityReport拡張（残り利用時間のライブ表示）
├── TimeManagerTests/                 # XCTestユニットテスト
├── design/                           # 設計書一式（requirements/architecture/setup/business/
│                                     #   basic_design/detailed_design）
└── firestore.rules                   # Firestoreセキュリティルール
```

各ファイルの詳細な責務は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) の「ディレクトリ構成」節を参照してください。

---

## 設定ファイル・Xcodeプロジェクト設定

このプロジェクトはWebアプリではないため`.env`は使いません。代わりに以下の設定ファイル・Xcode Capabilityで機密情報・権限を管理します。

| 項目 | 必須 | 内容 | 取得場所 |
|---|---|---|---|
| `GoogleService-Info.plist` | ✅ | Firebase接続情報。`TimeManager/Resources/`に配置し**Gitにコミットしない** | Firebase Console → プロジェクト設定 → 全般 |
| Bundle Identifier | ✅ | Apple Developer Portal・Firebase Console双方でアプリを一意に識別 | Xcodeプロジェクト設定 |
| Sign in with Apple Capability | ✅ | ログイン機能に必須 | Xcode → Signing & Capabilities |
| Time Sensitive Notifications | ✅ | リマインド・フォローアップ通知に必須 | Xcode → Signing & Capabilities |
| Live Activities対応 | ✅ | Info.plistの`NSSupportsLiveActivities = YES`（project.ymlで管理） | project.ymlの`TimeManager`ターゲット設定 |
| App Groups | ✅ | ウィジェット・Screen Time拡張とのデータ共有（`group.com.hoshikenta.timemanager`） | Xcode → Signing & Capabilities |
| Family Controls | ✅ | アプリ利用制限機能に必須（Development扱いなら申請不要） | Xcode → Signing & Capabilities |
| `firestore.rules` | ✅ | Firestoreセキュリティルール | `firebase deploy --only firestore:rules`でデプロイ |

> Firebase iOS SDKは`11.9.0`に固定しています（範囲指定不可）。理由は[よくある問題](#よくある問題)を参照してください。

設定項目の全体像は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) の「環境変数・Xcodeプロジェクト設定」節、チェックリスト形式の手順は [`design/TimeManager_setup.md`](design/TimeManager_setup.md) を参照してください。

---

## よくある問題

**Firebase SDKのビルドが失敗する**

原因：`firebase-ios-sdk`を範囲指定（Up to Next Major Version等）で追加すると、Swift 5.10限定構文を使う11.10.0以降やswift-tools-version 6.0を要求する12.x系が解決され、Xcode 15.2（Swift 5.9）ではビルドできません。
対処：Swift Package Managerの追加時にDependency Ruleを「Exact Version」・`11.9.0`に指定してください。

**Gemini API関連の機能が動かない・実装されていない**

原因：`FirebaseAI`パッケージが固定バージョン（11.9.0）に存在せず、かつ利用中のGemini APIアカウント種別（Google AI Studio発行）とビルド可能な旧SDK（Vertex AI専用）が一致しないため、AI機能（自然言語登録・AIフィードバック・週次レポート・誓いカード）は一時保留中です。
対処：macOS/Xcodeのアップデート、またはVertex AI用GCPプロジェクトのセットアップが完了してから再開する予定です。

**アプリ利用制限（アプリロック）機能がシミュレータで動かない**

原因：`FamilyActivityPicker`・`DeviceActivityReport`はいずれもシミュレータ上では実データを扱えません。
対処：実機ビルドで確認してください。

**しきい値に達してもアプリがロックされない**

原因：`DeviceActivityEvent`のしきい値発火（`eventDidReachThreshold`）は、Apple側で報告されている既知の信頼性の問題があります。
対処：アプリ側では監視の再登録前に必ず一度停止する等の対策を行っていますが、Apple非公開の内部実装に起因するため完全に解消される保証はありません。
