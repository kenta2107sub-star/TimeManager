# セットアップガイド

> **プロジェクト名**：TimeManager
> **対象フェーズ**：Phase 1（MVP）のみ
> **このドキュメントの用途**：開発着手前の環境構築・各種サービスの設定手順をまとめたガイド。初回セットアップ時に上から順に実施する。
> **関連ドキュメント**：
> - `TimeManager_requirements.md`（機能要件・非機能要件）
> - `TimeManager_architecture.md`（技術スタック・システム構成・ディレクトリ構成・環境変数）
> - `TimeManager_basic_design.md`（画面仕様・モック実装指示 ※セットアップ完了後に作成）

---

## ⚠️ 開発着手前チェックリスト

### 🍎 A. Apple Developer Program・証明書関連

| # | 確認項目 | 完了 |
|---|---|---|
| A-1 | Apple Developer Programに登録済み（年間$99、個人開発者アカウント） | [ ] |
| A-2 | Bundle Identifierを決定済み（例：`com.hoshikenta.timemanager`） | [ ] |
| A-3 | Apple Developer Portal → Identifiers でApp IDを作成済み | [ ] |
| A-4 | 作成したApp IDで Sign In with Apple・Time Sensitive Notifications の2つのCapabilityを有効化済み（Live ActivitiesはApp ID Capability自体が存在しないため対象外。詳細は下記1.手順3参照） | [ ] |

> ⚠️ **A-1が未完了だとSign in with Apple・Time Sensitive通知・Live Activityのいずれも実機で動作しない。** シミュレータでも一部機能（Live Activity等）はApple IDの実機テストが前提になるため、早期に登録すること。

### 🔧 B. Firebaseプロジェクトの設定完了

| # | 確認項目 | 取得場所 | 環境変数・設定値 | 完了 |
|---|---|---|---|---|
| B-1 | Firebaseプロジェクトを作成済み | Firebase Console | - | [ ] |
| B-2 | iOSアプリを追加し `GoogleService-Info.plist` をダウンロード済み | Firebase Console → プロジェクト設定 → 全般 | `GoogleService-Info.plist` | [ ] |
| B-3 | Authentication → Sign-in method → Apple を有効化済み | Firebase Console → Authentication | - | [ ] |
| B-4 | Firestore Databaseを作成済み（本番モードで開始） | Firebase Console → Firestore Database | - | [ ] |
| B-5 | 🚧保留中：AI Logic（Gemini Developer API・無料枠）を有効化済み（FR-12/16/17/18再開時に対応。理由はarchitecture.md 4.2参照） | Firebase Console → 構築 → AI Logic | - | [-] |
| B-6 | 🚧保留中：App Checkにアプリを登録済み（プロバイダ：App Attest）（同上） | Firebase Console → Build → App Check | - | [-] |

> ⚠️ **B-2の`GoogleService-Info.plist`のBundle IDは、A-2で決定したBundle Identifierと完全に一致させること。** 不一致だとFirebase Authentication・Firestoreへの接続が失敗する。

### 🖥️ C. Xcodeプロジェクトの設定完了

| # | 確認項目 | 完了 |
|---|---|---|
| C-1 | Xcodeで新規プロジェクトを作成済み（iOS App・SwiftUI・Minimum Deployments: iOS 16.1） | [ ] |
| C-2 | Widget Extensionターゲットを追加済み（「Include Live Activity」にチェック） | [ ] |
| C-3 | Swift Package Managerで `firebase-ios-sdk`（Dependency Rule: Exact Version、`11.9.0`固定）を追加し、`FirebaseCore`・`FirebaseAuth`・`FirebaseFirestore` を選択済み（`FirebaseAI`・`FirebaseAppCheck`はFR-12/16/17/18再開時まで保留） | [ ] |
| C-4 | `GoogleService-Info.plist` をXcodeプロジェクトの`Resources/`に追加済み（Copy items if neededあり） | [ ] |
| C-5 | Signing & Capabilities で Sign in with Apple・Time Sensitive Notifications の2つを追加済み。加えてInfo.plistに `NSSupportsLiveActivities = YES` を追加済み（Live Activitiesは「+ Capability」の対象ではない） | [ ] |
| C-6 | `.gitignore` に `GoogleService-Info.plist` を追加済み | [ ] |

> ⚠️ **C-6を怠ると、Firebase接続情報を含む`GoogleService-Info.plist`がGitリポジトリに含まれてしまう。** 既にコミット済みの場合は `git rm --cached GoogleService-Info.plist` で追跡を外すこと。

### 🛠️ D. ローカル開発環境の準備

| # | 確認項目 | 完了 |
|---|---|---|
| D-1 | Xcode最新安定版がインストール済み（`xcodebuild -version` で確認） | [ ] |
| D-2 | Firebase CLIがインストール済み（`firebase --version` で確認） | [ ] |
| D-3 | `firebase login` でログイン済み | [ ] |
| D-4 | `firestore.rules` を `firebase deploy --only firestore:rules` でデプロイ済み | [ ] |
| D-5 | 🚧保留中：App Check Debug ProviderのトークンをFirebase Consoleに登録済み（シミュレータ・実機での開発用） | [-] |
| D-6 | シミュレータまたは実機でビルド・起動できることを確認済み（`⌘+R`） | [ ] |

> ⚠️ **D-5が未完了だと、開発中のGemini API呼び出し（FR-12/FR-16/FR-17/FR-18）がApp Check検証エラーで全て失敗する。** 本番のApp Attestとは別に、開発用のDebug Providerトークンの登録が必要。ただしFR-12/16/17/18自体が保留中のため、再開時まで対応不要。

### ✅ 着手OKの条件

**上記 A〜D のうち🚧保留中（[-]）以外の全項目が完了してから、実装を開始すること。** 🚧保留中の項目（B-5・B-6・D-5、Gemini関連）はFR-12/FR-16/FR-17/FR-18の実装を再開する際に対応する（保留理由：architecture.md 4.2・progress.md 2026-07-21参照）。

---

## 1. Apple Developer Programの設定手順

1. [Apple Developer Program登録ページ](https://developer.apple.com/programs/enroll/) で個人開発者として登録する（年間$99）
2. [Apple Developer Portal](https://developer.apple.com/account) → Certificates, Identifiers & Profiles → Identifiers → 「+」で新規App IDを作成する
   - Bundle ID（Explicit）に `com.hoshikenta.timemanager`（例）を入力する → `Bundle Identifier` を取得する
3. 作成したApp IDの詳細画面でCapabilitiesを以下の2つ有効化する
   - **Sign In with Apple**
   - **Time Sensitive Notifications**
   ⚠️ **Live ActivitiesはApp ID Capability（Developer Portal・Xcode Signing & Capabilitiesいずれも）として存在しない。** ActivityKitを使うWidget Extensionターゲットを追加し、メインアプリのInfo.plistに `NSSupportsLiveActivities = YES` を設定するだけで有効になる（手順3-5参照）。リモートプッシュでLive Activityを更新する場合のみ別途「Push Notifications」Capabilityが必要だが、本プロジェクトはローカル通知のみのためPush Notificationsは不要
4. Apple Developer Portal → Membership → `Team ID` を確認する → `Apple Developer Team ID` を取得する

---

## 2. Firebaseプロジェクトの設定手順

1. [Firebase Console](https://console.firebase.google.com/) で新規プロジェクトを作成する
2. プロジェクト概要画面 → iOSアイコンをクリックしてアプリを追加する
   - Bundle IDに、手順1で作成したものと**同一の値**を入力する
   - 「GoogleService-Info.plistをダウンロード」→ `GoogleService-Info.plist` を取得する
3. 左メニュー → Authentication → Sign-in method → 「Apple」を選択し有効化する
4. 左メニュー → Firestore Database → 「データベースを作成」→ 本番モードで開始する（リージョンは`asia-northeast1`等、任意の近いリージョンを選択）
5. 🚧保留中：左メニュー → 構築 → AI Logic → 「使ってみる」から有効化する。API選択画面で **Gemini Developer API（無料枠）** を選択する（FR-12/16/17/18再開時に対応。理由はarchitecture.md 4.2参照）
   ⚠️ 無料枠では送信内容がGoogleの製品改善に利用され、人間のレビュアーが確認する可能性がある（NF-06）。プライバシーを重視する場合は後から有料枠に切り替え可能
6. 🚧保留中：左メニュー → Build → App Check → 「開始する」→ 対象アプリを選択 → プロバイダに **App Attest** を選択して登録する（同上）

---

## 3. Xcodeプロジェクトの設定手順

1. Xcode → File → New → Project → iOS → App を選択する
   - Interface: **SwiftUI**、Minimum Deployments: **iOS 16.1** を指定する
2. File → New → Target → **Widget Extension** を選択する
   - 「Include Live Activity」にチェックを入れる
3. File → Add Package Dependencies で `https://github.com/firebase/firebase-ios-sdk` を追加する
   - Dependency Ruleは「Exact Version」を選択し、`11.9.0` を指定する
   ⚠️ **既定（Up to Next Major Version等の範囲指定）のまま追加すると、最新版（12.x系、`swift-tools-version:6.0`以降）や11.x系の最新版（11.10.0以降）が解決され、Xcode 15.2（Swift 5.9ツールチェーン）ではビルドできない。** `FirebaseFirestore`が常に依存する`FirebaseSharedSwift`が11.10.0以降でSwift 5.10限定構文（`nonisolated(unsafe)`）を使うため、11.9.0への完全固定が必要（Xcode 16以降への移行時に12.x系へ更新すること）
   - `FirebaseCore`・`FirebaseAuth`・`FirebaseFirestore` の3つのプロダクトを選択する
   ⚠️ **`FirebaseAI`・`FirebaseAppCheck`（Gemini関連、FR-12/16/17/18用）は今は追加しない。** `FirebaseAI`は`FirebaseSharedSwift`（Swift 5.10限定構文`nonisolated(unsafe)`を含む）に依存しており、Xcode 15.2では実際にビルドが失敗することを確認済み。またユーザーが保有するGemini APIの課金アカウントはGoogle AI Studio発行のものであり、このMacでビルド可能な旧SDK（Vertex AI専用）では利用できないことも確認済み。環境（macOS/Xcode、またはVertex AI用GCPプロジェクト）が整うまでFR-12/16/17/18ごと保留する（ユーザー承認済み。2026-07-21、詳細はprogress.md参照）
4. 手順2-2でダウンロードした `GoogleService-Info.plist` をプロジェクトの `Resources/` にドラッグ＆ドロップする（「Copy items if needed」にチェック）
5. プロジェクト設定（TimeManagerターゲット） → Signing & Capabilities → 「+ Capability」で以下を追加する
   - Sign in with Apple
   - Time Sensitive Notifications
   ⚠️ Live Activitiesは「+ Capability」の一覧に存在しない。代わりにTimeManagerターゲットのInfo.plistへ `NSSupportsLiveActivities` を`YES`で追加する（本プロジェクトはXcodeGen管理のため、project.ymlの`TimeManager`ターゲット設定に`INFOPLIST_KEY_NSSupportsLiveActivities: YES`を追記し`xcodegen generate`で反映する）
6. `.gitignore` に以下を追加する
   ```
   GoogleService-Info.plist
   ```

---

## 4. ローカル開発・動作確認手順

```bash
# 1. Firebase CLIのインストール（Node.jsが必要）
npm install -g firebase-tools

# 2. Firebaseへログイン
firebase login

# 3. プロジェクトルートでFirebaseを初期化（Firestoreルールのデプロイ用）
firebase init firestore
# → 「Use an existing project」を選択し、手順2で作成したプロジェクトを選ぶ

# 4. Firestoreセキュリティルールをデプロイ
firebase deploy --only firestore:rules

# 5. Xcodeでシミュレータまたは実機を選択してビルド・起動
# ⌘+R
```

⚠️ App Check Debug Providerのトークンは、Xcode実行時のコンソールログに `Firebase App Check debug token: ...` の形式で出力される。このトークンをコピーし、Firebase Console → App Check → 対象アプリの「⋮」メニュー → 「デバッグトークンを管理」から登録すること。未登録のままだとGemini API呼び出し（FR-12/FR-16/FR-17/FR-18）がすべてApp Check検証エラーで失敗する。

### 動作確認チェック

> requirements.mdの全FRに対応するケースを網羅する。

| # | 対応FR | 確認内容 | 期待結果 |
|---|---|---|---|
| 1 | FR-01 | 初回起動でSign in with Appleでログインする | ログイン後、オンボーディング画面（SCR-02）が表示される |
| 2 | FR-01 | Apple認証ダイアログでキャンセルする | エラー表示なくログイン画面（SCR-01）に留まる |
| 3 | FR-01 | 2回目以降にアプリを起動する | ログイン画面を経由せずホーム画面（SCR-03）が表示される |
| 4 | FR-02 | オンボーディングで「あとで登録する」を選択する | スケジュール0件のままホーム画面へ遷移する |
| 5 | FR-03 | 「読書」タイトル・07:00〜07:30・毎日で登録する | 保存後、ホーム画面の一覧に表示される |
| 6 | FR-03 | タイトルを空欄のまま保存する | 「スケジュール名を入力してください」がフィールド下に表示される |
| 7 | FR-04 | 繰り返し予定を「この回のみ」削除する | 当日は一覧から消え、翌日以降は通常通り表示される |
| 8 | FR-05 | カレンダー画面で月表示・日表示を切り替える | 予定がある日にドットが表示され、日表示でリストが確認できる |
| 9 | FR-06 | スケジュール開始時刻になるまで待つ（集中モードON状態） | 集中モード中でも「{title}の時間です」という通知が届く |
| 10 | FR-07 | 「守るべき時刻」＋事前通知30分前を設定して待つ | 開始30分前に「まもなく{title}の時間です」という通知が届く |
| 11 | FR-08 | フォローアップ通知を2回・5分間隔で設定し、未完了のまま放置する | 5分後・10分後の2回、未完了通知が届く。完了操作をすると以降の通知は届かない |
| 12 | FR-09 | 過去の日付の実施記録を「完了」に変更する | 変更が保存され、振り返り画面の集計に反映される |
| 13 | FR-10 | 振り返り画面で週次・月次を切り替える | 実施率が全体・カテゴリ別・スケジュール別で表示される |
| 14 | FR-11 | カテゴリ「勉強」（色指定）を追加し、使用中のカテゴリを削除しようとする | 追加は成功し一覧に表示される。使用中カテゴリの削除は「このカテゴリは使用中のため削除できません」と表示されブロックされる |
| 15 | FR-12 | 自然言語入力欄に「毎日23時に寝る」と入力しAI解析する | タイトル「就寝」・開始時刻23:00・繰り返し「毎日」がフォームに自動入力される |
| 16 | FR-12 | 機内モードでAI解析を実行する | 「AI解析に失敗しました。手動で入力してください」と表示され、手動フォーム入力にフォールバックする |
| 17 | FR-13 | 「守るべき時刻」スケジュールの実行中にロック画面を確認する | 「{title} 残りN分」がLive Activityとしてロック画面に表示され、終了時刻で自動的に消える |
| 18 | FR-14 | 全スケジュールを3日連続で完了する | ホーム画面のストリーク表示が「🔥3日連続達成中」になる |
| 19 | FR-14 | いずれか1件を未完了のまま日をまたぐ | ストリークが1にリセットされる |
| 20 | FR-15 | フォローアップ通知を全回送信後も未完了のまま翌日を迎える | 翌日のアプリ起動時に言い訳記録画面（SCR-09）が表示される |
| 21 | FR-16 | 言い訳記録が複数ある状態で振り返り画面を開く | AIによるコメントが振り返り画面上部に表示される |
| 22 | FR-17 | 4週間分のデータが揃った状態で週次レポートを見る | 最も苦手な曜日・カテゴリと分析文・対策案が表示される |
| 23 | FR-17 | 登録から2週間未満の状態で週次レポートを見る | 「分析には十分なデータがまだありません」と表示される |
| 24 | FR-18 | スケジュール登録時に「三日坊主を克服したいから」と入力する | 短い誓いの言葉が生成され、Live Activityに残り時間とあわせて表示される |
| 25 | NF-04 | 機内モードでスケジュールを保存する | 「オフラインです。復旧後に同期されます」バナーが表示され、保存操作自体は成功扱いになる。復旧後にFirestoreへ自動同期される |
| 26 | NF-06 | 初めてAI機能（FR-16等）を利用する | 個人データをGemini APIに送信する旨の説明ダイアログが1回表示される |
