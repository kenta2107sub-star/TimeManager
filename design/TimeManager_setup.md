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
| A-1 | Apple Developer Programに登録済み（年間$99、個人開発者アカウント） | [x] |
| A-2 | Bundle Identifierを決定済み（例：`com.hoshikenta.timemanager`） | [x] |
| A-3 | Apple Developer Portal → Identifiers でApp IDを作成済み | [x] |
| A-4 | 作成したApp IDで Sign In with Apple・Time Sensitive Notifications の2つのCapabilityを有効化済み（Live ActivitiesはApp ID Capability自体が存在しないため対象外。詳細は下記1.手順3参照） | [x] |

> ⚠️ **A-1が未完了だとSign in with Apple・Time Sensitive通知・Live Activityのいずれも実機で動作しない。** シミュレータでも一部機能（Live Activity等）はApple IDの実機テストが前提になるため、早期に登録すること。

### 🔧 B. Firebaseプロジェクトの設定完了

| # | 確認項目 | 取得場所 | 環境変数・設定値 | 完了 |
|---|---|---|---|---|
| B-1 | Firebaseプロジェクトを作成済み | Firebase Console | - | [x] |
| B-2 | iOSアプリを追加し `GoogleService-Info.plist` をダウンロード済み | Firebase Console → プロジェクト設定 → 全般 | `GoogleService-Info.plist` | [x] |
| B-3 | Authentication → Sign-in method → Apple を有効化済み | Firebase Console → Authentication | - | [x] |
| B-4 | Firestore Databaseを作成済み（本番モードで開始） | Firebase Console → Firestore Database | - | [x] |
| B-5 | 🚧保留中：AI Logic（Gemini Developer API・無料枠）を有効化済み（FR-12/16/17/18再開時に対応。理由はarchitecture.md 4.2参照） | Firebase Console → 構築 → AI Logic | - | [-] |
| B-6 | 🚧保留中：App Checkにアプリを登録済み（プロバイダ：App Attest）（同上） | Firebase Console → Build → App Check | - | [-] |

> ⚠️ **B-2の`GoogleService-Info.plist`のBundle IDは、A-2で決定したBundle Identifierと完全に一致させること。** 不一致だとFirebase Authentication・Firestoreへの接続が失敗する。

### 🖥️ C. Xcodeプロジェクトの設定完了

| # | 確認項目 | 完了 |
|---|---|---|
| C-1 | Xcodeで新規プロジェクトを作成済み（iOS App・SwiftUI・Minimum Deployments: iOS 16.2。2026-07-30：FR-13の`Activity.update`/`end(dismissalPolicy:)`がiOS 16.2以降限定と判明し16.1から引き上げ） | [x] |
| C-2 | Widget Extensionターゲットを追加済み（「Include Live Activity」にチェック） | [x] |
| C-3 | 4節の手順でFirebase iOS SDK `11.9.0`のソース版と依存を準備し、`project.yml` の `LocalPackages/firebase-ios-sdk` 参照でXcodeプロジェクトを生成する。`FirebaseCore`・`FirebaseAuth`・`FirebaseFirestore` は本体に含める（`FirebaseAI`・`FirebaseAppCheck`はFR-12/16/17/18再開時まで保留） | [ ] |
| C-4 | `GoogleService-Info.plist` をXcodeプロジェクトの`Resources/`に追加済み（Copy items if neededあり） | [x] |
| C-5 | Signing & Capabilities で Sign in with Apple・Time Sensitive Notifications の2つを追加済み。加えてInfo.plistに `NSSupportsLiveActivities = YES` を追加済み（Live Activitiesは「+ Capability」の対象ではない） | [x] |
| C-6 | `.gitignore` に `GoogleService-Info.plist` を追加済み | [x] |
| C-7（2026-07-28追加） | `TimeManagerScreenTimeMonitor` という名前の**DeviceActivity Monitor Extension**ターゲットを追加済み（Xcode → File → New → Target → Device Activity Monitor Extension。本プロジェクトはXcodeGen管理のため、実際にはproject.ymlへのターゲット追加＋`xcodegen generate`で反映する） | [x] |
| C-8（2026-07-28追加） | `TimeManager`・`TimeManagerScreenTimeMonitor`両ターゲットのSigning & Capabilitiesに**Family Controls**（`com.apple.developer.family-controls`）を追加済み（**Development扱いなら申請不要**。Apple Developer Portalでの追加登録は不要）。あわせて`TimeManagerScreenTimeMonitor`のCapabilitiesにApp Groups（`group.com.hoshikenta.timemanager`。既存グループを再利用）も追加済み | [x] |
| C-9（2026-07-29追加） | `TimeManagerActivityReport` という名前の**Device Activity Report Extension**ターゲットを追加済み（Xcode → File → New → Target → Device Activity Report Extension。XcodeGen管理のため実際にはproject.ymlへのターゲット追加＋`xcodegen generate`で反映する。detailed_design.md 7-5参照） | [x] |
| C-10（2026-07-29追加） | `TimeManagerActivityReport`ターゲットのSigning & Capabilitiesに**Family Controls**・**App Groups**（`group.com.hoshikenta.timemanager`）を追加済み | [x] |

> ⚠️ **C-6を怠ると、Firebase接続情報を含む`GoogleService-Info.plist`がGitリポジトリに含まれてしまう。** 既にコミット済みの場合は `git rm --cached GoogleService-Info.plist` で追跡を外すこと。
> ⚠️ **C-7〜C-10はシミュレータでは動作確認できない。** `FamilyActivityPicker`はシミュレータ上ではカテゴリのみ表示され使用状況トラッキングも機能せず、`DeviceActivityReport`も同様に実データを表示できないため、FR-22の動作確認は必ず実機で行うこと（architecture.md NF-07参照）。**App Store等へ配布する場合のみ**、別途「Family Controls (Distribution)」のApple承認申請（4営業日〜数週間）が必要になる。個人利用のみのPhase 1では対象外

### 🛠️ D. ローカル開発環境の準備

| # | 確認項目 | 完了 |
|---|---|---|
| D-1 | Xcode最新安定版がインストール済み（`xcodebuild -version` で確認） | [x] |
| D-2 | Firebase CLIがインストール済み（`firebase --version` で確認） | [x] |
| D-3 | `firebase login` でログイン済み | [x] |
| D-4 | `firestore.rules` を `firebase deploy --only firestore:rules` でデプロイ済み | [x] |
| D-5 | 🚧保留中：App Check Debug ProviderのトークンをFirebase Consoleに登録済み（シミュレータ・実機での開発用） | [-] |
| D-6 | シミュレータまたは実機でビルド・起動できることを確認済み（`⌘+R` の前に4節の依存照合を実行） | [x] |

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
   - Interface: **SwiftUI**、Minimum Deployments: **iOS 16.2**（2026-07-30：16.1から引き上げ）を指定する
2. File → New → Target → **Widget Extension** を選択する
   - 「Include Live Activity」にチェックを入れる
3. Firebase依存は `project.yml` から設定する。4節の手順で `LocalPackages/firebase-ios-sdk` を準備してからXcodeプロジェクトを生成する。
   - `project.yml` の `TimeManager` ターゲットは `FirebaseCore`・`FirebaseAuth`・`FirebaseFirestore` を参照する。バージョンの固定理由は [アーキテクチャ設計書の4.2節](TimeManager_architecture.md#42-firebaseパッケージswift-package-manager) を参照。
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
7.（2026-07-28追加）File → New → Target → **Device Activity Monitor Extension** を選択し、名前を`TimeManagerScreenTimeMonitor`にする（本プロジェクトはXcodeGen管理のため、実際にはproject.ymlにターゲット定義を追加し`xcodegen generate`で反映する。詳細はarchitecture.md Section 3参照）
8.（2026-07-28追加）`TimeManager`・`TimeManagerScreenTimeMonitor`両方のターゲットのSigning & Capabilities → 「+ Capability」で **Family Controls** を追加する
   ⚠️ **Apple Developer Portalでの追加登録は不要（Development扱いは申請なしで即動作する）。** ただしiOS Simulatorでは動作確認できないため、実機ビルドで確認すること
9.（2026-07-28追加）`TimeManagerScreenTimeMonitor`ターゲットのSigning & CapabilitiesにApp Groups（`group.com.hoshikenta.timemanager`）を追加する（TimeManager・TimeManagerWidgetと同じグループを再利用。Apple Developer Portalへの追加登録は不要）
10.（2026-07-29追加）File → New → Target → **Device Activity Report Extension** を選択し、名前を`TimeManagerActivityReport`にする（XcodeGen管理のため実際にはproject.ymlにターゲット定義を追加し`xcodegen generate`で反映する。詳細はdetailed_design.md 7-5参照）
11.（2026-07-29追加）`TimeManagerActivityReport`ターゲットのSigning & Capabilitiesに**Family Controls**・**App Groups**（`group.com.hoshikenta.timemanager`）を追加する

---

## 4. ローカル開発・動作確認手順

初回はプロジェクトルートで次の順に実行する。依存の準備にはPython 3.9以降と、固定した公開アーカイブを取得するための `codeload.github.com` へのHTTPS接続が必要。

```sh
python3 Tools/prepare_firebase.py &&
python3 Tools/prepare_firebase.py --verify-only &&
xcodegen generate
```

準備スクリプトは `Tools/firebase-source-lock.json` に従って公開アーカイブ11件を照合し、Firestoreの証明書一覧を公式の修正版に差し替えたうえで、9パッケージを `LocalPackages/`（Git管理対象外）へ生成する。生成済みの内容が固定情報と一致すれば再利用する。照合に失敗すると終了コード1で止まり、既存パッケージの上書きや旧バイナリ版への自動復帰は行わない。旧 `Package.resolved` は新しい依存の固定に使わない。

公開アーカイブを手元に保管する場合は、初回準備時に `--cache-dir` で `LocalPackages/` の外にある保管先を指定できる。`--verify-only` に同じ保管先を指定すると、展開済みの9パッケージに加えて保管済みアーカイブ11件も照合する。

```sh
# 1. Firebase CLIのインストール（Node.jsが必要）
npm install -g firebase-tools &&

# 2. Firebaseへログイン
firebase login &&

# 3. プロジェクトルートでFirebaseを初期化（Firestoreルールのデプロイ用）
# → 「Use an existing project」を選択し、手順2で作成したプロジェクトを選ぶ
firebase init firestore &&

# 4. Firestoreセキュリティルールをデプロイ
firebase deploy --only firestore:rules
```

### ビルド前にFirebase依存を照合する

既存の `LocalPackages/` を使う場合も、毎回ビルドの直前にプロジェクトルートで照合する。展開済みの9パッケージが固定情報と一致すると `PASS` を表示し、終了コード0を返す。照合時の通信やファイルの書き換えは発生しない。失敗したら、その回のビルドは中止してエラーを確認する。

```sh
python3 Tools/prepare_firebase.py --verify-only
```

Xcodeの画面からビルド・実行（`⌘+R`）・テスト・Archiveを行うときも、操作の直前にターミナルで同じ照合を実行し、成功した場合だけ続ける。CLIでは照合と `xcodebuild` を `&&` でつなぐ。シミュレータ向けビルドは次のとおり。

```sh
python3 Tools/prepare_firebase.py --verify-only &&
xcodebuild -project TimeManager.xcodeproj -scheme TimeManager \
  -destination 'platform=iOS Simulator,name=iPhone 15,OS=17.2' \
  -derivedDataPath /tmp/TimeManagerDerivedData build CODE_SIGNING_ALLOWED=NO
```

### Firebase依存の準備が中断したとき

初回準備の強制終了などで `LocalPackages/` に途中まで配置されたパッケージや作業用ディレクトリが残ったら、対象の作業ツリーを使うXcode、ビルド、テスト、依存の準備・照合をすべて停止する。照合エラーと残った内容を確認し、原因が分からない差分は先に調べる。

初回準備の中断で残ったと確認できた場合は、プロジェクトルートで次を実行する。`LocalPackages/` がシンボリックリンクではない実体ディレクトリであることを確かめ、Git管理対象外の `DerivedData/` に `mktemp -d` で一意の空ディレクトリを作る。途中のパッケージや隠しファイルも含めて `LocalPackages/` ごと移し、既存物を保管する。削除や上書きは行わない。

```sh
(
  if [ ! -d LocalPackages ] || [ -L LocalPackages ]; then
    printf '%s\n' 'LocalPackages が実体ディレクトリとして確認できません。' >&2
    exit 1
  fi
  if [ -L DerivedData ]; then
    printf '%s\n' 'DerivedData がシンボリックリンクのため中止します。' >&2
    exit 1
  fi
  mkdir -p DerivedData || exit 1
  recovery_dir=$(mktemp -d DerivedData/firebase-prepare-interrupted.XXXXXXXX) || exit 1
  mv LocalPackages "$recovery_dir/" || exit 1
  printf '保管先は %s/LocalPackages です。\n' "$recovery_dir" || exit 1
  python3 Tools/prepare_firebase.py &&
  python3 Tools/prepare_firebase.py --verify-only
)
```

途中で失敗したら後続のコマンドは実行されない。最後の照合が成功したら、ビルド前の手順に戻る。

固定情報（`Tools/firebase-source-lock.json`）が更新され、以前に生成した `LocalPackages/` が照合に失敗する場合も、同じ手順で保管して作り直す。

⚠️ App Check Debug Providerのトークンは、Xcode実行時のコンソールログに `Firebase App Check debug token: ...` の形式で出力される。このトークンをコピーし、Firebase Console → App Check → 対象アプリの「⋮」メニュー → 「デバッグトークンを管理」から登録すること。未登録のままだとGemini API呼び出し（FR-12/FR-16/FR-17/FR-18）がすべてApp Check検証エラーで失敗する。

### 動作確認チェック

> requirements.mdの全FRに対応するケースを網羅する。
>
> ⚠️ 2026-08-19：Phase 8着手にあたり、2026-07-28時点の内容を現行仕様に合わせて全面的に棚卸しした
> （FR-12/16/17/18はGemini環境未整備のため保留中・FR-21は廃止・FR-23/24は新設・FR-22は複数枠対応で
> 大幅改訂済み）。「状態」列は`progress.md`の決定事項ログに基づく、このドキュメント更新時点の
> 実機確認状況（✅確認済み／⚠️未確認・要確認／🚧保留中で対象外）。✅の項目も、大きな変更が入った
> 場合は次回あわせて再確認すること。

| # | 対応FR | 確認内容 | 期待結果 | 状態 |
|---|---|---|---|---|
| 1 | FR-01 | 初回起動でSign in with Appleでログインする | ログイン後、オンボーディング画面（SCR-02）が表示される | ✅確認済み |
| 2 | FR-01 | Apple認証ダイアログでキャンセルする | エラー表示なくログイン画面（SCR-01）に留まる | ✅確認済み |
| 3 | FR-01 | 2回目以降にアプリを起動する | ログイン画面を経由せずホーム画面（SCR-03）が表示される | ✅確認済み |
| 4 | FR-02 | オンボーディングで「あとで登録する」を選択する | スケジュール0件のままホーム画面へ遷移する | ✅確認済み |
| 5 | FR-03 | 「読書」タイトル・07:00〜07:30・毎日で登録する | 保存後、ホーム画面の一覧に表示される | ✅確認済み |
| 6 | FR-03 | タイトルを空欄のまま保存する | 「スケジュール名を入力してください」がフィールド下に表示される | ✅確認済み |
| 7 | FR-04 | 繰り返し予定を「この回のみ」削除する | 当日は一覧から消え、翌日以降は通常通り表示される | ✅確認済み |
| 8 | FR-05（2026-08-08：予定フィルター追加） | カレンダー画面で月表示・日表示を切り替え、予定フィルター（3択タブ）を操作する | 予定がある日にドットが表示され、日表示でリストが確認できる。フィルターで絞り込むと該当する予定のみ表示される | ✅確認済み |
| 9 | FR-06 | スケジュール開始時刻になるまで待つ | 「{title}の時間です」という通知が届く | ✅確認済み |
| 10 | FR-07 | 「守るべき時刻」＋事前通知（複数分前を指定可）を設定して待つ | 指定した分前に「まもなく{title}の時間です」という通知が届く | ⚠️**未確認・要確認**（2026-08-18にユーザーから「事前通知が届かない」バグ報告あり。診断質問への回答待ちで調査が中断中。次回セッションで優先的に確認すること） |
| 11 | FR-08 | フォローアップ通知を複数回・間隔指定で設定し、未完了のまま放置する | 指定した間隔で複数回、未完了通知が届く。完了操作をすると以降の通知は届かない | ✅確認済み |
| 12 | FR-09 | 「誓いの時間」の予定で「スタート」をタップする | 実際の開始時刻が記録され、行が下に拡張してストップウォッチが経過時間をカウントアップし始める | ✅確認済み |
| 13 | FR-09 | 進行中の状態から「ストップ」をタップする | 実際の終了時刻が記録され、行は拡張状態のまま実際の開始・終了時刻と遅れ時間（または「遅れなし」）が表示され続ける | ✅確認済み |
| 14 | FR-09 | スタート直後に「キャンセル」をタップする、または完了済みの行を再タップする | 未着手の状態に戻る（取り消し） | ✅確認済み |
| 15 | FR-10 | 振り返りタブ（SCR-10）で完了率／オンタイム率の定義タブを切り替える | 実施率が全体・カテゴリ別で表示される | ✅確認済み |
| 16 | FR-11 | カテゴリ（色指定）を追加し、使用中のカテゴリを削除しようとする | 追加は成功し一覧に表示される。使用中カテゴリの削除は「このカテゴリは使用中のため削除できません」と表示されブロックされる | ✅確認済み |
| 17 | FR-13（2026-08-11：デザイン全面刷新） | 「誓いの時間」スケジュールの実行中にロック画面を確認する | 円環プログレス・残り時間がLive Activityとして表示され、その場でスタート/ストップ操作もできる（iOS17以降）。終了後5分程度で自動的に消える | ✅確認済み |
| 18 | FR-14 | 全スケジュールを複数日連続で「遅れゼロ」完了する | 振り返り画面（SCR-10）のストリーク表示が連続日数を示す | ✅確認済み |
| 19 | FR-14 | いずれか1件を未完了・遅れありのまま日をまたぐ | ストリークが1（またはリセット）になる | ✅確認済み |
| 20 | FR-15 | フォローアップ通知を全回送信後も未完了のまま翌日を迎える | 翌日のアプリ起動時に言い訳記録画面（SCR-09）が表示される。記録後は再度表示されない | ✅確認済み |
| 21 | FR-19共通ルール#7 | 予定完了後にアプリをバックグラウンド→フォアグラウンド復帰させる | 完了済みの予定について、リマインド・フォローアップ通知が再送されない | ✅確認済み |
| 22 | FR-20 | ホーム画面にウィジェットを追加する | 当日の予定一覧が表示される。iOS17以降は「誓いの時間」の行からスタート/ストップ記録もできる | ✅確認済み |
| 23 | FR-22（2026-08-05：複数枠対応） | アプリロック画面で権限をリクエストする | iOSのScreen Time許可ダイアログが表示され、許可すると「今日の状態」ブロックが表示される | ✅確認済み |
| 24 | FR-22 | 「＋ 枠を追加」でモードを選び、対象アプリ・許容時間（・未実施ペナルティ）・対象曜日を設定して確定する | 新規追加は即座に「今日の状態」・残り時間ゲージに反映される | ✅確認済み |
| 25 | FR-22 | 既存の枠を編集して確定する | 「翌日反映予定」バッジが表示され、翌日0:00まで今日の制限には反映されない | ✅確認済み |
| 26 | FR-22 | 既存の枠を削除する | 「翌日削除予定」バッジが表示され、今日はまだ制限が残る | ✅確認済み |
| 27 | FR-22（2026-08-19修正） | 「翌日削除予定」の枠を同日中に再度開いて確定する | 削除が取り消され、バッジが消える。枠一覧・ゲージが重複せず正しく表示される | ⚠️**未確認**（2026-08-19に修正したバグの再現手順による実機確認がまだ） |
| 28 | FR-22 | 対象アプリを許容時間ぶん使用する | しきい値到達時に自動でシールド画面が表示され対象アプリが使えなくなる | ⚠️**未確認**（2026-08-18に「時間制限に達してもロックされない」バグ報告があり修正済みだが、Apple非公開の内部実装に起因する既知の信頼性問題への対策のためベストエフォート。複数日にまたがる手順でしか再現確認できず未実施） |
| 29 | FR-22 | 「時間制限−遅れ時間」モードの枠で、前日の予定を守れず翌日を迎える | 今日の許容時間が「ベース予算−前日の遅れ」に減った状態で監視が再登録される | ✅確認済み |
| 30 | FR-22 | アプリ制限の監視を停止する操作を行う | しきい値監視とシールドの両方が解除される | ✅確認済み |
| 31 | FR-22 | 対象曜日を一部だけ選んで枠を作成し、対象外の曜日にアプリロック画面を開く | そのカードに「本日は対象外」バッジが表示され、ロックされない | ✅確認済み |
| 32 | FR-22 | 枠を10個作成する | 「＋ 枠を追加」ボタンが非表示になる（ERR-18） | ✅確認済み |
| 33 | FR-22 | 対象アプリを選択・権限許可済みの状態でアプリロック画面を開く | 各枠のカードに残り時間の円形ゲージが重ならず表示される。実際に使用してから60秒以上待つと反映される | ✅確認済み |
| 34 | FR-22 | 枠の「前日の遅れ」をタップする | シートで内訳一覧が表示される | ✅確認済み |
| 35 | FR-23 | 設定画面で遅れ時間の計算方法（終了時刻のみ／開始・終了両方）を切り替える | 選択内容が翌日から遅れ時間の算出に反映される | ✅確認済み |
| 36 | FR-24 | 振り返り画面（SCR-10）で未実施回数・ワーストランキング・平均遅れ時間の推移・言い訳傾向を確認する | それぞれの集計値が正しく表示される | ✅確認済み |
| 37 | NF-04 | 機内モードでスケジュールを保存する | 「オフラインです。復旧後に同期されます」バナーが表示され、保存操作自体は成功扱いになる。復旧後にFirestoreへ自動同期される | ✅確認済み |

**🚧保留中（対象外）**：以下はGemini API利用に必要な開発環境が未整備のため、実装・動作確認とも対象外（B-5・B-6・D-5・4.2節参照。再開時にこのテーブルへ追記すること）。

- FR-12（自然言語でのスケジュール登録）
- FR-16（言い訳へのAIフィードバック）
- FR-17（弱点分析レポート）
- FR-18（自分への誓いカード）
- NF-06（AI機能利用時の説明ダイアログ）
