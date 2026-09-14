# TimeManager

> 「朝の読書を続けたい」「就寝時刻を守りたい」。自分で決めた生活習慣を、時間管理、カレンダー、通知、アプリ利用制限で守るiOSネイティブアプリ。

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

TimeManagerは、「自分で決めた生活習慣を守れない」という開発者自身の悩みから作ったiOSアプリです。

1日の予定を登録すると、開始前のリマインド、事前通知、未実施時のフォローアップ通知が届きます。ロック画面ではLive Activityで残り時間を確認できます。実施の開始と終了も記録でき、遅れた分だけ翌日のアプリ利用時間をScreen Time APIで制限する「アプリロック」も使えます。

現在はPhase 1（MVP）を実装し、個人利用で試している段階です。Gemini APIを使うAI機能は、開発環境の制約により保留しています。サーバーは置かず、iOSアプリからFirebaseへ直接アクセスする構成です。

---

## 機能

- **タイムスケジュール管理**：時刻、繰り返し（毎日／曜日指定／単発）、カテゴリを指定した予定の登録・編集・削除
- **カレンダー表示**：月表示と日表示を切り替えられるカレンダーと、予定フィルター
- **3段階の通知**：開始時刻のリマインド、「守るべき時刻」の事前通知（分前を複数指定可）、未実施時のフォローアップ通知
- **実施記録（開始・終了の2段階）**：スタート/ストップで実際の開始・終了時刻を記録し、予定との差を自動で計算
- **Live Activity常時表示**：ロック画面とDynamic Islandに残り時間を表示し、その場でスタート/ストップも可能
- **ホーム画面ウィジェット**：当日の予定を表示。iOS 17以降では、ウィジェットからの記録操作にも対応
- **振り返りダッシュボード**：完了率、オンタイム率、連続達成日数（ストリーク）、未実施回数、カテゴリ別・予定別のワーストランキング、平均遅れ時間、未達成理由（言い訳）の傾向を確認
- **未達成時の言い訳記録**：フォローアップ通知をすべて送っても未実施だった予定の理由を記録
- **アプリロック（Screen Time連携）**：最大10件の「枠」ごとに対象アプリと1日の利用許容時間を設定。しきい値に達すると、対象アプリを自動でシールド（利用ブロック）する。「時間制限−遅れ時間」モードでは、前日の遅れ分だけ当日の許容時間を減らす
- **時間帯指定ロック（Screen Time連携）**：指定曜日と開始・終了時刻で最大10件の枠を設定する。利用上限ロックとはOR条件で動作し、日跨ぎと同じ対象の複数枠を許可する
- **カテゴリ管理**：スケジュールに紐づけるカテゴリを色付きで管理
- **Sign in with Apple**：パスワードレスのログインと初回オンボーディング

> 時間帯指定ロックは製品コードまで実装済みです。HKで開始・終了、即時追加、編集・削除の翌日反映、アプリ終了中、日跨ぎ、重複Store、権限取消後の復旧を確認しました。HK上のXCTestは全124件・失敗0件で完走しています。ただし、Xcode 15.2とiOS 26.6の組み合わせは公式対応外のため、検証結果は`LIMITED`です。

Gemini APIの利用に必要な開発環境が整っていないため、次の機能は保留しています。詳細は[よくある問題](#よくある問題)を参照してください。

- 自然言語でのスケジュール登録
- 言い訳へのAIフィードバック
- 週次弱点分析レポート
- 自分への誓いカード生成

---

## 技術スタック

| カテゴリ | 採用技術 |
|---|---|
| プラットフォーム | iOSネイティブアプリ（サーバーなし。最小対応OSはiOS 16.2以上） |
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

技術選定の理由は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) にまとめています。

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

1. **Apple Developer Portal**：Bundle IDを使ってApp IDを作成します。Sign In with AppleとTime Sensitive NotificationsのCapabilityを有効にしてください。
2. **Firebase Console**：iOSアプリを追加し、`GoogleService-Info.plist`を取得します。Authentication（Appleプロバイダ）とFirestore Databaseも有効にします。
3. **Xcode Signing & Capabilities**：Sign in with Apple、Time Sensitive Notifications、App Groups、Family Controls（アプリ利用制限機能用）を各ターゲットに追加します。

> ⚠️ アプリ利用制限（Screen Time連携）とLive Activityは、シミュレータでは確認できません。実機でビルドしてください。

> 詳細な手順・確認チェックリストは [`design/TimeManager_setup.md`](design/TimeManager_setup.md) を参照してください。

---

## 使い方

### スケジュールを登録する

ホーム画面右上の「＋」からタイトル、時刻、繰り返し、カテゴリを指定して保存します。「守るべき時刻」にすると、Live Activity、事前通知、アプリロックの対象になります。

### 実施を記録する

予定の時刻になったら「スタート」をタップします。実際の開始時刻が記録され、経過時間のカウントが始まります。終わったら「ストップ」で終了時刻を記録します。予定より遅れた場合は、遅れ時間を自動で計算します。

### 振り返りを見る

「振り返り」タブで、完了率、連続達成日数、ワーストランキング、平均遅れ時間の推移を確認できます。

### アプリの利用を制限する

「アプリロック」タブで権限を許可し、対象アプリと1日の許容時間を設定した「枠」を追加します。しきい値に達すると、そのアプリは自動で使えなくなります。前日の予定を守れなかった分だけ、翌日の許容時間を減らすモードも選べます。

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

各ファイルの役割は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) の「ディレクトリ構成」節にまとめています。

---

## 設定ファイル・Xcodeプロジェクト設定

このプロジェクトはWebアプリではないため、`.env`は使いません。機密情報と権限は、以下の設定ファイルとXcode Capabilityで管理します。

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

> Firebase iOS SDKは`11.9.0`に固定しています。範囲指定は使えません。理由は[よくある問題](#よくある問題)を参照してください。

設定項目の一覧は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) の「環境変数・Xcodeプロジェクト設定」節を参照してください。手順は [`design/TimeManager_setup.md`](design/TimeManager_setup.md) にあります。

---

## よくある問題

**Firebase SDKのビルドが失敗する**

原因：`firebase-ios-sdk`を範囲指定（Up to Next Major Version等）で追加すると、Swift 5.10限定構文を使う11.10.0以降や、swift-tools-version 6.0を要求する12.x系が選ばれます。Xcode 15.2（Swift 5.9）ではビルドできません。
対処：Swift Package Managerで追加する際は、Dependency Ruleを「Exact Version」にして`11.9.0`を指定してください。

**Gemini API関連の機能が動かない・実装されていない**

原因：固定している11.9.0には`FirebaseAI`パッケージがありません。また、利用中のGemini APIアカウント（Google AI Studio発行）と、ビルド可能な旧SDK（Vertex AI専用）の対象が一致していません。このため、自然言語登録、AIフィードバック、週次レポート、誓いカードは保留しています。
対処：macOSとXcodeを更新するか、Vertex AI用のGCPプロジェクトを用意してから再開します。

**アプリ利用制限（アプリロック）機能がシミュレータで動かない**

原因：`FamilyActivityPicker`と`DeviceActivityReport`は、シミュレータでは実データを扱えません。
対処：実機でビルドして確認してください。

**しきい値に達してもアプリがロックされない**

原因：`DeviceActivityEvent`のしきい値発火（`eventDidReachThreshold`）には、Apple側で報告されている信頼性の問題があります。
対処：アプリでは、監視を再登録する前に必ず一度停止するなどの対策を入れています。ただし、Apple非公開の内部実装に起因するため、完全に解消できる保証はありません。
