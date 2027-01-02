# 詳細設計書

> **プロジェクト名**：TimeManager
> **対象フェーズ**：Phase 1（MVP）本実装用
> **このドキュメントの用途**：Claude Codeが本実装（Firestoreコレクション・Service層・View/ViewModel・型定義）を行うための仕様書。
> **逆算元のファイル**：
> - `TimeManager_basic_design.md`（データモデル Section 6・画面仕様 Section 4・エラー定義 Section 7）
> - `TimeManager_requirements.md`（FR一覧・NF・エラー定義・処理フロー）
> - モックコード（`TimeManager/Models/`・`TimeManager/Services/`・`TimeManager/Views/`・`TimeManager/ViewModels/`・`TimeManager/Resources/MockData.swift`）
> **関連ドキュメント**：
> - `TimeManager_architecture.md`（技術スタック・システム構成図・ディレクトリ構成・環境変数）
> **次のステップ**：このドキュメントとarchitecture.mdをClaude Codeに渡して本実装（Phase 7）を開始する

> **注記（SwiftUIネイティブ＋Firebase構成での読み替え）**：
> このプロジェクトはサーバーを持たないクライアント完結型（iOSアプリ→Firebase直結）であり、
> 独自のREST APIを持たない。詳細設計書テンプレートの各セクションは以下のように読み替える。
>
> | テンプレートの見出し | 本書での意味 |
> |---|---|
> | DBスキーマ（Prisma/SQL） | Firestoreコレクション設計（NoSQLドキュメント構造） |
> | APIエンドポイント定義（REST） | Service層（`FirestoreService`等）のpublicメソッド契約＋Gemini構造化出力スキーマ |
> | コンポーネント構成（React） | SwiftUI View / ViewModel構成 |
> | 型定義（TypeScript + zod） | Swift `Codable`構造体＋バリデーション関数 |
>
> モックのModelにはあるがarchitecture.mdの記述にのみ登場するフィールド（`Schedule.createdAt`/`updatedAt`・
> `Record.completedAt`）は「※architecture.md記載・モック未実装」と注記し、本実装での追加要否を明示する。

---

## 1. Firestoreコレクション設計

### 1-1. コレクション階層構造

```
users/{uid}                                    # UserProfile（FR-01）
users/{uid}/schedules/{scheduleId}             # Schedule（FR-03/FR-04）
users/{uid}/categories/{categoryId}            # Category（FR-11）
users/{uid}/records/{scheduleId}_{date}        # Record（FR-09/FR-15）
users/{uid}/scheduleExceptions/{originalScheduleId}_{date}  # ScheduleException（FR-04「この回のみ」）
```

全コレクションが `users/{uid}` のサブコレクションであり、Firestoreセキュリティルール（1-3）で
`request.auth.uid == uid` の場合のみアクセスを許可する（NF-02）。

### 1-2. ドキュメントIDの生成方針

モックの各Modelは `id`（または`ScheduleException`/`Record`のような計算プロパティの`id`）を
**非オプショナルの`String`** として定義しており、View・ViewModel全体がこれを前提にしている
（`Identifiable`・辞書のキー・`ForEach`等）。Firestoreの`@DocumentID`（オプショナル`String?`）
に置き換えると影響範囲が広いため、**採用しない**。代わりに以下の方針でIDを非オプショナルのまま扱う。

| コレクション | ID生成方法 |
|---|---|
| `users` | Firebase AuthenticationのUID（`Auth.auth().currentUser!.uid`）をそのままドキュメントIDとして使う |
| `schedules` | クライアント側で`db.collection(...).document().documentID`により事前にID文字列を生成し、`Schedule.id`に設定してから`document(id).setData(from:)`で書き込む（`addDocument`は使わない） |
| `categories` | 同上（`Category.id`を事前生成） |
| `records` | ID生成不要。`"\(scheduleId)_\(date)"`（`Record.id`の計算プロパティと同一）を`document(id).setData(from:, merge: true)`のパスに使う |
| `scheduleExceptions` | 同上。`"\(originalScheduleId)_\(date)"`（`ScheduleException.id`と同一） |

`Record.id`・`ScheduleException.id`は**計算プロパティ**（`var id: String { ... }`）のため、
Swiftの`Codable`自動合成では書き込み対象フィールドに含まれない（意図した挙動であり追加対応不要）。

### 1-3. 各コレクションのドキュメント定義

#### `users/{uid}`（UserProfile、FR-01）

| フィールド | 型 | 必須 | デフォルト | 説明 |
|---|---|---|---|---|
| `id` | string | ✅ | - | Firebase AuthのUID。ドキュメントIDと同一値をフィールドにも保持する |
| `createdAt` | Timestamp | ✅ | サーバータイムスタンプ | 初回ログイン時刻（FR-01 Step4） |

#### `users/{uid}/schedules/{scheduleId}`（Schedule、FR-03/FR-04）

| フィールド | 型 | 必須 | デフォルト | 説明 |
|---|---|---|---|---|
| `id` | string | ✅ | - | 1-2の方針でクライアント生成 |
| `title` | string | ✅ | - | 1〜50文字（NF-03） |
| `startTime` | string (HH:mm) | ✅ | - | |
| `endTime` | string (HH:mm) | ✅ | - | 同時刻不可、終了＜開始は翌日。開始日から24時間未満（NF-03、Section 10） |
| `repeatType` | string enum(`daily`\|`weekly`\|`once`) | ✅ | `daily` | 2026-07-24：`once`（単発）追加 |
| `repeatDays` | array\<string\>（`Weekday.rawValue`） | ❌ | `[]` | `repeatType`が`weekly`の場合のみ意味を持つ |
| `date` | string (YYYY-MM-DD) \| null | ❌ | `null` | `repeatType`が`once`の場合のみ意味を持つ、単発予定の対象日（2026-07-24追加） |
| `categoryId` | string | ✅ | - | `categories`コレクションへの参照（外部キー相当） |
| `isProtectedTime` | boolean | ✅ | `false` | |
| `preNotifyMinutesList` | array\<number\> | ✅ | `[]` | 2026-08-04改訂：旧`preNotifyEnabled`／`preNotifyCount`／`preNotifyIntervalMinutes`（3フィールド）を統合。各要素＝開始時刻の何分前か（例：`[30, 15]`）。空配列＝事前通知なし。既存Firestoreドキュメントとの後方互換は行わない（クリーンブレイク） |
| `followUpMinutesList` | array\<number\> | ✅ | `[]` | 2026-08-04改訂：旧`followUpEnabled`／`followUpCount`／`followUpIntervalMinutes`を統合。各要素＝終了時刻の何分後か。空配列＝フォローアップ通知なし |
| `motivationText` | string \| null | ❌ | `null` | 1〜200文字（FR-18） |
| `pledge` | string \| null | ❌ | `null` | Gemini生成結果またはフォールバック値（FR-18） |
| `createdAt` | Timestamp | ✅ | サーバータイムスタンプ | 2026-07-24：`Schedule`構造体（`createdAt: Date?`）に追加し実装済み。繰り返し予定が作成日より前の日に適用されないようにする判定に使う（FR-19共通ルール#8参照） |
| `updatedAt` | Timestamp | ✅ | サーバータイムスタンプ | ※`Schedule`構造体には持たない（`FirestoreService`が書き込み時に別途`FieldValue.serverTimestamp()`で付与するのみ。読み取って使う場面がないため） |

#### `users/{uid}/categories/{categoryId}`（Category、FR-11）

| フィールド | 型 | 必須 | デフォルト | 説明 |
|---|---|---|---|---|
| `id` | string | ✅ | - | 1-2の方針でクライアント生成 |
| `name` | string | ✅ | - | 1〜20文字（NF-03） |
| `colorHex` | string | ✅ | - | 例：`"#FF6B6B"` |
| `isDefault` | boolean | ✅ | `false` | 初回ログイン時にデフォルト5件のみ`true`で一括作成（FR-11 Step1） |

#### `users/{uid}/records/{scheduleId}_{date}`（Record、FR-09/FR-15/FR-10/FR-21/FR-22。2026-07-29改訂）

> ⚠️ 2026-07-29：FR-09全面改訂（開始・終了2段階記録）に伴い、`completedAt`（済タップ時刻のみ）を
> `actualStartAt`/`actualEndAt`に置き換える。**Firestoreの既存フィールド名は極力変更しない方針**を
> 取る（詳細は下表・Codable互換性の注記を参照）。

| フィールド | 型 | 必須 | デフォルト | 説明 |
|---|---|---|---|---|
| `scheduleId` | string | ✅ | - | |
| `date` | string (YYYY-MM-DD) | ✅ | - | |
| `status` | string enum(`done`\|`notDone`\|`inProgress`) | ✅ | `notDone` | 2026-07-29：`inProgress`を追加（3値化）。**Firestore上の文字列値は`notDone`のまま変更しない**（Swift側のcase名のみ`notStarted`に改称し`rawValue`で吸収する。下記4-1参照）。理由：既存ドキュメントを無変換で読み続けるため（移行スクリプト不要） |
| `actualStartAt` | Timestamp \| null | ❌ | サーバータイムスタンプ（スタートタップ時に設定） | 2026-07-29追加。`status`が`inProgress`/`done`の場合のみ値を持つ |
| `actualEndAt` | Timestamp \| null | ❌ | サーバータイムスタンプ（ストップタップ時に設定） | 2026-07-29追加。`status`が`done`の場合のみ値を持つ。旧`completedAt`を置き換える |
| `reason` | string enum(`busy`\|`forgot`\|`notMotivated`\|`other`) \| null | ❌ | `null` | FR-15 |
| `reasonNote` | string \| null | ❌ | `null` | `reason=other`の場合のみ1〜100文字 |

**`completedAt`の扱い（2026-07-29、ユーザー判断確定）**：新方式では`completedAt`フィールドへの書き込みを
停止する（`Record`構造体からも削除する）。2026-07-29以前に「済」1回タップ方式で記録済みの
既存ドキュメント（`completedAt`のみを持ち`actualStartAt`/`actualEndAt`を持たない）については、
**遅れの復元・フォールバック計算は行わない**（ユーザー承認済み。過去分は振り返り・誓いの庭の
遅れ集計上「未実施」と同様に扱われる。詳細は2-3・3-2「`Record.delayMinutes`」参照）。Firestore上に
残った`completedAt`フィールド自体は削除しない（無害な未使用フィールドとして放置してよい。
個人利用規模のドキュメント数のため、クリーンアップの費用対効果がない）。

#### `users/{uid}/scheduleExceptions/{originalScheduleId}_{date}`（ScheduleException、FR-04）

| フィールド | 型 | 必須 | デフォルト | 説明 |
|---|---|---|---|---|
| `originalScheduleId` | string | ✅ | - | |
| `date` | string (YYYY-MM-DD) | ✅ | - | この回のみ対象日 |
| `overrideFields` | map\<string, string\> | ✅ | - | モックの設計を踏襲し**全値を文字列**で保持する（例：`{"isDeleted": "true"}`、`{"startTime": "23:30"}`）。`Bool`/`Int`の型のまま持たせずFirestoreの`map`型に文字列値を格納する点は意図的な簡略化であり、読み出し側が`"true"`等の文字列比較でパースする（`FirestoreService.swift`の既存実装と同一） |

### 1-4. Firestoreセキュリティルール（`firestore.rules`）

```
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /users/{uid} {
      allow read, write: if request.auth != null && request.auth.uid == uid;

      match /schedules/{scheduleId} {
        allow read, write: if request.auth != null && request.auth.uid == uid;
      }
      match /categories/{categoryId} {
        allow read, write: if request.auth != null && request.auth.uid == uid;
      }
      match /records/{recordId} {
        allow read, write: if request.auth != null && request.auth.uid == uid;
      }
      match /scheduleExceptions/{exceptionId} {
        allow read, write: if request.auth != null && request.auth.uid == uid;
      }
    }
  }
}
```

### 1-5. クエリパターンとインデックス方針

NF-05（個人利用・Firebase無料枠規模）を踏まえ、Phase 1では**サーバーサイドの複合クエリを使わず**、
各コレクションに`addSnapshotListener`（`includeMetadataChanges: true`）でリアルタイムリスナーを設置し、
コレクション全体を`@Published`配列としてクライアントに保持したうえで、絞り込み・集計はすべて
クライアント側（Swift）で行う。この方針はモックの`FirestoreService`が既に体現しているパターンと同一であり、
本実装でもロジックを変更せずFirestore接続に置き換えるだけで成立する。

| 用途（FR） | 絞り込み内容 | 方式 |
|---|---|---|
| 当日のスケジュール一覧（FR-04/FR-14） | `repeatType`・`repeatDays`・`scheduleExceptions`の反映 | クライアント側（`FirestoreService.schedules(on:)`と同一ロジック） |
| 振り返り集計（FR-10） | 期間内の`records`集計 | クライアント側 |
| 言い訳未記録対象の抽出（FR-15） | `date < 今日`・`status != done`・`reason == null` | クライアント側 |
| ストリーク計算（FR-14） | 過去日の`records`遡り判定 | クライアント側 |

将来データ量が増え全件リスナーのコストが問題になった場合（Phase 2以降）は、`records`に
`date`の単一フィールドインデックス（デフォルトで自動作成される）を用いた範囲クエリへの
切り替えを検討する。Phase 1では追加のインデックス定義は不要。

### 1-6. オフライン挙動（NF-04・FR-19共通ルール#3）

Firestore SDKはローカルパーシステンスをデフォルトで有効化しており、書込み系メソッド
（`setData`/`updateData`/`deleteDocument`）はオフライン時もローカルに即座に反映され、
ネットワーク復旧時に自動同期される。そのため**書込み系メソッドはオフラインを理由に例外を投げない**
（本当の書込み失敗＝Firestoreセキュリティルール違反等のみ例外とする）。

オフラインバナー（「オフラインです。復旧後に同期されます」）の表示制御は、各コレクションの
`addSnapshotListener(includeMetadataChanges: true)`のコールバックで`snapshot.metadata.isFromCache`を
監視し、`FirestoreService`に**モックには存在しない新規プロパティ**として追加する。

```swift
@Published private(set) var isOffline: Bool = false
```

`HomeView`はこのプロパティを監視して`showOfflineBanner`（現在ローカルの`@State`で未接続のダミー値）を
置き換える。

### 1-7. エラーログ出力（NF-04・FR-19共通ルール#5、2026-07-22追加・本実装）

FR-19共通ルール#5「エラー種別・発生時刻・匿名化されたuidのハッシュ値のみを記録する（スケジュール
タイトル等のユーザー入力データは記録しない）」は、これまでどのServiceにも技術的な実現方法が
確定しておらず、実装（ログ出力そのもの）も存在しなかった。本実装で以下のとおり確定する。

- **ログ機構**：サーバー・外部ログ収集サービスを新設せず、Appleの統合ログ（`import OSLog`の
  `Logger`）のみを使う。個人利用規模（NF-05）でありコスト・依存を増やさない方針（Firebase
  Crashlytics等の追加プロダクトも導入しない）に合わせる。端末上のConsole.appで開発中に確認できれば
  十分とする
- **匿名化**：`Auth.auth().currentUser?.uid`を`CryptoKit`の`SHA256`でハッシュ化し先頭12文字に
  短縮した文字列のみを記録する（新規外部依存なし。`CryptoKit`はiOS標準フレームワーク）
- **実装箇所**：`FirestoreService`の書込み系メソッド（`addSchedule`/`updateSchedule`/
  `deleteSchedule`/`addScheduleException`/`addCategory`/`updateCategory`/`deleteCategory`/
  `setRecord`/`seedDefaultCategories`）と、4つの`addSnapshotListener`コールバックの`error`引数
  （現状すべて`_`で握りつぶされている）に、新規`Services/AppLogger.swift`の`AppLogger.firestore`
  （`Logger`インスタンス）でエラー種別（`String(describing: error)`）とハッシュ化uidを記録する処理を
  追加する。ViewModel層（`try?`で握りつぶしている箇所）は変更しない：ログ出力はFirestoreService層に
  集約し、呼び出し元の挙動（NF-04方針：オフライン時はUIエラー表示なし）は変更しない
- **OSが書くログへの対策（2026-12-29追加）**：アプリが書かなくても、iOSのWidgetKitはLive Activityの表示の
  たびに属性を文字列にしてログ（DEBUG）へ書く。実機のログで予定名と利用者のIDが平文で出ていたため、
  `TimeManagerActivityAttributes`と`ContentState`は、文字列にしたときの表示（`description`・
  `debugDescription`・`customMirror`）を伏せる。保存・受け渡しの値と画面の表示は変えない

### 1-8. タイムゾーンの扱い（FR-19共通ルール#2、2026-07-22発見・修正）

共通ルール#2「すべての時刻は端末のタイムゾーン・ローカルカレンダーを基準とする」に反し、
`Date.mockDateFormatter`（`Extensions/Date+TimeManager.swift`。`dateKey`計算に使用）に
モック実装時の名残で`TimeZone(identifier: "Asia/Tokyo")`が固定値として設定されていた
（FR-10実装時に追加した`ReviewViewModel.reviewCalendar`も同じ値を踏襲していた）。
本実装でいずれも明示的なタイムゾーン指定を削除し、端末のデフォルト（`TimeZone.current`）に
委ねる形に修正する。日本国内向け利用では通常挙動に変化はない（デバイスのタイムゾーン設定が
日本以外の場合のみ挙動が変わる）

---

## 2. Service層インターフェース定義

このアプリはREST APIを持たないため、View/ViewModelが依存する境界として各Serviceの
publicメソッド契約をここで確定する。全メソッドはFirebase Authenticationのセッション
（`Auth.auth().currentUser`）を前提とし、個別に「認証要否」の記載はしない
（未サインイン状態でこれらのServiceが呼ばれることはアプリのルーティング上発生しない）。

### 2-1. Service一覧

| Service | 対応FR | モックの状態 | 本実装での主な変更点 |
|---|---|---|---|
| `FirebaseAuthService` | FR-01 | `Bool`を返す同期スタブ | `async throws`化し`(uid, isNewUser)`を返す |
| `FirestoreService` | FR-03/04/09/10/11/14/15 | インメモリ配列 | 各メソッドを`async throws`化、Firestore接続、`isOffline`追加 |
| `NotificationService` | FR-06/07/08、FR-19 #7 | 空実装 | `UNUserNotificationCenter`への実登録 |
| `LiveActivityService` | FR-13 | 空実装 | `ActivityKit`への実接続 |
| `GeminiClient` | FR-16/17/18 | 空のシングルトン | `FirebaseAI`初期化＋構造化出力の共通呼び出しメソッド追加。2026-08-12：FR-12撤去に伴い利用元から外れた |
| ~~`ScheduleParserService`~~ | ~~FR-12~~ | ~~固定レスポンス~~ | 2026-08-12：FR-12自体を撤去したため削除（本節末尾のノート参照） |
| `AIFeedbackService` | FR-16/17 | 固定レスポンス | 同上 |
| `PledgeService` | FR-18 | 固定レスポンス | 同上 |
| `ScreenTimeService`（2026-07-29新規） | FR-22 | 存在しない（モックフェーズなし。新規実装） | Family Controls権限リクエスト・`DeviceActivityCenter`監視登録・App Group書き出しを担当。Firebaseに依存せず`FirestoreService`から渡された`[Schedule]`/`[Record]`のみを引数で受け取る（責務分離。2-10参照） |

### 2-2. `FirebaseAuthService`（FR-01）

```swift
final class FirebaseAuthService {
    static let shared: FirebaseAuthService
    private init()

    /// Auth.auth().currentUser?.uid（未サインイン時はnil）。RootViewの起動時ルーティング判定に使う
    var currentUserId: String? { get }

    /// FR-01 Step2〜4：ASAuthorizationAppleIDProvider → OAuthProvider.credential
    /// → Auth.auth().signIn(with:) → users/{uid}の存在確認までを一貫して行う。
    /// - Returns: uid と、users/{uid}が存在しなかった（＝初回ログイン）かどうか
    /// - Throws: `AuthServiceError`
    func signInWithApple() async throws -> (uid: String, isNewUser: Bool)

    func signOut() throws
}

enum AuthServiceError: Error {
    case cancelled                        // ユーザーがApple認証をキャンセル → UIはエラー表示しない（FR-01 Step5）
    case appleAuthorizationFailed(Error)  // ASAuthorizationError
    case firebaseSignInFailed(Error)      // ERR-01
    case timeout                          // NF-01：10秒
}
```

**実装上の注意**：モックの`AuthViewModel.signInWithApple()`は戻り値を無視して`isSignedIn = true`を
即座に設定しているだけで、`LoginView`の`showError`（`@State`）はどのアクションからも更新されない
デッドコードになっている。本実装では`AuthViewModel`に`@Published var errorMessage: String?`を追加し、
`do { ... } catch AuthServiceError.cancelled { /* 何もしない */ } catch { errorMessage = "..." }`で
`ERR-01`の文言（`requirements.md`参照）を設定し、`LoginView`はこれを購読する形に置き換える。

### 2-3. `FirestoreService`（FR-03/04/09/10/11/14/15）

```swift
final class FirestoreService: ObservableObject {
    static let shared: FirestoreService

    @Published private(set) var schedules: [Schedule] = []
    @Published private(set) var categories: [Category] = []
    @Published private(set) var records: [Record] = []
    @Published private(set) var scheduleExceptions: [ScheduleException] = []
    @Published private(set) var isOffline: Bool = false  // 1-6参照。モックには存在しない新規プロパティ

    /// サインイン成功後（RootView）に呼び出す。4コレクションにaddSnapshotListenerを設置し、
    /// @Publishedプロパティをリアルタイム同期する
    func startListening(uid: String)

    /// サインアウト時にリスナーを解除する
    func stopListening()

    // MARK: - Schedules（FR-03/FR-04）

    /// 1-2の方針でIDを事前生成し、users/{uid}/schedules/{id} に setData(from:)
    /// createdAt/updatedAt に FieldValue.serverTimestamp() を設定する
    func addSchedule(_ schedule: Schedule) async throws

    /// users/{uid}/schedules/{schedule.id} を setData(from:) で全体更新。updatedAtを更新する
    func updateSchedule(_ schedule: Schedule) async throws

    /// users/{uid}/schedules/{id} を削除する。records・scheduleExceptionsは削除しない（FR-04 Step3）
    func deleteSchedule(id: String) async throws

    /// users/{uid}/scheduleExceptions/{originalScheduleId}_{date} に setData(from:)
    func addScheduleException(_ exception: ScheduleException) async throws

    // MARK: - Categories（FR-11）

    func addCategory(_ category: Category) async throws
    func updateCategory(_ category: Category) async throws

    /// 使用中カテゴリ（schedulesローカル配列内にcategoryIdが存在）はFirestoreへの削除リクエストを送らずfalseを返す（ERR-10）
    @discardableResult
    func deleteCategory(id: String) async throws -> Bool

    /// FR-11 Step1：初回ログイン時にデフォルト5件をWriteBatchで一括作成する
    func seedDefaultCategories(uid: String) async throws

    // MARK: - Records（FR-09。2026-07-29全面改訂：開始・終了2段階記録。旧`setRecord`を4メソッドに分割）

    /// FR-09 Step1「スタート」：users/{uid}/records/{scheduleId}_{date} に
    /// setData(merge: true)し、actualStartAtにサーバータイムスタンプ・statusにinProgressを設定する。
    /// 2026-07-30追加：FR-09新Step7「実績のやり直し」でもこのメソッドをそのまま再利用するため、
    /// actualEndAtも明示的にFieldValue.delete()する（完了済みからの再スタートで前回の終了時刻が
    /// 持ち越されないようにするため）
    func startRecord(scheduleId: String, date: String) async throws

    /// FR-09 Step4「ストップ」：actualEndAtにサーバータイムスタンプ・statusにdoneを設定する。
    /// FR-08 Step3・FR-09 Step4の未発火フォローアップ通知キャンセル
    /// （NotificationService.cancelFollowUpNotifications(scheduleId:date:)）をここから呼び出す
    func stopRecord(scheduleId: String, date: String) async throws

    /// FR-09 Step3「キャンセル」（進行中→未着手）：actualStartAtをFieldValue.delete()し、
    /// statusにnotStartedを設定する
    func cancelRecord(scheduleId: String, date: String) async throws

    /// 同上のreason/reasonNoteをmerge（FR-15 Step4）。2026-08-12改訂：`status`も明示的に
    /// 書き込む（既存レコードがあれば現在のstatusを維持、無ければ`.notStarted`。理由は本節末尾の
    /// 2026-08-12バグ修正ノート参照）
    func setExcuse(scheduleId: String, date: String, reason: ExcuseReason, reasonNote: String?) async throws

    func record(scheduleId: String, date: String) -> Record?

    /// 指定日の該当スケジュール（繰り返し設定＋scheduleExceptionsの反映）をstartTime昇順で返す。
    /// クライアント側フィルタ（モックの実装ロジックをそのまま踏襲する）
    func schedules(on date: Date) -> [Schedule]

    /// FR-15：前日以前でfollowUpMinutesListが空でない・当日分status!=done・reason未記録の(scheduleId, date)組を抽出する（2026-08-04：followUpEnabled廃止に伴い条件変更）
    func unrecordedFollowUpTargets(asOf date: Date) -> [(scheduleId: String, date: String)]
}

enum FirestoreServiceError: Error {
    case documentNotFound   // ERR-11（FR-04 Step4：同時編集等で対象が既に削除されている）
    case writeFailed(Error) // オフライン以外の書込み失敗（セキュリティルール違反等）
}
```

**`startRecord`/`stopRecord`/`cancelRecord`の実装（2026-07-29追加。2026-07-30改訂）**：
いずれも旧`setRecord`と同じ`setData(merge: true)`パターンを踏襲し、フィールド単位で
`FieldValue.serverTimestamp()`（設定）／`FieldValue.delete()`（削除）を使い分ける。

```swift
func startRecord(scheduleId: String, date: String) async throws {
    guard let uid = currentUserId else { return }
    try await logged("startRecord") {
        let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
        try await ref.setData([
            "scheduleId": scheduleId,
            "date": date,
            "status": RecordStatus.inProgress.rawValue,
            "actualStartAt": FieldValue.serverTimestamp(),
            "actualEndAt": FieldValue.delete()
        ], merge: true)
    }
}
```

`stopRecord`は`status: RecordStatus.done.rawValue`・`actualEndAt: FieldValue.serverTimestamp()`を
mergeしたうえで、成功後に`NotificationService.shared.cancelFollowUpNotifications(scheduleId:date:)`を
呼び出す（旧`setRecord`の`if status == .done`分岐と同じ位置づけ）。

`cancelRecord`は`status: RecordStatus.notStarted.rawValue`・`actualStartAt: FieldValue.delete()`を
merge（`completedAt`は書き込み対象から完全に外す。1-3参照）。

> ⚠️ 2026-07-30廃止：旧`resetRecord`（`status: RecordStatus.notStarted.rawValue`・
> `actualStartAt`/`actualEndAt`とも`FieldValue.delete()`）は、完了状態バッジの再タップで
> 未着手に戻す操作（旧FR-09 Step7）専用のメソッドだった。ユーザー要望によりその操作自体を
> 廃止し「実績のやり直し」（`RecordDetailPanel`のリロードアイコン＋確認モーダル経由で
> `startRecord`を直接呼び出す）に統一したため、他に呼び出し元がなくなり完全に削除した。

> ✅ 2026-07-30解消：2026-07-29発見時点では実際の`FirestoreService.setExcuse`が本書の記載と異なり
> ローカルの`records`配列（`upsertRecord`という既存のprivateヘルパー経由）を直接書き換えるだけで
> Firestoreへの書込みを行っておらず、次のスナップショット反映で変更が消える実装ドリフトがあった
> （2026-07-30のコードレビューで再発見）。本書の記載どおり`async throws`でのFirestore
> `setData(merge:)`書込みに置き換え、`upsertRecord`自体（`setExcuse`専用の未使用ヘルパーに
> なったため）も削除した。あわせて`unrecordedFollowUpTargets(asOf:)`（FR-15 Step1）もコードに
> 存在しなかったため新規実装し、`ExcuseViewModel`・`MainTabView`をFirestoreの実データに接続した
> （3-2参照）。

> ⚠️ 2026-08-12バグ修正：上記の書込みは`scheduleId`/`date`/`reason`/`reasonNote`のみで、
> `status`フィールドを含めていなかった。一度も`startRecord`が呼ばれていない対象（＝Firestore上に
> ドキュメント自体がまだ無い対象）に対して呼ぶと、`status`を持たない不完全なドキュメントが
> 新規作成される。`Record`（4-1参照）の`status`は非Optionalのため、`recordListener`の
> `try? $0.data(as: Record.self)`が当該ドキュメントのデコードに失敗して`records`配列から
> 静かに除外され、`unrecordedFollowUpTargets`が「まだ記録されていない」と判定し続けて
> 言い訳登録画面がアプリ再起動のたびに再表示される不具合になっていた（ユーザー報告により発覚）。
> `record(scheduleId:date:)`でローカルキャッシュ上の既存レコードを確認し、既存なら現在の`status`を
> そのまま書き込み（値を変えない）、存在しなければ`.notStarted`を明示的に書き込むよう修正した。

### 2-4. `NotificationService`（FR-06/07/08、FR-19共通ルール#7）

```swift
final class NotificationService {
    static let shared: NotificationService
    private init()

    /// FR-19共通ルール#7。呼び出し契機：①FR-03新規登録直後、②FR-04編集・削除直後、③アプリのフォアグラウンド復帰時。
    /// 当日から60日先までの該当日を算出し、日付ごとに個別のUNCalendarNotificationTrigger（repeats: false）を
    /// 識別子 "{scheduleId}_{date}_{種別}"（種別：reminder/preNotify/followUp{n}）で登録する。
    /// scheduleExceptionsのisDeleted（スキップ）・startTime上書き（時刻変更）を反映する。
    /// - Parameter scope: FR-04の「この回のみ」「今後すべて」。thisOnlyの場合は対象日のみ再計算する
    func rescheduleNotifications(for schedule: Schedule, scope: EditScope?) async

    /// FR-08 Step3・FR-09 Step5：statusがdoneになった際、当日分の未発火followUp通知をキャンセルする
    func cancelFollowUpNotifications(scheduleId: String, date: String) async

    /// FR-06 Step8：通知許可のリクエスト・現在の許可状態
    func requestAuthorizationIfNeeded() async -> Bool
    var authorizationStatus: UNAuthorizationStatus { get async }
}
```

**通知本文の対応表**（`requirements.md` FR-06/07/08・FR-19共通ルール#1より）：

| 種別 | 識別子サフィックス | `interruptionLevel` | 本文 |
|---|---|---|---|
| リマインド（FR-06） | `_reminder` | `.timeSensitive` | `"{title}の時間です"` |
| 事前通知（FR-07） | `_preNotify{n}` | `.active` | `"まもなく{title}の時間です（{preNotifyMinutesList[n-1]}分前）"` |
| フォローアップ（FR-08） | `_followUp{n}` | `.timeSensitive` | `"{title}はまだ完了していません（{n}回目のお知らせ）"` |

通知タイトルは全種別共通で `"TimeManager"`（FR-19共通ルール#1）。

> ⚠️ 2026-08-04改訂：`preNotifyCount`×`preNotifyIntervalMinutes`（等間隔の繰り返し）から
> `preNotifyMinutesList`（個別に選べる時刻の配列）への刷新に伴い、`_preNotify{n}`・
> `_followUp{n}`の`n`は「配列のインデックス+1」を意味するようになった（等間隔である前提は
> なくなった）。`followUp`側も同様に`followUpMinutesList`の配列インデックスを使う

> ⚠️ 2026-07-30（バグ修正）：`rescheduleNotifications`はFR-19共通ルール#7のトリガー③
> （フォアグラウンド復帰）のたびに対象スケジュールの全日程を無条件で再構築していたため、
> FR-09で「完了」にした当日のfollowUp通知（`cancelFollowUpNotifications`で一度キャンセル
> 済み）が、次にアプリを開いた瞬間に復活して再送されてしまう不具合があった
> （FR-08異常系「既に完了済みの場合、以降の予定済み通知は自動的にキャンセルされ送信され
> ない」に反する）。`rescheduleNotifications`内で対象日の`FirestoreService.shared.records`
> を参照し、`status == .done`の日はfollowUpを再登録しないよう修正した。

### 2-5. `LiveActivityService`（FR-13。2026-07-30実装。2026-08-11：実施記録状態の反映を追加。
2026-08-12：「実績の記録し直し」がLive Activityへ反映されない不具合を修正。同日2回目：
再記録時のストップ未反映バグ修正＋旧Activityの即時消去を追加）

```swift
final class LiveActivityService {
    static let shared: LiveActivityService
    private init()

    /// schedule.idごとに起動中のActivityを保持する（FR-13 Step7：同時間帯の複数スケジュールに
    /// 個別対応するため）
    private var activities: [String: Activity<TimeManagerActivityAttributes>] = [:]

    /// FR-13 Step5：ActivityAuthorizationInfo().areActivitiesEnabled
    var areActivitiesEnabled: Bool { get }

    /// FR-13 Step1：isProtectedTime=trueのスケジュールのstartTime到達時に呼び出す。
    /// pledgeが存在する場合はTimeManagerActivityAttributes.ContentStateに含める。
    /// 2026-08-11追加：ContentStateのrecordStatus/actualStartAt/actualEndAtは
    /// currentRecordState(scheduleId:dateKey:)（下記）から初期値を設定する
    /// （既にウィジェット/アプリ側で記録済み・進行中の場合、その状態を引き継ぐため）。
    /// 残り時間は`scheduledStartAt`/`scheduledEndAt`（絶対時刻）としてContentStateへ渡す
    /// （表示側がText/ProgressView(timerInterval:)でライブ更新するため。旧remainingMinutes: Intは廃止）。
    ///
    /// ⚠️ 2026-08-11バグ修正：`activities`辞書はこのクラスのインスタンスの生存期間中しか
    /// 保持されないメモリ上のキャッシュのため、アプリが一度完全終了して再起動すると空になる。
    /// Live Activity自体はアプリのプロセスと独立してロック画面に表示され続けるため、この辞書だけを
    /// 見て「まだ無いから新規作成」と判断すると、既に表示中のLive Activityに対して重複して
    /// Activity.requestしてしまい、2つのLive Activityが同時に表示される不具合になっていた
    /// （片方だけがスタート/ストップ操作を反映し、もう片方は古い状態のまま残る。ユーザー報告により
    /// 発覚）。プロセスをまたいで共有されるActivityKitのグローバルな一覧
    /// （`Activity<Attributes>.activities`）に既存のActivityがないか必ず先に確認し、あれば
    /// それを辞書へ復元して再利用する（新規作成しない）よう修正した。2026-08-12改訂：この
    /// 「既存のActivityがあるか」の判定を`activeActivity(for:)`（下記）経由に変更した。
    ///
    /// 2026-08-12追加：`activeActivity(for:)`が「既存Activityなし」と判定した直後（＝新規作成が
    /// 確定した直後）、`dismissLingeringActivity(for:)`（下記）を呼び、同じscheduleIdの前回完了分
    /// （`.ended`。5分後の自動消去待ち）が残っていれば即座に消去を試みる。「実績の記録し直し」時に
    /// 旧・新2枚のLive Activityが並んで見えるのを防ぐため（ユーザー要望。ただし`end()`済み
    /// Activityへの再度の`end()`呼び出しの効果はApple公式ドキュメントで明確に文書化されておらず、
    /// ベストエフォートの対応）
    func start(for schedule: Schedule) async throws

    /// 記録状態（recordStatus/actualStartAt/actualEndAt）のみを再取得して反映する（2026-08-11改訂：
    /// 残り時間はText(timerInterval:)等により端末側で自動更新されるようになったため、このメソッドが
    /// 担う役割ではなくなった。旧updateRemainingTimeから改名）。完了（.done）を検知した場合は
    /// 単なるupdateではなくendActivity(_:state:)（下記）で完了5分後の自動消去を設定して終了する。
    /// 2026-08-11バグ修正：start(for:)と同じくActivityKitのグローバルな一覧もフォールバックとして確認する。
    /// 2026-08-12改訂：`activeActivity(for:)`経由にした
    func refreshRecordState(for schedule: Schedule, now: Date = Date()) async

    /// FR-13 Step3：endTime到達時に呼び出す。2026-08-11追加：recordStatusが.inProgressの間は
    /// 終了させない（ストップボタンを消してしまうと記録を終えられなくなるため。requirements.md
    /// FR-13「Live Activity内での実施記録」Step6参照）。2026-08-11バグ修正：グローバルな一覧も
    /// フォールバックとして確認する。2026-08-12改訂：`activeActivity(for:)`経由にした
    func end(for schedule: Schedule) async

    /// 2026-08-11新設：記録済み（.done）の場合は実際の終了時刻から5分後に自動的に消えるよう
    /// dismissalPolicyを設定して終了する（ActivityUIDismissalPolicy.after(_:)）。それ以外は即座に終了する
    private func endActivity(_ activity: Activity<TimeManagerActivityAttributes>, state: TimeManagerActivityAttributes.ContentState) async

    /// フォアグラウンド復帰のたびに呼び出す追いつき処理（2026-07-30追加）。プッシュ通知・
    /// BGTaskScheduler等のサーバー基盤を持たないため、startTime/endTime到達の正確な検知は
    /// アプリ実行中の間しか保証できない（requirements.md FR-13の2026-07-30注記・ユーザー承認済み）。
    /// バックグラウンドで見逃した分をここでまとめて開始・更新・終了する。
    /// `protectedSchedulesToday`は呼び出し元が`FirestoreService.schedules(on:)`
    /// （scheduleExceptions反映済み）で絞り込んだ本日の`isProtectedTime`スケジュールを渡す
    /// （FR-13 Step6：`RootView.onForegroundActive()`から呼ばれる。3-3参照ではなくRootView自体）。
    /// 2026-08-12改訂：内部実装をprivateの`syncActivity(for:now:)`（新設）へ委譲し、下記
    /// `syncAfterRecordChange(for:now:)`と処理を共有するようにした
    func reconcile(protectedSchedulesToday: [Schedule], now: Date = Date()) async

    /// 2026-08-12新設：`HomeViewModel.startRecord/stopRecord/cancelRecord`から、Firestore書き込み
    /// 直後に呼び出す。以前は`HomeView`（アプリ内）での記録操作がLive Activityへ一切伝わらず、
    /// 次のフォアグラウンド復帰（`reconcile`）まで反映されなかった。内部的には`reconcile`と同じ
    /// `syncActivity(for:now:)`を1件だけ呼ぶ（`protectedTime`でないスケジュールは何もしない）
    func syncAfterRecordChange(for schedule: Schedule, now: Date = Date()) async

    /// 2026-08-12新設：`reconcile`・`syncAfterRecordChange`が共有する内部実装（時間帯に応じて
    /// start/refreshRecordState/endのいずれかを呼ぶ、旧`reconcile`のループ本体そのもの）
    private func syncActivity(for schedule: Schedule, now: Date) async

    /// ⚠️ 2026-08-12新設・バグ修正：「予定の実績を記録し直す」操作（完了済み→`startRecord`の
    /// 再利用によるやり直し）をしても、Live Activityが取り直しされない不具合が報告された。
    /// 原因は2点。①`LiveActivityRecordIntents.swift`の`LiveActivityRecordUpdater.applyStop`は
    /// ActivityKitのグローバル一覧を直接操作するため、このクラスの`activities`辞書は同期されず、
    /// 完了後も「既にendしたActivityへの参照」が辞書に残り続けていた。②WebSearchでApple公式
    /// ドキュメント・Developer Forumsを確認したところ、一度`.end()`したActivityは`ActivityState.ended`
    /// になり、それ以降`.update()`を呼んでも表示内容は変わらない（endから復活させる方法はなく、
    /// 再開するには`Activity.request()`で新規作成するしかない）。従来の`start(for:)`
    /// （2026-08-11修正時点）は`.ended`かどうかを見ずにscheduleId一致だけで「既存Activityあり」と
    /// 判断していたため、完了済み（`.ended`）のActivityを誤って「再利用可能」とみなし、
    /// `refreshRecordState`経由で`.update()`を呼ぶだけで終わり、新規Activityが作られていなかった。
    /// `activeActivity(for:)`は状態が`.active`のActivityのみを返すようにし、ローカル辞書に
    /// `.active`でない参照が残っていた場合はここで取り除く（副作用）。これにより`start(for:)`が
    /// 「既存Activityなし」と正しく判定し、`Activity.request()`で新規Activityを作成するようになる
    private func activeActivity(for scheduleId: String) -> Activity<TimeManagerActivityAttributes>?

    /// ⚠️ 2026-08-12新設：`start(for:)`が新規Activity作成を確定した直後に呼ぶ。同じscheduleIdの
    /// 残存Activity（この時点で`.active`でないことは呼び出し元で確認済み＝前回完了時の`.ended`）が
    /// あれば`dismissalPolicy: .immediate`で即座に消去を試みる。WebSearchでApple公式ドキュメント・
    /// Developer Forumsを確認したが「既にendしたActivityへ再度end()を呼んだ場合の挙動」は
    /// 明確に文書化されておらず、確実に効くという保証はない（`end`は非throwingのため、効かなかった
    /// 場合もクラッシュ・エラーにはならず、単に元々の5分後の自動消去がそのまま働く。実機での
    /// 効果確認が必要）
    private func dismissLingeringActivity(for scheduleId: String) async

    /// 2026-08-11新設：指定スケジュールの「現在の記録状態」を判定する。`WidgetRecordStore`
    /// （FR-20と共有。ウィジェット/Live Activity内操作で未同期の分）を`FirestoreService.shared.records`
    /// より優先する（タップ直後の見た目を優先し、フォアグラウンド復帰での同期完了を待たない）
    private func currentRecordState(scheduleId: String, dateKey: String) -> (status: RecordStatus, start: Date?, end: Date?) {
        if let pending = WidgetRecordStore.pendingRecord(scheduleId: scheduleId, dateKey: dateKey) {
            return (pending.actualEndAt == nil ? .inProgress : .done, pending.actualStartAt, pending.actualEndAt)
        }
        if let record = FirestoreService.shared.record(scheduleId: scheduleId, date: dateKey) {
            return (record.status, record.actualStartAt, record.actualEndAt)
        }
        return (.notStarted, nil, nil)
    }
}

enum LiveActivityServiceError: Error {
    case activitiesDisabled  // 呼び出し元はこれを無視してよい（エラー表示なし。FR-13 Step5）
    case requestFailed(Error)
}
```

`TimeManagerActivityAttributes`／`ContentState`は`Models/TimeManagerActivityAttributes.swift`に定義する
（2026-07-30訂正：当初`TimeManagerWidget/TimeManagerLiveActivity.swift`に定義していたが、実機ビルドで
`LiveActivityService`（`TimeManager`本体ターゲット）から「Cannot find type 'TimeManagerActivityAttributes'
in scope」というエラーが発生した。`TimeManagerWidget/`はWidget拡張ターゲット専用のソースパスで
メインアプリのターゲットには含まれないため、両ターゲットで使う型は既存の`WidgetScheduleEntry.swift`
等と同じく`Models/`に置く必要があった。`TimeManagerWidget`のソース設定は元々`Models/`フォルダ全体を
共有する構成のため、project.yml自体の変更は不要だった）。

#### 2-5-1. Live Activity内での実施記録（2026-08-11新設）

requirements.md FR-13「Live Activity内での実施記録」の技術設計。FR-20（ウィジェット内実施記録）と
同じ`WidgetRecordStore`（`Models/WidgetScheduleEntry.swift`）・`WidgetRecordSyncService`をそのまま
再利用する。iOS17以降限定（`AppIntent`を使うインタラクティブLive Activityの最小要件）。

```swift
// Models/TimeManagerActivityAttributes.swift（既存ファイルを拡張）
struct TimeManagerActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        // 2026-08-11・2回目改訂：remainingMinutes: Intを廃止し、絶対時刻の範囲に変更した。
        // Int方式はフォアグラウンド復帰時にしか更新されず、Live Activity表示中にアプリが
        // バックグラウンドのままだと数字が固定されたまま進まない不具合があった（ユーザー指摘で発覚）。
        // scheduledStartAt/scheduledEndAtを持たせることで、表示側がText(timerInterval:)/
        // ProgressView(timerInterval:)（iOS16以降の公式ライブ更新API）を使い、アプリの介入なしに
        // 端末側だけで正確にカウントダウンできるようにした
        var scheduledStartAt: Date
        var scheduledEndAt: Date
        var pledge: String?
        var recordStatus: RecordStatus
        var actualStartAt: Date?
        var actualEndAt: Date?
    }
    var title: String
    var scheduleId: String   // 記録操作の対象特定に必要
    var dateKey: String      // Record.dateと同じ形式（YYYY-MM-DD）
}
```

`LiveActivityService`（2-5参照）は`start(for:)`で`scheduledStartAt`/`scheduledEndAt`を
`schedule.startTime`/`endTime`から算出してセットする。旧`updateRemainingTime(for:now:)`は
残り時間を扱わなくなったため`refreshRecordState(for:now:)`に改名し、`recordStatus`/
`actualStartAt`/`actualEndAt`のみを再取得して反映する役割に変更した。

```swift
// Models/LiveActivityRecordIntents.swift（新規。TimeManager・TimeManagerWidget両ターゲットで共有）
import AppIntents
import ActivityKit

/// ⚠️ Apple Developer Forums #735382で確認済み：AppIntent.perform()がWidget Extensionの
/// プロセスで実行された場合、Activity<Attributes>.activitiesが常に空配列を返し、表示中の
/// Activityを直接更新できない。perform()をメインアプリのプロセスで実行させるには、同じ
/// AppIntent型をメインアプリのターゲットにも含める必要がある（FR-20のWidgetRecordStoreへの
/// 保存はプロセスに依存せず動作するため、こちらは従来どおり実行される）
@available(iOS 17.0, *)
struct StartLiveActivityRecordIntent: AppIntent {
    static var title: LocalizedStringResource = "記録を開始"
    @Parameter(title: "scheduleId") var scheduleId: String
    @Parameter(title: "dateKey") var dateKey: String

    init() {}
    init(scheduleId: String, dateKey: String) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        WidgetRecordStore.upsertStart(scheduleId: scheduleId, dateKey: dateKey, at: now)
        await LiveActivityRecordUpdater.applyStart(scheduleId: scheduleId, at: now)
        return .result()
    }
}

@available(iOS 17.0, *)
struct StopLiveActivityRecordIntent: AppIntent {
    static var title: LocalizedStringResource = "記録を終了"
    @Parameter(title: "scheduleId") var scheduleId: String
    @Parameter(title: "dateKey") var dateKey: String

    init() {}
    init(scheduleId: String, dateKey: String) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        WidgetRecordStore.markStop(scheduleId: scheduleId, dateKey: dateKey, at: now)
        await LiveActivityRecordUpdater.applyStop(scheduleId: scheduleId, at: now)
        return .result()
    }
}

/// 表示中のActivityを直接検索し即座にContentStateを更新する（タップ直後の見た目を更新するため。
/// Firestoreへの永続化はWidgetRecordSyncService.reconcilePendingRecords()が別途行う）
@available(iOS 17.0, *)
enum LiveActivityRecordUpdater {
    static func applyStart(scheduleId: String, at date: Date) async {
        guard let activity = matchingActivity(scheduleId: scheduleId) else { return }
        var state = activity.content.state
        state.recordStatus = .inProgress
        state.actualStartAt = date
        state.actualEndAt = nil
        await activity.update(ActivityContent(state: state, staleDate: nil))
    }

    // 2026-08-11追加：完了5分後にLive Activityが自動的に消えるようユーザーから要望があり、
    // updateではなくend(_:dismissalPolicy:)を呼ぶよう変更した。ActivityUIDismissalPolicy.after(_:)は
    // 「指定日時」と「終了から4時間後」のいずれか早い方で消去される公式仕様（Apple Developer
    // Documentationで確認済み）
    static func applyStop(scheduleId: String, at date: Date) async {
        guard let activity = matchingActivity(scheduleId: scheduleId) else { return }
        var state = activity.content.state
        state.recordStatus = .done
        state.actualEndAt = date
        await activity.end(
            ActivityContent(state: state, staleDate: nil),
            dismissalPolicy: .after(date.addingTimeInterval(5 * 60))
        )
    }

    // ⚠️ 2026-08-19修正（Phase 7ループ2周目・コードレビュー🟡）：`LiveActivityService.activeActivity(for:)`
    // （2-5節参照）は「`.ended`のActivityへ`update()`しても表示が反映されない」不具合（2026-08-12発覚）
    // への対応として`.active`状態のみを返すよう改修済みだが、このメソッドは同じ不具合クラスを
    // 再現し得る書き方のまま残っていた（現状はView側のガードにより実害はないが、再発防止のため揃える）
    private static func matchingActivity(scheduleId: String) -> Activity<TimeManagerActivityAttributes>? {
        Activity<TimeManagerActivityAttributes>.activities.first {
            $0.attributes.scheduleId == scheduleId && $0.activityState == .active
        }
    }
}
```

project.ymlの変更は不要（`Models/`フォルダ全体が`TimeManager`本体ターゲット・`TimeManagerWidget`
ターゲットの双方に既に共有されているため、新規ファイルを`Models/`に置くだけで両ターゲットに含まれる）。

```swift
// TimeManagerWidget/TimeManagerLiveActivity.swift（2026-08-11・3回目改訂：3案のモックアップ比較を
// 経て「タイマー中心・円環プログレス」案を採用。円環プログレスはiOS16以降のAPIのため
// @availableゲート不要〔全ユーザーに提供〕。ボタンのみiOS17以降でゲートする）
@ViewBuilder
private func liveActivityRing(state: TimeManagerActivityAttributes.ContentState) -> some View {
    if state.recordStatus == .done {
        Image(systemName: "checkmark.circle.fill")
            .resizable()
            .foregroundStyle(Color.appLeafText)
    } else {
        ProgressView(
            timerInterval: state.scheduledStartAt...state.scheduledEndAt,
            countsDown: true
        ) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.circular)
        .tint(state.recordStatus == .inProgress ? Color.appDuskText : Color.appLeaf)
    }
}

// 主表示（LockScreenView内）。記録中はストップウォッチ（実際の経過時間）を主役にし、
// 予定終了までの残り時間は小さく併記する（ユーザーがAskUserQuestionで選択した方針）
@ViewBuilder
private var primaryContent: some View {
    switch state.recordStatus {
    case .notStarted:
        HStack(spacing: 4) {
            Text("残り").foregroundStyle(Color.appInkMuted)
            Text(timerInterval: state.scheduledStartAt...state.scheduledEndAt, countsDown: true)
        }
        .font(.appFont(.title3, weight: .bold).monospacedDigit())
    case .inProgress:
        VStack(alignment: .leading, spacing: 2) {
            if let start = state.actualStartAt {
                Text(timerInterval: start...start.addingTimeInterval(24 * 60 * 60), countsDown: false)
                    .font(.appFont(.title, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.appDuskText)
            }
            HStack(spacing: 4) {
                Text("経過中・残り")
                Text(timerInterval: state.scheduledStartAt...state.scheduledEndAt, countsDown: true)
            }
            .font(.appFont(.caption2, weight: .regular).monospacedDigit())
            .foregroundStyle(Color.appInkMuted)
        }
    case .done:
        if let start = state.actualStartAt, let end = state.actualEndAt {
            HStack(spacing: 6) {
                Text("実績").font(.appFont(.caption2, weight: .bold)).tracking(1.5).foregroundStyle(Color.appInkMuted)
                Text(start.formatted(.dateTime.hour().minute()))
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.appInkFaint)
                Text(end.formatted(.dateTime.hour().minute()))
            }
            .font(.appFont(.title3, weight: .bold).monospacedDigit())
            .foregroundStyle(Color.appInk)
        }
    }
}

// スタート/ストップボタン（iOS17以降のみ）。実装本体はTimeManagerWidget/TimeManagerLiveActivity.swift参照
@available(iOS 17.0, *)
@ViewBuilder
private var actionButton: some View {
    switch state.recordStatus {
    case .notStarted:
        Button(intent: StartLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey)) {
            Text("スタート").font(.appFont(.footnote, weight: .bold))
        }
        .tint(Color.appLeaf)
    case .inProgress:
        Button(intent: StopLiveActivityRecordIntent(scheduleId: attributes.scheduleId, dateKey: attributes.dateKey)) {
            Text("ストップ").font(.appFont(.footnote, weight: .bold))
        }
        .tint(Color.appDuskText)
    case .done:
        EmptyView()
    }
}
```

Dynamic Islandの`.leading`／`compactLeading`／`minimal`には`liveActivityRing`の縮小版
（旧「誓」の位置）を、`.trailing`／`compactTrailing`には常時`Text(timerInterval:)`のライブ
カウントダウンを配置する（実装詳細は同ファイル参照）。

### 2-6. `GeminiClient`（FR-16/17/18の共通基盤。2026-08-12：FR-12撤去に伴いFR-16/17/18の3件に変更）

```swift
final class GeminiClient {
    static let shared: GeminiClient
    private init()
    // 内部でFirebaseAI.firebaseAI(backend: .googleAI()).generativeModel(modelName:generationConfig:)を保持する

    /// 構造化出力（JSON Schema）でGemini APIを呼び出す共通メソッド。
    /// Firebase App Checkの検証はFirebaseAI SDKが自動的に付与するため呼び出し側での対応は不要。
    func generateStructuredContent<T: Decodable>(
        prompt: String,
        responseSchema: Schema,   // FirebaseAI SDKのSchema型で各FRのJSON Schemaを表現する
        as type: T.Type
    ) async throws -> T
}

enum GeminiClientError: Error {
    case appCheckFailed
    case invalidResponse   // レスポンスがresponseSchemaに一致しない
    case requestFailed(Error)
}
```

`AIFeedbackService`・`PledgeService`はこの`generateStructuredContent`経由でGemini APIを
呼び出す（`architecture.md`の設計方針どおり）。

> ⚠️ 2026-08-12撤去：本節にはかつて`ScheduleParserService`（FR-12。自然言語解析）の型定義を
> 記載していたが、Gemini API未接続のモックスタブ（固定レスポンスを返すのみ）のまま放置されて
> いたため、ユーザー要望によりフロント（`ScheduleFormView`の自然言語入力欄・「AIで解析」ボタン、
> `ScheduleFormViewModel.parseWithAI()`等）・バック（`ScheduleParserService.swift`自体）とも
> 削除した。FR-12の仕様（`ParsedScheduleResponse`のJSON Schema等）自体はrequirements.md側に
> 残してあるため、将来Gemini連携を再開する際はそちらを参照して本節相当のコードを再実装する。

### 2-8. `AIFeedbackService`（FR-16/17）

```swift
final class AIFeedbackService {
    static let shared: AIFeedbackService
    private init()

    /// FR-16 Step1〜2：直近4週間分のreason付きrecordsからコメントを生成する
    /// - Throws: `AIFeedbackError.failed`（呼び出し元はエラー時にAIコメント欄を非表示にする。FR-16 Step5）
    func generateExcuseComment(records: [Record], schedules: [Schedule]) async throws -> String

    /// FR-17 Step2〜3：直近4週間分のrecordsから週次弱点分析レポートを生成する
    /// - Throws: `AIFeedbackError.failed`（ERR-08）
    func generateWeeklyReport(records: [Record], schedules: [Schedule], categories: [Category]) async throws -> WeeklyReportResponse
}

enum AIFeedbackError: Error {
    case failed
}

/// FR-16 Step2のGemini構造化出力スキーマ
struct ExcuseCommentResponse: Decodable {
    var comment: String   // 100文字程度
}

/// FR-17 Step3のGemini構造化出力スキーマ
struct WeeklyReportResponse: Decodable {
    var weakestDay: String
    var weakestCategory: String
    var summary: String      // 150文字程度
    var suggestion: String   // 100文字程度
}
```

モックの`generateExcuseComment()`は引数なしで`Bool`を返す設計だが、本実装では呼び出し元
（`GardenViewModel`。2026-07-29：旧`ReviewViewModel`を統合）が`FirestoreService`から取得済みの
`records`/`schedules`を引数で渡す形に変更する（`AIFeedbackService`自身がFirestoreに依存しない
ようにするため。責務分離）。

### 2-9. `PledgeService`（FR-18）

```swift
final class PledgeService {
    static let shared: PledgeService
    private init()

    /// motivationTextがnilまたは空文字の場合はGemini呼び出しをスキップしnilを返す（FR-18 Step1の前提どおり）。
    /// Gemini呼び出しに失敗した場合はmotivationTextをそのままフォールバック値として返す（FR-18 Step6。例外を投げない）
    func generatePledge(motivationText: String?) async -> String?
}

/// FR-18 Step2のGemini構造化出力スキーマ
struct PledgeResponse: Decodable {
    var pledge: String   // 20文字程度
}
```

### 2-10. `ScreenTimeService`（FR-22。2026-07-29新規。2026-08-05：複数枠対応で全面改訂）

`FamilyControls`/`ManagedSettings`/`DeviceActivity`（いずれもAppleのシステムフレームワークで、
Firebase同様追加のパッケージ依存は不要）を扱う。他のServiceと異なり**Firestoreに直接依存しない**
（`TimeManagerWidget`・`TimeManagerScreenTimeMonitor`拡張と同じFirebase非依存方針。architecture.md
2.1参照）。呼び出し元（`RootView`）が`FirestoreService`から取得済みの`schedules`/`records`を
引数で渡す。

**永続化方針（2026-07-29決定）**：ユーザーが作成した「枠」（`AppLockFrame`）の配列一式を
**すべてApp Group共有のUserDefaultsに保存する**（Firestoreには保存しない）。`restrictedSelection`
（`FamilyActivitySelection`。Apple独自の不透明型でFirestoreへ直接送信できない）を含む以上、
枠を構成する他のフィールド（`baseBudgetMinutes`・`missedPenaltyMinutes`等）だけ切り出して
Firestore同期する構成は複雑さの割にメリットが薄い（個人利用・単一端末が前提のPhase 1）。

> ⚠️ 2026-08-05（複数枠対応・全面改訂）：単一の`DailyConfig`（対象アプリ・予算・ペナルティの
> 1セットのみ）から、**`AppLockFrame`の配列**（`active`/`draft`とも`[AppLockFrame]`）へ構造変更する。
> `DailyConfig`は`AppLockFrame`に置き換わり、新たに`id: UUID`（枠の識別子）・`mode`
> （`timeLimitOnly`/`timeLimitWithDelay`）を持つ。`missedPenaltyMinutes`は`mode`が
> `timeLimitOnly`の場合`nil`を許容する`Int?`に変更する（requirements.md FR-22入力セクション参照）。
> 「今日ぶんの設定は変更不可・編集は翌日から反映」（2026-07-30決定）という挙動自体は維持し、
> **`active`/`draft`の2セット構造は配列まるごと単位で昇格する**（個々の枠だけを先行して
> activeへ昇格させる仕組みは持たない）。
>
> **既存データへの影響**：`ScreenTimeSettings`のJSON構造が変わるため、既存にApp Group保存済みの
> 設定は初回読込時にデコードに失敗し`nil`扱いとなり、デフォルト値（空配列）へ一度リセットされる
> （個人利用のみのPhase 1のため移行コードは書かず、2026-07-30の前例と同じ方針でユーザー承認の
> うえ許容する）。

```swift
/// UserDefaults(suiteName: "group.com.hoshikenta.timemanager")にJSON encodeして保存する
/// 永続化用の値型（4-1参照）。ScreenTimeServiceとTimeManagerScreenTimeMonitor/
/// TimeManagerActivityReport拡張の全てが読む（2026-08-05：frames配列構成に変更）
struct ScreenTimeSettings: Codable {
    /// 今日ロック中の確定設定。監視・シールド・残り時間ゲージのfilterはすべてこちらを参照する
    var active: [AppLockFrame]
    /// 編集中の下書き設定。SCR-12の枠一覧・枠追加/編集モーダルの操作はすべてこちらを更新する
    var draft: [AppLockFrame]
    /// activeがどの日付（YYYY-MM-DD）向けに確定したものか。nilは初回未確定（初回起動時は
    /// 必ずdraft→activeの昇格が発生し、初期設定がそのまま当日から有効になる）
    var activeDateKey: String?
    /// ScreenTimeService.applyTodayAllowances()が直近に計算した「枠ごとの今日の許容時間」。
    /// TimeManagerActivityReport拡張（7-5参照）がここから読み込み、本日の実使用時間との
    /// 差分（残り時間）を枠ごとに計算する（2026-08-05：単一Int?から枠ごとの配列に変更）
    var todayAllowanceByFrameId: [FrameAllowance]
    /// `DeviceActivityCenter.startMonitoring`を最後に全枠分登録した日付キー（YYYY-MM-DD）。2026-07-31新設。
    /// 同じ日には1回だけ全枠まとめて登録するためのガードに使う（下記`applyTodayAllowances()`の⚠️参照。
    /// 2026-08-05：全体で1つのガードのまま維持する。枠単位のガードにはしない）
    var monitoringRegisteredDateKey: String?

    static let `default` = ScreenTimeSettings(
        active: [], draft: [], activeDateKey: nil,
        todayAllowanceByFrameId: [], monitoringRegisteredDateKey: nil
    )
}

/// 「1. 時間制限のみ」「2. 時間制限−遅れ時間」（2026-08-05新設）
enum AppLockMode: String, Codable {
    case timeLimitOnly
    case timeLimitWithDelay
}

/// 対象アプリ・モード・予算・ペナルティの1セット＝「枠」（2026-08-05新設。旧`DailyConfig`を
/// 置き換える）。active/draftどちらの配列要素にも共通の形。`Equatable`（2026-08-07追加）：
/// `AppLockViewModel.pendingChange(for:)`が同idのactive/draft枠を比較するために使う
struct AppLockFrame: Codable, Identifiable, Equatable {
    var id: UUID
    var mode: AppLockMode
    var restrictedSelection: FamilyActivitySelection  // FamilyControlsがCodable準拠を提供する
    var baseBudgetMinutes: Int
    /// modeが.timeLimitWithDelayの場合のみ使用する（.timeLimitOnlyの場合はnil）
    var missedPenaltyMinutes: Int?
    /// この枠が制限を適用する曜日（2026-08-07新設）。`Weekday`はFR-03で既に定義済みの型を
    /// そのまま再利用する（新規の曜日型は作らない）。1件以上必須（ERR-19）。
    /// デフォルトは全曜日（毎日ロック、既存挙動と後方互換）
    ///
    /// ⚠️ 2026-08-08修正（実機ビルドで発覚）：`Weekday`はもともと`Models/Schedule.swift`にのみ
    /// 定義されていたが、`TimeManagerScreenTimeMonitor`/`TimeManagerActivityReport`の各拡張
    /// ターゲットはproject.ymlで`Schedule.swift`全体ではなく`ScreenTimeSettings.swift`のみを
    /// 共有していたため、`activeWeekdays: Set<Weekday>`を追加した時点で拡張側が`Weekday`を
    /// 解決できず「Cannot find type 'Weekday' in scope」でビルド失敗した（`AppLockFrame`の
    /// `Codable`/`Equatable`合成も連鎖的に失敗）。`RepeatType`・`Schedule`本体等の不要な依存を
    /// 拡張側に持ち込まないよう、`Weekday`単体を`Models/Weekday.swift`へ切り出し、project.ymlの
    /// 両拡張ターゲットのsourcesに追加して解消した（`WeekdaySelector`の共有と同じ考え方）
    var activeWeekdays: Set<Weekday>

    /// 「枠を追加」モーダルの初期値生成（2026-08-05新設。2026-08-07：activeWeekdaysのデフォルトを追加）
    static func makeNew(mode: AppLockMode) -> AppLockFrame {
        AppLockFrame(
            id: UUID(),
            mode: mode,
            restrictedSelection: FamilyActivitySelection(),
            baseBudgetMinutes: 60,
            missedPenaltyMinutes: mode == .timeLimitWithDelay ? 60 : nil,
            activeWeekdays: Set(Weekday.allCases)
        )
    }
}

/// 枠ごとの「今日の許容時間」計算結果（2026-08-05新設）。前日の遅れ計算はFirestoreの
/// `schedules`/`records`に依存するため`AppLockFrame`自体には持たせず、計算結果のみを
/// 別配列として`ScreenTimeSettings`に保持する
struct FrameAllowance: Codable {
    var frameId: UUID
    var todayAllowanceMinutes: Int
}

/// 前日の「約束の時間」1件ぶんの遅れ内訳（2026-07-30新設。SCR-12の各枠カードの表示専用）。
/// Firestoreの`schedules`/`records`から導出する main app 専用の値のため、App Groupへの
/// 永続化は行わない（`ScreenTimeService`の`@Published`のみで保持し、毎回のフォアグラウンド
/// 復帰時に再計算すればよい。拡張側は参照しないため`Codable`不要）
struct DelayBreakdownItem: Identifiable {
    var id: String { scheduleId }
    var scheduleId: String
    var title: String
    var isCompleted: Bool
    /// 完了時：実際の遅れ分数（0以上）。未完了時：計上されたmissedPenaltyMinutes
    var delayMinutes: Int
}

> ⚠️ 2026-07-30（実機確認で発見・バグ修正）：実機で①権限を「拒否」してもアプリロック画面が
> 「未リクエスト」画面（`notDetermined`）のまま切り替わらない、②一度「許可」した後でもアプリを
> 1回落として再起動すると再び「権限をリクエスト」ボタンが表示される、という2つの不具合が
> 見つかった。WebSearchで調査した結果、[Apple Developer Forums #747915「Family Controls:
> authorizationStatus and requestAuthorization beyond dysfunctional」](https://developer.apple.com/forums/thread/747915)で同一の不具合が複数報告されており、
> `AuthorizationCenter.authorizationStatus`が決定後も正しく更新されないApple側の既知の不具合
> （2025年時点で未修正）と判明した。requirements.md NF-07に制約として追記済み。以下3点の回避策で
> 対応する：①`requestAuthorizationIfNeeded()`の成功/例外という自分自身の呼び出し結果を正として
> `authorizationStatus`を直接設定する（`AuthorizationCenter.shared.authorizationStatus`の
> 再読み込みには依存しない）、②`AuthorizationCenter.shared`自体が`@Published var
> authorizationStatus`を持つ`ObservableObject`であることを利用し継続購読する、③過去に一度でも
> リクエスト済みなのに`.notDetermined`を示している場合、フォアグラウンド復帰のたびにサイレントに
> 再リクエストして自己修復を試みる（`RootView.onForegroundActive()`から
> `refreshAuthorizationStatusIfNeeded()`を呼ぶ。7-4節参照）。**教訓**：Apple公式フォーラムの検索が
> 今回もWeb検索で一次情報にたどり着けたケースで、フレームワーク自体の既知の不具合を実装の不具合と
> 誤診しないよう、まず公式フォーラムで同一症状の報告がないか確認すべきだった。

@MainActor
final class ScreenTimeService: ObservableObject {
    static let shared = ScreenTimeService()
    private let deviceActivityCenter = DeviceActivityCenter()
    private var authorizationStatusCancellable: AnyCancellable?
    /// 過去に一度でも「権限をリクエスト」を実行済みか（2026-07-30追加。下記の既知の不具合対応でのみ
    /// 使う。App Groupではなく端末ローカルのUserDefaults.standardでよい）
    private static let hasRequestedAuthorizationKey = "hasRequestedScreenTimeAuthorization"

    private init() {
        settings = ScreenTimeSettings.loadFromAppGroup() ?? .default
        authorizationStatus = AuthorizationCenter.shared.authorizationStatus
        // 継続購読のセットアップ（下記の2026-07-30追記参照）
        authorizationStatusCancellable = AuthorizationCenter.shared.$authorizationStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.authorizationStatus = status }
    }

    /// FamilyControlsのAuthorizationStatus（.notDetermined/.denied/.approved）
    @Published private(set) var authorizationStatus: AuthorizationStatus
    /// SCR-12が読み書きする現在の設定値（UserDefaultsとミラーする）
    @Published private(set) var settings: ScreenTimeSettings
    /// SCR-12の各枠カードが表示する前日の遅れ内訳。枠id→内訳（2026-08-05：単一枠から辞書に変更。
    /// App Group非経由。DelayBreakdownItemはFirestore由来の値のため引き続き非Codable）
    @Published private(set) var yesterdayDelayBreakdownByFrameId: [UUID: [DelayBreakdownItem]] = [:]

    /// SCR-12「権限をリクエスト」タップ時
    func requestAuthorizationIfNeeded() async {
        UserDefaults.standard.set(true, forKey: Self.hasRequestedAuthorizationKey)
        // AuthorizationCenter.shared.requestAuthorization(for: .individual) を呼び、
        // 成功なら.approved・例外なら.deniedを直接authorizationStatusへ設定する（下記の
        // 既知の不具合対応で`AuthorizationCenter.shared.authorizationStatus`の再読み込みには
        // 依存しない）
    }

    /// アプリのフォアグラウンド復帰のたび（RootView.onForegroundActive()）に呼ぶ（2026-07-30追加）。
    /// 過去に一度でもリクエスト済みなのに現在`.notDetermined`を示している場合のみサイレントに
    /// `requestAuthorizationIfNeeded()`を再実行する（初回ユーザーには自動でシステムダイアログを
    /// 出さないよう、hasRequestedAuthorizationKeyのフラグで確実にガードする）
    func refreshAuthorizationStatusIfNeeded() async {
        guard UserDefaults.standard.bool(forKey: Self.hasRequestedAuthorizationKey),
              authorizationStatus == .notDetermined else { return }
        await requestAuthorizationIfNeeded()
    }

    /// SCR-12「枠を追加/編集」モーダルの「確定」タップ時（2026-08-05新設）。idが既存のdraft枠と
    /// 一致すれば更新、しなければ新規追加として末尾に追加する。draftのみ更新しUserDefaultsへ
    /// 即書き出す。今日のactive・監視には一切影響しない（2026-07-30の既存方針を踏襲）
    func upsertDraftFrame(_ frame: AppLockFrame) {
        if let index = settings.draft.firstIndex(where: { $0.id == frame.id }) {
            settings.draft[index] = frame
        } else {
            settings.draft.append(frame)
        }
        settings.saveToAppGroup()
    }

    /// SCR-12「枠を追加/編集」モーダルの「削除」タップ時（2026-08-05新設）
    func deleteDraftFrame(id: UUID) {
        settings.draft.removeAll { $0.id == id }
        settings.saveToAppGroup()
    }

    /// ERR-17の重複判定（2026-08-05新設）。`FamilyActivityPicker`が返した選択を、編集中の枠
    /// （`excludingFrameId`。新規追加中はnil）以外のdraft枠のトークン集合と突き合わせる。
    /// 技術前提「名前付きManagedSettingsStoreの上限」参照。ピッカー自体は事前フィルタできないため
    /// 選択後にこの判定を呼び、trueならERR-17を表示し「確定」ボタンを無効化する（呼び出し元＝
    /// AppLockViewModel／SCR-12「枠を追加/編集」モーダル）
    func hasDuplicateTokens(_ selection: FamilyActivitySelection, excludingFrameId: UUID?) -> Bool {
        let otherFrames = settings.draft.filter { $0.id != excludingFrameId }
        let otherApps = otherFrames.reduce(into: Set<ApplicationToken>()) {
            $0.formUnion($1.restrictedSelection.applicationTokens)
        }
        let otherCategories = otherFrames.reduce(into: Set<ActivityCategoryToken>()) {
            $0.formUnion($1.restrictedSelection.categoryTokens)
        }
        return !selection.applicationTokens.isDisjoint(with: otherApps)
            || !selection.categoryTokens.isDisjoint(with: otherCategories)
    }

    /// 前日の「約束の時間」1件ぶんの完了/未完了と実際の遅れ分数（2026-08-07新設）。
    /// `recalculateAndReschedule`が算出し、`computeAllowance(for:)`/`computeDelayBreakdown(for:)`
    /// が枠ごとの計算に再利用する（`missedPenaltyMinutes`は枠固有のため、ここでは未完了時の
    /// 代入値そのものではなく「未完了だった」という事実のみを保持する）
    private struct YesterdayScheduleOutcome {
        var scheduleId: String
        var title: String
        /// 完了時：実際の遅れ分数（0以上）。未完了時：nil（呼び出し側が枠固有のmissedPenaltyMinutesを充てる）
        var completedDelayMinutes: Int?
    }
    /// 直近の`recalculateAndReschedule`で算出した前日の実施結果（2026-08-07新設）。
    /// 新規追加した枠を即座にactiveへ反映する際（`addFrameImmediately`）、RootViewから
    /// Firestoreデータを再度受け取らずに同じ「前日の遅れ」計算を再利用するためのキャッシュ
    private var yesterdayScheduleOutcomes: [YesterdayScheduleOutcome] = []

    /// FR-22 Step4：RootViewのscenePhase復帰時に呼び出す（7-4参照）。
    /// Step4.0のdraft→active昇格判定 → 前日の実施結果をキャッシュ → 枠ごとに今日の許容時間・
    /// 内訳を算出 → applyTodayAllowances()に委譲（2026-08-05：単一セットのループから枠単位の
    /// ループへ全面改訂。2026-08-07：前日データのキャッシュ化・枠ごとの計算を
    /// `computeAllowance(for:)`/`computeDelayBreakdown(for:)`に切り出し、新規追加時の
    /// 即時反映（`addFrameImmediately`）と処理を共通化）
    /// - Parameter yesterday: 前日の`Date`。`Record.delayMinutes(on:)`に渡し、実際の記録（前日）と
    ///   同じ暦日で予定時刻を組み立てる（2026-07-30バグ修正の経緯は変更なし。`on:`省略＝今日の
    ///   日付で呼び出すと完了済みの回の遅れが常に負値になり`max(0, ...)`で常に0扱いにクランプ
    ///   される不具合があったため、`yesterday`を明示的に渡す）
    func recalculateAndReschedule(yesterdaysProtectedSchedules: [Schedule], yesterday: Date, records: [Record]) async {
        // 0.（2026-07-30追加）settings.activeDateKey != 今日のdateKey の場合（初回起動でnilの場合を
        //    含む）、settings.active = settings.draft（配列まるごとコピー）とし、
        //    settings.activeDateKey = 今日のdateKey に更新する。一致する場合は何もしない
        //
        // 1.（2026-08-07新設）yesterdaysProtectedSchedulesの各回についてRecord.delayMinutes(...,
        //    on: yesterday)（4-1参照）を算出し、YesterdayScheduleOutcomeとしてyesterdayScheduleOutcomesに
        //    キャッシュする（枠に依存しない共通データ。missedPenaltyMinutesが枠固有のため、この時点では
        //    未完了時の代入値は決めずcompletedDelayMinutes=nilのままにする）
        //
        // 2.（2026-08-05改訂。2026-08-07：曜日ゲートを追加）settings.active の各枠について、
        //    computeDelayBreakdown(for:)（下記）で前日の遅れ内訳を算出する（曜日に関わらず常に算出。
        //    前日の実施結果を示す情報のため）。そのうえで、今日の曜日（Date().weekday。既存の
        //    Date+TimeManager.swift拡張を再利用）がframe.activeWeekdaysに含まれる場合のみ、
        //    computeAllowance(for:)で今日の許容時間を算出しFrameAllowanceに追加する。含まれない
        //    場合はFrameAllowanceを追加しない（＝今日は監視対象外。7-5のゲージ拡張が自動的に
        //    その枠のゲージを描画しなくなる）
        // 3. 2の結果をFrameAllowanceの配列としてsettings.todayAllowanceByFrameIdへ、
        //    DelayBreakdownItemの辞書としてyesterdayDelayBreakdownByFrameIdへ反映しsaveToAppGroup()を呼ぶ
        // 4. applyTodayAllowances() を呼ぶ
    }

    /// 枠1件ぶんの「今日の許容時間」を算出する（2026-08-07新設。recalculateAndReschedule()の
    /// ループとaddFrameImmediately()の両方から呼ばれる共通ロジック）
    private func computeAllowance(for frame: AppLockFrame) -> Int {
        switch frame.mode {
        case .timeLimitOnly:
            return frame.baseBudgetMinutes
        case .timeLimitWithDelay:
            let penalty = frame.missedPenaltyMinutes ?? 0
            let totalDelayMinutes = yesterdayScheduleOutcomes.reduce(0) { sum, outcome in
                sum + (outcome.completedDelayMinutes ?? penalty)
            }
            return max(0, frame.baseBudgetMinutes - totalDelayMinutes)
        }
    }

    /// 枠1件ぶんの「前日の遅れ内訳」を算出する（2026-08-07新設。timeLimitOnlyの枠には内訳がないため
    /// 空配列を返す）
    private func computeDelayBreakdown(for frame: AppLockFrame) -> [DelayBreakdownItem] {
        guard frame.mode == .timeLimitWithDelay else { return [] }
        let penalty = frame.missedPenaltyMinutes ?? 0
        return yesterdayScheduleOutcomes.map { outcome in
            DelayBreakdownItem(
                scheduleId: outcome.scheduleId,
                title: outcome.title,
                isCompleted: outcome.completedDelayMinutes != nil,
                delayMinutes: outcome.completedDelayMinutes ?? penalty
            )
        }
    }

    /// 枠ごとに算出済みの今日の許容時間に基づき、DeviceActivityCenterへの監視登録を枠ごとに
    /// 一括で行う共通処理。recalculateAndReschedule()からのみ呼ばれる（2026-08-05：単一セットの
    /// 処理から枠単位ループへ全面改訂。同日内の再登録ガードは既存どおり全体で1つのまま維持する）
    ///
    /// > ⚠️ 2026-07-31修正の経緯は複数枠対応後も変わらず有効：フォアグラウンド復帰のたびに
    /// > ガードなしで`startMonitoring`を呼び直すと、Apple Developer Forums（thread #710410等）で
    /// > 複数報告されている既知の挙動により、同じアクティビティ名での再登録がDeviceActivityの
    /// > 内部しきい値カウンタをリセットしてしまい、実際に許容時間を使い切ってもシールドが
    /// > 適用されない不具合が発生していた。`settings.monitoringRegisteredDateKey`に最後に
    /// > 全枠分をまとめて登録した日付を保存し、同じ日（`activeDateKey`）に対しては1回だけ
    /// > 全枠分の`startMonitoring`を呼ぶ（枠単位のガードにはしない。requirements.md Step4.3参照）。
    private func applyTodayAllowances() async {
        guard authorizationStatus == .approved else { return }
        guard settings.monitoringRegisteredDateKey != settings.activeDateKey else { return }
        for frame in settings.active {
            // 2026-08-07追加：今日がactiveWeekdaysに含まれない枠は、そもそもrecalculateAndReschedule()の
            // Step2でFrameAllowanceを追加していないため、この検索は自然にnilを返し監視を開始しない。
            // ここでは念のため既存のシールドが残っていないか明示的に解除する
            guard let allowance = settings.todayAllowanceByFrameId.first(where: { $0.frameId == frame.id })?.todayAllowanceMinutes
            else {
                stopMonitoringAndRemoveShield(frameId: frame.id)
                continue
            }
            registerMonitoring(for: frame, todayAllowanceMinutes: allowance)
        }
        settings.monitoringRegisteredDateKey = settings.activeDateKey
        settings.saveToAppGroup()
    }

    /// 枠1件ぶんの監視登録（2026-08-07新設。旧applyTodayAllowances()内のループ本体を切り出し、
    /// addFrameImmediately()の即時登録と共通化した）。対象アプリが空の枠は監視せずシールドを
    /// 解除する
    ///
    /// > ⚠️ 2026-08-18修正：ユーザーから「時間制限に達してもシールドがかからない」不具合の報告。
    /// > 「新規登録直後は起きないが、既存枠を編集した後（＝翌日0:00の`applyTodayAllowances()`
    /// > 経由の再登録を経た後）に起きる」という再現条件から、`applyTodayAllowances()`が日をまたぐ
    /// > たびに同じ`DeviceActivityName`（`frame.id`は編集しても不変）へ`stopMonitoring`を挟まず
    /// > `startMonitoring`を呼び直している点を疑った。2026-07-31修正時点の調査（Apple Developer
    /// > Forums thread #710410）では「再登録がしきい値カウンタをリセットする」という報告のみ
    /// > 確認していたが、今回さらにWebSearchで確認したところ、`DeviceActivityMonitor`が時間経過や
    /// > 再登録を経て`eventDidReachThreshold`が発火しなくなる「無効化」報告が複数の独立した
    /// > スレッドで見つかった（Apple Developer Forums thread #801035「DeviceActivityMonitor will
    /// > automatically become invalid」、thread #743007「DeviceActivityMonitor unreliable」等）。
    /// > いずれも決定的な原因はApple非公開のまま未解決だが、複数の開発者コミュニティ記事が
    /// > 「既存の監視を`stopMonitoring`で明示的に停止してから`startMonitoring`で登録し直す」方式を
    /// > 採用している（`stopMonitoring`は監視されていない名前に対しても安全に呼べる）。**確実に
    /// > 直る保証はない**（Apple非公開の内部実装に起因するベストエフォートの対応）が、「登録済みの
    /// > activity名の上に無条件で再度startMonitoringを重ねる」という現状のコードが唯一の疑わしい
    /// > 導線であり、`stopMonitoring`を挟むことで少なくともこの導線由来のリスクは除去できるため
    /// > 実施する
    private func registerMonitoring(for frame: AppLockFrame, todayAllowanceMinutes: Int) {
        let hasTargets = !frame.restrictedSelection.applicationTokens.isEmpty
            || !frame.restrictedSelection.categoryTokens.isEmpty
        guard hasTargets else {
            stopMonitoringAndRemoveShield(frameId: frame.id)
            return
        }
        // 2026-08-18追加：deviceActivityCenter.stopMonitoring([.forFrame(frame.id)]) を先に呼び、
        // 同じactivity名への再登録が既存の監視状態と衝突しないようにしてから
        // DeviceActivitySchedule(当日0時〜24時, repeats: true) と
        // DeviceActivityEvent(applications: frame.restrictedSelection.applicationTokens,
        // categories: frame.restrictedSelection.categoryTokens,
        // threshold: DateComponents(minute: todayAllowanceMinutes)) を
        // deviceActivityCenter.startMonitoring(.forFrame(frame.id), ...) で登録する
    }

    /// requirements.md FR-22 Step2.3（2026-08-07改訂）：「枠を追加」モーダルで**新規**の枠を
    /// 確定したときに呼ぶ。既存枠の編集・削除（`upsertDraftFrame`/`deleteDraftFrame`）とは異なり、
    /// `draft.frames`だけでなく`active.frames`にも即座に追加し、その場で今日の許容時間を算出して
    /// 監視登録まで行う（他の既に登録済みの枠には一切影響しない）。制限を**増やすだけ**の操作の
    /// ため、翌日0:00までの反映待ちにしない（既存枠の編集・削除は制限を緩める／外しうるため、
    /// 引き続き`upsertDraftFrame`/`deleteDraftFrame`のみを使いdraftへの反映に留める）。
    /// `applyTodayAllowances()`の全体ガード（`monitoringRegisteredDateKey`）とは独立した経路のため、
    /// 同じ日に他の枠が既に登録済みかどうかに関わらず必ず実行される
    func addFrameImmediately(_ frame: AppLockFrame) {
        settings.draft.append(frame)
        settings.active.append(frame)
        yesterdayDelayBreakdownByFrameId[frame.id] = computeDelayBreakdown(for: frame)
        // 2026-08-07追加：今日がactiveWeekdaysに含まれない場合は許容時間の算出・監視登録を行わない
        // （＝今日は監視対象外のまま追加される。明日以降、対象曜日になった日から自動的に監視が始まる）
        guard frame.activeWeekdays.contains(Date().weekday) else {
            settings.saveToAppGroup()
            return
        }
        let allowance = computeAllowance(for: frame)
        settings.todayAllowanceByFrameId.append(FrameAllowance(frameId: frame.id, todayAllowanceMinutes: allowance))
        settings.saveToAppGroup()
        guard authorizationStatus == .approved else { return }
        registerMonitoring(for: frame, todayAllowanceMinutes: allowance)
    }

    /// 指定した1枠分の監視停止とシールド解除を必ず同時に行う（architecture.md 2.1で確定した
    /// 既知の不具合対策を枠単位に適用したもの。2026-08-05：単一メソッドから枠id引数化）
    private func stopMonitoringAndRemoveShield(frameId: UUID) {
        // deviceActivityCenter.stopMonitoring([.forFrame(frameId)])
        // let store = ManagedSettingsStore(named: .forFrame(frameId))
        // store.shield.applications = nil
        // store.shield.applicationCategories = nil
    }

    /// active全枠分の監視停止とシールド解除。権限が取り消された場合等に使う
    /// （2026-08-05新設。旧`stopMonitoringAndRemoveShield()`の全枠版）
    func stopMonitoringAndRemoveAllShields() {
        for frame in settings.active {
            stopMonitoringAndRemoveShield(frameId: frame.id)
        }
    }
}
```

**枠ごとの`DeviceActivityName`・`ManagedSettingsStore.Name`の生成規則（2026-08-05：単一固定値から
枠ごとの生成方式へ全面改訂）**：

```swift
extension DeviceActivityName {
    /// 2026-08-05：単一固定値screenTimeRestrictionを廃止し、枠idから一意に生成する方式へ変更
    static func forFrame(_ id: UUID) -> Self { Self("appLockFrame_\(id.uuidString)") }
    /// 逆変換。DeviceActivityMonitorExtension（7-3参照）が発火元のactivityから対象の枠idを
    /// 復元するために使う
    var frameId: UUID? {
        guard rawValue.hasPrefix("appLockFrame_") else { return nil }
        return UUID(uuidString: String(rawValue.dropFirst("appLockFrame_".count)))
    }
}

extension DeviceActivityEvent.Name {
    /// 変更なし。枠をまたいで共通のイベント名でよい（発火元の枠はDeviceActivityName側で判別できる）
    static let budgetExceeded = Self("budgetExceeded")
}

extension ManagedSettingsStore.Name {
    /// 2026-08-05新設：枠ごとに専用の名前付きストアを割り当てる（技術前提「名前付き
    /// ManagedSettingsStoreの上限」参照。上限50に対し枠は最大10のため余裕がある）
    static func forFrame(_ id: UUID) -> Self { Self("appLockFrame_\(id.uuidString)") }
}
```

これらは`ScreenTimeService`と`DeviceActivityMonitorExtension`（7章参照）の双方から参照できる場所
（`Models/`配下、Firebase非依存）に定義する。

**（2026-07-30追加）`DeviceActivityReport.Context`の固定値**：同じ理由で
`extension DeviceActivityReport.Context { static let remainingScreenTime = Self("remainingScreenTime") }`も
同ファイル（`Models/ScreenTimeSettings.swift`）に定義する。`AppLockView`（メインアプリ）と
`RemainingScreenTimeReport`（`TimeManagerActivityReport`拡張。7-5参照）の双方から参照するため。
`DeviceActivityReport.Context`は「`DeviceActivity`と`SwiftUI`を両方importしたときだけ見える
クロスインポート・オーバーレイAPI」（実機ビルドで判明。7-5参照）のため、
このファイルにも`import SwiftUI`の追加が必要。

---

## 3. View / ViewModel 構成

モックで実装済みのSwiftUI View・ViewModelの構成をそのまま本実装でも使用する
（`architecture.md`のディレクトリ構成・basic_design.mdのSCR-ID対応から変更なし）。
本セクションでは、Service層が「同期・無例外のスタブ」から「`async throws`」に変わることに伴う、
各ViewModelの変更点のみを列挙する。

### 3-1. View / ViewModel対応表

| SCR-ID | View | ViewModel | 対応FR |
|---|---|---|---|
| SCR-01 | `LoginView` | `AuthViewModel` | FR-01 |
| SCR-02 | `OnboardingView` | （なし。`ScheduleFormViewModel`を内包） | FR-02 |
| SCR-03 | `HomeView` | `HomeViewModel` | FR-04/FR-09/FR-14 |
| SCR-04 | `ScheduleFormView` | `ScheduleFormViewModel` | FR-03/FR-04/FR-18（2026-08-12：FR-12は撤去） |
| SCR-05 | `CalendarView` | `CalendarViewModel` | FR-05 |
| ~~SCR-06~~ | ~~`ReviewView`~~ | （2026-07-29廃止。`ReviewViewModel`ごとSCR-10`GardenViewModel`に統合） | - |
| SCR-07 | `CategoryManagementView` | `CategoryViewModel` | FR-11 |
| ~~SCR-08~~ | ~~`ScheduleDetailView`~~ | （2026-07-22廃止。`FirestoreService`を直接購読していたが`ScheduleFormView.swift`の編集モードに統合済み） | - |
| SCR-09 | `ExcuseRecordView` | `ExcuseViewModel` | FR-15 |
| SCR-10 | `GardenView`（タブラベルは2026-07-29より「振り返り」） | `GardenViewModel` | FR-21（2026-07-23追加。タブバーに新設）・FR-14・FR-10/FR-16/FR-17（2026-07-29：旧SCR-06`ReviewView`/`ReviewViewModel`を統合） |
| SCR-11 | `SettingsView` | （なし。`AuthViewModel`をEnvironmentObjectとして参照。遅れ計算方法の選択は`@State`＋確認モーダル経由で`DelayCalculationMode.draft`を更新する。2026-08-01・2回目改訂：当初`@AppStorage`直結だったが確認モーダルを挟むため`@State`＋`.onChange`方式に変更） | FR-11（導線のみ。2026-07-29：FR-22セクションをSCR-12へ移動し元の最小構成に戻る）・FR-23（2026-08-01追加：遅れ時間の計算方法設定） |
| SCR-12 | `AppLockView`（2026-07-29新設） | `AppLockViewModel`（2026-07-29新規。旧`SettingsViewModel`を改名） | FR-22（2026-07-29：SCR-11から移動） |
| LA-01 | `TimeManagerLiveActivity`（Widget Extension） | - | FR-13/FR-18 |
| - | `MainTabView` | `TabRouter` | タブ構成・言い訳記録の自動表示 |
| - | `RootView` | `AuthViewModel` | 起動時ルーティング（FR-01 Step1） |

### 3-2. ViewModelごとの本実装での変更点

#### `AuthViewModel`

```swift
@Published var errorMessage: String?   // 新規追加（2-2参照）。ERR-01の文言を設定する
```

`signInWithApple()`は`do/catch`で`AuthServiceError`を処理し、`.cancelled`のときは何もせず、
それ以外は`errorMessage`にERR-01文言を設定する。成功時は`FirestoreService.shared.startListening(uid:)`を
呼び出してから`isSignedIn = true`にする。

#### `HomeViewModel`（2026-07-29改訂：FR-09開始・終了2段階記録に対応）

> 2026-10-28：下記の`Date().dateKey`を記録対象にするコード例は旧実装の履歴。現行契約はSection 10で、表示日／現在日時／occurrence開始日を分離し、記録・取消・Live Activityへ元開始日を渡す。

```swift
@Published private(set) var isOffline: Bool = false                    // FirestoreService.isOfflineを購読して反映
@Published private(set) var notificationPermissionDenied: Bool = false // 新規追加。ERR-13バナー用（下記参照）
```

`init`または`onAppear`相当のタイミングで`NotificationService.shared.authorizationStatus`
（2-4）を確認し、`.denied`の場合に`notificationPermissionDenied = true`とする。`HomeView`は
既存の`showOfflineBanner`と同じ表示位置で、このプロパティに応じてERR-13のバナー
（「通知が許可されていないため、リマインドは届きません。設定アプリから許可してください」）を表示する。

**旧`toggleStatus(for:)`・`delayBadge(for:)`を廃止し、以下に置き換える**（2-3の`FirestoreService`
4メソッド分割に対応）。いずれも既存の`BackgroundTaskRunner.run(name:)`パターン（バックグラウンド
遷移中も書込み・通知処理を完了させる）を踏襲する。

```swift
func startRecord(for schedule: Schedule) {
    BackgroundTaskRunner.run(name: "startRecord") { [firestoreService] in
        let now = Date()
        WidgetRecordStore.upsertStart(scheduleId: schedule.id, dateKey: now.dateKey, at: now)
        try? await firestoreService.startRecord(scheduleId: schedule.id, date: now.dateKey)
        await LiveActivityService.shared.syncAfterRecordChange(for: schedule)
    }
}

func stopRecord(for schedule: Schedule) {
    BackgroundTaskRunner.run(name: "stopRecord") { [firestoreService] in
        let dateKey = Date().dateKey
        try? await firestoreService.stopRecord(scheduleId: schedule.id, date: dateKey)
        WidgetRecordStore.remove(scheduleId: schedule.id, dateKey: dateKey)
        await LiveActivityService.shared.syncAfterRecordChange(for: schedule)
    }
}

func cancelRecord(for schedule: Schedule) {
    BackgroundTaskRunner.run(name: "cancelRecord") { [firestoreService] in
        let dateKey = Date().dateKey
        try? await firestoreService.cancelRecord(scheduleId: schedule.id, date: dateKey)
        WidgetRecordStore.remove(scheduleId: schedule.id, dateKey: dateKey)
        await LiveActivityService.shared.syncAfterRecordChange(for: schedule)
    }
}
```

> ⚠️ 2026-07-30廃止：旧`resetRecord(for:)`（完了済みバッジの再タップで未着手に戻す用）は、
> 呼び出し元だった`StartStopButton`のタップ操作自体が廃止されたため削除した。FR-09新Step7
> 「実績のやり直し」（`RecordDetailPanel`）は既存の`startRecord(for:)`をそのまま再利用する
> （`onRestart: onStart`としてクロージャを使い回すだけで、`HomeViewModel`への追加は不要）。

> ⚠️ 2026-08-12・2回目のバグ修正：アプリ側（本メソッド群）でスタートした記録をLive Activity
> 自身のストップボタンで止めても、Firestoreに反映されない不具合が発覚した。`StopLiveActivityRecordIntent`
> は`WidgetRecordStore.markStop(...)`経由でFirestoreへの反映をキューイングするが、`markStop`は
> 「対応する`upsertStart`済みの一時保存がある場合のみ」動作する仕様のため（6-5-3節`WidgetRecordStore`
> 参照）、アプリ側から直接Firestoreへ書き込むだけだった従来の`startRecord`では一時保存が作られず、
> Live Activity側のストップが常に空振りしていた。`startRecord`で`WidgetRecordStore.upsertStart`も
> 呼び、`stopRecord`/`cancelRecord`ではアプリ側で完結したことを示すため同じキーを消去するよう
> 修正した（この不具合は「実績の記録し直し」に限らず、通常の初回スタートをアプリ側で行った
> 場合にも同様に発生していたと考えられる）。

> ⚠️ 2026-08-12バグ修正：上記3メソッドは元々Firestoreへの書き込みのみで、`LiveActivityService`を
> 一切呼んでいなかった。そのため対応するLive Activityは次のフォアグラウンド復帰（`reconcile`）まで
> 更新されず、特に「実績を記録し直す」操作では完了済み（`.ended`）のLive Activityが取り残される
> 不具合になっていた（`LiveActivityService`2-5節の`activeActivity(for:)`関連ノート参照。
> ユーザー報告により発覚）。Firestore書き込み後に`LiveActivityService.shared.syncAfterRecordChange(for:)`
> （2-5節で新設）を呼び、フォアグラウンド復帰を待たずに即座に反映するよう修正した。

```swift
/// RecordDetailPanel（HomeView）がストップウォッチ表示に使う、今日のactualStartAt
func actualStartAt(for schedule: Schedule) -> Date? {
    firestoreService.record(scheduleId: schedule.id, date: Date().dateKey)?.actualStartAt
}

/// RecordDetailPanelが実際の終了時刻表示・「予定終了時刻を過ぎたら色を変える」判定に使う
func actualEndAt(for schedule: Schedule) -> Date? {
    firestoreService.record(scheduleId: schedule.id, date: Date().dateKey)?.actualEndAt
}

/// 予定の終了時刻（Date）。ストップウォッチの色替え判定にViewが使う
func scheduledEndDate(for schedule: Schedule) -> Date? {
    Self.combine(date: Date(), timeString: schedule.endTime, calendar: .current)
}

/// 完了済みの行に表示する遅れ時間の文言。「遅れなし」または「N分の遅れ」（2026-07-29：
/// 旧DelayBadge「早め！」表記を廃止しFR-09 Step5の文言に統一）。未完了・過去データ
/// （actualStartAt/actualEndAtを持たない旧completedAt方式の記録）の場合はnil（何も表示しない）
func delayText(for schedule: Schedule) -> String? {
    guard let record = firestoreService.record(scheduleId: schedule.id, date: Date().dateKey),
          let minutes = record.delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime)
    else { return nil }
    return minutes > 0 ? "\(minutes)分の遅れ" : "遅れなし"
}
```

**経過時間（ストップウォッチ）・「予定終了時刻超過で色を変える」の実装方針（2026-07-29決定）**：
`HomeViewModel`にTimer/TimelineViewのポーリング処理は持たせず、**View層（`HomeView`）が
`TimelineView(.periodic(from: actualStartAt, by: 1))`で1秒ごとに再描画する**方式を採る。
この方針は既存コードの`GardenView.swift`・`JournalVisuals.swift`が`TimelineView(.animation(...))`を
View層でのみ使っている既存パターンと一致し、ViewModelに新たな状態・タイマー破棄処理を
持ち込まずに済む。

```swift
// HomeView（該当行のRecordDetailPanel）
if let start = viewModel.actualStartAt(for: schedule) {
    TimelineView(.periodic(from: start, by: 1)) { context in
        let elapsed = context.date.timeIntervalSince(start)
        let isOverdue = viewModel.scheduledEndDate(for: schedule).map { context.date >= $0 } ?? false
        Text(Self.formatElapsed(elapsed))   // "00:14:32"（HH:mm:ss、DateComponentsFormatterで整形）
            .foregroundStyle(isOverdue ? Color.appDuskText : Color.appInk)
    }
}
```

`status`が`done`になった後は`actualEndAt`が確定するため、`TimelineView`の代わりに
`viewModel.actualStartAt(for:)`と`viewModel.actualEndAt(for:)`の差分を1回だけ計算した
静的なテキスト表示に切り替える（無駄な1秒ごとの再描画をしない）。

#### `ScheduleFormViewModel`

- ~~`parseWithAI()`~~：2026-08-12：FR-12撤去に伴い`parseWithAI()`・`naturalLanguageInput`等ごと削除した
- `save(scope:)`：`firestoreService.addSchedule`/`updateSchedule`/`addScheduleException`が
  `async throws`になるため、失敗時（`FirestoreServiceError.writeFailed`）の扱いを追加する。
  ただしNF-04方針上、通常のオフラインでは例外が発生しないため、UIへのエラー表示は行わず
  ログ記録のみとする（FR-19共通ルール#5）
- 保存成功後、`NotificationService.rescheduleNotifications(for:scope:)`を呼び出す（現行の
  `NotificationService.shared.rescheduleNotifications(for:)`から引数`scope`を追加）

#### `GardenViewModel`（FR-21「誓いの庭」。2026-07-23追加。SCR-10専用ViewModel。タブラベルは
2026-07-29より「振り返り」。同日、旧`ReviewViewModel`のFR-10/FR-16/FR-17ロジックを統合）

> ⚠️ 2026-07-29（画面構成変更）：旧SCR-06`ReviewView`の廃止に伴い、それを支えていた
> `ReviewViewModel`を廃止し、本ViewModelに統合した（ユーザー承認済み。理由はbasic_design.md
> SCR-10の「2026-07-29改訂」参照）。`periodType`も統合し、**1つの状態**で3Dシーンの表示と
> 下部の実施率・AIコメント・週次レポートの両方を駆動する（旧仕様の「`ReviewViewModel`とは
> 独立した`periodType`を持つ」は廃止）。

花は**一輪**のため、対象期間内の`isProtectedTime`の**全該当回**の遅れを1つに集約し、単一の
`PlantHealth`・平均遅れ分数を返す（FR-21）。同じ`periodType`・対象期間で、FR-10の実施率集計
（全体・カテゴリ別）も算出する（basic_design.md SCR-10「実施率集計ロジック」参照）。

```swift
enum PlantHealth { case bud, thriving, wilting, withered

    var label: String { /* つぼみ / 満開 / 萎れ気味 / 枯れている */ }
}

@MainActor
final class GardenViewModel: ObservableObject {
    @Published var periodType: ReviewPeriodType = .week { didSet { recalculate() } }
    /// 全誓いの平均遅れ分数（判定対象が1件もない場合はnil）
    @Published private(set) var averageDelayMinutes: Double?
    /// averageDelayMinutesから決まる一輪の花の状態
    @Published private(set) var health: PlantHealth = .bud
    /// isProtectedTimeの予定が1件でも存在するか（空状態判定用。対象期間に該当日がなくても
    /// 予定自体が存在すれば庭を表示し、つぼみ＝budにする）
    @Published private(set) var hasProtectedSchedule = false

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-10）
    /// 全体実施率（%）。対象期間内の約束の時間が1件もない場合はnil（「-」表示。basic_design.md
    /// SCR-10「実施率集計ロジック」参照）
    @Published private(set) var overallRate: Int?
    /// カテゴリ別実施率（%）。`firestoreService.categories`の全件をキーに持つ（対象期間中に
    /// 該当回が無いカテゴリは値なし＝「-」表示）
    @Published private(set) var categoryRates: [String: Int] = [:]

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-16）
    @Published private(set) var aiComment: String?
    @Published private(set) var isLoadingAIComment = false

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-17）
    @Published private(set) var weeklyReport: WeeklyReportResponse?
    @Published private(set) var isLoadingWeeklyReport = false

    private static let maxDelayPenaltyMinutes: Double = 180

    private func recalculate() {
        let calendar = Self.gardenCalendar
        let days = Self.periodDays(for: periodType, referenceDate: Date(), calendar: calendar)
        let now = Date()
        var delays: [Double] = []

        for date in days {
            for schedule in firestoreService.schedules(on: date) where schedule.isProtectedTime {
                guard let startDate = Self.combine(date: date, timeString: schedule.startTime, calendar: calendar),
                      startDate < now else { continue }
                let record = firestoreService.record(scheduleId: schedule.id, date: date.dateKey)
                // 2026-07-29：completedAtベースの算出をRecord.delayMinutes(...)（4-1参照）に置き換え。
                // actualStartAt/actualEndAtが揃わない場合（未実施、または2026-07-29以前の旧方式で
                // 記録された完了済みレコード）はnilが返り、固定ペナルティ扱いになる（ユーザー承認済み。
                // 過去分の遅れ復元は行わない方針）
                if let minutes = record?.delayMinutes(scheduleStartTime: schedule.startTime, scheduleEndTime: schedule.endTime, calendar: calendar, on: date) {
                    delays.append(Double(minutes))
                } else {
                    delays.append(Self.maxDelayPenaltyMinutes)
                }
            }
        }

        hasProtectedSchedule = firestoreService.schedules.contains { $0.isProtectedTime }
        averageDelayMinutes = delays.isEmpty ? nil : delays.reduce(0, +) / Double(delays.count)
        health = Self.health(for: averageDelayMinutes)
        recalculateReviewRates(days: days)  // 2026-07-29追加：FR-10実施率も同じ対象期間で算出する
    }

    /// FR-10実施率集計（basic_design.md SCR-10「実施率集計ロジック」参照）。約束の時間のみを
    /// 分母・分子とし、分母0の場合はnil（「-」表示）
    private func recalculateReviewRates(days: [Date]) {
        // firestoreService.categories の全件をキーに、対象期間内の isProtectedTime 該当回に対する
        // status: done の割合を算出する（詳細ロジックはbasic_design.md参照）
    }

    private static func health(for avg: Double?) -> PlantHealth {
        guard let avg else { return .bud }
        if avg <= 5 { return .thriving }
        if avg <= 30 { return .wilting }
        return .withered
    }

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-16）
    func loadAIComment() async {
        // AIFeedbackService.generateExcuseComment(records:schedules:) に
        // firestoreService.records・firestoreService.schedules を渡す
    }

    // 2026-07-29追加（旧ReviewViewModelを統合。FR-17）
    func loadWeeklyReport() async {
        // AIFeedbackService.generateWeeklyReport(records:schedules:categories:) を呼び出す
    }

    // 2026-07-29追加（旧ReviewViewModelを統合。AI利用の説明ダイアログ。NF-06・FR-16 Step6）
    @Published var shouldShowAIDisclosure: Bool = false

    private static let aiDisclosureShownKey = "hasShownAIDisclosure"  // UserDefaults（@AppStorage相当）

    func checkAIDisclosure() {
        guard hasExcuseRecords, !UserDefaults.standard.bool(forKey: Self.aiDisclosureShownKey) else { return }
        shouldShowAIDisclosure = true
    }

    func acknowledgeAIDisclosure() {
        UserDefaults.standard.set(true, forKey: Self.aiDisclosureShownKey)
        shouldShowAIDisclosure = false
    }
}
```

`gardenCalendar`・`periodDays(for:referenceDate:calendar:)`・`combine(date:timeString:calendar:)`は
`ReviewViewModel`（2026-07-29廃止）にあった同名private staticメソッドと同じ実装を、統合後も
`GardenViewModel`内にそのまま残す。`GardenView`は`.task`で`checkAIDisclosure()`を呼び、
`shouldShowAIDisclosure`を`.alert`のバインディングに使う。「表示済みか」をFirestoreではなく
`UserDefaults`に持つのは、端末ローカルの一度きりの確認事項でありアカウント間・端末間で同期する
必要がないため（basic_design.md SCR-10参照）。

#### `FlowerSceneView`（SCR-10の3D描画。SceneKit）

`SCNView`を`UIViewRepresentable`で包む。iOS 16.2ターゲット（2026-07-30：16.1から引き上げ）のため`RealityView`（iOS 18+）は使えず
SceneKitを採用する（FR-21「技術前提」参照）。構成：

- **カメラ**：`SCNNode`＋`SCNCamera`。`scnView.allowsCameraControl = true`で指ドラッグ回転・
  ピンチズームを標準機能で提供する
- **照明**：`.directional`（影キャスト有効、`shadowMode = .deferred`）＋`.ambient`の2灯。床は
  `SCNFloor`で影を受ける
- **花ノード生成**：`makeFlowerNode(health:)`。まず`Bundle.main`に`flower.usdz`があれば
  `SCNScene(named:)`で読み込み（将来のユーザー提供モデル用フック）、無ければ手続き生成の花
  （茎＝`SCNCylinder`、花托＝`SCNSphere`、花びら＝扁平な`SCNSphere`を放射状に配置、葉、鉢＝
  `SCNTube`＋土）を返す
- **枯れ演出**：`PlantHealth`に応じて花びらマテリアルの`diffuse`色（鮮やかな赤→褐色）・
  花びらノードの下向き回転（萎れ）・花全体の傾き・スケール・`withered`時の落花
  `SCNParticleSystem`を切り替える。`periodType`変更で`health`が変わったら`SCNTransaction`で
  なめらかに補間する
- **`updateUIView`**：`health`が変わったら花ノードを差し替え／マテリアルを更新する

#### `AppLockViewModel`（FR-22。2026-07-29新規。2026-08-05：複数枠対応で全面改訂。SCR-12専用ViewModel）

`ScreenTimeService.shared`をラップし、`AppLockView`をイベントハンドラだけの薄いViewに保つ
（他画面の`CategoryViewModel`が`FirestoreService`をラップする既存パターンと同じ構成）。

> ⚠️ 2026-07-29：当初SCR-11（設定画面）専用として設計した`SettingsViewModel`を、SCR-12
> （アプリロック画面）新設に伴いそのまま`AppLockViewModel`に改名したもの。

> ⚠️ 2026-08-05（複数枠対応・全面改訂）：単一の`restrictedSelection`/`baseBudgetMinutes`/
> `missedPenaltyMinutes`を編集する`onDraftPickerSelectionChanged`/`updateDraftBudget`は廃止し、
> 「枠を追加/編集」モーダル（`AppLockFrameEditSheet`。basic_design.mdのコンポーネント名を踏襲）
> 用の枠単位API（`beginAddingFrame`/`selectMode`/`beginEditing`/`confirmEditingFrame`/
> `deleteEditingFrame`）に置き換える。2026-08-01・2回目改訂で導入した「常に読み取り専用の要約＋
> 編集ボタンでモーダルを開く」という構成自体は踏襲し、②設定ブロック（単一の要約）を①のカード
> 一覧＋カードタップでの編集に置き換える（basic_design.md SCR-12参照）。予算・ペナルティ用の
> 5〜300分・5分刻みホイールピッカー（2026-07-29導入。`ERR-16`不要の経緯含む）は枠単位のまま踏襲する。

```swift
@MainActor
final class AppLockViewModel: ObservableObject {
    private let screenTimeService: ScreenTimeService

    init(screenTimeService: ScreenTimeService = .shared) {
        self.screenTimeService = screenTimeService
        screenTimeService.$authorizationStatus.assign(to: &$authorizationStatus)
        screenTimeService.$settings.assign(to: &$settings)
        screenTimeService.$yesterdayDelayBreakdownByFrameId.assign(to: &$yesterdayDelayBreakdownByFrameId)
    }

    @Published private(set) var authorizationStatus: AuthorizationStatus = .notDetermined
    @Published private(set) var settings: ScreenTimeSettings = .default
    /// SCR-12の各枠カードが表示する前日の遅れ内訳（2026-08-05：単一配列から辞書に変更）
    @Published private(set) var yesterdayDelayBreakdownByFrameId: [UUID: [DelayBreakdownItem]] = [:]
    /// 「枠を追加/編集」モーダルの表示制御・編集対象。nilなら非表示（2026-08-05新設）
    @Published var editingFrame: AppLockFrame?
    /// 「枠を追加」モーダルを開いた直後、まだモードを選んでいない状態（2026-08-05新設。
    /// requirements.md Step2.1「初期状態は未選択。選択するまで以降のフィールドは表示しない」）
    @Published var isSelectingModeForNewFrame = false
    /// FamilyActivityPickerの表示制御（SwiftUIの`.familyActivityPicker(isPresented:selection:)`に渡す）
    @Published var isPickerPresented = false
    /// ERR-17：ピッカーが返した選択が他の枠と重複していた場合にtrue（2026-08-05新設）
    @Published private(set) var hasDuplicateSelectionError = false

    var isAuthorized: Bool { authorizationStatus == .approved }
    var isDenied: Bool { authorizationStatus == .denied }

    /// ①今日の状態ブロック：今日ロック中の枠一覧（2026-08-05：単一設定の参照から配列に変更）
    var activeFrames: [AppLockFrame] { settings.active }
    /// 枠一覧・枠追加モーダルが参照する編集中の枠一覧
    var draftFrames: [AppLockFrame] { settings.draft }
    /// 「＋ 枠を追加」ボタンの表示可否（ERR-18：10件到達で非表示。2026-08-05新設）
    var canAddFrame: Bool { settings.draft.count < 10 }
    /// モーダルの「確定」ボタンの活性化条件（2026-08-05新設）。ERR-15（対象アプリ未選択）・
    /// ERR-17（重複）・ERR-19（対象曜日未選択。2026-08-07追加）のいずれにも該当しない場合のみtrue
    var canConfirmEditingFrame: Bool {
        guard let frame = editingFrame else { return false }
        let hasTargets = !frame.restrictedSelection.applicationTokens.isEmpty
            || !frame.restrictedSelection.categoryTokens.isEmpty
        return hasTargets && !frame.activeWeekdays.isEmpty && !hasDuplicateSelectionError
    }

    /// この枠カードに翌日反映待ちの変更があるかどうか（2026-08-07新設）。draft側の同idの枠と
    /// 比較する：draftに存在しなければ削除待ち、内容が異なれば編集待ち。`AppLockFrameCard`が
    /// `PendingChangeBadge`（「翌日反映予定」／「翌日削除予定」）を表示するかどうかの判定に使う。
    /// `AppLockFrame`は`Equatable`（`Models/ScreenTimeSettings.swift`。2026-08-07追加）
    func pendingChange(for activeFrame: AppLockFrame) -> PendingFrameChange? {
        guard let draftFrame = draftFrames.first(where: { $0.id == activeFrame.id }) else {
            return .pendingDeletion
        }
        return draftFrame == activeFrame ? nil : .edited
    }

    /// この枠が今日制限対象かどうか（2026-08-07新設）。`Date().weekday`（既存の
    /// `Date+TimeManager.swift`拡張）が`frame.activeWeekdays`に含まれるかで判定する。
    /// `AppLockFrameCard`が`OffDayBadge`（「本日は対象外」）を表示するかどうかの判定に使う
    func isActiveToday(_ frame: AppLockFrame) -> Bool {
        frame.activeWeekdays.contains(Date().weekday)
    }

    func requestAuthorization() {
        Task { await screenTimeService.requestAuthorizationIfNeeded() }
    }

    /// 「＋ 枠を追加」タップ時（2026-08-05新設）。モード未選択の状態でモーダルを開く
    func beginAddingFrame() {
        editingFrame = nil
        isSelectingModeForNewFrame = true
    }

    /// モーダルでモードを選択した時（新規追加のみ。requirements.md Step2.1→2.2）
    func selectMode(_ mode: AppLockMode) {
        editingFrame = .makeNew(mode: mode)
        isSelectingModeForNewFrame = false
    }

    /// 既存の枠カードタップ時（2026-08-05新設。requirements.md Step3）。draft側の枠をそのまま
    /// モーダルへ渡す
    func beginEditing(_ frame: AppLockFrame) {
        editingFrame = frame
        isSelectingModeForNewFrame = false
        hasDuplicateSelectionError = false
    }

    /// モーダル内でmodeを変更した時（編集中も変更可能。requirements.md Step3参照）。
    /// timeLimitOnlyへ変更した場合はmissedPenaltyMinutesをnilに戻す
    func changeEditingMode(_ mode: AppLockMode) {
        editingFrame?.mode = mode
        if mode == .timeLimitOnly {
            editingFrame?.missedPenaltyMinutes = nil
        } else if editingFrame?.missedPenaltyMinutes == nil {
            editingFrame?.missedPenaltyMinutes = 60
        }
    }

    /// モーダル内で`WeekdaySelector`の選択が変わった時（2026-08-07新設）
    func changeEditingWeekdays(_ weekdays: Set<Weekday>) {
        editingFrame?.activeWeekdays = weekdays
    }

    // ⚠️ 2026-08-07追加：`WeekdaySelector`（7つの丸トグルチップ）はもともとFR-03の
    // `ScheduleFormView.swift`内に`private struct`として実装されていた（`@Binding var
    // selectedDays: Set<Weekday>`のみを受け取る単純な部品）。今回`AppLockFrameEditSheet`でも
    // 同じ見た目・同じ`Weekday`型を使う必要があるため、`private`を外して
    // `Views/Components/WeekdaySelector.swift`（新規ファイル）へ切り出し、両画面から共有する。
    // ロジックの変更は一切なく、ファイル移動と可視性変更のみ

    /// FamilyActivityPicker確定時（2026-08-05新設）。ERR-17の重複判定を行い、重複があれば
    /// hasDuplicateSelectionErrorをtrueにして「確定」を無効化する（選択自体は反映する。
    /// ユーザーがピッカーを開き直して修正できるようにするため。requirements.md 技術前提
    /// 「重複禁止の実現方法について」参照）
    func onPickerSelectionChanged(_ selection: FamilyActivitySelection) {
        guard var frame = editingFrame else { return }
        frame.restrictedSelection = selection
        editingFrame = frame
        hasDuplicateSelectionError = screenTimeService.hasDuplicateTokens(selection, excludingFrameId: frame.id)
    }

    /// モーダルの「確定」タップ時（2026-08-05新設）。Viewは`canConfirmEditingFrame`が`false`の間
    /// ボタン自体を無効化するため、ここでも同条件を再ガードする。
    ///
    /// 2026-08-07改訂：`draft.frames`にまだ存在しないid（＝新規追加）の場合は
    /// `screenTimeService.addFrameImmediately(_:)`を呼び、`active.frames`にも即座に反映する。
    /// 既にdraft側に存在するid（＝既存枠の編集）の場合は従来どおり`upsertDraftFrame(_:)`のみを
    /// 呼び、翌日0:00の昇格判定を待つ（requirements.md FR-22 Step2.3/Step3参照）
    ///
    /// ⚠️ 2026-08-19修正（Phase 7ループ2周目・コードレビュー🔴1件目）：上記の「draftに存在するか」
    /// だけを見る判定には、「翌日削除予定」（`deleteDraftFrame`でdraftからのみ削除済み・activeには
    /// まだ残っている）枠を**同日中に再度開いて確定し直す**と、`isNewFrame`が誤って`true`になり
    /// `addFrameImmediately`が呼ばれ、`active`配列に同一idの枠が重複するバグがあった
    /// （`AppLockFrameInfoCard`一覧・`RemainingScreenTimeReport`のゲージ一覧はどちらも`active`の
    /// 件数・順序が1:1で一致する前提のため、表示崩れとDeviceActivityCenter監視の二重登録を招く）。
    /// 「新規追加か」の判定を「draftにもactiveにも存在しないか」（和集合の否定）に修正した。
    /// これにより「翌日削除予定」の枠を開いて確定すると、`isNewFrame`は`false`となり
    /// `upsertDraftFrame`経由でdraftへ再追加され、削除自体が取り消される（＝再確定＝削除の取り消し、
    /// という直感的な結果になる）
    func confirmEditingFrame() {
        guard canConfirmEditingFrame, let frame = editingFrame else { return }
        let isNewFrame = !screenTimeService.settings.draft.contains(where: { $0.id == frame.id })
            && !screenTimeService.settings.active.contains(where: { $0.id == frame.id })
        if isNewFrame {
            screenTimeService.addFrameImmediately(frame)
        } else {
            screenTimeService.upsertDraftFrame(frame)
        }
        closeEditSheet()
    }

    /// モーダルの「削除」タップ時（2026-08-05新設）
    func deleteEditingFrame() {
        guard let frame = editingFrame else { return }
        screenTimeService.deleteDraftFrame(id: frame.id)
        closeEditSheet()
    }

    // ⚠️ 2026-08-07追加：`confirmEditingFrame()`/`deleteEditingFrame()`自体のロジックは
    // 変更していない。かわりに`AppLockFrameEditSheet`（View側）に確認ダイアログ
    // （`PendingChangeConfirmationAlert`）を追加し、**既存枠の編集・削除の場合のみ**この2メソッドの
    // 呼び出しをダイアログの「保存する」／「削除する」ボタン押下まで遅延させる。新規追加
    // （`addFrameImmediately`経由）は即座に反映されるため、ダイアログを経由しない。
    // 編集直後にリスト画面へ戻っても見た目が変わらず「保存されたか分からない」というユーザー
    // 指摘を受けた対応（`pendingChange(for:)`によるカード側の`PendingChangeBadge`と対で運用）

    /// モーダルの「キャンセル」タップ時、および確定・削除後のクローズ処理
    func closeEditSheet() {
        editingFrame = nil
        isSelectingModeForNewFrame = false
        hasDuplicateSelectionError = false
    }
}
```

> ⚠️ 2026-08-01改訂：「次回反映：{翌日の日付}から」という特定日付の文言（`nextReflectionDateText`）は
> 廃止し、SCR-11（FR-23）のfooterと表現を揃えた常時表示の静的文言「変更は翌日0:00から反映されます」
> に変更した。日付計算自体が不要になったため`AppLockView`から該当のcomputed varも削除した
> （2026-08-05：`AppLockFrameEditSheet`のfooterとして踏襲）。

`AppLockView`は「＋ 枠を追加」ボタン（`viewModel.canAddFrame`の間のみ表示）と、各枠カードの
タップの2箇所から`AppLockFrameEditSheet`（private struct。`Form`＋`.listRowBackground(Color.appCard)`、
SCR-07の`CategoryFormSheet`と同構成）を`.sheet`表示する（2026-08-05：②設定ブロック単体の
「編集」ボタンから、カード一覧＋追加ボタンの2導線に置き換え）。`viewModel.editingFrame != nil`
（既存枠の編集）または`viewModel.isSelectingModeForNewFrame`（新規追加のモード選択中）のいずれかが
`true`の間表示する。モーダル内の表示は`editingFrame`の有無で出し分ける：
`isSelectingModeForNewFrame`中はモード選択（`Picker`または2つの選択ボタン）のみを表示し、
`viewModel.selectMode(_:)`呼び出し後（＝`editingFrame`が生成された後）に対象アプリ・予算・
（`timeLimitWithDelay`のみ）ペナルティのフィールドを表示する（requirements.md Step2.1〜2.2）。
モーダルの「確定」（`.confirmationAction`。`viewModel.canConfirmEditingFrame`が`false`の間は
無効化）で`confirmEditingFrame()`を呼ぶ。「削除」（既存枠の編集時のみ表示。新規追加中は
まだdraftに存在しないため表示しない）で`deleteEditingFrame()`を呼ぶ。「キャンセル」
（`.cancellationAction`）は`closeEditSheet()`のみを呼ぶ（draftは変化しない）。
`FamilyActivityPicker`はモーダル側の`.familyActivityPicker(isPresented:selection:)`に置き、
`viewModel.isPickerPresented`と`viewModel.editingFrame?.restrictedSelection`相当のバインディング
（`.onChange`で`viewModel.onPickerSelectionChanged(_:)`を呼ぶ）を使う。重複エラー
（`viewModel.hasDuplicateSelectionError`）はモーダル内にERR-17文言（Section 7参照）で表示する。

`AppLockView`のエラー状態のうちERR-14（権限が許可されていない）は`authorizationStatus`から
直接算出する`computed property`でよい。ERR-15（対象アプリ未選択）・ERR-17（重複）は
`AppLockFrameEditSheet`内で`viewModel.canConfirmEditingFrame`／`viewModel.hasDuplicateSelectionError`
から算出する。ERR-18（枠数上限）はエラーメッセージではなく`viewModel.canAddFrame`による
ボタン非表示で予防する。いずれも`AppLockViewModel`に追加の`@Published`エラー型は不要。

> ⚠️ 2026-07-30（実機確認で発見・文言修正）：ERR-14の文言は当初「設定アプリの『スクリーンタイム』
> から許可してください」だったが、ユーザーが実機で確認したところ、Family Controlsの権限
> オン/オフのトグルは設定アプリの「スクリーンタイム」セクションではなく**設定アプリ内の
> このアプリ自身のページ**（設定 > TimeManager）に表示されると判明した。`AppLockView.deniedView`
> の文言を「設定アプリの『TimeManager』からスクリーンタイムのアクセスを許可してください」に
> 訂正し、`UIApplication.openSettingsURLString`（`URL(string:)`で生成し`UIApplication.shared.open(_:)`
> に渡す。iOS標準の「アプリ自身の設定ページへの直接ディープリンク」パターン）でその画面へ
> 直接遷移する「設定を開く」ボタンを追加した。アプリ内から`requestAuthorizationIfNeeded()`を
> 再度呼び出すボタンにしなかった理由：`AuthorizationCenter`の既知の不具合（2-10節参照）により
> 一度`.denied`になった後にシステムのダイアログが確実に再表示されるとは限らないため、標準的で
> 確実な設定アプリへのディープリンクを採用した。

`baseBudgetMinutes`／`missedPenaltyMinutes`用の5〜300分・5分刻みのプリセット配列
（`stride(from: 5, through: 300, by: 5)`）は`AppLockFrameEditSheet`側で保持し、
モーダル内に常時表示する`Picker(...).pickerStyle(.wheel)`から選択する（2026-08-01・2回目：
行タップで展開する方式から、モーダル内では最初から表示する方式に変更。モーダルを開くこと
自体が「編集の意図」を表しているため、モーダル内でさらに展開操作を挟む必要がないと判断した。
2026-08-05：枠単位のモーダルに引き継ぐ）。選択は`viewModel.editingFrame`（`@Published`）に
バインディング経由で直接反映し、`confirmEditingFrame()`呼び出し時にまとめて`draft`へ書き込まれる
（2026-08-05：単一のView側`@State`一時保持から、`editingFrame`自体を一時状態として使う構成に
簡略化した。「確定」を押すまで`draft`へ反映されない、という既存の設計意図は変わらない）。
`AppLockFrame.makeNew(mode:)`のデフォルト値は`baseBudgetMinutes: 60`
（`missedPenaltyMinutes`は`timeLimitWithDelay`のときのみ`60`、`timeLimitOnly`のときは`nil`）
（`Models/ScreenTimeSettings.swift`、2-10参照）。

#### `CalendarViewModel`／`CategoryViewModel`／`ExcuseViewModel`

Firestore接続化に伴うメソッドの`async throws`化以外の構造変更はない。
`ExcuseViewModel`の`init`は`unrecordedFollowUpTargets(asOf:)`（2-3）の結果を`pendingTargets`の初期値として使う
（モックの`MockData.unrecordedExcuseTargets`固定値から置き換える）。

> 旧仕様の履歴（2026-10-28廃止）：以下の3択および後続の4択フィルターは使用しない。月間私用帯・日別2カードは9-3／Section 10を適用する。
>
> ⚠️ 2026-08-07追加（FR-05予定フィルター）：`CalendarViewModel`に`scheduleFilter: ScheduleFilter`
> （`@Published`。画面のローカル状態。既定値`.all`）を追加する。
>
> ```swift
> /// SCR-05の予定フィルタリング（2026-08-07新設）
> enum ScheduleFilter: CaseIterable {
>     case all
>     case protectedOnly
>     case nonProtectedOnly
>
>     func matches(_ schedule: Schedule) -> Bool {
>         switch self {
>         case .all: return true
>         case .protectedOnly: return schedule.isProtectedTime
>         case .nonProtectedOnly: return !schedule.isProtectedTime
>         }
>     }
> }
> ```
>
> 月表示のマーカー判定（`schedules(on:)`の結果に対する「1件以上あるか」の判定）・日表示の一覧
> （`schedules(on: targetDate)`の結果）の両方に、既存のフィルタ処理へ`.filter { scheduleFilter.matches($0) }`
> を1段追加するだけで実現できる（`FirestoreService.schedules(on:)`自体は変更しない。あくまで
> ViewModel側で表示直前に絞り込む）。`scheduleFilter`はFirestoreに保存しない画面ローカル状態のため、
> 画面を離れる（`CalendarView`が破棄される）と次回開いたときは`.all`にリセットされる

### 3-3. `TabRouter` / `MainTabView`

`ExcuseViewModel.pendingTargets`が1件以上ある間、`SCR-09`をモーダル表示する現行の仕組み
（`.sheet(isPresented: .constant(!excuseViewModel.pendingTargets.isEmpty))`）は変更なし。

> ⚠️ 2026-08-12改訂：通知タップ時の遷移先を変更した。以前は`NotificationService.scheduleId(fromIdentifier:)`
> ／`date(fromIdentifier:)`で識別子を解析し、`TabRouter.navigateToScheduleFromNotification(_:)`が
> `homePath`へ`ScheduleOccurrence`をpushしてSCR-04（編集モード）まで自動遷移していた（この2つの
> 静的ヘルパーは2026-07-22に廃止されたSCR-08〔スケジュール詳細画面〕時代の名残で、実際にはSCR-04の
> 編集モードへ飛ばしていた）。ユーザー要望により、`TabRouter.navigateHomeFromNotification()`
> （引数なしに変更）が`selectedTab = .home; homePath = NavigationPath()`のみを行うよう変更した。
> `NotificationService`側の2つの静的ヘルパーは呼び出し元が無くなったため削除した。

**タブ構成（2026-07-29改訂）**：`TabItem`列挙体のラベル・遷移先Viewを以下のとおり変更する
（`TabRouter`自体の選択状態管理ロジックに変更はない）。

| タブの位置 | 旧ラベル・遷移先 | 新ラベル・遷移先 |
|---|---|---|
| 3番目（ホーム・カレンダーの次） | 「庭」→`GardenView`（SCR-10） | 「振り返り」→`GardenView`（SCR-10。画面自体は同じ。3-2参照） |
| 4番目 | 「振り返り」→`ReviewView`（SCR-06） | 「アプリロック」→`AppLockView`（SCR-12。新規） |
| 5番目 | 「設定」→`SettingsView`（SCR-11） | 「設定」→`SettingsView`（SCR-11。変更なし） |

---

### FR-27・FR-28 モックからSwiftUIへ引き継ぐ項目

`ui-preview/week-timetable/index.html`（SHA-256 `9d341c185065ecb82d352af458caf24abbf03e6e0ba24e74ea3ea58dd4287cce`）の画面・操作を、基本設計第9節と本書第12節に従って既存のHome／Calendar／設定／編集シートへ接続する。

ホームの個別編集による手動予定への切替は、承認済みプレビュー公開後に確定した製品仕様である。基本設計第9節の操作例を製品経路で確認する。

**モック専用表記の除去リスト**

- HTMLの`<title>`にある「操作プレビュー」や「（モック）」等の確認用表記と、検証用URLパラメータ・オフラインプレビュー用の入口は製品に持ち込まない。承認済みHTMLは比較資料として保持する。
- 「プレビュー用データ」パネル、日付・今日の送り操作、失敗／祝日CSV読込失敗の切替、再読込で初期化する説明と動作を除く。
- 固定の「今日」、サンプルの予定・保存元・カテゴリ・祝日、メモリ内で完結する保存と適用を製品の実UID・端末日付・Firestore・同梱祝日CSVに置き換える。モック確認用の操作は隔離fixtureで再現する。

## 4. 型定義とバリデーション

### 4-1. エンティティ型（Firestoreドキュメント⇄Swift構造体）

`TimeManager/Models/`配下の5構造体（`Schedule`・`Category`・`Record`・`ScheduleException`・
`UserProfile`）は**そのまま本実装でも使用**する。1-3の指示どおり、以下2点のみ追加する。

```swift
// Models/Schedule.swift に追加
var createdAt: Date
var updatedAt: Date
```

いずれも既存の初期化箇所（`MockData.swift`・各ViewModelでの`Schedule(...)`生成）に
デフォルト値なしで追加すると呼び出し側がすべてビルドエラーになるため、追加時は
`MockData.swift`のダミーデータ生成箇所（`schedules`）にも値を補うこと。

**`Record.swift`（2026-07-29、FR-09全面改訂に伴い変更）**：

```swift
// Models/Schedule.swift（RecordStatusはここに定義されている。定義場所は変更しない）
enum RecordStatus: String, Codable {
    /// Firestore上の既存ドキュメントとの後方互換のため、rawValueは"notDone"のまま変更しない
    /// （Swift側のcase名のみ新しい用語"notStarted"に改称する。1-3参照。移行スクリプト不要）
    case notStarted = "notDone"
    case inProgress
    case done
}

// Models/Record.swift（2026-08-01：FR-23追加に伴い`DelayCalculationMode`を新設。同日中に改訂）

/// FR-23：遅れ時間の算出方法。設定画面（SCR-11）でユーザーが選択し`UserDefaults.standard`に
/// ローカル保存する（Firestore同期なし。個人利用のみのPhase 1のため）。
///
/// ⚠️ 2026-08-01改訂：初版は単一の値（即時反映）だったが、ユーザー要望により
/// FR-22の`ScreenTimeSettings`と同じ`active`（＝`current`）/`draft`/`activeDateKey`パターンに
/// 変更した（今日ぶんは変更不可・編集は翌日0:00から反映）。
enum DelayCalculationMode: String, Codable, CaseIterable {
    case endTimeOnly   // 終了時刻のみ（デフォルト）
    case startAndEnd   // 開始・終了の合計（2026-07-28〜2026-08-01改訂までの唯一の方式）

    static let activeKey = "delayCalculationMode_active"
    static let draftKey = "delayCalculationMode_draft"
    static let activeDateKeyKey = "delayCalculationMode_activeDateKey"

    /// 今日実際に使われている値（読み取り専用）。`Record.delayMinutes`はこちらを参照する。
    /// 未設定時は`.endTimeOnly`
    static var current: DelayCalculationMode {
        guard let raw = UserDefaults.standard.string(forKey: activeKey),
              let mode = DelayCalculationMode(rawValue: raw) else { return .endTimeOnly }
        return mode
    }

    /// SettingsViewで選択中の値（次の0:00に`current`へ昇格する）。未設定時は`current`と同じ値
    static var draft: DelayCalculationMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: draftKey),
                  let mode = DelayCalculationMode(rawValue: raw) else { return current }
            return mode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: draftKey) }
    }

    /// `RootView.onForegroundActive()`から呼ぶ。日付が変わっていれば`draft`を`current`へ昇格する
    /// （`ScreenTimeSettings.activeDateKey`の昇格判定と同じ仕組み。同じ日のうちは何もしない）
    static func promoteIfNeeded(today: Date = Date()) {
        let todayKey = today.dateKey
        guard UserDefaults.standard.string(forKey: activeDateKeyKey) != todayKey else { return }
        UserDefaults.standard.set(draft.rawValue, forKey: activeKey)
        UserDefaults.standard.set(todayKey, forKey: activeDateKeyKey)
    }

    var label: String { /* "終了時刻のみ" / "開始・終了の合計" */ }
}

struct Record: Identifiable, Codable, Hashable {
    var scheduleId: String
    var date: String
    var status: RecordStatus
    var reason: ExcuseReason?
    var reasonNote: String?
    /// スタートボタンをタップした実際の時刻（2026-07-29追加。旧`completedAt`を置き換える）
    var actualStartAt: Date?
    /// ストップボタンをタップした実際の時刻（2026-07-29追加）
    var actualEndAt: Date?

    var id: String { "\(scheduleId)_\(date)" }

    /// FR-09 Step5の遅れ算出式。2026-08-01・FR-23追加：`mode`により
    /// `.endTimeOnly`＝max(0, actualEndAt−予定終了)、
    /// `.startAndEnd`＝max(0, (actualStartAt−予定開始)+(actualEndAt−予定終了)) のいずれかで算出する。
    /// statusがdoneでない場合、またはactualStartAt/actualEndAtのいずれかが欠けている場合（未実施、
    /// または2026-07-29以前の旧方式＝completedAtのみを持つ過去データ）はnilを返す。呼び出し側
    /// （HomeViewModel・GardenViewModel）はnilを「未実施と同様に扱う」（3-2参照。ユーザー承認済み、
    /// 過去分の遅れ復元は行わない）
    func delayMinutes(
        scheduleStartTime: String,
        scheduleEndTime: String,
        calendar: Calendar = .current,
        on date: Date = Date(),
        mode: DelayCalculationMode = .current
    ) -> Int? {
        guard status == .done,
              let actualStartAt, let actualEndAt,
              let interval = ScheduleTiming.interval(startDate: date,
                  startTime: scheduleStartTime, endTime: scheduleEndTime, calendar: calendar)
        else { return nil }
        let scheduledStart = interval.start
        let scheduledEnd = interval.end
        let totalSeconds: TimeInterval
        switch mode {
        case .endTimeOnly:
            totalSeconds = actualEndAt.timeIntervalSince(scheduledEnd)
        case .startAndEnd:
            totalSeconds = actualStartAt.timeIntervalSince(scheduledStart) + actualEndAt.timeIntervalSince(scheduledEnd)
        }
        return max(0, Int((totalSeconds / 60).rounded()))
    }

    /// HomeViewModel/GardenViewModelが個別に持つ同名private staticメソッドと同じ実装をここにも
    /// 複製する（3-2の既存の重複方針を踏襲。2026-07-29：旧ReviewViewModelはGardenViewModelに
    /// 統合済みのため2箇所での重複になった。画面横断の小さな日付ユーティリティのため共有化はしない）
    private static func combine(date: Date, timeString: String, calendar: Calendar) -> Date? {
        let parts = timeString.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
    }
}
```

`completedAt`は`Record`構造体から削除する（1-3参照）。`MockData.swift`の`records`ダミーデータも
`completedAt: nil`の初期化引数を`actualStartAt`/`actualEndAt`（`nil`または`inProgress`/`done`状態に
合わせた値）に置き換える。

**`ScreenTimeSettings`（2026-07-29新規。FR-22）**：Firestoreドキュメントではなく端末ローカル
（App Group共有UserDefaults）専用の値型のため、定義は2-10（`ScreenTimeService`）を参照。

Firestoreの`FirebaseFirestore`（Codableサポート統合済み、`architecture.md`参照）により、
上記構造体は追加のマッピングコードなしで`document.data(as: Schedule.self)`等でデコードできる。
フィールド名の変換（snake_case化等）は行わない（Swift側のcamelCaseプロパティ名がそのまま
Firestoreのフィールド名になる）。

### 4-2. Gemini構造化出力の型

2-7〜2-9で定義した`ParsedScheduleResponse`・`ExcuseCommentResponse`・`WeeklyReportResponse`・
`PledgeResponse`が該当する（zodスキーマに相当するのはFirebaseAI SDKの`Schema`オブジェクトで、
各Serviceの実装時にJSON Schema形式で個別に定義する）。

### 4-3. バリデーション（NF-03。zodスキーマの代替）

モックの`ScheduleFormViewModel.validate()`が既にNF-03の全ルールを実装済みであり、
**本実装でもロジックを変更せずそのまま使用する**（Firestore接続化の影響を受けない純粋関数のため）。
参考として対応関係を一覧化する。

| 検証内容 | 実装箇所 | エラーコード |
|---|---|---|
| `title`が空文字 | `ScheduleFormViewModel.validate()` | ERR-02 |
| 開始＝終了、または不正な`HH:mm` | 入力を保持して保存しない。終了＜開始は翌日として有効 | ERR-03 |
| `categoryId`が未選択（空文字） | 同上 | ERR-04（2026-08-01改訂：旧`preNotifyCount`等の数値バリデーションはホイールピッカー化・8回目の＋ボタン方式により構造上不要になったため、同じERR-04番号をこちらに再利用。basic_design.md SCR-04参照） |
| `name`（カテゴリ）が空文字 | `CategoryManagementView.CategoryFormSheet`内のインライン検証（`CategoryViewModel.validateName(_:)`は定義済みだが未使用。本実装で置き換える） | ERR-09 |
| `reasonNote`が空文字（`other`選択時） | `ExcuseViewModel.recordCurrent()` | ERR-12 |
| ~~`baseBudgetMinutes`/`missedPenaltyMinutes`が1未満・非整数~~（2026-07-29追加→同日廃止） | ~~`AppLockViewModel.updateBudget(...)`~~ | ~~ERR-16~~（ホイールピッカー化により該当なし） |

`CategoryManagementView.CategoryFormSheet`は現状、保存ボタン内で`name`の空文字チェックを
インライン実装しており、既に`CategoryViewModel`に定義済みの`validateName(_:)`を呼んでいない
（重複ロジック）。本実装ではインライン実装を削除し`viewModel.validateName(name)`を使う形に統一する。

### 4-4. エラーコードとErrorの対応表

`basic_design.md` Section 7のERR-01〜13と、本書2章で定義した各Serviceの`Error`型の対応をまとめる。

| ERR-ID | 発生Service / メソッド | Swift Error |
|---|---|---|
| ERR-01 | `FirebaseAuthService.signInWithApple()` | `AuthServiceError.firebaseSignInFailed` / `.appleAuthorizationFailed` / `.timeout` |
| ERR-02〜04 | `ScheduleFormViewModel.validate()` | （Service層のErrorではなく`validationErrors`辞書） |
| ERR-05 | `FirestoreService`各書込みメソッド | 例外ではなく`isOffline`フラグで表現（1-6） |
| ~~ERR-06~~ | ~~`ScheduleParserService.parse(...)`~~ | 2026-08-12：FR-12撤去に伴い発生しなくなった（番号は欠番のまま保持） |
| ERR-07 | `FirestoreService`（`CalendarView`の取得） | `FirestoreServiceError.writeFailed`相当の読み取り版（本実装で`readFailed`を追加） |
| ERR-08 | `AIFeedbackService.generateWeeklyReport(...)` | `AIFeedbackError.failed` |
| ERR-09 | `CategoryViewModel.validateName(_:)` | （バリデーション。Errorではなく`String?`） |
| ERR-10 | `FirestoreService.deleteCategory(id:)` | `Bool`の戻り値`false`（例外ではない。既存モック実装のまま） |
| ERR-11 | `FirestoreService`（`ScheduleDetailView`の取得） | `FirestoreServiceError.documentNotFound` |
| ERR-12 | `ExcuseViewModel.recordCurrent()` | （バリデーション。Errorではなく`validationErrorMessage`） |
| ERR-13 | `NotificationService.authorizationStatus` | 例外ではなく`HomeViewModel.notificationPermissionDenied`フラグで表現（3-2） |
| ERR-14（2026-07-29追加） | `ScreenTimeService.authorizationStatus` | 例外ではなく`AppLockViewModel.authorizationStatus`（`.denied`）で表現（2-10・3-2） |
| ERR-15（2026-07-29追加。2026-08-05：枠単位に改訂） | `AppLockViewModel.canConfirmEditingFrame` | 例外ではなく「枠を追加/編集」モーダルの確定ボタン非活性で表現（`editingFrame.restrictedSelection`が空。2-10・3-2） |
| ~~ERR-16~~（2026-07-29追加→同日廃止） | ~~`AppLockViewModel.updateBudget(...)`~~ | 該当なし（ホイールピッカーからの選択のみのため不正値が構造上発生しない） |
| ERR-17（2026-08-05追加） | `ScreenTimeService.hasDuplicateTokens(_:excludingFrameId:)` | 例外ではなく`AppLockViewModel.hasDuplicateSelectionError`フラグ＋確定ボタン非活性で表現（2-10・3-2） |
| ERR-18（2026-08-05追加） | `AppLockViewModel.canAddFrame` | 例外ではなく「＋ 枠を追加」ボタンの非表示（`Bool`）で表現。エラーメッセージ自体は存在しない（3-2） |

---

## 5. 本実装着手前に確認が必要な事項

- `Schedule.createdAt`/`updatedAt`・`Record.completedAt`の追加（4-1）は、`basic_design.md` Section 6の
  データモデル表には含まれていない。architecture.mdの処理フロー記述に基づく追加であり、
  画面表示・操作仕様には影響しないため`basic_design.md`の改訂は不要と判断したが、実装着手前に
  この判断でよいか確認すること
- `FirestoreServiceError.readFailed`（ERR-07用、4-4）は本書で新規に定義した型でありモックには存在しない。
  実装時に`FirestoreServiceError`enumへ追加すること
- **（2026-07-29追加）** `RecordStatus.notStarted`のrawValueを`"notDone"`のまま維持する設計（4-1）は、
  既存Firestoreドキュメント（2026-07-29以前に記録済みの実データ）を無変換で読み続けるための判断。
  実装時にこの設計のままで問題ないか最終確認すること
- **（2026-07-29追加）** `completedAt`のみを持つ過去の完了済みレコード（2026-07-29以前に「済」1回
  タップ方式で記録済みのもの）は、新方式移行後は振り返り・誓いの庭の遅れ集計上「未実施」と
  同様に扱う（ユーザー承認済み。1-3・4-1参照）。実装時にGardenViewModelの平均遅れ表示が
  この切り替え日をまたぐ週・月で急に悪化して見える可能性がある点をユーザーに再周知すること
- **（2026-07-29追加）** `ScreenTimeSettings`（`restrictedSelection`・`baseBudgetMinutes`・
  `missedPenaltyMinutes`）はFirestoreに保存せずApp Group共有UserDefaultsのみに保存する設計とした
  （2-10参照）。将来複数端末での利用を想定する場合はFirestore同期への変更が必要になる点を
  申し送りとして残す
- **（2026-07-29発見・2026-07-30解消）** 実際の`FirestoreService.setExcuse`が本書の記載
  （Firestoreへの`async throws`書込み）と異なり、ローカル配列を直接書き換えるのみで
  Firestoreへ書き込んでいない実装ドリフトを発見していた（2-3参照）。2026-07-30のコードレビューで
  FR-15本体の未接続（下記参照）とあわせて修正済み
- **（2026-07-30追加）** FR-15（言い訳記録）が実データに未接続だった問題（`MainTabView`が
  `ExcuseViewModel(targets: [])`で常に空配列を渡していた）と、`unrecordedFollowUpTargets(asOf:)`
  （2-3節で定義済みだった型・シグネチャ）がコードに存在しなかった問題を、2026-07-30の
  コードレビューで発見し接続した。`unrecordedFollowUpTargets`の遡及範囲は7日（FR-06〜08の
  通知スケジューリング窓に合わせた技術的判断。ユーザーへの個別確認は行っていない軽微な判断のため
  次回以降の実機確認時に問題があれば申し出てほしい）。`ExcuseViewModel.refreshPendingTargets()`を
  新設し、`MainTabView`の`onAppear`（コールドスタート）・`onChange(of: scenePhase)`（フォアグラウンド
  復帰）の両方から呼ぶ（FR-22で確立済みの「onChangeはコールドスタートで発火しない」対策パターンを踏襲）
- **（2026-07-30追加）** FR-13（Live Activity）が`LiveActivityService`空実装のまま長らく未着手
  だった問題を2026-07-30のコードレビューで発見し実装した。実装時に判明した制約：プッシュ通知・
  BGTaskScheduler等のサーバー基盤を持たないため、`startTime`/`endTime`到達の正確な検知は
  アプリ実行中（フォアグラウンド）でないと行えない。ユーザー承認のうえ、FR-19/20/22と同じ
  「フォアグラウンド復帰のたびに追いつき処理」方式（`LiveActivityService.reconcile(...)`を
  `RootView.onForegroundActive()`から呼ぶ）を採用した（requirements.md FR-13の2026-07-30注記参照）
- **（2026-07-29追加）** 画面構成変更（SCR-06廃止・SCR-10へのタブラベル変更・SCR-12新設）に伴い、
  `ReviewViewModel`を`GardenViewModel`へ統合する設計とした（3-2参照）。この結果`GardenViewModel`は
  FR-21（3D庭）・FR-14（ストリーク）・FR-10（実施率）・FR-16（AIコメント）・FR-17（週次レポート）と
  5つのFRを担う単一ViewModelになり、責務がやや大きい。実装時に見通しが悪くなるようであれば、
  `GardenViewModel`はFR-21/FR-14のみを保持し、FR-10/16/17部分を`GardenView`内の子View用の
  別ObservableObject（例：`GardenReviewSectionViewModel`）に分離する構成へ変更してよいか
  実装着手前に確認すること（periodTypeの単一ソース化という要件さえ満たせば、ViewModelの
  ファイル分割自体はユーザー要望の対象外の実装詳細のため）
- **（2026-07-29追加・実機確認後の修正）** SCR-12の予算入力欄は当初`TextField`＋
  `.keyboardType(.numberPad)`で実装したが、実機で「入力後にキーボードが閉じられなくなる」
  不具合が発生した（`.numberPad`に「完了」ボタンが標準で無いという既知のSwiftUI/UIKitの挙動。
  [Apple Developer Forums](https://developer.apple.com/forums/thread/758729)で確認）。
  ユーザーがAskUserQuestionでホイールピッカー（5〜300分・5分刻みプリセット）方式を選択し、
  `ERR-16`・`AppLockViewModel.budgetValidationError`を削除した（2-10・3-2・4-3・4-4参照）。
  **今後キーボードを使う数値入力欄を新設する場合は、同じ不具合を避けるため`.numberPad`単体では
  なく、ホイールピッカー／Stepper／`.toolbar`の完了ボタン付きのいずれかを最初から採用すること**
- **（2026-07-29追加・実機確認後の重要な発見）** `ScreenTimeSettings.todayAllowanceMinutes`は
  「今日の許容時間（`baseBudgetMinutes`−前日の遅れ合計）」であり、**「本日ここまでの実際の
  使用時間」を差し引いた値ではない**。Apple Screen Time APIはプライバシー保護のため、対象アプリの
  本日の実使用時間をメインアプリ側のコードへ公開する手段を提供していない（`DeviceActivityReport`
  拡張内でのみ計算・描画でき、その拡張の外へ結果を持ち出すことは意図的にブロックされている。
  [Apple Developer Forums](https://developer.apple.com/forums/thread/817256)で複数の開発者が同一の制約を報告）。
  実機確認でユーザーから「今日の残りが減らない」と指摘を受け、AskUserQuestionで対応方針を確認：
  **今回は`DeviceActivityReport`拡張の新設を保留し、basic_design.md SCR-12の表示ラベルを
  「今日の残り」→「今日の許容時間」に変更**して実態と一致させた（requirements.md FR-22の
  技術前提にも同じ制約を追記済み）。実使用時間ベースの表示が必要になった場合は、新規の
  `DeviceActivityReport`拡張ターゲットを追加する形で別途requirements.mdから正式に設計すること
  （本書執筆時点ではスコープ外）
- **（2026-07-29追加）** 上記のスコープ外判断に着手し、`TimeManagerActivityReport`（`DeviceActivityReport`
  拡張）を新設する設計を7-5に追記した。実装着手前に以下を確認すること：
  1. `RemainingGaugeView`の`Gauge(...).gaugeStyle(.accessoryCircularCapacity)`は本来ロック画面・
     ウィジェットアクセサリ向けのスタイルであり、通常のアプリ画面内での見た目が意図通りか
     Xcode Previewsで確認すること（ダミーの`RemainingScreenTimeConfiguration`を渡せば、
     Screen Time entitlement・実機なしでスタイルのみ確認できる）。意図と異なる場合は
     `.linearCapacity`等への変更を検討する
  2. `TimeManagerActivityReport`ターゲットもFirebase非依存の既存方針（1章）を踏襲する。
     `Models/ScreenTimeSettings.swift`以外のFirebase依存ファイルをsourcesに含めないこと
  3. `DeviceActivityReportScene.makeConfiguration`はAppleのドキュメント上メモリ・実行時間の
     制約（`DeviceActivityMonitor`拡張とは別の制約）があるとされている。集計対象アプリ数が
     多い場合の挙動は実機でのみ検証可能なため、実装後の実機確認項目に加えること
- **（2026-07-30追加・ユーザー要望）** SCR-12を「今日ロック中の確定設定（active）」と
  「編集中の下書き設定（draft）」に分離する設計変更を行った（2-10・3-2・7-2・7-3・7-5参照）。
  実装着手前に以下を確認すること：
  1. `ScreenTimeSettings`のJSON構造変更（フラット→`active`/`draft`のネスト構造）により、
     既存にApp Group保存済みの設定は初回読込時にデコード失敗し`.default`へ一度リセットされる。
     個人利用のみのPhase 1のため移行コードは書かず、ユーザー承認のうえ許容する（実装後、
     対象アプリ・予算設定の再設定が必要になる旨をユーザーに伝えること）
  2. 2026-07-29に追加した「予算変更を保存直後に即座に反映する」ラグ修正
     （`updateBudget`→`applyTodayAllowance()`の即時呼び出し）は、本改訂により意図的に取り消す。
     `updateDraftBudget`/`updateDraftSelection`はdraftを更新するのみで`applyTodayAllowance()`を
     呼ばない
  3. 前日の遅れ内訳（`DelayBreakdownItem`）はFirestoreの`schedules`/`records`から`ScreenTimeService`
     （メインアプリ）が導出する値のため、App Group永続化は行わずアプリ内`@Published`のみで
     保持する設計とした。アプリ再起動直後は次のフォアグラウンド復帰（`recalculateAndReschedule`）
     まで空配列のままである点に注意すること
- **（2026-08-05追加・複数枠対応）** FR-22を単一設定から`AppLockFrame`配列（最大10件）へ
  全面改訂した（2-10・3-2・7-2・7-3・7-5参照）。実装着手前に以下を確認すること：
  1. 直前2件（2026-07-29・2026-07-30）の項目にある`RemainingGaugeView`・`updateDraftBudget`・
     `updateDraftSelection`・`DailyConfig`・`screenTimeRestriction`（単一固定値）・
     `ScreenTimeSettings.todayAllowanceMinutes`（単一`Int?`）は、いずれも複数枠対応で
     **`RemainingGaugeListView`・`upsertDraftFrame`/`deleteDraftFrame`・`AppLockFrame`・
     `DeviceActivityName.forFrame(_:)`・`ScreenTimeSettings.todayAllowanceByFrameId`
     （`[FrameAllowance]`）に置き換え済み**である。当時の発見事項（実機不具合の原因・Apple側の
     制約自体）は現在も有効だが、型名・メソッド名は2-10・7-2・7-3・7-5の最新版を参照すること
  2. 既存データへの影響：`ScreenTimeSettings`のJSON構造が再度変わるため、既存にApp Group
     保存済みの設定は初回読込時にデコード失敗し`.default`（空配列）へ一度リセットされる。
     2026-07-30の前例と同じ方針でユーザー承認済み
  3. `ManagedSettingsStore(named:)`を枠ごとに生成する構成へ変更したため、旧`ManagedSettingsStore()`
     （名前なしデフォルトストア）を参照しているコードが残っていないか実装時に確認すること
     （`DeviceActivityMonitorExtension`・`ScreenTimeService`いずれも7-3・2-10の最新版は
     すべて`ManagedSettingsStore(named:)`に統一済み）

---

## 6. WG-01ホーム画面ウィジェットの技術設計（2026-07-22追加）

FR-20（ホーム画面ウィジェット）は、Widget ExtensionがFirebase非依存（1章参照）という既存方針を
維持したまま実現するため、**App Group共有コンテナ**経由でメインアプリからデータを渡す設計とする。

### 6-1. App Groups

- App Group ID：`group.com.hoshikenta.timemanager`
- `TimeManager`（メインアプリ）・`TimeManagerWidget`（Widget Extension）両ターゲットの
  entitlementsファイルに`com.apple.security.application-groups`として同じIDを追加する
  （`project.yml`の`CODE_SIGN_ENTITLEMENTS`で指定するentitlementsファイルを更新）
- Apple Developer Portalでの App Group 登録が必要（Xcodeの自動署名（`CODE_SIGN_STYLE: Automatic`、
  既存の`teamSigning`設定）を使えば、初回ビルド時にXcodeがApple ID認証を介して自動登録できる想定。
  ユーザーのApple Developer Program登録・Team ID（AATT2S7YBZ）は設定済み）

### 6-2. データ受け渡し

```swift
// Models/WidgetScheduleEntry.swift（TimeManager・TimeManagerWidget両ターゲットで共有。Firebase非依存）
struct WidgetScheduleEntry: Codable {
    let startTime: String
    let endTime: String // 2026-07-24追加：表示上限を超えた際、終了済みの予定を読み飛ばす判定に使う
    let title: String
    let isProtectedTime: Bool
}
```

カテゴリ情報は一度`categoryName`/`categoryColorHex`として追加したが、ウィジェットにカテゴリタグは
不要というユーザー要望により2026-07-22に削除した（`WidgetDataBridge`は`categories`を受け取らない
形に戻した）。

- メインアプリ側（`FirestoreService`が`schedules`/`scheduleExceptions`いずれかの変化を検知するたび、
  および`RootView`の`scenePhase`が`.active`になるたび）：`schedules(on: Date())`の結果を`startTime`
  昇順に整形して`[WidgetScheduleEntry]`としてJSONEncodeし、
  `UserDefaults(suiteName: "group.com.hoshikenta.timemanager")`に保存したうえで
  `WidgetCenter.shared.reloadTimelines(ofKind: "TodayScheduleWidget")`を呼ぶ
  （件数は絞らずに全件保存し、表示件数の上限はWidget Extension側の`WidgetScheduleRow`表示ロジックで
  Medium＝3件・Large＝6件に絞る）
- サインアウト時（`FirestoreService.stopListening()`）：共有コンテナのデータを削除し、
  同様に`reloadTimelines`を呼ぶ
- Widget Extension側（`TodayScheduleTimelineProvider`）：同じ`UserDefaults(suiteName:)`から
  読み取ってタイムラインエントリを生成する。データがない場合は空状態（「本日の予定はありません」）
  を表示する

### 6-3. WidgetKit構成

- `TimeManagerWidgetBundle`に既存の`TimeManagerLiveActivity`と並べて`TodayScheduleWidget`
  （`Widget`プロトコル準拠）を追加する
- `supportedFamilies([.systemMedium, .systemLarge])`でMedium・Largeに対応する（2026-07-22変更。
  当初はLargeのみだったが、ユーザー要望でMediumを追加）。`@Environment(\.widgetFamily)`で
  表示件数（Medium＝3件・Large＝6件）とLarge限定の空の挿絵表示を切り替える
- タイムラインは単一エントリ（`.never`ポリシー）とし、更新はメインアプリからの
  `reloadTimelines`呼び出しにのみ依存する（1-5節同様、Phase 1ではポーリング等は行わない）

### 6-4. 見た目のみの部品の共有（2026-07-22追加）

ホーム画面（SCR-03）と同じデザイン（空の挿絵・「誓」印）をウィジェットにも反映するため、
`Views/Components/JournalComponents.swift`から`Haptics`に依存しない見た目のみの部品
（`DayPhase`・`SkyScene`・`TapedPicture`・`OathMark`）を`Views/Components/JournalVisuals.swift`
として分離し、`project.yml`の`TimeManagerWidget`ターゲットのソースに追加した
（`Color(hex:)`が定義された`Extensions/Color+Hex.swift`も同様に追加）。
`Haptics`に依存する`SealStampButton`・`InkTabSwitcher`等は引き続き`JournalComponents.swift`に残し、
Widget Extensionのソースには含めない。これによりLA-01用に個別実装していた`OathGlyph`は不要になり削除、
`OathMark`に統一した。

### 6-5. ウィジェット内での実施記録（2026-08-11新設）

> 2026-10-28：以下の当日固定dateKey／同日合成は旧実装の履歴。現行はSection 10で、前日継続を含むoccurrenceの元開始日をdateKeyに保存し、表示・記録・終了判定に同じ実区間を使う。共有sourceの構成はproject.ymlを正とし、全Models共有を前提にしない。

requirements.md FR-20「ウィジェット内での実施記録」の技術設計。iOS 17以降限定（`AppIntent`を
使うインタラクティブウィジェットの最小要件）。`TimeManagerWidget`ターゲットは既に`project.yml`で
`TimeManager/Models`フォルダ全体を共有しているため（6-2参照）、`Schedule`・`Record`・
`RecordStatus`等の既存モデルはそのまま参照できる（`Weekday`単体切り出しで発生したような
クロスターゲット共有漏れはこの機能では発生しない）。

#### 6-5-1. `WidgetScheduleEntry`の拡張

```swift
// Models/WidgetScheduleEntry.swift（既存ファイルを拡張）
struct WidgetScheduleEntry: Codable {
    let scheduleId: String   // 新規：記録操作の対象特定に必要
    let dateKey: String      // 新規：Record.dateと同じ形式（YYYY-MM-DD）。繰り返し予定のこの回を特定する
    let startTime: String
    let endTime: String
    let title: String
    let isProtectedTime: Bool
    var recordStatus: RecordStatus   // 新規：Models/Schedule.swiftの既存enumを再利用
    var actualStartAt: Date?         // 新規
    var actualEndAt: Date?           // 新規
}
```
`recordStatus`/`actualStartAt`/`actualEndAt`を`var`にするのは、6-5-3の
`TodayScheduleProvider`が未同期のウィジェット内操作をこの構造体へ上書きするため。

#### 6-5-2. `WidgetDataBridge`の拡張（メインアプリ側の書き出し）

```swift
// Services/WidgetDataBridge.swift
enum WidgetDataBridge {
    static func updateTodaySchedules(_ schedules: [Schedule], records: [Record]) {  // records引数を追加
        let entries = schedules
            .sorted { $0.startTime < $1.startTime }
            .map { schedule -> WidgetScheduleEntry in
                let dateKey = Date().dateKey
                let record = records.first { $0.scheduleId == schedule.id && $0.date == dateKey }
                return WidgetScheduleEntry(
                    scheduleId: schedule.id,
                    dateKey: dateKey,
                    startTime: schedule.startTime,
                    endTime: schedule.endTime,
                    title: schedule.title,
                    isProtectedTime: schedule.isProtectedTime,
                    recordStatus: record?.status ?? .notStarted,
                    actualStartAt: record?.actualStartAt,
                    actualEndAt: record?.actualEndAt
                )
            }
        // ...（JSONEncode・reloadTimelinesは変更なし）
    }
}
```
呼び出し元（`FirestoreService.updateWidgetData()`・`RootView.onForegroundActive()`）は
`records:`引数を追加して`FirestoreService.shared.records`を渡すよう更新する。

#### 6-5-3. ウィジェット内の一時保存（`WidgetPendingRecord`・`WidgetRecordStore`）

```swift
// Models/WidgetScheduleEntry.swift に追加（TimeManager・TimeManagerWidget両ターゲット共有）

/// ウィジェット内でスタート/ストップをタップした際、実際にタップされた時刻のまま端末内に
/// 一時保存するレコード。Widget ExtensionはFirebase非依存のため直接Firestoreへ書き込まず、
/// メインアプリが次回フォアグラウンド復帰時にこのキューを読み取ってFirestoreへ反映してから
/// 該当分を消去する（同期に失敗した分は残し、次回のフォアグラウンド復帰で再試行する）
struct WidgetPendingRecord: Codable {
    let scheduleId: String
    let dateKey: String
    var actualStartAt: Date
    var actualEndAt: Date?
}

/// App Group共有UserDefaultsでのCRUD。Widget ExtensionのAppIntent（書き込み）と
/// TodayScheduleProvider（読み取り）、メインアプリの同期処理（読み取り・消去）の3箇所から使う
enum WidgetRecordStore {
    private static let key = "widgetPendingRecords"

    private static func load() -> [WidgetPendingRecord] {
        guard let defaults = UserDefaults(suiteName: WidgetSharedStorage.appGroupID),
              let data = defaults.data(forKey: key),
              let records = try? JSONDecoder().decode([WidgetPendingRecord].self, from: data)
        else { return [] }
        return records
    }

    private static func save(_ records: [WidgetPendingRecord]) {
        guard let defaults = UserDefaults(suiteName: WidgetSharedStorage.appGroupID),
              let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: key)
    }

    static func pendingRecord(scheduleId: String, dateKey: String) -> WidgetPendingRecord? {
        load().first { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
    }

    /// StartWidgetRecordIntentから呼ぶ
    static func upsertStart(scheduleId: String, dateKey: String, at date: Date) {
        var records = load()
        records.removeAll { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
        records.append(WidgetPendingRecord(scheduleId: scheduleId, dateKey: dateKey, actualStartAt: date))
        save(records)
    }

    /// StopWidgetRecordIntentから呼ぶ。対応するupsertStart済みの一時保存が無い場合は何もしない
    static func markStop(scheduleId: String, dateKey: String, at date: Date) {
        var records = load()
        guard let index = records.firstIndex(where: { $0.scheduleId == scheduleId && $0.dateKey == dateKey }) else { return }
        records[index].actualEndAt = date
        save(records)
    }

    /// メインアプリの同期処理から呼ぶ
    static func allPendingRecords() -> [WidgetPendingRecord] { load() }

    /// 同期に成功した1件だけを消去する（失敗分は残し次回再試行する）
    static func remove(scheduleId: String, dateKey: String) {
        var records = load()
        records.removeAll { $0.scheduleId == scheduleId && $0.dateKey == dateKey }
        save(records)
    }
}
```

`TodayScheduleProvider.loadSchedules()`は、`WidgetDataBridge`が書き出した`[WidgetScheduleEntry]`を
読み取った後、`WidgetRecordStore.pendingRecord(scheduleId:dateKey:)`があれば
`recordStatus`/`actualStartAt`/`actualEndAt`をその内容で上書きする（未同期のウィジェット内操作を
優先表示するため）。

> ⚠️ 2026-08-12改訂：`upsertStart`／`remove`の呼び出し元に`HomeViewModel`（`TimeManager`本体
> ターゲット）が加わった。以前は`StartWidgetRecordIntent`／`StartLiveActivityRecordIntent`
> （いずれもウィジェット/Live Activity発の操作）からしか`upsertStart`が呼ばれておらず、
> アプリ内（`HomeView`）でスタートした記録には対応する一時保存が存在しなかった。そのため
> Live Activity自身のストップボタン（`StopLiveActivityRecordIntent`→`markStop`）を押しても
> 「対応するupsertStart済みの一時保存が無い」ため何も起きず、Firestoreに反映されない不具合が
> あった（ユーザー報告により発覚。3-2節`HomeViewModel`参照）。`HomeViewModel.startRecord`で
> `upsertStart`、`stopRecord`/`cancelRecord`でアプリ側完結を示すため同じキーの`remove`を
> 呼ぶよう修正した。

#### 6-5-4. `AppIntent`（`TimeManagerWidget`ターゲット、iOS 17以降）

```swift
// TimeManagerWidget/WidgetRecordIntents.swift
import AppIntents
import WidgetKit

@available(iOS 17.0, *)
struct StartWidgetRecordIntent: AppIntent {
    static var title: LocalizedStringResource = "記録を開始"
    @Parameter(title: "scheduleId") var scheduleId: String
    @Parameter(title: "dateKey") var dateKey: String

    init() {}
    init(scheduleId: String, dateKey: String) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
    }

    func perform() async throws -> some IntentResult {
        WidgetRecordStore.upsertStart(scheduleId: scheduleId, dateKey: dateKey, at: Date())
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedStorage.widgetKind)
        return .result()
    }
}

@available(iOS 17.0, *)
struct StopWidgetRecordIntent: AppIntent {
    static var title: LocalizedStringResource = "記録を終了"
    @Parameter(title: "scheduleId") var scheduleId: String
    @Parameter(title: "dateKey") var dateKey: String

    init() {}
    init(scheduleId: String, dateKey: String) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
    }

    func perform() async throws -> some IntentResult {
        WidgetRecordStore.markStop(scheduleId: scheduleId, dateKey: dateKey, at: Date())
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedStorage.widgetKind)
        return .result()
    }
}
```
`Button(intent: StartWidgetRecordIntent(scheduleId:dateKey:))`のように初期化して使う
（`Button`/`Toggle`が`AppIntent`を受け取る初期化子はiOS17以降のみ提供されるため、
呼び出し側の`WidgetScheduleRow`も`@available(iOS 17.0, *)`で分岐する）。

#### 6-5-5. `WidgetScheduleRow`の3状態表示

```swift
// TimeManagerWidget/TodayScheduleWidget.swift（WidgetScheduleRow拡張）
@available(iOS 17.0, *)
@ViewBuilder
private var recordingControl: some View {
    switch schedule.recordStatus {
    case .notStarted:
        Button(intent: StartWidgetRecordIntent(scheduleId: schedule.scheduleId, dateKey: schedule.dateKey)) {
            Text("スタート")
        }
    case .inProgress:
        HStack(spacing: 6) {
            if let start = schedule.actualStartAt {
                // Text(timerInterval:)：タイムライン再読み込みなしに端末側が自動更新するライブ表示
                // （公式サポートAPI。「点滅」の代替として採用）。上限は十分に長い24時間先に設定する
                Text(timerInterval: start...start.addingTimeInterval(24 * 60 * 60), countsDown: false)
                    .monospacedDigit()
            }
            Button(intent: StopWidgetRecordIntent(scheduleId: schedule.scheduleId, dateKey: schedule.dateKey)) {
                Text("ストップ")
            }
        }
    case .done:
        if let start = schedule.actualStartAt, let end = schedule.actualEndAt {
            Text("\(start.formatted(.dateTime.hour().minute()))–\(end.formatted(.dateTime.hour().minute()))")
        }
    }
}
```
タイトルは`schedule.recordStatus == .inProgress`のとき`Color.appDuskText`・太字にする（点滅の代替）。
`recordingControl`自体は`schedule.isProtectedTime`かつiOS17以降の場合のみ行に追加する。

#### 6-5-6. メインアプリ側の同期（`FirestoreService.reconcileWidgetRecord`・`WidgetRecordSyncService`）

`FirestoreService.startRecord`/`stopRecord`は`FieldValue.serverTimestamp()`で「呼び出し時点」を
記録するため、ウィジェットでタップしてからアプリを開くまで時間が空くケースにそのまま使うと、
実際にタップした時刻ではなく同期処理を実行した時刻が記録されてしまう（`Record.delayMinutes`の
計算が狂う）。そのため、実際にタップされた`Date`をそのまま書き込む専用メソッドを新設する。

```swift
// Services/FirestoreService.swift に追加
/// FR-20拡張：ウィジェットで記録した開始・終了時刻を、実際にタップされた時刻のままFirestoreへ
/// 反映する。startRecord/stopRecordと異なりFieldValue.serverTimestamp()は使わない
func reconcileWidgetRecord(scheduleId: String, date: String, actualStartAt: Date, actualEndAt: Date?) async throws {
    guard let uid = currentUserId else { return }
    try await logged("reconcileWidgetRecord") {
        let ref = db.collection("users").document(uid).collection("records").document("\(scheduleId)_\(date)")
        var data: [String: Any] = [
            "scheduleId": scheduleId,
            "date": date,
            "actualStartAt": actualStartAt
        ]
        if let actualEndAt {
            data["status"] = RecordStatus.done.rawValue
            data["actualEndAt"] = actualEndAt
        } else {
            data["status"] = RecordStatus.inProgress.rawValue
        }
        try await ref.setData(data, merge: true)
    }
    if actualEndAt != nil {
        await NotificationService.shared.cancelFollowUpNotifications(scheduleId: scheduleId, date: date)
    }
}
```

```swift
// Services/WidgetRecordSyncService.swift（新規）
/// RootView.onForegroundActive()から呼ぶ。WidgetRecordStoreの未同期分をFirestoreへ反映し、
/// **完了済み（ストップ済み）の記録だけ**消去する（失敗分・進行中の分は残し次回のフォアグラウンド
/// 復帰で再試行する）。
///
/// ⚠️ 2026-08-11バグ修正：当初は同期に成功しさえすれば（進行中でも）ローカルの一時保存を
/// 消去していたため、「スタート」→ストップを押す前に一度でもアプリがフォアグラウンド復帰
/// （同期が走り一時保存が消去される）→その後「ストップ」を押しても`WidgetRecordStore.markStop`が
/// 探す一時保存が既に無く何もしない、という順序で「ストップを押してもアプリ側に記録されない」
/// 不具合になっていた（ユーザー報告により発覚）。進行中（actualEndAt == nil）の記録はFirestoreへの
/// 同期自体は行うが、ローカルの一時保存は`markStop`が後で見つけられるよう残す
enum WidgetRecordSyncService {
    static func reconcilePendingRecords() async {
        for pending in WidgetRecordStore.allPendingRecords() {
            do {
                try await FirestoreService.shared.reconcileWidgetRecord(
                    scheduleId: pending.scheduleId,
                    date: pending.dateKey,
                    actualStartAt: pending.actualStartAt,
                    actualEndAt: pending.actualEndAt
                )
                if pending.actualEndAt != nil {
                    WidgetRecordStore.remove(scheduleId: pending.scheduleId, dateKey: pending.dateKey)
                }
            } catch {
                continue  // 失敗分は残す。ログはFirestoreService.logged内で既に記録される
            }
        }
    }
}
```

`RootView.onForegroundActive()`に追加：
```swift
Task {
    await WidgetRecordSyncService.reconcilePendingRecords()
    // 同期後、ウィジェットの表示を最新のFirestore状態に更新するため再度書き出す
    WidgetDataBridge.updateTodaySchedules(FirestoreService.shared.schedules(on: Date()), records: FirestoreService.shared.records)
}
```

#### 6-5-7. project.yml（変更なし）

`TimeManagerWidget`ターゲットは既に`TimeManager/Models`フォルダ全体・`AppIntents`フレームワーク
（システム標準のため明示的なpackage定義不要）を利用できる状態のため、project.ymlの変更は不要。
新規ファイル（`WidgetRecordIntents.swift`）は`TimeManagerWidget`フォルダ内に配置すれば
既存の`- path: TimeManagerWidget`指定で自動的に含まれる。

---

## 7. FR-22 Screen Time連携の技術設計（2026-07-29追加）

worktree-desktopブランチでのスパイク検証（progress.md 2026-07-28参照。権限リクエスト→
`FamilyActivityPicker`でのアプリ選択→`ManagedSettingsStore`シールド適用、および
`DeviceActivityEvent`しきい値到達での自動シールドの双方を実機で実証済み）で動作確認済みの構成を、
恒久実装向けに整理したものである。スパイクのコード自体はユーザー指示により全削除済みのため、
本章の内容が実装の唯一の参照元になる。

### 7-1. 新規App Extensionターゲット：`TimeManagerScreenTimeMonitor`

`DeviceActivityMonitor`のサブクラスをホストする専用ターゲット。`TimeManagerWidget`と同じく
Firebase非依存（1章参照）。

```yaml
# project.yml：TimeManagerターゲットのdependenciesに追加
  TimeManager:
    dependencies:
      - target: TimeManagerWidget
        embed: true
      - target: TimeManagerScreenTimeMonitor   # 追加
        embed: true                            # 追加
      - package: Firebase
        product: FirebaseCore
      # ...（他は変更なし）

# project.yml：新規ターゲット定義（TimeManagerWidgetの定義パターンを踏襲）
  TimeManagerScreenTimeMonitor:
    type: app-extension
    platform: iOS
    sources:
      - path: TimeManagerScreenTimeMonitor
        excludes:
          - Info.plist
      - path: TimeManager/Models/ScreenTimeSettings.swift   # 7-2参照。App Group経由の共有データ型
    settings:
      groups: [versioning, teamSigning]
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.hoshikenta.timemanager.TimeManagerScreenTimeMonitor
        GENERATE_INFOPLIST_FILE: NO
        INFOPLIST_FILE: TimeManagerScreenTimeMonitor/Info.plist
        SKIP_INSTALL: YES
        SWIFT_VERSION: "5.0"
        CODE_SIGN_ENTITLEMENTS: TimeManagerScreenTimeMonitor/TimeManagerScreenTimeMonitor.entitlements

# project.yml：schemesブロックにも追加（TimeManagerWidgetスキームと同形式）
schemes:
  TimeManagerScreenTimeMonitor:
    build:
      targets:
        TimeManagerScreenTimeMonitor: all
    run:
      config: Debug
```

**`TimeManagerScreenTimeMonitor/Info.plist`**（`TimeManagerWidget/Info.plist`の`NSExtensionPointIdentifier`
のみ差し替え。末尾の`-extension`を落とすとApp Store Connectで拒否される既知の間違いパターンのため
省略しないこと。スパイクでWebSearch確認済み）：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDisplayName</key>
	<string>TimeManagerScreenTimeMonitor</string>
	<key>CFBundleIdentifier</key>
	<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleName</key>
	<string>$(PRODUCT_NAME)</string>
	<key>CFBundleExecutable</key>
	<string>$(EXECUTABLE_NAME)</string>
	<key>CFBundlePackageType</key>
	<string>XPC!</string>
	<key>CFBundleShortVersionString</key>
	<string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key>
	<string>$(CURRENT_PROJECT_VERSION)</string>
	<key>NSExtension</key>
	<dict>
		<key>NSExtensionPointIdentifier</key>
		<string>com.apple.deviceactivity.monitor-extension</string>
	</dict>
</dict>
</plist>
```

**`TimeManagerScreenTimeMonitor/TimeManagerScreenTimeMonitor.entitlements`**：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.family-controls</key>
	<true/>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.com.hoshikenta.timemanager</string>
	</array>
</dict>
</plist>
```

**`TimeManager/TimeManager.entitlements`（メインアプリ側。既存ファイルに追記）**：`AuthorizationCenter`・
`FamilyActivityPicker`・（`stopMonitoringAndRemoveShield()`での）`ManagedSettingsStore`呼び出しに
必要なため、`com.apple.developer.family-controls`（`<true/>`）を追加する（既存の
`com.apple.developer.applesignin`・`com.apple.developer.usernotifications.time-sensitive`・
`com.apple.security.application-groups`と並記。App Groupsは既存値をそのまま流用できる）。

### 7-2. App Group経由のデータ受け渡し

> ⚠️ 2026-08-05（複数枠対応）：`ScreenTimeSettings`／`AppLockFrame`／`FrameAllowance`の型定義は
> Section 2-10で定義したものと完全に同一（同じ`Models/ScreenTimeSettings.swift`を
> `TimeManager`・`TimeManagerScreenTimeMonitor`・`TimeManagerActivityReport`の3ターゲットで共有する）。
> 本節では再掲による定義ドリフトを避けるため型定義の重複を割愛し、2-10を参照する
> （旧版の本節は`monitoringRegisteredDateKey`フィールドが2-10側にのみ追記され本節には
> 反映されないまま残るという定義ドリフトが実際に発生していたため、今回の全面改訂で解消する）。

`ScreenTimeService`（2-10）は`settings`が変わるたび（枠の追加・編集・削除確定時・
`recalculateAndReschedule()`が`todayAllowanceByFrameId`を更新したとき）に`saveToAppGroup()`を呼ぶ。
`DeviceActivityMonitorExtension`（別プロセス）は`eventDidReachThreshold`が呼ばれた瞬間に
`loadFromAppGroup()`で最新値を読み込む（プロセス間はUserDefaultsのファイルI/Oのみで同期し、
XPC通知等の追加の仕組みは不要）。この同期方式自体は複数枠対応の前後で変更ない。

### 7-3. `DeviceActivityMonitorExtension`本体（2026-08-05：複数枠対応で全面改訂）

```swift
// TimeManagerScreenTimeMonitor/DeviceActivityMonitorExtension.swift
import DeviceActivity
import FamilyControls
import ManagedSettings

final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    /// FR-22 Step5：しきい値到達時、発火した`activity`（DeviceActivityName）から対象の枠idを
    /// 特定し、その枠専用の名前付きManagedSettingsStoreでシールドを適用する（他の枠のストア・
    /// シールドには一切影響しない。技術前提「名前付きManagedSettingsStoreの上限」参照）
    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        guard event == .budgetExceeded,
              let frameId = activity.frameId,
              let settings = ScreenTimeSettings.loadFromAppGroup(),
              let frame = settings.active.first(where: { $0.id == frameId })
        else { return }
        applyShield(for: frame.restrictedSelection, storeName: .forFrame(frameId))
    }

    /// FR-22 Step6：新しい日（0時）が始まったタイミングで、発火した`activity`に対応する枠の
    /// シールドを解除する。全枠が同じ「当日0時〜24時」のスケジュールで個別に監視登録されているため
    /// （2-10 applyTodayAllowances()参照）、本メソッドは日をまたぐたびに枠の数だけ個別に呼ばれ、
    /// 結果として全枠分のシールドが解除される（1回の呼び出しで全枠をまとめて処理するわけではない）
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard let frameId = activity.frameId else { return }
        removeShield(storeName: .forFrame(frameId))
    }

    private func applyShield(for selection: FamilyActivitySelection, storeName: ManagedSettingsStore.Name) {
        let store = ManagedSettingsStore(named: storeName)
        store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        store.shield.applicationCategories = selection.categoryTokens.isEmpty
            ? nil : .specific(selection.categoryTokens)
    }

    private func removeShield(storeName: ManagedSettingsStore.Name) {
        let store = ManagedSettingsStore(named: storeName)
        store.shield.applications = nil
        store.shield.applicationCategories = nil
    }
}
```

`DeviceActivityName.forFrame(_:)`・`.frameId`・`ManagedSettingsStore.Name.forFrame(_:)`は
2-10で定義した共有拡張（`Models/ScreenTimeSettings.swift`）をそのまま参照する。

`removeShield(storeName:)`相当のロジックは`ScreenTimeService.stopMonitoringAndRemoveShield(frameId:)`
（2-10、メインアプリ側）にも枠単位で重複して持たせる（メインアプリからの明示的な停止操作と、
拡張からの日次自動解除は呼び出し経路が異なるため。architecture.md 2.1で確定した「監視停止と
シールド解除は必ず同時に扱う」というルールを両経路で守るための意図的な重複。2026-08-05：
複数枠対応後も同じ理由でこの重複を維持する）。

### 7-4. `ScreenTimeService.recalculateAndReschedule`の呼び出しトリガー

WG-01（6-2）の`WidgetDataBridge`と同じ`RootView`の`scenePhase`監視に相乗りする。

> ⚠️ 2026-07-29（実機確認後の修正）：`.onChange(of: scenePhase)`のみに繋いだ実装では、
> アプリの**初回起動時（コールドスタート）には発火しない**（SwiftUIの`onChange`は値の変化に
> 反応するため、初期値の設定自体はトリガーにならない）。これにより「起動直後は『今日の残り』
> セクションが表示されない（バックグラウンド→フォアグラウンド復帰を1回経ないと計算されない）」
> という不具合が実機で見つかった。`RootView.onAppear`（`checkExistingSession()`の直後）にも
> 同じ再計算処理を呼び出すよう修正した。

```swift
// RootView.swift：呼び出しロジックは private func recalculateScreenTimeAllowance() に集約し、
// onAppear（checkExistingSession()直後、isSignedInがtrueの場合）と
// onChange(of: scenePhase)（newPhase == .active && isSignedInの場合）の両方から呼ぶ
private func recalculateScreenTimeAllowance() {
    guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return }
    Task {
        await ScreenTimeService.shared.recalculateAndReschedule(
            yesterdaysProtectedSchedules: FirestoreService.shared.schedules(on: yesterday).filter { $0.isProtectedTime },
            yesterday: yesterday,
            records: FirestoreService.shared.records
        )
    }
}
```

> ⚠️ 2026-07-30（バグ修正）：以前は`yesterdayDateKey: yesterday.dateKey`（String）のみを渡しており、
> `recalculateAndReschedule`内部で`Record.delayMinutes(...)`を`on:`省略（デフォルトの「今日」の日付）で
> 呼び出していたため、完了済みの回の遅れが常に約-24時間分の負の値になり`max(0, ...)`で常に0扱いに
> クランプされる不具合があった（アプリロック画面の「残り時間」が常に0分になる不具合の調査中に発見）。
> `yesterday: Date`をそのまま渡すよう修正し、内部で`on: yesterday`を`delayMinutes`に渡すようにした。

> ⚠️ 起動直後は`FirestoreService`の`addSnapshotListener`がまだFirestoreからの実データを
> 受け取っていない可能性があり、その場合`yesterdaysProtectedSchedules`が空のまま計算され
> `todayAllowanceMinutes`が`baseBudgetMinutes`のまま（前日の遅れが未反映）になることがある。
> Firestoreのローカルキャッシュは通常ほぼ即時に返るため実用上の影響は小さいと判断し、
> 本格的なCombineベースの再計算（`schedules`/`records`購読への切り替え）は行わない
> （次のフォアグラウンド復帰時に正しい値へ自己修復されるため）。

> ⚠️ 2026-07-30追加：`onForegroundActive()`から`recalculateScreenTimeAllowance()`と並べて
> `ScreenTimeService.shared.refreshAuthorizationStatusIfNeeded()`も呼ぶよう追加した
> （`Task { await ScreenTimeService.shared.refreshAuthorizationStatusIfNeeded() }`）。
> `AuthorizationCenter.authorizationStatus`の既知の不具合（2-10節参照）に対応するための
> 自己修復処理で、過去に一度でも権限リクエスト済みなのに`.notDetermined`を示している場合のみ
> サイレントに再リクエストする。

> ⚠️ 2026-08-01追加：FR-23（遅れ時間の計算方法設定）が同じ「今日ぶんは変更不可・編集は翌日から
> 反映」パターンを採用したため、`onForegroundActive()`に`DelayCalculationMode.promoteIfNeeded()`
> （引数なし＝`today: Date()`）の呼び出しも追加した。`ScreenTimeSettings`の昇格判定
> （`recalculateAndReschedule`内部）とは別の独立した仕組みだが、同じ「日付が変わった最初の
> フォアグラウンド復帰時にdraftをactiveへ昇格する」という考え方で統一している。

FR-22 Step6（アプリを1日以上開かなかった場合は直近の登録がそのまま有効であり続ける）は、
このトリガーが「フォアグラウンド復帰のたび」である以上、追加の実装なしに自然に満たされる
（OS側の`DeviceActivityCenter`監視はアプリのプロセスと独立して動作し続けるため）。

### 7-5. ライブ残り時間表示：`DeviceActivityReport`拡張（FR-22拡張。2026-07-29追加）

> 拡張が描く形（円から、右上の残り時間と下の棒へ）と、行の並べ方は、17-1で置き換えた（2027-01-01）。集計の方法と、1つにまとめて描く仕組みは、この節のまま。

7-1〜7-4の`TimeManagerScreenTimeMonitor`（`DeviceActivityMonitor`拡張）とは別の、新規App
Extensionターゲット`TimeManagerActivityReport`（`DeviceActivityReport`拡張）を追加する。
この拡張は「計算結果を持ち出す」のではなく「計算結果を描画したViewをホストアプリの画面に
直接埋め込む」ためのものである点が7-1〜7-4の拡張と根本的に異なる（architecture.md 2.2節・
requirements.md FR-22技術前提参照）。

**project.ymlへの追加**（`TimeManagerScreenTimeMonitor`の定義パターンを踏襲）：

```yaml
# project.yml：TimeManagerターゲットのdependenciesに追加
  TimeManager:
    dependencies:
      - target: TimeManagerScreenTimeMonitor
        embed: true
      - target: TimeManagerActivityReport        # 追加
        embed: true                              # 追加
      # ...（他は変更なし）

# project.yml：新規ターゲット定義
  TimeManagerActivityReport:
    type: app-extension
    platform: iOS
    sources:
      - path: TimeManagerActivityReport
        excludes:
          - Info.plist
      - path: TimeManager/Models/ScreenTimeSettings.swift   # todayAllowanceMinutes読み込みに必要
    settings:
      groups: [versioning, teamSigning]
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.hoshikenta.timemanager.TimeManagerActivityReport
        GENERATE_INFOPLIST_FILE: NO
        INFOPLIST_FILE: TimeManagerActivityReport/Info.plist
        SKIP_INSTALL: YES
        SWIFT_VERSION: "5.0"
        CODE_SIGN_ENTITLEMENTS: TimeManagerActivityReport/TimeManagerActivityReport.entitlements

# project.yml：schemesブロックにも追加
schemes:
  TimeManagerActivityReport:
    build:
      targets:
        TimeManagerActivityReport: all
    run:
      config: Debug
```

**`TimeManagerActivityReport/Info.plist`**（`NSExtensionPointIdentifier`が
`DeviceActivityMonitor`拡張とは異なる値になる点に注意。7-1の`TimeManagerScreenTimeMonitor/Info.plist`
と混同しないこと）：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDisplayName</key>
	<string>TimeManagerActivityReport</string>
	<key>CFBundleIdentifier</key>
	<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleName</key>
	<string>$(PRODUCT_NAME)</string>
	<key>CFBundleExecutable</key>
	<string>$(EXECUTABLE_NAME)</string>
	<key>CFBundlePackageType</key>
	<string>XPC!</string>
	<key>CFBundleShortVersionString</key>
	<string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key>
	<string>$(CURRENT_PROJECT_VERSION)</string>
	<key>NSExtension</key>
	<dict>
		<key>NSExtensionPointIdentifier</key>
		<string>com.apple.deviceactivityui.report-extension</string>
	</dict>
</dict>
</plist>
```

> ⚠️ 2026-07-30、三段階で訂正：
> 1回目：初版では7-1の`DeviceActivityMonitor`拡張と同じ理由で`NSExtensionPrincipalClass`が必要と
> 判断し明示指定していたが、実機ビルドで「Cannot find type 'DeviceActivityReportExtension'/
> 'DeviceActivityReportScene' in scope」というコンパイルエラーが発生した。`DeviceActivityReportExtension`は
> `DeviceActivityMonitor`（クラスベースの旧来API）とは別系統で`WidgetBundle`と同じ`@main`ベースの
> SwiftUI形式のプロトコルだと判断し、`NSExtensionPrincipalClass`を削除して`@main`を追加したが、
> **同じエラーのまま解消しなかった**。
> 2回目：Apple Developer Forumsを調査した結果、正しい`NSExtensionPointIdentifier`は
> `com.apple.deviceactivity.report-extension`ではなく**`com.apple.deviceactivityui.report-extension`**
> （`deviceactivityui`）だと判明し訂正したが、**これも同じエラーのまま解消しなかった**
> （Info.plistの値はそもそもSwiftのコンパイル時型解決には影響しないため、的外れな修正だった）。
> 3回目：ユーザーに`DeviceActivity`モジュールのGenerated Interface全文（約1600行）を貼ってもらい
> 直接確認したところ、ファイル末尾に`// MARK: - SwiftUI Additions`という区切りがあり、
> `import ExtensionFoundation` / `import ExtensionKit` / `import SwiftUI`に続けて
> 「`// Available when SwiftUI is imported with DeviceActivity`」という注記とともに
> `DeviceActivityReportExtension`・`DeviceActivityReportScene`・`DeviceActivityReport`・
> `DeviceActivityResults`等が定義されていることを発見した。**これらは`DeviceActivity`と`SwiftUI`を
> 両方importしたときだけ見えるクロスインポート・オーバーレイAPIであり、`TimeManagerActivityReportExtension.swift`が
> `import SwiftUI`していなかったことが真の原因**だった（`RemainingScreenTimeReport.swift`は
> 両方importしていたため、同じ型を使っていてもエラーが出ていなかった＝ファイルによってエラーの
> 有無が違うという不可解な現象の説明もこれでついた）。`import SwiftUI`を追加して解消。
> `@main`・`NSExtensionPrincipalClassなし`・`com.apple.deviceactivityui.report-extension`という
> 1〜2回目の修正内容自体は、Generated Interfaceの実例コード（`ExampleView`のコメント含む）とも
> 一致しており誤りではなかったため、そのまま維持した。

**`TimeManagerActivityReport/TimeManagerActivityReport.entitlements`**：7-1の
`TimeManagerScreenTimeMonitor.entitlements`と同一内容（Family Controls・App Groups）。

> ⚠️ 2026-07-30訂正：`DeviceActivityReport.Context.remainingScreenTime`は当初この拡張内に定義していたが、
> 実機ビルドで`AppLockView`（メインアプリ）から「Type 'DeviceActivityReport.Context' has no member
> 'remainingScreenTime'」というエラーが発生した。拡張ターゲットとメインアプリターゲットは別モジュールの
> ため、両方で使う識別子は`Models/ScreenTimeSettings.swift`（`DeviceActivityName`/`DeviceActivityEvent.Name`と
> 同様の既存の共有パターン）に定義する必要があった。`DeviceActivityReport.Context`自体も
> クロスインポート・オーバーレイAPIのため、`ScreenTimeSettings.swift`に`import SwiftUI`を追加した
> （2-10節参照）。

**`RemainingScreenTimeReport.swift`本体（2026-08-05：複数枠対応で全面改訂）**：

> ⚠️ 2026-08-05（複数枠対応の技術方針）：技術前提「`DeviceActivityReport`を画面内に複数同時に
> インスタンス化することは避ける」を踏まえ、拡張は「1枠1ゲージ」の単一`RemainingScreenTimeConfiguration`
> ではなく、**全active枠ぶんのゲージ設定を配列で保持する`RemainingScreenTimeConfiguration`**を返す
> ように変更する。`makeConfiguration`内で、受け取った使用実績をアプリトークン単位まで辿り、
> 各トークンが属する枠idをApp Groupから読み込んだ`active`枠のトークン集合と突き合わせて判定し、
> 枠ごとに使用時間を再集計する（requirements.md Step8.2参照）。

```swift
// TimeManagerActivityReport/RemainingScreenTimeReport.swift
import DeviceActivity
import FamilyControls  // 2026-08-05追加：ApplicationToken/ActivityCategoryTokenの逆引き判定に必要
import SwiftUI

// DeviceActivityReport.Context.remainingScreenTimeはModels/ScreenTimeSettings.swiftで定義する
// （2026-07-30：AppLockViewと共有するため。上記の訂正参照）

struct RemainingScreenTimeReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .remainingScreenTime
    let content: (RemainingScreenTimeConfiguration) -> RemainingGaugeListView

    func makeConfiguration(
        representing data: DeviceActivityResults<DeviceActivityData>
    ) async -> RemainingScreenTimeConfiguration {
        let settings = ScreenTimeSettings.loadFromAppGroup() ?? .default

        // 枠ごとのトークン集合から「トークン→枠id」の逆引き表を作る（2026-08-05新設）
        var frameIdByAppToken: [ApplicationToken: UUID] = [:]
        var frameIdByCategoryToken: [ActivityCategoryToken: UUID] = [:]
        for frame in settings.active {
            for token in frame.restrictedSelection.applicationTokens { frameIdByAppToken[token] = frame.id }
            for token in frame.restrictedSelection.categoryTokens { frameIdByCategoryToken[token] = frame.id }
        }

        // ⚠️ 2026-07-31修正の経緯は複数枠対応後も変わらず有効：`segment.totalActivityDuration`
        // （activitySegmentsの階層）はDeviceActivityFilterのapplications/categories指定を反映せず、
        // ロック対象に含めていないアプリの利用時間まで合算されてしまう既知の挙動があった
        // （Apple Developer Forums thread #735012等）。フィルタはapplications（アプリ単位）の
        // 階層でのみ正しく効くため、そこまで辿って合算する。2026-08-05：各アプリトークンについて
        // 上記の逆引き表でどの枠に属するか判定し、枠ごとに合算する処理を追加した
        var usedMinutesByFrameId: [UUID: Int] = [:]
        for await activityData in data {
            for await segment in activityData.activitySegments {
                for await category in segment.categories {
                    for await app in category.applications {
                        // app.application.tokenから対象アプリのApplicationTokenを取得し、
                        // frameIdByAppToken[token]（見つからなければcategory.category.tokenで
                        // frameIdByCategoryTokenを参照）で所属する枠idを判定する。どちらの表にも
                        // 見つからないトークン（filterに含めていない想定外のデータ）はスキップする
                        guard let frameId = frameIdByAppToken[app.application.token ?? .init()]
                            ?? frameIdByCategoryToken[category.category.token ?? .init()] else { continue }
                        usedMinutesByFrameId[frameId, default: 0] += Int(app.totalActivityDuration / 60)
                    }
                }
            }
        }

        // active枠と同じ並び順でゲージ設定を組み立てる（今日の許容時間が未算出＝FrameAllowance未登録の
        // 枠は除外する。2-10 recalculateAndReschedule()を経ていない起動直後の一瞬のみ発生しうる）
        let frames = settings.active.compactMap { frame -> FrameGaugeConfiguration? in
            guard let allowance = settings.todayAllowanceByFrameId.first(where: { $0.frameId == frame.id })
                else { return nil }
            let usedMinutes = usedMinutesByFrameId[frame.id] ?? 0
            return FrameGaugeConfiguration(
                id: frame.id,
                remainingMinutes: max(0, allowance.todayAllowanceMinutes - usedMinutes),
                todayAllowanceMinutes: allowance.todayAllowanceMinutes
            )
        }
        return RemainingScreenTimeConfiguration(frames: frames)
    }
}

/// 2026-08-05：単一枠のremainingMinutes/todayAllowanceMinutesから、active枠ぶんの配列に変更
struct RemainingScreenTimeConfiguration {
    let frames: [FrameGaugeConfiguration]
}

/// 枠1件ぶんのゲージ設定（2026-08-05新設）。`id`はホスト側（`AppLockView`のカード一覧）との
/// 対応付けに使う並び順のキーであり、この拡張の中では表示以外の用途はない
struct FrameGaugeConfiguration: Identifiable {
    let id: UUID
    let remainingMinutes: Int
    let todayAllowanceMinutes: Int
}

/// SCR-12「今日の状態」の各枠カードに重ねて表示されるゲージ一覧本体（拡張のサンドボックス内で
/// 描画される）。2026-08-05：単一ゲージのRemainingGaugeViewから、active枠ぶんを縦に並べる
/// リストへ全面改訂。
///
/// 2026-08-07（ユーザー要望・実機確認後）：「各枠カードの中にゲージを入れてほしい」との要望を
/// 受け、この一覧を`AppLockView`側の枠カード一覧の**背景に重ねて**表示する構成に変更した
/// （下記「ホストアプリ側での埋め込み」参照）。拡張はホスト側のカードの実際の高さを知る手段が
/// ないため、1行の高さを`AppLockLayoutMetrics.frameCardHeight`（`Models/ScreenTimeSettings.swift`
/// で定義。両ターゲットから参照する共有定数）に固定し、ホスト側のカード高さと一致させることで
/// 位置がずれないようにしている。ロック中バナーも表示の有無に関わらず高さを固定で確保する
/// （`.opacity`だけを切り替える）ことで、行の高さが常に一定になるようにしている
///
/// ⚠️ 2026-08-07修正（実機確認・ユーザー指摘）：当初はゲージを行の水平中央に配置していたが、
/// カード側のテキスト要素（モード名・「前日の遅れ」行）がすべて左揃えのため、ゲージだけが
/// 中央にあると視覚的に浮いて見える指摘を受けた。カードの左端の余白（`.padding(16)`）に
/// 合わせてゲージも左寄せに統一し、`.padding(.leading, 16)`で位置を揃えた
///
/// ⚠️ 2026-08-07・2件目修正（曜日指定機能の実装時に発見）：`makeConfiguration`の
/// `settings.active.compactMap { ... }`は、今日の許容時間が未算出（＝`FrameAllowance`未登録）の
/// 枠を配列から読み飛ばしていた。曜日指定機能の追加により「対象曜日外なので今日は
/// `FrameAllowance`を持たない」枠が恒常的に発生するようになったため、この`compactMap`のままだと
/// ホスト側（全active枠ぶんの固定高さカードを並べる`AppLockView`）とこの一覧の行数がズレ、
/// 対象外の枠より後ろの枠のゲージが1行分ずつ上にシフトして別のカードと重なって表示される
/// 不具合になることが判明した。`FrameGaugeConfiguration`に`.gauge`/`.offDay`の2状態を持たせ、
/// `compactMap`を`map`に変更してactive枠と行数・並び順を必ず一致させ、`.offDay`の場合は
/// ゲージのかわりに「本日は対象曜日ではありません」を同じ高さの行に表示する（実装は
/// `RemainingScreenTimeReport.swift`参照。行の高さを固定してホスト側とズレないようにする
/// という2026-08-07時点の設計方針そのものは変わらない）
struct RemainingGaugeListView: View {
    let configuration: RemainingScreenTimeConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: AppLockLayoutMetrics.frameCardSpacing) {
            ForEach(configuration.frames) { frame in
                gaugeRow(for: frame)
                    .frame(height: AppLockLayoutMetrics.frameCardHeight, alignment: .bottomLeading)
            }
        }
        .padding(.leading, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func gaugeRow(for frame: FrameGaugeConfiguration) -> some View {
        VStack(spacing: 4) {
            Gauge(
                value: Double(frame.remainingMinutes),
                in: 0...Double(max(frame.todayAllowanceMinutes, 1))
            ) {
                Text("残り")
            } currentValueLabel: {
                Text("\(frame.remainingMinutes)分")
            }
            .gaugeStyle(.accessoryCircularCapacity)

            // 2026-07-30追加：残り0分時のロック中バナー（requirements.md Step8.5）。
            // 2026-08-05：枠ごとに個別表示するよう変更。2026-08-07：カード高さ固定のため、
            // 表示の有無に関わらず常に同じ高さを確保する（opacityのみ切り替える）
            Text("🔒本日の利用時間を使い切りました")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .opacity(frame.remainingMinutes == 0 ? 1 : 0)
        }
        .padding(.bottom, 16)
    }
}

// TimeManagerActivityReport/TimeManagerActivityReportExtension.swift
import DeviceActivity
import SwiftUI  // 2026-07-30追加：DeviceActivityReportExtension/Sceneは「DeviceActivityとSwiftUIを
                // 両方importしたときだけ見えるクロスインポート・オーバーレイAPI」のため必須
@main
struct TimeManagerActivityReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        RemainingScreenTimeReport { configuration in
            RemainingGaugeListView(configuration: configuration)
        }
    }
}
```

> `Gauge`の`.accessoryCircularCapacity`スタイルはbasic_design.mdの円形ゲージ表示に対応する
> （既存のFR-10実施率表示（SwiftUI Charts `Gauge`）と統一感のあるスタイルを踏襲）。実装では
> このスタイルではなく`EnsoShape`ベースの手描き風リングを使っている（2026-08-01デザイン刷新。
> 本節のコード例は構造を示すための簡略版）。

> ⚠️ 2026-07-31修正（「残り時間が常に0分」不具合調査時の診断表示）について：単一枠時代に
> 一時追加した診断用フィールド・診断テキストは、修正の実機確認が取れたことをユーザーが確認済みの
> ため、複数枠対応時点で削除済みとして扱う（本節は診断表示なしの最終形のみを記載する）。

**ホストアプリ側（`AppLockView`）での埋め込み・カード一覧との組み合わせ方**：

> ⚠️ 2026-08-05→2026-08-07で改訂（レイアウト構成の技術的な補足）：2026-08-05時点では
> 「カード一覧」と「ゲージ一覧」を上下2段の別セクションとして配置していたが、ユーザーから
> 「各カードの中にゲージを入れてほしい」との要望があり、**単一の`DeviceActivityReport`を
> カード一覧の背景に`ZStack`で重ねる**構成に変更した。技術前提のとおりApple公式が複数の
> `DeviceActivityReport`を画面に同時配置することを非推奨としているため、枠カードごとに
> 個別の`DeviceActivityReport`を1つずつネストすることはできない。かわりに、1つのレポートを
> カード一覧の背面に敷き、`.allowsHitTesting(false)`でタップをすべて手前のカードへ通すことで、
> 「カードの中にゲージが入っている」ように見せている。この方式が成立する条件は、
> ①各カードの高さが`AppLockLayoutMetrics.frameCardHeight`で固定されていること、②拡張側の
> ゲージ1行の高さも同じ定数で固定されていること、③カード上部（テキスト）とゲージ下部が
> 重ならないよう、カード側の内容を上寄せ・ゲージを下寄せにすること、の3点。①の制約により、
> カードの高さを変えてしまう「前日の遅れ」のインライン展開（タップで開閉）は廃止し、
> タップで別画面（`FrameDelayBreakdownDetailView`）へ遷移する方式に変更した
> （AskUserQuestionでユーザーに確認・承認済み）。

```swift
// Views/AppLock/AppLockView.swift（抜粋）
import DeviceActivity

/// ①今日の状態：カード一覧にゲージ一覧を重ねたZStack（2026-08-07：全面改訂）
///
/// ⚠️ 2026-08-07修正：`ZStack`は後に書いた子ほど手前（上）に描画される。`AppLockFrameCard`は
/// 全域を覆う不透明な背景（`Color.appCard`）を持つため、**ゲージを先に書いて背面に置くと
/// カードの不透明な背景に完全に隠れてしまい、実機で「ゲージが一切表示されない」不具合に
/// なった**。カードを先（背面）・ゲージを後（前面）の順に書くことで解消する。ゲージ自体は
/// 各行の下半分にのみ描画され上半分は透明なため、この順序でもカード上部（モード・アイコン・
/// 遅れへの導線）は隠れずに見える
private var frameListSection: some View {
    ZStack(alignment: .top) {
        // 背面：モード・アイコン・（timeLimitWithDelayのみ）遅れ内訳への導線を持つカード本体。
        // 各カードの高さをAppLockLayoutMetrics.frameCardHeightで固定し、前面のゲージ行と一致させる
        VStack(spacing: AppLockLayoutMetrics.frameCardSpacing) {
            ForEach(viewModel.activeFrames) { frame in
                AppLockFrameInfoCard(
                    frame: frame,
                    delayBreakdown: viewModel.yesterdayDelayBreakdownByFrameId[frame.id] ?? []
                )
                .frame(height: AppLockLayoutMetrics.frameCardHeight)
                .contentShape(Rectangle())
                .onTapGesture { viewModel.beginEditing(frame) }
            }
        }

        // 前面：全active枠を合算した単一DeviceActivityReport（拡張内部でゲージ一覧を描画）。
        // タップはすべて`allowsHitTesting(false)`で背面のカードへ通す
        remainingGaugeOverlay
            .allowsHitTesting(false)
    }
}

/// 全active枠を合算した単一DeviceActivityReport
///
/// ⚠️ 2026-08-07修正：`ZStack`は各子ビューを自分自身の理想サイズで配置するため、
/// `DeviceActivityReport`に明示的なサイズ指定がないと、兄弟のカード一覧（`VStack`）が
/// どれだけ大きくても本ビューは0サイズのまま描画され実質的に表示されない不具合が
/// 実機で見つかった。カード一覧全体の高さ（`totalFrameListHeight`。カードの固定高さ×枚数＋
/// 余白から算出）を明示的に`.frame(height:)`で与えることで解消する
private var remainingGaugeOverlay: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
        DeviceActivityReport(.remainingScreenTime, filter: makeFilter(now: context.date))
    }
    .frame(maxWidth: .infinity)
    .frame(height: totalFrameListHeight)
}

private var totalFrameListHeight: CGFloat {
    let count = viewModel.activeFrames.count
    guard count > 0 else { return 0 }
    return CGFloat(count) * AppLockLayoutMetrics.frameCardHeight
        + CGFloat(count - 1) * AppLockLayoutMetrics.frameCardSpacing
}

private func makeFilter(now: Date) -> DeviceActivityFilter {
    let startOfDay = Calendar.current.startOfDay(for: now)
    let apps = viewModel.activeFrames.reduce(into: Set<ApplicationToken>()) {
        $0.formUnion($1.restrictedSelection.applicationTokens)
    }
    let categories = viewModel.activeFrames.reduce(into: Set<ActivityCategoryToken>()) {
        $0.formUnion($1.restrictedSelection.categoryTokens)
    }
    return DeviceActivityFilter(
        segment: .daily(during: DateInterval(start: startOfDay, end: now)),
        users: .all,
        devices: .init([.iPhone]),
        applications: apps,
        categories: categories
    )
}
```

> `TimelineView(.periodic(from:by:))`が60秒ごとに`context.date`を更新し、`makeFilter(now:)`が
> 毎回新しい`DateInterval`（`end`が現在時刻）を持つ`DeviceActivityFilter`を生成する。SwiftUIは
> `DeviceActivityReport`に渡す値が変わったとみなして再構築し、拡張の`makeConfiguration`を
> 再度呼び出す（`RecordDetailPanel`のストップウォッチ表示と同じ`TimelineView`パターン。
> requirements.md Step8.3参照）。
> `remainingGaugeOverlay`は`viewModel.activeFrames`が空でなければ描画されるが、`activeFrames`が
> 空の場合はそもそも枠カードが1つもなく`frameListSection`自体が「まだ枠がありません」の
> テキストのみを表示するため、この場合は`remainingGaugeOverlay`自体を呼び出さない
> （基本設計書SCR-12の空の状態参照。requirements.md Step8.4）。
> `filter`・`frameListSection`がいずれも`activeFrames`（＝`settings.active`）を参照するのは、
> 枠の追加・編集・削除でdraftを更新しても今日のゲージ・シールドには一切影響させないため
> （Step4.0のdraft→active昇格まで反映されない、既存の2026-07-30方針を踏襲）。

---

## 8. FR-25：時間帯指定の強制ロック（製品実装前詳細設計）

> **適用範囲**：8-1〜8-10は曜日繰り返しの従来設計。2026-11-15承認済みの日時指定には8-11を優先する。
> **分離方針**：FR-22の利用上限とは、設定、App Groupキー、Activity名、名前付きStoreを共有しない。
> 同一対象へ両方の制限が重なる場合は、いずれかのStoreが有効な間ロックを維持する。

### 8-1. 追加・変更ファイル

| ファイル | ターゲット | 責務 |
|---|---|---|
| `TimeManager/Models/ScheduledLockSettings.swift` | `TimeManager`、`TimeManagerScreenTimeMonitor` | FR-25共有モデル、App Group保存、名前変換、時刻・開始曜日判定 |
| `TimeManager/Services/ScheduledLockService.swift` | `TimeManager` | 新規追加、draft編集・削除、翌日昇格、監視差分、現在状態補正、登録エラー公開 |
| `TimeManager/ViewModels/AppLockViewModel.swift` | `TimeManager` | FR-22／FR-25タブ、編集一時状態、入力検証、翌日反映表示、エラーバナー |
| `TimeManager/Views/AppLock/AppLockView.swift` | `TimeManager` | 2タブ、時間帯枠一覧、追加・編集シート |
| `TimeManager/Views/RootView.swift` | `TimeManager` | フォアグラウンド復帰時に`ScheduledLockService.reconcileOnForeground()`を起動 |
| `TimeManagerScreenTimeMonitor/DeviceActivityMonitorExtension.swift` | Monitor Extension | FR-25の開始曜日判定、開始時シールド、終了時の当該Store解除 |
| `project.yml` | XcodeGen | 新規共有モデルをメイン・Monitor Extension・Testsへ追加 |
| `TimeManagerTests/ScheduledLockSettingsTests.swift` | Unit Test | 時刻、日跨ぎ、曜日、バリデーション、名前変換、別保存キー |
| `TimeManagerTests/ScheduledLockServiceTests.swift` | Unit Test | active/draft、監視差分、登録エラー、ロールバック、復旧 |

`ScheduledLockSettings.swift`は既存`ScreenTimeSettings.swift`と別ファイルにする。
既存FR-22の型、保存キー、JSON値は変更・移行・リセットしない。

### 8-2. 型と永続化

既存`TimeManager/Models/Weekday.swift`の`Weekday`（`mon`〜`sun`）を再利用する。
同名の曜日型を新設しない。

```swift
struct ScheduledLockFrame: Codable, Identifiable, Equatable {
    var id: UUID
    var restrictedSelection: FamilyActivitySelection
    var startTime: String                 // 24時間表記のHH:mm
    var endTime: String                   // 24時間表記のHH:mm
    var activeWeekdays: Set<Weekday>      // 論理的な開始日の曜日

    static let maximumCount = 10
    static let minimumDurationMinutes = 15
}

struct ScheduledLockSettings: Codable, Equatable {
    var active: [ScheduledLockFrame]
    var draft: [ScheduledLockFrame]
    var activeDateKey: String             // 端末ローカル日付のyyyy-MM-dd
    var monitoringGeneration: Int         // 登録構成の保存成功時だけ加算
    var registeredTimeZoneIdentifier: String

    static let `default` = ScheduledLockSettings(
        active: [],
        draft: [],
        activeDateKey: "",
        monitoringGeneration: 0,
        registeredTimeZoneIdentifier: TimeZone.current.identifier
    )
}
```

保存先は`UserDefaults(suiteName: "group.com.hoshikenta.timemanager")`の
`scheduledLockSettings`キーとし、JSONで読み書きする。
既存FR-22の`screenTimeSettings`キーには触れない。

```swift
protocol ScheduledLockSettingsStoring {
    func load() -> ScheduledLockSettings
    func save(_ settings: ScheduledLockSettings) throws
}

final class AppGroupScheduledLockSettingsStore: ScheduledLockSettingsStoring {
    func load() -> ScheduledLockSettings
    func save(_ settings: ScheduledLockSettings) throws
}
```

未保存、復号不能、将来の未知形式はFR-25だけ`.default`へフォールバックする。
保存失敗ではメモリ上の候補値を確定せずERR-27を公開する。
対象トークン、アプリ名、カテゴリ名はログへ出力しない。

### 8-3. Activity名とStore名

```swift
extension ScheduledLockFrame {
    static let activityPrefix = "scheduledLockFrame_"

    var activityName: DeviceActivityName {
        DeviceActivityName(Self.activityPrefix + id.uuidString)
    }

    var storeName: ManagedSettingsStore.Name {
        ManagedSettingsStore.Name(Self.activityPrefix + id.uuidString)
    }

    static func id(from activity: DeviceActivityName) -> UUID? {
        guard activity.rawValue.hasPrefix(activityPrefix) else { return nil }
        return UUID(uuidString: String(activity.rawValue.dropFirst(activityPrefix.count)))
    }
}
```

FR-22の`appLockFrame_<UUID>`は受理しない。
停止・解除処理は、必ず自分のprefixに属するActivityとStoreだけを対象にする。

### 8-4. 時刻、日跨ぎ、開始曜日

`HH:mm`は`00:00`〜`23:59`だけを受理する。
開始・終了を分へ変換し、同一時刻は明示的に拒否する。

```swift
struct ScheduledLockTime: Equatable, Comparable {
    let hour: Int
    let minute: Int

    init?(hhmm: String)
    var hhmm: String { get }
    var minutesFromMidnight: Int { hour * 60 + minute }
    var dateComponents: DateComponents { DateComponents(hour: hour, minute: minute) }
}

func durationMinutes(start: ScheduledLockTime, end: ScheduledLockTime) -> Int {
    let difference = end.minutesFromMidnight - start.minutesFromMidnight
    return difference >= 0 ? difference : difference + 24 * 60
}
```

| 条件 | 判定 |
|---|---|
| 対象アプリ・カテゴリが0件 | ERR-20、確定不可 |
| 対象曜日が0件 | ERR-21、確定不可 |
| 開始と終了が同一 | ERR-22、確定不可 |
| 区間が14分以下 | ERR-22、確定不可 |
| 区間が15分ちょうど | 許可 |
| 枠数が10件 | 追加ボタン非表示。API経由の11件目はERR-23 |
| FR-22または他のFR-25枠と対象が重複 | 許可 |

```swift
struct ScheduledLockIntervalState: Equatable {
    var isWithinInterval: Bool
    var logicalStartDate: Date?
    var logicalStartWeekday: Weekday?
}

func intervalState(
    for frame: ScheduledLockFrame,
    now: Date,
    calendar: Calendar
) -> ScheduledLockIntervalState

func shouldShield(
    frame: ScheduledLockFrame,
    now: Date,
    calendar: Calendar
) -> Bool
```

- 同日は`start <= now < end`を時間帯内とし、開始曜日は当日とする。
- 日跨ぎは`end < start`で判定する。`now >= start`なら開始日は当日、`now < end`なら開始日は前日とする。
- 終了時刻は時間帯に含めない。
- 曜日は`logicalStartDate`から求める。月曜22:00〜火曜07:00は、火曜0:00以降も月曜開始として判定する。

### 8-5. `ScheduledLockService`

```swift
protocol DeviceActivityCenterControlling {
    var activities: [DeviceActivityName] { get }
    func startMonitoring(
        _ activity: DeviceActivityName,
        during schedule: DeviceActivitySchedule,
        events: [DeviceActivityEvent.Name: DeviceActivityEvent]
    ) throws
    func stopMonitoring(_ activities: [DeviceActivityName])
}

@MainActor
final class ScheduledLockService: ObservableObject {
    @Published private(set) var settings: ScheduledLockSettings
    @Published private(set) var registrationError: ScheduledLockRegistrationError?

    init(
        settingsStore: ScheduledLockSettingsStoring,
        activityCenter: DeviceActivityCenterControlling,
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init,
        timeZone: @escaping () -> TimeZone = { .current }
    )

    func add(_ frame: ScheduledLockFrame) async -> Bool
    func updateDraft(_ frame: ScheduledLockFrame) throws
    func deleteDraft(id: UUID) throws
    func reconcileOnForeground() async
    func clearRegistrationError()
}
```

#### 新規追加

1. 入力と10枠上限を検証する。
2. 新規Activityを`events: [:]`で登録する。
3. 登録に成功したら、候補枠を`active`と`draft`へ追加し、世代を更新してApp Groupへ保存する。
4. 進行中区間なら、Monitorの開始コールバック有無に依存せず、メインプロセスから当該Storeへ
   即時適用する。時間外または対象曜日外なら、当該Storeだけを解除する。
5. 保存または状態照合に失敗したら、新規Activityを停止し、当該Storeを解除する。保存まで完了して
   いた場合は直前設定をApp Groupへ再保存し、UIへ候補枠を公開しない。

`startMonitoring`直後にMonitorコールバックが設定保存より先行し、候補枠を読み取れない場合がある。
その場合も、手順4のメインプロセスによる現在状態補正を正とし、開始コールバックの有無だけで
登録失敗にはしない。

#### 編集・削除

編集は同じUUIDの`draft`だけを更新し、削除は`draft`からだけ取り除く。
当日の`active`、監視、Storeは変更しない。
カードへ`翌日反映予定`または`翌日削除予定`を表示する。

#### フォアグラウンド復帰

`RootView`の`scenePhase == .active`で、次の順に`reconcileOnForeground()`を呼ぶ。

1. App Groupから最新設定を読み直す。
2. `activeDateKey`が当日と異なれば`draft`を次のactive候補にする。
3. `registeredTimeZoneIdentifier`が現在値と異なれば全候補枠を再登録対象にする。
4. 候補activeと`DeviceActivityCenter.activities`のFR-25名前空間を比較する。
5. 削除Activityを停止し、削除枠のStoreだけを解除する。
6. 追加枠を登録し、同じUUIDで時刻が変わった枠は同名Activityへ`startMonitoring`して上書きする。
7. 全登録が成功したら`active = draft`、日付、タイムゾーン、世代を保存する。
8. 各active枠を現在時刻で再判定し、当該Storeだけを適用または解除する。
9. 失敗は画面へ公開し、次回フォアグラウンド復帰で再試行する。

途中失敗時は保存前の旧activeを正とし、旧active全件を再登録して監視構成を戻す。
変更枠は同一Activity名へ上書きするため、登録成功後に同名Activityを停止してはならない。

#### 監視登録

```swift
let schedule = DeviceActivitySchedule(
    intervalStart: start.dateComponents,
    intervalEnd: end.dateComponents,
    repeats: true
)

try activityCenter.startMonitoring(
    frame.activityName,
    during: schedule,
    events: [:]
)
```

1枠1件の毎日反復監視とする。曜日はScheduleへ含めず、Monitor Extensionが開始曜日を判定する。
FR-25は最大10件、FR-22と合わせて最大20件に収める。

FR-22側でも、現行`ScreenTimeSettings.active`に存在しない`appLockFrame_`監視を
既存`ScreenTimeService`の責務として停止・解除する。FR-25サービスからFR-22 Storeを直接操作しない。

### 8-6. Monitor Extension

`intervalDidStart(for:)`と`intervalDidEnd(for:)`の先頭でFR-25 prefixを判定し、
該当しないActivityだけを既存FR-22処理へ渡す。

開始時は次を行う。

1. App Groupの`scheduledLockSettings`を読む。
2. `active`からUUIDが一致する枠を探す。
3. 枠がなければ当該Storeだけを解除する。
4. `shouldShield`で論理的開始曜日を含めて再判定する。
5. 対象なら当該Storeにアプリ・カテゴリをシールドし、対象外なら当該Storeだけを解除する。

```swift
private func applyShield(for frame: ScheduledLockFrame) {
    let store = ManagedSettingsStore(named: frame.storeName)
    let selection = frame.restrictedSelection
    store.shield.applications = selection.applicationTokens.isEmpty
        ? nil
        : selection.applicationTokens
    store.shield.applicationCategories = selection.categoryTokens.isEmpty
        ? nil
        : .specific(selection.categoryTokens)
}
```

終了時は曜日にかかわらず、Activity名から復元した当該Storeだけを`clearAllSettings()`する。
別のFR-25 StoreとFR-22 Storeを解除しない。

### 8-7. エラー、ロールバック、復旧

```swift
enum ScheduledLockRegistrationError: Equatable, Identifiable {
    case maximumActivities       // ERR-24
    case invalidInterval         // ERR-25
    case authorizationRequired   // ERR-26
    case registrationFailed      // ERR-27
}
```

| 原因 | エラー | 画面文言 |
|---|---|---|
| `MonitoringError.excessiveActivities` | ERR-24 | `監視の登録数が上限です。時間の上限と時刻で休みの合計を20件以下にしてください` |
| `intervalTooShort`、`invalidDateComponents`、不正時刻 | ERR-25 | `指定した時間帯はScreen Timeの監視に登録できません。時刻を確認してください` |
| `unauthorized`、Family Controls未許可・取消 | ERR-26 | `Screen Timeのアクセス権がないため登録できません。設定アプリでアクセスを許可してください` |
| 上記以外の登録、保存、復旧失敗 | ERR-27 | `時刻で休みの監視登録に失敗しました。アプリを開き直して再試行してください` |

`try?`でエラーを捨てない。OSの詳細文字列や対象トークンは画面・永続ログへ出さない。

- 新規追加失敗：今回開始したActivityだけを停止し、当該Storeだけを解除してactive/draftを更新しない。
- 翌日昇格失敗：旧activeを保存したまま、旧active全件を再登録・現在状態照合する。
- 保存失敗：メモリ上の候補を破棄し、保存済み設定へ監視とStoreを戻す。
- 不要監視停止：`scheduledLockFrame_`のうちactiveにないものだけを停止・解除する。
- cleanup/recovery：既に停止・解除済みでも成功する冪等処理とし、次回復帰でも再実行できる。

### 8-8. `AppLockViewModel`と2タブUI

```swift
extension AppLockViewModel {
    enum LockTab: Hashable {
        case usageLimit
        case scheduledLock
    }
}

@Published var selectedTab: LockTab = .usageLimit
@Published private(set) var scheduledLockSettings: ScheduledLockSettings
@Published var scheduledLockEditingFrame: ScheduledLockFrame?
@Published var isScheduledLockEditorPresented = false
@Published private(set) var scheduledLockRegistrationError: ScheduledLockRegistrationError?
```

- 画面上部の`.segmented` Pickerで`利用上限`と`時間帯ロック`を切り替える。初期値は`利用上限`。
- 時間帯タブは`active`の枠を一覧表示し、カードタップで`draft`の値を編集する。
- 新規シートは対象なし、全曜日、`22:00`〜翌`07:00`で開始する。
- 対象なし、曜日なし、同一時刻、15分未満では確定を無効化する。重複対象は許可する。
- 10枠では追加ボタンを表示しない。
- 編集・削除済みカードには`翌日反映予定`／`翌日削除予定`を表示する。
- ERR-24〜ERR-27は時間帯タブ上部のバナーへ表示し、閉じる操作でエラー状態だけを消す。

### 8-9. XCTest

| テスト対象 | 検証内容 |
|---|---|
| 同日区間 | `09:00〜10:00`で開始を含み、終了を含まない |
| 日跨ぎ | `22:00〜07:00`で開始日22時以降と翌日7時未満を時間帯内とする |
| 論理的開始曜日 | 日跨ぎ翌日0時台を前日の曜日で判定する |
| 15分制約 | 15分を許可し、14分と同一時刻を拒否する |
| 入力検証 | 対象なし、曜日なし、不正`HH:mm`を拒否する |
| 最大10枠 | 10枠を許可し、11枠目をERR-23にする |
| 重複許可 | 同じ対象を別IDのFR-25枠とFR-22枠へ登録できる |
| active/draft | 新規成功は両方へ追加し、編集・削除はdraftだけを変える |
| 翌日昇格 | 日付変更後の最初の復帰でdraftをactiveへ昇格する |
| 名前変換 | `scheduledLockFrame_<UUID>`を往復し、FR-22 prefixを受理しない |
| 別保存キー | FR-25の保存・読込が既存`screenTimeSettings`を変更しない |
| 監視差分 | 追加、上書き、削除、不要監視停止の対象が正しい |
| 現在状態補正 | 進行中の対象枠を適用し、時間外・対象曜日外を解除する |
| タイムゾーン | identifier変更時に候補activeを再登録する |
| エラー変換 | 監視上限、無効時刻、認可なし、不明失敗をERR-24〜27へ変換する |
| 部分失敗 | 旧activeを維持し、旧監視を復元して次回復帰で再試行する |

### 8-10. スパイク結果と検証境界

| シナリオ | 実測結果 |
|---|---|
| 15分区間 | 2026-08-26 18:46:38に適用、19:01に解除。目視記録をシステム記録と分離して保存 |
| 進行中区間への即時追加 | 19:04:16に開始コールバック、登録、フォアグラウンド補正を記録し、19:14:00に解除 |
| 日跨ぎ・開始曜日 | 2026-08-25 23:50:03に火曜開始基準で適用、翌00:10:02に解除するMonitorコールバックを実測。ロック・解除の目視は未実測で、ユーザー判断により問題なし扱い |
| 重複Store | Store A解除後もロックを維持し、Store B解除後に利用可能となることを2アプリで目視確認 |
| 20監視上限 | 20件登録、21件目の`MonitoringError`、既存FR-22監視の復元を確認 |

手動`cleanupAndRecovery`は2026-08-26T10:21:36Zにエラーなしで成功し、
スパイク監視・Store解除とFR-22復元は完了扱いとする。DEBUGスパイクコードは製品コードから除去した。

総合判定は`LIMITED`とする。Xcode 15.2とHKのiOS 26.6がApple公式対応外であり、
日跨ぎの最終目視を実測していないためである。

### 8-11. 2026-11-15承認契約：日時指定

日時指定は本節を優先する。曜日繰り返しには既存の曜日判定と翌日draft→active昇格を適用する。

- `ScheduledLockFrame`に開始・終了の`Date`を持つ任意の日時区間を加える。区間を持たない旧データと曜日枠は従来どおり復号する。同じApp Group、既存Monitor拡張、枠ごとのActivity名と名前付きStoreを使う。日時指定と曜日繰り返しで合計10枠、1枠1監視とし、FR-22と独立させる。
- 指定した瞬間を`Date`で保存し、監視登録の両端はUTCのグレゴリオ暦で年月日・時分秒とカレンダー／タイムゾーンを明示し、`repeats: false`とする。未来の予約は`nextInterval`の両端と照合する。入力検証・監視登録・保存が成立した予約だけを確定し、失敗は表示する。
- Monitorとフォアグラウンド照合での現在区間は`start <= now && now < end`で判定する。Mac Catalystでは未来の日またぎ区間が一致し、進行中の年月日付き区間で`nextInterval == nil`を実測した。進行中の監視欠落は登録状況で判断し、監視が欠落して解除を保証できない枠にはシールドを追加しない。
- 確認済み取消は即時に、終了済み予約は照合時に整理する。停止・解除は当該ActivityとStoreに限定し、`stopMonitoring`に空配列を渡さない。iPhoneでの監視登録・適用・解除は未確認。照合・保存の具体的な処理順と復旧アルゴリズムは実装に合わせて確定する。

---

## 9. FR-26：プライベート予定・祝日表示（2026-09-30追加・承認済みプレビュー同期）

2026-11-10追加の繰返し・元日context・1文書保存は11節を優先する。9節の従来CRUD・本人限定パス・色／期間の互換性は維持する。

### 9-1. `PrivateEvent`とFirestoreコレクション

```swift
struct PrivateEvent: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var date: String              // 開始日、yyyy-MM-dd、端末ローカル日付
    var endDate: String?          // 両端を含む終了日。nilは単日
    var colorHex: String?         // nilは既定紫、不透明6桁RGB
    var memo: String?
    var createdAt: Date?
    var updatedAt: Date?
    var privateRecurrence: PrivateEventRecurrence? // 欠落／nullは旧単発。11節参照
}
```

`users/{uid}/privateEvents/{eventId}`へ保存する。`Schedule`を流用せず、`startTime`、`endTime`、時間予定共通の`repeatType`、`categoryId`、`isProtectedTime`、通知配列、実施記録を持たない。私用の繰返しは11節の任意`privateRecurrence` mapだけで扱う。

| フィールド | Firestore型 | 必須 | 書込規則 |
|---|---|---:|---|
| `id` | string | はい | クライアント生成ID。ドキュメントIDと同じ |
| `title` | string | はい | 前後空白を除いた1〜100文字 |
| `date` | string | はい | 開始日。既存と同じローカル日付の`yyyy-MM-dd` |
| `endDate` | string / null | いいえ | 終了日。未保存／nullは開始日。更新時nilならNSNullを明示 |
| `colorHex` | string / null | いいえ | `#RRGGBB`。未保存／nullは`#6C496F`。不透明sRGB |
| `memo` | string / null | いいえ | 空白のみは`null`。1,000文字まで |
| `createdAt` | Timestamp | はい | `addPrivateEvent`でサーバー時刻を設定 |
| `updatedAt` | Timestamp | はい | 新規・更新でサーバー時刻を設定 |
| `privateRecurrence` | map / null | いいえ | 11節の私用専用周期・元日境界・個別例外。欠落／nullは旧単発。履歴保持と明示解除を区別 |

以下の本人限定ルールは既存実装・反映済み。今回の任意フィールド追加にルール変更・本番デプロイは不要。認証・所有者境界は維持する。

```
match /privateEvents/{eventId} {
  allow read, write: if request.auth != null && request.auth.uid == uid;
}
```

### 9-2. `FirestoreService`契約

```swift
@Published private(set) var privateEvents: [PrivateEvent]

func addPrivateEvent(_ event: PrivateEvent) async throws
func updatePrivateEvent(_ event: PrivateEvent) async throws
func deletePrivateEvent(id: String) async throws
func privateEvents(on date: Date) -> [PrivateEvent]
```

- `startListening(uid:)`は`privateEvents`の`addSnapshotListener(includeMetadataChanges: true)`を追加する。`stopListening()`では解除・空配列化し、`retryListening()`でも再設置する。
- `privateEventIsFromCache`と`privateEventLoadFailed`を既存集約式へ追加する。既存4コレクションのフラグを消去・上書きしない。
- 追加は`Firestore.Encoder()`で`PrivateEvent`を辞書化し、`createdAt`／`updatedAt`の`FieldValue.serverTimestamp()`を加えた辞書を`document(event.id).setData(...)`で1回だけ書き込む。更新は先に`getDocument()`で存在を確認し、不在なら既存`FirestoreServiceError.documentNotFound`を投げてERR-30へ変換する。存在する場合は`createdAt`を辞書から除き、memoキーは`memo == nil`の場合、endDateキーは`endDate == nil`の場合にそれぞれ`NSNull()`を明示し、colorHexの保存値も辞書に含める。`updatedAt`にはサーバー時刻を入れて`updateData(...)`で1回だけ更新する。これにより作成日時を維持し、削除済みドキュメントを更新操作で再作成しない。削除も存在確認して同じ扱いにする。
- `privateEvents(on:)`は`event.date <= targetKey && targetKey <= (event.endDate ?? event.date)`で両端を含めて絞る。共通順序は開始日昇順／実効終了日降順／`createdAt ?? .distantFuture`昇順／ID昇順。未来1件のフォールバック取得は表示契約から外す。旧予定は読取時に単日・既定紫として解釈し、一括書換えをしない。
- `NotificationService`、`WidgetDataBridge`、`LiveActivityService`、Screen Time関連、`schedules(on:)`、`records`にはprivateEventsを渡さない。

### 9-3. ViewModelとViewの契約

| ファイル | 契約 |
|---|---|
| `PrivateEventFormViewModel` | 予定名・開始／終了日・メモ・色・検証エラー・保存中を保持する。未変更の単日は開始変更へ終了日追随、終了を個別変更した後は保持。期間→単日の更新はendDateをnilにする |
| `HomeViewModel` | 独立homeDateの前後日／今日復帰、同日の私用全件と時間occurrenceを公開。未来1件へ置換しない。現在日時は実績の可否・OS連携にだけ用い、日付移動から書込みを呼ばない |
| `CalendarViewModel` | 4フィルターを廃止。月用の私用週帯と日別私用全件／時間segmentを個別に返す。Calendar選択日はHomeと独立 |
| `HomeView` / `CalendarView` | 私用／時間の別カード、各見出しの＋、共通の24時間軸。共通＋／文字追加は廃止。私用は行、時間は帯から元の予定を編集 |
| `PrivateEventFormSheet` / カテゴリ色選択 | 共通`EventColorPicker`で既存8色＋標準の自由色選択。自由色は10-3の仮選択・取消／確定の契約を使う。私用期間を削除確認に表示 |

旧`CalendarEntry`統合リスト／`ScheduleFilter`の包含関係は使用しない。PrivateEventをScheduleの時刻・集計・通知へ変換しない。月帯は週の先頭から7日への交差を計算し、共通順序で空く最上段へ配置する。同じ週の予定は同じ段、非重複なら再利用、上限3段と日ごとの隠れた件数を返す。日付・帯・＋Nは日付選択だけを行う。

#### `MonthGridView`の100pt週高（2026-10-30承認済み同期）

基本設計Section 8の「SCR-05 月表示の高さ短縮」に従い、`TimeManager/Views/Calendar/CalendarView.swift`内の`MonthGridView`を変更する。承認元は`ui-preview/private-calendar/index.html`のSHA-256 `9fcd78c8a274f4a8914c7fb4fea6a8a64b85671c5b50129e97ac55ea2f13c32d`。この追記は月セルの高さ・内部配置の従来値を上書きし、9-2／9-3の抽出・段割り・操作契約を維持する。同期時点の製品と端末は142ptのv6であり、100pt版は未反映である。

| 対象 | 実装へ引き継ぐ条件 |
|---|---|
| 週と日付Button | 全週100pt固定。空週も同高。週／日付Buttonの142pt指定を揃えて更新し、全高の`contentShape`と日付選択を維持する。縦横罫線、選択枠、今日背景を残す |
| 日付 | 通常14pt／狭幅13pt相当、行高16pt相当。選択枠を含めて位置を揃える。HTMLのcompact時は選択セル固有の上余白4pxを0pxへ変更した |
| 祝日 | 9pt相当、行高10pt相当×最大2行、日付から2pt。全文折返しを保ち、帯の開始位置までに収める |
| 帯 | 高さ14pt、段間1pt、最大3段。文字は通常11pt／狭幅10pt相当。配置基準は週上端から41pt相当、段の増分は15ptとする |
| ＋N件 | 行高12pt相当、下1pt相当。選択枠の補正時は下0pt相当。3段目の後ろへ独立して置く |
| 狭幅 | 320pt幅では月表示周辺の余白を調整し、日付セル幅44pt以上と全高の操作領域を維持する |

HTMLは上罫線1px＋セル99pxで週100pxとなり、帯の配置値41pxに対して週原点からの実描画先頭は42px、3段目末尾は86px、件数は88〜100pxだった。祝日2行の末尾は41px、320px幅での最小セル幅は44.57px。根拠は`.codex/eval/results/calendar-compact-preview-2026-10-30/layout-final.json`。SwiftUIのptとブラウザのpx、フォントの実描画・行高は区別する。製品は論理週高100ptを基準に配置し、実機で祝日全文・3段・件数の文字の切れ／重なりがないことを確かめる。文字を極小化したり祝日を省略したりして高さだけを合わせない。OSごとの行高差の確認に新しいOS制御を追加しない。

`PrivateEventWeekLayout`の段割り、`lane < 3`の表示上限と`lane >= 3`かつ当該列に交差する帯を数える超過式は維持する。帯の`allowsHitTesting(false)`と下の日付Buttonへの選択、＋N件による日付選択、日別全件からの元期間編集を変えない。日付生成・月送り・期間型・モデル・API・DB・配色・Home・時間軸も今回の変更対象外。比較142／100と祝日重なり4件のボタンはHTML専用とし、製品へ追加しない。

後続実装では、この寸法・維持条件と必要な元source／型を照合してから変更し、既存の段割り・超過・日付／期間ロジックの証拠を確認する。製品の必要ビルドと隔離fixtureで、明暗・狭幅・空週・祝日2行＋3段＋件数・週月年跨ぎ・全高選択・日別全件／元期間編集を確認する。HTMLの8レイアウト条件PASS、selfcheck15群exit0、操作観測18件、console error0はブラウザ内の証拠としてだけ扱い、SwiftUI・Dynamic Type・VoiceOver・実機のPASSへ読み替えない。安定後の色コントラスト最小4.5123:1と、テーマ補間中に1回観測した4.499677:1も分け、切替中の連続保証とはしない。

### 9-4. 入力検証・失敗処理

| 条件 | ViewModelの処理 | 表示 |
|---|---|---|
| `title.trimmingCharacters(in: .whitespacesAndNewlines)`が空 | 保存しない | ERR-28（空） |
| タイトルが100文字超 | 保存しない | ERR-28（上限） |
| 開始／終了日を復元できない、または終了＜開始 | 全入力を保持して保存しない | ERR-29（不正日付／期間逆転） |
| 色が不透明6桁RGBへ変換できない | 全入力を保持して保存しない | 色欄下に訂正を求める |
| メモが1,000文字超 | 保存しない | メモ欄下に`メモは1000文字以内で入力してください` |
| 対象ドキュメントなし | シートを閉じず最新リスナー状態へ戻す | ERR-30 |
| Firestore読取・書込失敗 | 入力を保持し、再操作可能にする | 既存ERR-05／ERR-07 |
| 祝日CSV不正・未読込 | `nil`を返す | 祝日名なしでカレンダー本体を継続 |

### 9-5. `JapaneseHolidayProvider`

`Resources/JapaneseHolidays.csv`をBundleから読み、CSVの`date,name`を`[String: String]`へ一度だけ変換する。ヘッダ、空行、不正日付は無視し、重複日は最初の有効値を採用する。データ取得元は内閣府公開CSVで、今回のデータの最初と最後は1955-01-01、2027-11-23である。範囲外を祝日扱いにせず、ネットワーク・EventKitへフォールバックしない。

```swift
func holidayName(on date: Date) -> String?
func isHoliday(_ date: Date) -> Bool
```

月曜始まりの既存グリッドを維持し、日付色は`isHoliday || weekday == .sun`を先に評価して赤、次に土曜を青、それ以外を通常色にする。選択状態は背景・太字だけに使い、前記の文字色を上書きしない。

### 9-6. XCTest契約

| テスト対象 | 検証内容 |
|---|---|
| `PrivateEvent` | 旧データを単日／既定紫としてdecode、新データの期間／色をCodable往復、日毎の複製なし |
| 入力検証 | 空／101文字タイトル、不正日付、1,001文字メモを保存前に拒否する |
| `FirestoreService` | 追加・更新・削除、存在しない更新・削除の`documentNotFound`、サインアウト時の空配列化を注入済みデータで検証する |
| `HomeViewModel` | 表示日に含まれる全件、未来だけでも空、日送り／今日復帰、Calendar選択との独立、非当日参照のみを検証。私用が達成率／Recordへ混入しない |
| `CalendarViewModel` | 週／月／年境界の連続帯、安定順、段再利用、3段超過の日別＋N、選択後の全件表示、別カード各＋を検証する |
| 祝日Provider | 内閣府CSVの2026-09-21/22/23、2026-10-12の名称、1955-01-01と2027-11-23の境界、範囲外の`nil`を検証する |
| 日付色 | 日曜、土曜、祝日、土曜祝日、選択中祝日の優先順位を純粋関数で検証する |
| Firestoreルール | `privateEvents`への本人許可・他UID拒否をFirebase Emulatorまたはルールテストで確認する。実機テストは本番Firestoreへ書き込まない |

`TimeManagerApp`／`RootView`は起動時にFirebase Authと本番リスナーへ接続するため、XCTestはアプリの`RootView`を起動せず、注入済み`FirestoreService(schedules:categories:records:privateEvents:)`だけを使う専用test rootでViewModelを生成する。GoogleService-Info.plistをテスト前に確認し、本番Firestore・ルールデプロイを標準テストから分離する。


## 10. 承認済みの期間・色・時間軸・翌日終了の実装契約（2026-10-28）

本節はrange-20261028版と追加timeline-20261028版の操作承認、および通常モードの継続指示に基づく。既存FR/ERR・外部公開API・Firestore保存フィールドの意味は維持する。追加の保存フィールドはPrivateEventの任意`endDate`／`colorHex`のみ。FR-25の時間帯ロック枠、Gemini保留、権限・費用・公開範囲は変更しない。

### 10-1. 共通の時間区間、開始日所属、日別表示

Foundationだけに依存する`ScheduleTiming`を`TimeManager/Utilities/ScheduleTiming.swift`へ置き、同じ計算を本体とWidgetで共有する。Firebase・SwiftUI・DesignTokensへ依存させない。内部契約は次の3層に分ける。

```swift
// HH:mmを検証し、開始日と実終了日時を一度だけ解決する。
static func interval(startDate: Date, startTime: String, endTime: String,
                     calendar: Calendar = .current) -> DateInterval?

struct ScheduleOccurrence: Identifiable {
    let schedule: Schedule       // 元ID、対象開始日の例外適用済み
    let startDateKey: String     // 元の開始日。Record／例外のキー
    let interval: DateInterval   // 日切り詰め前の実開始／実終了
    var id: String              // schedule.id + "_" + startDateKey
}

struct ScheduleDaySegment: Identifiable {
    let occurrence: ScheduleOccurrence
    let visibleStart: Date
    let visibleEnd: Date
    var id: String              // occurrence.id + "_" + 表示日キー
}
```

- 時刻は厳密な`HH:mm`（00:00〜23:59）とし、同時刻はnil。終了＜開始なら開始日の翌暦日へ終了時刻を合成する。端末の既存ローカルCalendar／タイムゾーンを使い、翌日計算を固定86,400秒加算にしない。フォームはこの結果から具体的な終了年月日・時刻を表示する。
- `FirestoreService.schedules(on:)`は従来どおり「指定日に開始する回」を返す。単発日／曜日／毎日、作成日前除外、指定開始日の例外・削除の解決を維持し、集計用の全呼出元を重複表示の抽出へ置換しない。
- 追加の内部`occurrences(overlapping:calendar:)`は、表示日とその前日の`schedules(on:)`をそれぞれ解決し、元開始日ごとに区間へ変換する。`start < dayEnd && end > dayStart`の回だけを返す。同じscheduleIdの毎日予定が2回含まれても、開始日キーで区別する。
- `ScheduleDaySegment`は`max(start, dayStart)`〜`min(end, dayEnd)`とし、終了＞開始のものだけを作る。日表示は半開区間`[start,end)`で比較し、DateIntervalの包含APIへ終了境界の扱いを委ねない。00:00終了の翌日0分帯は生成しない。
- 日表示用segmentをFirestoreへ保存しない。編集／削除・例外・Record・WidgetRecordStoreの対象には常に元ID＋元開始日を渡す。開始日を表示日に書き換えない。繰り返しの「この回のみ／今後すべて」は既存の選択を維持する。
- 型／関数は内部向け。既存メソッドを利用する集計・履歴・通知の公開契約は保ち、必要な呼出箇所へ開始日を明示して渡す。追加の引数には既存呼出しと互換の入口を残し、日跨ぎ経路でDate()へ暗黙フォールバックしない。

### 10-2. 表示モデルと状態の分離

- Homeは`@Published private(set)`の表示日を今日で初期化し、前後日／今日復帰の操作メソッドで更新する。各追加に表示日、継続帯編集にoccurrence開始日を渡す。CalendarのtargetDateと共有しない。
- 実時刻は注入可能なnowで判定する。非当日のHome日別は実績参照だけとし、新規開始・再計測をUIとViewModelの両方で制限する。共通固定パネルの既存計測に対する停止・取消は表示日から切り離し、10-7の操作別guardを使う。今日の表示に含まれる前日継続も、記録先・実績参照・遅れ表示は元開始日キーとする。
- 私用の日別抽出／月帯は9-2／9-3、時間の帯は共通`ScheduleTimelineView`へ分離しHome／Calendarで同じ描画と配置を使う。色選択は既存のフォーム構造へ共通部品を追加する。
- 時間帯は90pt/時を基準とする。2026-11-04承認後は10-8の実区間による重複判定と最小単調縦座標を優先し、従来の「拡大した操作領域も衝突判定に含める」方式を置き換える。操作付き最小56pt／その他44pt、右16ptずつ最大48ptの真の重複表示、横スクロールなしと全件一覧は維持する。
- 色面本体は帯の全高を塗り、captionへ独立した固定高を置かない。時刻と保護状態は読める形で残し、長文／正確な全日時はaccessibilityLabelとフォームへ渡す。初期縦位置は最初の予定の手前、空状態はスクロール不要の既定文言とする。

### 10-3. 色と期間の保存境界

- `PrivateEvent.isValidDate`の厳密な日付往復検証を両日に使う。effectiveEndDateは`endDate ?? date`。逆転はERR-29で全入力を保持する。期間から単日に戻すとモデルのendDateをnilにし、updateDataの辞書に`endDate: NSNull()`を必ず含める。Encoderがnilを省略するだけの更新では古い期間が残るため不可。
- 色は既存8色と共通`EventColorPicker`の標準の自由色選択から選び、sRGBへ変換した不透明RGBを大文字6桁`#RRGGBB`で保存する。自由色には`UIColorPickerViewController`を使い、`supportsAlpha = false`で透明度選択を無効にする。カテゴリの既存`colorHex`形式と標準／自作の編集可否を維持し、私用にカテゴリIDを追加しない。
- `Color+Hex`の既存変換／文字色計算を拡張して使う。sRGBの各成分を線形化し、相対輝度`0.2126R + 0.7152G + 0.0722B`から白／黒のコントラスト比が高い方を採る。4.5:1以上を検証する。共有DesignTokensにColor+Hex依存を持たせない（ActivityReportはColor+Hexを共有していない）。
- 作成日時・サーバー更新時刻、存在しない編集／削除のERR-30、オフラインキャッシュ、入力保持／重複保存防止は既存契約を維持する。

#### 自由色ポップアップの仮選択・取消／確定（2026-10-28操作承認済み）

- `EventColorPicker`の親向け入力は既存の`Binding<String>`の`colorHex`を維持する。既存8色はフォーム内で直接選べるままとし、自由色だけをポップアップ内の仮選択に分離する。私用／カテゴリの両呼出元は同じ部品を使い、各表示の状態を独立させる。
- SwiftUIとの橋渡しとUIKitの表示制御は同部品内に置く。共通コンテナを`.overFullScreen`で表示し、`UIColorPickerViewController`を`addChild`→子view追加→制約設定→`didMove(toParent:)`の公開containment手順で埋め込む。`supportsAlpha = false`、`selectedColor`は開いた時点の親の現在色で初期化する。選色UI本体は標準部品を維持し、private API、内部view探索、標準pickerの追加モーダル表示は使わない。
- 選択delegateは仮の色だけを更新し、親bindingへ書き込まない。上部に1つの×、下部に「確定」を置く。外側は背景`UIControl`でタップを受け、パネル内の操作は外側へ伝播させない。×／確定の操作領域は44pt以上とし、既存テーマに合わせる。キーボード表示中も両操作へ到達できる配置を保つ。
- ×、Escape、VoiceOverの`accessibilityPerformEscape()`は取消として仮の色を破棄する。標準pickerの終了通知を受けた場合も取消へまとめ、終了通知から外側タップを推測しない。取消では親bindingへ書き込まず、色ポップアップだけを閉じる。
- 「確定」と外側タップは同じ確定処理を使う。入力編集を終えて`picker.selectedColor`から最新色を取り直し、既存の`Color.opaqueSRGBHex`で不透明sRGBの大文字6桁`#RRGGBB`へ正規化して親bindingへ1回だけ反映する。全終了経路を終了済みフラグで保護し、連打・重複通知・閉じる際のdelegate通知で再反映しない。終了後の選択通知も親の色を変更しない。親フォームは閉じず、再表示時はその確定済みの色で新たな仮選択を開始する。
- 色の確定は親フォーム内の編集だけで、Firestoreへ書き込まない。親の保存／キャンセルと既存の保存失敗時の入力保持を維持する。probeの反映回数、HEX状態表示、4assert確認UIは製品へ持ち込まない。

### 10-4. 実終了日時を使う呼出経路

| 対象 | 同期する契約 |
|---|---|
| `ScheduleFormViewModel` / `ScheduleFormView` | 単発・毎日・曜日指定の全経路で同時刻のみ拒否、終了＜開始を翌日として表示／保存。既存HH:mm保存と開始変更時の30分後初期化を維持 |
| `Record.delayMinutes` / 実績参照 | occurrenceの元開始日＋共通区間で予定開始／終了を解決。終了遅れのみ／開始終了合計の既存算式・丸めを維持し、翌日終了を同日へ戻さない |
| `NotificationService` | 開始／事前は実開始、フォローアップは実終了を基準に生成。識別子の日付は元開始日。前日開始で未終了の回も更新対象とし、7日範囲・上限・例外・取消の既存規則を維持 |
| `LiveActivityService` / Activityボタン | scheduledStartAt／scheduledEndAtを同じ区間から設定。属性のdateKeyは元開始日、refreshや記録で現在日へ差し替えない。既存Activityの検索もscheduleIdと開始日で別の回を混同しない |
| `WidgetDataBridge` / `TodayScheduleWidget` | 今日に重なるoccurrenceを渡し、dateKeyは元開始日。既存HH:mm＋dateKeyから共通区間を復元し、表示の残り時間／終了で並べる既存規則を実終了へ適用。開始／停止も元キー。App Groupへの保存形式に日別segmentを追加しない |
| `unrecordedFollowUpTargets` | 集計用開始日から抽出し、実終了＋フォローアップ時刻で未実施を判定。元開始日を保持し、継続の重複表示から追跡を二重生成しない |
| `ScreenTimeService` / RootViewの再計算 | 前日開始の未完了回はnow＜実終了の間、未実施ペナルティへ入れない。実終了後の既存再計算契機では未完了として扱う。完了済みは共通区間で遅れを計算。開始遅れ判定は維持し、日付移動を再登録契機にしない |
| 振り返り／ストリーク／庭／達成率 | 引き続き開始日所属のschedules(on:)とRecordを使う。日別segmentで分母・分子を増やさない |

Screen Timeの既存再計算契機・権限・バックグラウンド制約は維持する。実終了時刻まで未完了確定を待つために新しいOS権限／監視枠は追加しない。FR-25のロック区間と今回の時間予定の区間を相互変換しない。

### 10-5. 製品の検証条件

既存iPhone fixtureの製品画面／ViewModel／メモリFirestoreServiceとprivateEventWrite注入を再利用する。現状のallowScheduleEditing=falseを単にtrueへ変えてFirebase実書込みへ到達させず、同じ注入方式を時間予定・例外・カテゴリのCRUDへ最小限拡張してからフォームを有効にする。依存は既存本番サービスを既定のまま注入可能にし、fixtureの全書込み先をメモリへ固定する。UI試験から実績・通知・Screen TimeなどのOS処理を起動しない。

Recordの設定分岐は既存注入または必要最小限の設定注入で隔離する。実製品Foundation sourceのCLI検証はUserDefaults.standardへsetせず、専用suite／メモリまたは明示引数を使う。接続先・保存先・外部送信を確認してから試験し、本番アカウント／本番設定の読書きを避ける。

| 層 | 必須確認 |
|---|---|
| 純粋ロジック | 実製品sourceを使うMac隔離harnessで同日／翌日／同時刻／不正HH:mm、月年閏日境界、半開区間／00:00 ghostなし、単発／毎日／曜日指定／作成日前／開始日例外・削除、開始日集計重複なしを検証 |
| 期間・色・配置 | 旧decode、単日追随／終了個別保持、逆転／保存失敗の入力保持、期間→単日の明示null、安定順／段再利用／3段＋N、両テーマの帯文字4.5:1、30分45pt／2時間180pt、短時間44ptと別列／列再利用を検証 |
| 通知／実績／OSデータ | 隔離データで終了日時・元開始日キー、遅れ算式、未実施の終了待ち、Widget／Activityへの値、今日以外の実績書込み拒否を検証。本番FirestoreへのCRUDを行わない |
| ネイティブUI | 本番非接続のiPhone fixtureで日送り・今日復帰、Calendarとの独立、各＋初期日、継続から元予定編集／削除取消、期間と自由色、翌日終了年月日の明示、短時間／多列／全文アクセス、両テーマとDynamic Typeを確認 |
| 自由色の確定・取消 | 私用／カテゴリの実フォームで選択中の親色不変、×／Escape／VoiceOver取消、確定／外側タップの1回反映、内側タップ維持、再表示の開始色、両フォーム間の漏れなし、親キャンセルでDB書込みなしを確認。RGB／HEXの入力直後の最新色、キーボード時の操作到達性、文字拡大、横向き、両テーマも確認 |
| ビルドとレビュー | project.ymlを正としてXcodeGen後、本体＋Widget＋DeviceActivityMonitor＋ActivityReportを署名build。正式レビュー／Security差分監査後に同BundleのUSB上書きとユーザー確認へ進む。Push／PR／merge／本番自動CRUDは今回の範囲外 |

新しいテストで変更部分を検証する。既存133件は未変更範囲の証拠としてだけ再利用する。HTML追加版の38件PASS（sourceSHA `4315054f5c6140520ba7d4c247aef3cb4732d8c10a5756fd1cfd5c9038701754`）をSwiftUI・OS連携のPASSへ読み替えない。Xcode 15.2と対象実機OSの既知の互換制約は維持し、結果へ未検証範囲を明記する。

色操作版HTML（sourceSHA `5c6dd96ecc172a8625092d404080f1a9a81f39b640b09db685907d7136286d4f`）の24群PASSと操作承認に加え、`.codex/eval/results/native-color-transaction-probe-2026-10-28/`のUIKit独立proofは署名build・同検証Bundle version2の導入後、状態4/4、×1つ、色変更後の×で元色／反映0回、確定1回、外側2回・カテゴリ側0回をユーザーが目視確認した。最新結果は`progress.md`の2026-10-28記録に従い、実機待ちのまま固定した`run-1/probe-report.md`と`usb-attempt-1/test_report.md`を上書きしない。新画像や自動計測の証拠ではなく、SwiftUI実フォームとの接続、キーボード、文字拡大、横向き、Escape／VoiceOver、他OS実機のPASSにはしない。フルfixtureは同検証Bundleのversion3以上で確認する。

### 10-6. 公式資料の確認（2026-10-28）

2026-10-31の共有計測UIの公式資料は10-7末尾に追記する。以下の色・日付・保存の契約は維持する。

- [Apple UIColorPickerViewController](https://developer.apple.com/documentation/uikit/uicolorpickerviewcontroller)：`selectedColor`、選択delegate、`supportsAlpha = false`を使う。Apple公式資料とSDK 17.2ヘッダーで公開APIとiOS 14以降の提供を確認し、iOS 16.2の既存下限を変えない。SwiftUIの`ColorPicker`へ親bindingを直接つなぐ方式は上記の仮選択方式へ置き換える。
- [Appleのカスタムコンテナ](https://developer.apple.com/documentation/uikit/creating-a-custom-container-view-controller)：公開containment手順を確認した。標準pickerを子として使う今回の操作成立性は、公式資料の一般的な手順と上記実機proofを分けて判断する。
- [Apple overFullScreen](https://developer.apple.com/documentation/uikit/uimodalpresentationstyle/overfullscreen)：下のviewを階層に残す表示方式。共通ポップアップの外側タップ判定は独自の`UIControl`で行い、モーダル終了理由の推測に頼らない。
- [Apple Calendarの日付加算](https://developer.apple.com/documentation/foundation/calendar/date(byadding:value:to:wrappingcomponents:))：端末Calendarに基づく翌暦日の算出に使う。
- [Firebaseのドキュメント更新](https://firebase.google.com/docs/firestore/manage-data/add-data)：既存updateDataによる特定フィールド更新を維持する。SDKはproject.ymlの11.9.0固定を変更しない。

### 10-7. 重ね時間軸と小型共通計測パネル（2026-10-31承認済み）

承認版は`ui-preview/private-calendar/index.html`、SHA-256 `34a4b865f2f6178b7d86c7b232f387168956fa91489b275baa36fdc1ec7ac474`。ユーザーの「問題ない。それでいこう。プラン不要」を受領し、基本設計Section 8の累積仕様を製品へ同期する。以下は実装契約であり、製品検証完了の記録ではない。既存のRecord保存型は`inProgress`を使い、HTMLの`running`を新しい保存statusとして追加しない。

#### 所有・入力と選択

- `TimeManager/Views/MainTabView.swift`の`MainTabView`が既存`HomeViewModel`を共有所有し、`HomeView(viewModel:)`へ渡す。`RootView`は呼出元である。Calendarの`CalendarViewModel`とtargetDateは独立のままとする。共通パネルは両Navigation領域で同じ描画部品を使い、入力をoccurrence・Record状態・now・選択・操作callbackに限定する。
- パネル対象は`service.records`内の`inProgress`全件を起点にし、`record.date`の元日のscheduleから`ScheduleOccurrence`を復元する。今日の予定・今日segments・閲覧日の抽出結果から作らない。キーは元`scheduleId＋date`で固定し、複数計測を許す。表示用の安定した並びを秒数更新のたびに入れ替えない。
- 選択キーは共有状態に保持する。開始・再計測成功時にそのキーを選び、tick・タブ・閲覧日変更では保持する。選択対象が消えたら削除前の位置に来る次の対象、末尾なら直前を選ぶ。非選択対象の除去では選択キーを変えず、件数・位置だけを更新する。0件で非表示にし、他対象のRecordや開始時刻を変更しない。
- 全`inProgress` Recordを元日の`schedules(on:)`が返す有効予定へ結合し、occurrenceを復元できる対象だけをパネルへ渡す。通常の前日開始・予定終了後の計測中も元日で解決して表示する。`deleteSchedule`はRecordを保持し、削除例外は`isDeleted = true`で予定を抽出対象から外す。Recordには予定名・時刻のsnapshotがなく、既存Live Activityも元日の有効予定が不在なら対象を飛ばす。孤立Recordはこの既存仕様を踏襲して削除・補正せず、raw schedule fallback、別予定・現在日への付替え、推測した予定時刻による遅れ算出は追加しない。

#### 操作のguardと副作用

- 既存`writeRecord`の一律`isDisplayingToday`判定を操作別に整理する。新規開始・再計測はHomeの今日という既存制約を維持し、停止・取消は指定キーに一致する計測中Recordへ適用できる入口を共通パネルに用意する。表示日が過去／未来、タブがCalendarでも、元日付の既存計測だけを操作する。
- `isProtectedTime`、検証用メモリサービスへの書込み禁止、認証等の既存guardを残す。Record保存・通知取消・Live Activity等の副作用本体は既存の一箇所を再利用し、パネル用の別実装を増やさない。表示用の選択更新は記録成功後の対象集合へ合わせ、拒否・失敗を成功として扱わない。
- Homeの実績カードは進行中・完了とも描画しない。帯／重複一覧の未着手はスタート、進行中はストップ、完了は遅れ全文の再計測確認ボタンとする。文字領域の編集を同時発火させない。Calendar日別へ新規開始・再計測を追加しない。
- 再計測確認は既存の文言・取消／はいを使う。取消では旧Record不変、「はい」で元キーの対象だけ新しい開始時刻へ置き換え、終了を消し`inProgress`にする。既存遅れ算式と保存・通知・OS連携を共用し、他の計測を変えない。

#### 配置とアクセシビリティ

- 時刻列48pt、重複マークはカード重なりアイコン＋実件数で見た目32×24pt／操作44×44pt以上。グループ開始の09:00直下／22:30中間を保ち、時刻文字・帯の操作領域と重ねない。一覧はグループ全件を含み、月間私用の3段上限を適用しない。
- 右スタート／ストップは見た目64×28pt／操作64×44pt以上、帯は操作付き最小56pt／その他44pt。タイトル→時刻＋鍵、前日継続と元開始日、00:00終了翌日の0分帯なしを維持する。完了ボタンは64×44pt以上、長い遅れ（120分等）も2行で全文を示し、読み上げ名に対象・全文・再計測を含める。
- 固定パネルは通常文字で72ptを目安とする2段。上段に予定名・短い元開始日・位置、下段に経過・ストップ・キャンセルを置く。操作44×44pt以上を維持し、文字拡大時は自動的に高くする。全件を1件ずつ左右スワイプ・左右キーで切り替え、読み上げで対象全文・元日付・経過・位置を確認できるようにする。
- 下部メニュー直上8pt、内容の下余白は実パネル高に追随させる。確認・編集モーダルを最前面に保つ。NativeのTabView・Navigation・安全領域による位置と、最後の行・操作への到達を両画面で実測する。HTMLのpxをpt相当の目安とし、字形・文字拡大・ジェスチャーは実機で照合する。

#### 隔離検証と製品検証の境界

| 対象 | 必要な確認・証拠 |
|---|---|
| 実ロジック | 既存のFoundation配置テストで横幅内の重ね・短時間・3件／4件以上重複・全件一覧・時刻対応・日跨ぎを確認する。共有選択の先頭／中間／末尾と非選択除去、開始／再計測選択、0件非表示、元日付キーも検証する |
| 実VM | 開始の今日制約と停止・取消の元キー制約、保護・メモリ書込み禁止、既存副作用の単一経路を確認する。既存fixtureには記録書込み注入がないため、メモリguardを外して成功ケースを作らない |
| UI隔離fixture | 共通描画へ独立Record所有storeとnow・callbackを渡し、0／1／複数、別日開始、タブ・閲覧日・tick保持、Stop／Cancel、確認取消で旧値保持・はいで対象のみ再開、他対象継続、カード非表示でもRecord保持を確認する。fixture storeの結果を実VM保存・通知副作用の証拠にしない |
| 製品UI・実機 | Home／Calendar×明暗×狭幅／通常幅、通常72ptと文字拡大、8pt間隔・下余白・末尾到達、モーダル前面、全文読み上げ、左右キー、物理スワイプ・VoiceOverを確認する |
| build・既存連携 | `project.yml`を正に必要な生成を行い、本体と共有変更の影響を受ける拡張をbuildする。XCTest／隔離harness／手動実機の各証拠とLIMITED範囲を分け、既存通知・OS・保存の回帰を変更範囲に応じて確認する。本番APIや本番Firestoreへ接続した自動操作は行わない |

新規DB/API・保存フィールド・認証・権限・依存ライブラリは不要。Firebase 11.9.0、iOS 16.2以上、Xcode 15.2の制約を維持する。[Apple StateObject](https://developer.apple.com/documentation/SwiftUI/StateObject)／[ObservedObject](https://developer.apple.com/documentation/SwiftUI/ObservedObject)の共有所有と子Viewへの入力を2026-10-31に公式資料で確認した。既存ObservableObject方式を継続し、新SDKのAPIへ置換しない。HTMLのPASS・承認は製品build／XCTest／実機／OS確認の代わりにしない。

#### 左右スライドの追加契約（2026-11-02操作承認済み）

ユーザーが`sliding-stopwatch-20261102&review=final`を「承認」。対象HTMLのSHA-256は`c996ef6ebe8c804523b8aaeee39d5af6ada89a9c60eb580ee22c34743040fcc1`。10-7の所有・入力・元日付キー・guard・保存・副作用を維持し、従来のドラッグ終了時即時切替だけを以下へ更新する。実装・実機確認の完了記録ではない。

- `Views/Components/RunningRecordDockView.swift`内で、背景・枠と予定名・元開始日・位置・経過・停止／取消を含むカード全体を横へページ送りする。左ドラッグで旧カードは左外、次カードは右外から入り、右は逆とする。指追従、弱いドラッグの戻り、離したときの1件への吸着、端の非ループを満たす。
- 既存initializer（occurrences・records・now・selectedID・onSelect・onStop・onCancel・allowsRecording）と呼出元を維持する。製品側は`MainTabView.swift`、隔離側は既存`CompactRecordFixture.swift`の共通View呼出しを使い、別の記録storeや汎用ページ送り基盤を追加しない。`selectedID`とRecordは既存共有`HomeViewModel`と元日付キーから受け取り、表示用の移動状態を記録状態と混同しない。
- 秒数更新でページ送りコンテナのView identity（同じViewとして扱う識別）を変えず、ドラッグ・選択・入力フォーカス・スクロールを保持する。新規開始／再計測で選択、選択対象の停止／取消で次・末尾なら前、非選択除去で選択維持、0件非表示の既存規則を使う。タブ・閲覧日で対象や他の計測を変えない。
- 通常72pt、Dynamic Type（システムの文字サイズ設定）での可変高、メニュー上8pt、操作44×44pt以上を維持する。非選択カードを操作・読み上げ対象から除外し、ボタンのタップとドラッグを分離して停止／取消の誤発火を防ぐ。左右キー・VoiceOver選択・動きを減らす設定への対応と既存の操作制約を維持する。
- 内部方式は実装担当がiOS 16.2下限・実SDKで利用できる標準ページ送りと既存構成を確認し、最小の方法を選ぶ。未検証のAPI・ジェスチャー競合解消・可変高の成立を本書で断定せず、選択方式の確認後に製品を変更する。

Webは24群・先行16表示条件・実IAB左右と7操作がPASS。最後のkeyboard guard補正は自動確認の赤→緑後、IAB接続障害で実操作の再確認ができずLIMITEDである。UI承認を最終ブラウザ再実測、SwiftUI・物理タッチ・OSのPASSにしない。製品反映後は必要な署名buildと本番非接続fixtureで、Home／Calendar・明暗・狭幅／通常幅・文字拡大、左右／連続／端／弱いドラッグ、tick・入力・選択保持、他計測継続、停止／取消の対象と誤発火なし、左右キー・VoiceOver・動きを減らす設定を確認する。既存保存・OS副作用の証拠はfixture表示の証拠と分ける。

### 10-8. 見出し・私用行・時間軸・日付ナビゲーションの追加契約（2026-11-04操作承認済み）

ユーザーが`navigation-20261104&revision=private-row-icons-20261104`の最終プレビューを「承認」。要件定義の2026-11-04追加仕様と基本設計Section 8の同日製品反映仕様を正とする。10-2／10-7と先行仕様のうち、表示高による重複判定・短時間説明文・今日ボタン・見出し色・私用行の旧順序を本節で上書きする。Calendarの表示月・選択日維持案も、今月・今日選択への復帰へ置き換える。今回変更する配置・操作の検証は10-5の旧固定縮尺／別列の確認項目より本節を優先する。承認済み仕様の同期であり、ネイティブ方式の成立・製品検証完了を示すものではない。

#### 既存Viewと状態へ反映する範囲

| 既存の責務 | 変更する契約 |
|---|---|
| `PrivateEventCard`／`HomeView`／`CalendarView` | 私用と時間の見出しを同じ`Color.appInk`・同じ太さへ揃え、`calendar`／`clock`を使う。＋は共通`appLeafText`・44×44pt以上。両画面の今日ボタンと短時間帯の説明文を撤去する |
| `Views/Home/PrivateEventCard.swift`の`PrivateEventRow` | 両日別表示でタイトル→日付→任意メモとし、単日の表示を`showDate`条件で省かない。保存値を変えず表示だけ`11/1`／`11/1~11/2`、年跨ぎは両端年付きへ整形する。日付／メモ左の`calendar`／`note.text`は約14pt、補助文字色、間隔4pt、先頭揃え。空メモの行・アイコンを作らず、長文折返しと装飾アイコンの読み上げ除外を行う。行の元イベント編集を維持する |
| `ScheduleTimelineView`と既存の配置計算 | 下記の共通縦座標へ置き換え、実区間で重複を判定する。帯と重複一覧の開始を白／黒の枠線「▶ 開始」へ揃え、既存コントラスト計算・64×44pt以上のhit領域・記録条件を使う。停止／完了／再計測は10-7の契約を維持する |
| `HomeViewModel.moveDay(by:)`／`HomeView` | ←／→とスワイプで同じ日移動を使う。スワイプ時は外側本文・内側時間軸の縦位置を保存し、レイアウト反映後に復元する。空の日から戻る場合も保持し、通常の初期スクロールへ上書きしない。日付操作からRecord・通知・OS処理を起動しない |
| `CalendarViewModel.moveMonth(by:)`／`MonthGridView` | ←／→とスワイプで同じ月移動を使う。移動先月を先に決め、元の日番号と移動先月末の小さい方を選ぶ。100pt週高・月帯タイトルだけ・既存段割りを維持する。通常タップは選択、0.5秒長押しは押した日を新規私用フォームの開始・終了へ渡す |
| `MainTabView`／既存`TabRouter` | 既存タブ構成・各Navigation領域・共有`HomeViewModel`を維持する。内部所有方式とHome／Calendarの復帰動作は後掲の11-06承認済み実装仕様を優先する。Calendar選択日の通常所有を保ち、復帰のために記録storeを作り直さない |

見出しの変更は私用色の全廃ではない。予定色印・月帯・既存の色選択は維持する。日付短縮は表示だけで、保存・元日付キーと読み上げに必要な元の日時情報を欠落させない。HTML内の`running`や一時IDを製品の保存型へ持ち込まない。

#### 実区間と最小単調縦座標

重複判定は、日表示に切り出した実区間`[visibleStart, visibleEnd)`同士の`a.start < b.end && b.start < a.end`を使う。表示上の最低高・hit領域を重複判定へ加算しない。終了＝開始は非重複とし、開始／終了／元開始日／IDの既存安定順とlane再利用を保つ。真の重複グループだけ既存の右16pt・最大48ptの重ね表示と全件一覧へ渡す。

日内分の境界集合`B`は`0, 60, …, 1440`と全帯の切出し開始`s`・終了`e`の重複を除いた昇順とする。`y(0) = 0`から各境界`t`を順に計算する。

```text
p = tの直前の境界
h(s,e) = 操作付き帯なら56pt、それ以外は44pt
y(t) = max(
    y(p) + (t - p) * 1.5pt,
    tを終了境界とする全帯について y(s) + h(s,e) + 2pt
)
帯のtop = y(s)、bottom = y(e) - 2pt
時刻目盛りの位置 = y(その時刻の分)
```

終了帯がない境界では第1項だけを使う。各境界で下限を満たす最小値を採るため、最低高が必要な区間だけ伸び、終了＝開始の隣接帯にも2ptの隙間を確保できる。Homeの操作付き／Calendarの参照表示など、その画面の実際の操作有無から最低高を決める。同一画面では帯・目盛り・マークへ同じ写像を渡し、マークだけ日内分×1.5の旧位置へ戻さない。重複マークは写像したグループ開始を基準に、既存の時刻文字・44pt操作領域との干渉回避を適用する。

例：22:30〜23:00／23:00〜23:59はlaneを再利用して重複マークなし。連続5分予定は各44pt／操作付き56pt以上と隙間2ptを満たす。09時台の真の3件重複は重ね表示と全件一覧を維持する。前日継続・翌日終了・00:00翌日ghostなし、編集・記録・例外の元occurrence ID＋元開始日キーは10-1／10-7のままとする。

#### タブ再タップ・ジェスチャーの実装前確認

以下のタブ連携は11-04時点の候補・検証条件として残す。v14／v15の検証結果と現在の内部所有方式は後掲の11-06承認済み実装仕様を優先する。

- `TabView`の選択値の`.onChange`だけでは、同じ値の再選択を通知できない。実装担当は公式資料・iOS 16.2下限・実SDK・既存コードを確認し、最小連携を本番非接続の別Bundle fixtureで先行確認してから採用する。公開`UITabBarControllerDelegate.tabBarController(_:didSelect:)`は候補だが、SwiftUI内部との接続を本書で採用済み・実証済みとはしない。
- UIKit連携を選ぶ場合は対象window／tab controllerの一致、既存delegateへの通知転送と所有、接続の重複・再生成を確認する。Home／Calendarの切替と選択済み再タップを各1操作につき1回検出し、日付更新後に外側本文先頭へ復帰できることを隔離実機で確かめる。通知由来の既存プログラム遷移をユーザー再タップと混同しない。
- Home本文全体／月カレンダー部分の日付スワイプは、横40pt以上かつ`absX >= 1.5 * absY`、1ジェスチャー1移動を満たす。縦スクロールを優先し、移動・取消後のclickで編集・開始・追加を発火させない。固定パネル・下部メニュー・編集中フォームを除外し、dock左右操作は日付へ伝播させない。
- 月セルの0.5秒長押しは押した日を保持し、通常タップの日付選択から分ける。横スワイプ・縦移動・取消で待ち状態を解除し、月送り後に古い日のフォームを開かず、長押し完了後の指離しでも二重表示しない。選択日・既存計測を保持してキャンセルできるようにする。認識方式や移動許容量は実装担当が標準APIと既存ScrollViewで確認し、HTMLのpointer処理を強制しない。

#### 検証・証拠境界と公式資料（2026-11-04）

| 層 | 今回の確認対象 |
|---|---|
| Mac隔離ハーネス＋既存XCTest | 実区間の隣接／真の重複、連続5分、最小高と2pt間隔、単調性・時刻対応、日跨ぎ・元キー保持、日／月送り・月末clamp、短日付の年跨ぎ。実製品の純ロジックを使い、本番設定・Firestore・OS権限へ接続しない |
| 別Bundleメモリfixtureの実機 | タブ切替／再タップ・外側先頭、Homeの外側／時間軸位置保持と空日往復、左右日／月送り、縦移動・長押し取消・誤clickなし、月セル同日フォームと取消、dock切替／tick／選択保持、両テーマ・狭幅・文字拡大・装飾読み上げ除外を確認する |
| 製品の後続検証 | 必要な本体＋Widget＋DeviceActivityMonitor＋ActivityReportの署名build、レビュー、Security、実機確認後に通常アプリを同Bundleで更新し、既存予定保持を確認する。今回限定ローカルコミットまでとし、Push／PR／merge・本番データの自動操作は行わない |

Runner／Simulator復旧試験は追加しない。既存HTML31群PASSと親IABの証拠は`.codex/eval/results/heading-timeline-preview-2026-11-04/parent-gate.md`、`navigation-preview-2026-11-04/parent-gate.md`、`private-row-icons-preview-2026-11-04/parent-gate.md`（後二者も同じresults配下）を再利用する。最新ライト表示・文字拡大・物理touch・SwiftUIの未確認範囲は製品検証へ引き継ぎ、プレビュー承認をPASSへ読み替えない。

- [Apple onChange(of:perform:)](https://developer.apple.com/documentation/swiftui/view/onchange(of:perform:))：値が変わった際の処理であることをContext7の公式資料で確認。同値タップ検出をこの監視だけに委ねない。
- [Apple UITabBarControllerDelegate didSelect](https://developer.apple.com/documentation/uikit/uitabbarcontrollerdelegate/tabbarcontroller(_:didselect:))：ユーザーが既選択のview controllerを再選択した場合も通知する公開契約を確認。SwiftUI `TabView`への接続・転送の成立は別途preflight対象とする。
- [Apple DragGesture](https://developer.apple.com/documentation/swiftui/draggesture)／[長押し](https://developer.apple.com/documentation/swiftui/view/onlongpressgesture(minimumduration:maximumdistance:pressing:perform:))：距離・時間条件を指定できる標準APIを確認。最新資料の新しいoverloadを無条件に使わず、実装時にXcode 15.2のSDKとiOS 16.2で利用可能な宣言を確認する。ScrollViewとの競合解消を資料参照だけで実証済みにしない。
- [Firebase Apple SDK release notes](https://firebase.google.com/support/release-notes/ios#version_1190_-_february_25_2025)で11.9.0のリリースを確認し、`project.yml`の`exactVersion: 11.9.0`を維持する。保存形式・公開API・認証・OS権限・費用・公開範囲を追加・変更しない。

#### 2026-11-06承認済み実装仕様：Home・Calendar復帰の段階制御

Calendar切替時の到達位置と切替／再タップの判定は、後掲の2026-11-09承認済み実装仕様を優先する。再タップ・Homeとその他の共通契約は維持する。

ユーザーが`calendar-home-return-20261106&date=2026-11-06`の操作モックに「承認」と回答した。本追記を復帰動作・タブ所有境界の現行実装契約とし、10-8の先行記述にある即時復帰・Calendar外側先頭・SwiftUI TabViewそのもの維持を直接矛盾する範囲で上書きする。Homeは別tabからの切替・再タップとも今日＋外側先頭へ滑らかに戻り、Calendarは今月・今日選択＋今日セル（所属週）へ段階的に戻る。Homeに横月送りを加えず、左右日送りとその縦位置保持を維持する。承認済みUIの製品組込みと新smooth実機確認は後続工程であり、今回の設計同期では製品コード・端末・buildを変更しない。

| 段階 | 承認済みの制御と到達条件 |
|---|---|
| Home復帰要求 | ユーザーの切替／再タップで今日へ戻し、外側先頭まで滑らかに縦スクロールする。承認済みHTMLは300ms。Calendarと共通の最新要求優先・取消・Reduce Motion制御を使う |
| Calendar復帰要求 | ユーザーの切替／再タップから開始し、以前の復帰要求を失効させる。既存programmatic遷移を復帰要求と混同せず、その指定日を保持する |
| 月表示を見せる | 別月で月カレンダーが画面外の場合、外側本文を旧月が見える位置へ滑らかに戻す（HTML300ms）。月送りが見える状態になってから次段へ進む。旧月が既に見えていればこの予備移動を省く。今月表示中は予備移動と月送りを省き、今日セルへ直接寄せる |
| 今月への月送り | 旧月から今月へ1回だけ方向付き2D横送りを行う（HTML320ms）。過去月→今月は翌月送り方向、未来月→今月は前月送り方向。月差の符号で方向を選び、中間月を全件再生したり3D回転を加えたりしない |
| 今日セルへの到達 | 今月・今日選択を反映し、対象セル／所属週のレイアウト成立後にその位置へ滑らかに寄せる（HTML300ms）。固定メニュー・dockの実高と安全領域を除いた可視範囲へ置き、外側先頭を最終targetとして再適用しない。center／nearestという内部方式より最終の可視状態を正とする |
| 割込みと動き抑制 | 連打は最新要求だけを有効にする。各段の完了通知は要求・対象画面・新しい日付操作の有無を確認してから次段を実行する。画面変更・手動日付指定・矢印・スワイプ・手動スクロールで古い処理を失効させる。programmatic指定日をユーザー復帰と混同しない。Reduce Motionでは動きを抑え、Homeの今日＋先頭／Calendarの今月・今日選択・セル可視性という各最終状態を揃える |

300／320／300msは承認済みHTMLの動きを照合する基準であり、fixed delayの経過だけを「月が見えた」「レイアウト完了」の証拠にしない。ネイティブでは実際のスクロール・アニメーション・対象レイアウトの成立を確認し、古い完了処理も失効させる。既存のローカル表示状態と取消手段で最小限に扱い、記録store・保存型・汎用ナビゲーション基盤・新依存を追加しない。月100pt・連続帯・既存スワイプ／矢印／長押し、元キー、計測・dock選択を保つ。HTMLのCSS`sticky`／`max-height`は短い画面高にプレビュー外枠を収めるためだけのもので、製品UIの寸法へ転用しない。

所有方式：v14のSwiftUI TabView delegate interceptionは、実機のユーザー報告で「指定日ではなく今日へ戻りCalendar回数も増加する」回帰を確認した。固定v14の実Router／Binding／bridge＋UIKit／View doubleによるMac局所境界チェックでredを再現し、programmatic反響と物理選択の起源を識別できないことを確認した。実機での自動red再現とは区別する。v15の標準所有`UITabBarController`＋安定した`UIHostingController`＋既存`TabRouter`を、製品へ組み込む最小実装候補として採用する。既存の5つのnativeタブ・各`NavigationStack`・`homePath`・共有HomeVM・通知ルートを維持するための内部所有境界の変更であり、タブ数・見た目・保存型・外部API・権限は変えない。各hostを安定して所有し、tickや復帰要求ごとに画面・ViewModel・ナビ状態を作り直さない。旧「TabViewそのもの維持」より、この構成・状態を保つ目的と明示した所有方式を優先する。製品組込み完了とは記載しない。

v15の隔離実機ではHome／Calendarのphysical switch・retap各+1、programmatic別tab／同tab連続指定日保持→retap+1がユーザー報告PASS。根拠は`.codex/eval/results/navigation-programmatic-regression-2026-11-06/test_report.md`と`progress.md`のv15報告。HTML38群・親720／1100px高の代表操作PASS・ユーザー承認は`.codex/eval/results/calendar-home-return-preview-2026-11-06/report.md`と同配下`short-height-followup/report.md`を参照する。ブラウザ実設定でのReduce Motionは未確認。旧v14のFAILとv15の対照結果を保持し、HTML承認を製品・物理touch・OS・新smooth実機のPASSにしない。

後続の製品・隔離fixture検証では、今月／過去・未来月／大きな月差、本文下部から「月を見せる→月送り→今日セル」の順序、Homeの今日＋先頭、dockあり／なし・狭幅・文字拡大での最終可視性、手動スクロールを含む取消、Reduce Motion時の同じ到達状態を確認する。v15で未確認の候補OFF／ON、rapidな物理操作とprogrammatic遷移の混在、AX、hostのNavigationStack／homePath／入力・共有VM状態保持、新smooth実機を重点にし、成功済みの同条件だけを繰り返さない。実装・必要build・レビュー・Security等の品質ゲートは既存手順に従い、設計同期だけで完了にしない。

公式資料の参照（2026-11-06）：[Apple ScrollViewReader](https://developer.apple.com/documentation/swiftui/scrollviewreader)と[scrollTo(_:anchor:)](https://developer.apple.com/documentation/swiftui/scrollviewproxy/scrollto(_:anchor:))で識別子・anchorによるスクロール指定を確認した。ネイティブ採用時はiOS 16.2／SDK 17.2で使える宣言と既存Viewの所有を照合する。最終セルの可視性、段階の完了検出・取消、[accessibilityReduceMotion](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)に応じた動きの抑制は別途検証対象とし、API参照だけで成立済みとしない。

#### 2026-11-09承認済み実装仕様：物理選択の種別とCalendar復帰モード

完成プランへの`PLEASE IMPLEMENT`承認により、今回範囲は新モック作成・承認を省略して設計→実装→fixture実機へ進む。11-06の「Calendar切替・再タップとも今日週」を次の実装契約で上書きし、先行節は履歴として保持する。運用規則・保存型・外部APIは変更しない。

- 物理タップ直前の選択タブを保持して切替／同じタブの再タップを分類し、復帰要求に種別を渡す。native選択後に更新済みのselectedTabだけを比較して、切替まで再タップと判定しない。programmatic指定日は従来どおり保持し、物理復帰要求を発行しない。
- 別タブ→Calendarは今月・今日選択＋画面先頭（月見出しから）のモードとする。Calendar→Calendar再タップは今月・今日選択＋今日所属週への滑らかな移動のモードとする。Homeの切替／再タップは今日＋外側先頭を維持する。
- 既存の月表示を見せる処理、方向付き2D月送り、旧月表示の解放と新月表示への切替、v19幅修正を維持する。Calendar切替先頭モードでは最終の今日週への寄せを実行せず、月見出しからの先頭表示で完了する。再タップ時だけ従来の今日週への寄せを行う。returnに3D回転を追加しない。
- 復帰種別を待機中に新しい選択状態から読み直さず、要求の最新優先・画面／手動日付／矢印／スワイプ／手動scrollによる取消を維持する。古い完了処理で新しい選択や到達位置を上書きしない。Reduce Motionでは動きを抑え、各モードの最終状態を揃える。dock・計測・元キー・既存ナビ状態、100pt週高・連続帯を保持する。

v19は生成・署名・USB導入済み。ユーザーの「問題はなかった」は、v19／PASS25表示→初回Calendar1回→重なりなし・今日週可視・Calendar回数+1の依頼範囲に対するユーザー報告PASSとする。自動画像／寸法測定・全経路PASSには拡張しない。通常製品MainTabは未採用であり、今回の復帰モード分離も実機未検証である。

後続では実際の物理切替／再タップとprogrammatic指定日の対照、両Calendarモードの到達位置、別月の方向・新旧表示の解放・v19幅保持、取消／最新優先／Reduce Motion／dock計測保持を変更範囲に応じて検証する。fixture実機で問題がなければ既存の品質確認→通常アプリ更新→今回限定ローカルコミットへ進み、既存の未検証範囲は区別して記録する。新仕様の判断・再承認待ちはない。

#### 2026-11-09最新承認契約：物理切替は保持・同tab再タップだけ復帰

ユーザーが「再タップ時にカレンダーが別の月を表示していたら今月に戻して欲しい。あとはOK。プラン不要」と承認した。直前の状態保持プランへこの条件を反映し、本節を同日の先行切替先頭モード／再タップ今日週、および11-06の切替時復帰／Home今日復帰より優先する。今回も新モックなしで設計同期→実装→fixture実機→問題なし後の既存品質工程へ進む。

- 物理タップ直前の選択タブを使い、別tabへの切替と同tabの再タップを区別する。別tab切替ではHome／Calendarの自動復帰要求を発行しない。切替による表示日・表示月・選択日・外側／時間軸scrollの初期化や、`onAppear`を契機にした自動今日／先頭復帰を行わない。安定した5つのhosts・既存ViewModel／NavigationStackの状態所有を維持する。
- Home再タップは現在の表示日を保ち、外側先頭への滑らかな移動だけを要求する。`showToday`や今日の日付代入をこの経路から呼ばない。
- Calendar再タップは、要求時に表示中の月が今月なら選択日を維持し、月送りなしで月見出し先頭へ滑らかに戻す。別月なら今月へ戻し、その条件だけ従来どおり今日を選択する。既存の方向付き2D月送り・旧表示解放・v19幅修正を保ち、月見出し先頭で完了して今日週へ寄せない。
- programmaticな指定日遷移は物理タップと分離し、指定日を保持する。矢印／スワイプ／手動scroll・画面変更で古い復帰を取り消し、最新要求優先と旧完了処理の失効を維持する。再表示時に古い今日週targetや以前の復帰モードを再適用しない。再タップによる日付変更はCalendar別月再タップの明示条件に限る。
- 保持はアプリ稼働中を対象とし、表示位置や日付の永続保存を追加しない。cold startは既存初期値のままとする。Reduce Motion時は動きを抑えて保持／各先頭到達という同じ最終状態を満たし、dock・計測・元キー・安定hosts・既存ナビ状態を保つ。保存型・外部API・権限・タブ数は変更しない。

v20導入後の「Home→Calendarが今日週へ勝手に移動」はユーザー報告FAIL。新モードの原因は未確定であり、同tab判定や非同期復帰など特定原因を実証なしに断定しない。最新仕様により切替復帰を除き、実装とfixtureで切替／再タップの信頼性を確認する。v19幅修正の限定ユーザー報告PASSは保持し、v20成功・最新仕様の実機PASSには転用しない。

後続の変更範囲では、非今日のHomeと選択日／表示月を変えたCalendarを下へスクロールして相互切替した際の保持、Home再タップ後の日付不変、Calendar今月再タップの選択日不変＋先頭、別月再タップの今月今日＋先頭を確認する。programmatic別／同tab指定日・連続操作・取消・Reduce Motion・dock計測保持も必要な範囲で対照する。通常製品MainTabの採用と新動作実機は未確認であり、fixtureに問題がなければ承認済みの品質確認／通常アプリ更新／今回限定ローカルコミットへ進む。仕様の未確定・再承認待ちはない。

#### 2026-11-09追加承認契約：Home日送りの本文スライド

ユーザーがv21の本文日送り・dock左右切替・タブ往復後の選択／tick保持を「問題なかった」と確認したうえで、本文の日付スワイプを固定パネル同様の画面外から入る横スライドへ変更依頼した。モック修正不要・プラン不要は明示済み。本節はHome日送りの表示だけを更新し、直前の最新タブ契約を維持する。

- Home本文の表示領域で、左スワイプ時は現在の本文を左外へ、翌日の本文を右外から入れる。右スワイプ時は現在の本文を右外へ、前日の本文を左外から入れる。同じ閲覧領域の幅に対応して横移動させ、本文だけの小さな差替えや日付文字だけの切替にしない。固定計測パネル・下部メニューをこの移動対象へ含めず静止させる。
- 既存の日移動・日付抽出・occurrence／Recordの元キーを使い、横40pt以上かつ`absX >= 1.5 * absY`、縦スクロール優先、1操作1日を維持する。矢印の既存処理へ新スライドを強制しない。dock起点の左右操作を本文日送りへ伝播させず、ドラッグ後の編集・開始等の誤クリック抑止を維持する。
- 移動前後の外側本文と内側時間軸の縦位置を保持する。新旧本文の内容高が違う日や空日を挟んでも既存の位置保持を壊さない。計測・選択・tick・共有VMを表示切替のために作り直さず、旧本文と新本文の描画を記録状態の複製と扱わない。遷移中の旧表示から編集・開始を二重発火させない。
- 途中の再操作・タブ切替・route遷移で古い表示移動と完了処理を失効させる。旧処理が新しい表示日・scroll・選択へ書き戻さず、不要な旧表示を残さない。Reduce Motionでは動きを抑え、同じ日付・縦位置・計測状態を満たす。具体的な表示方式は既存構成で最小限に扱い、汎用ページ送り基盤や保存型・外部APIを追加しない。

別tabからHome／Calendarへの物理切替は前回date／月／選択／外側・時間軸位置を保持し復帰要求なし、Home再タップは日付維持で先頭、Calendar再タップは今月なら選択日維持・別月なら今月今日選択で月見出し先頭という最新タブ仕様は変更しない。stableな5hostsと既存ナビ状態の所有も維持する。

v21の確認済み範囲は上記の既存操作に対するユーザー報告PASSであり、新しい本文スライドの実機PASSではない。後続fixtureでは左右の画面外出入り、固定領域の静止、非先頭位置・内側時間軸・空日往復の保持、1操作1日、途中再操作／タブ／routeによる旧移動失効、Reduce Motion、dock選択／tick／計測保持を変更範囲に応じて確認する。今回の文書同期では実装・fixture・端末を変更しない。仕様の未確定・再承認待ちはない。

#### 2026-11-15承認契約：Home再タップと現在時刻線

- 物理再タップはHomeの外側先頭への到達状態と表示日で分岐する。先頭より下では表示日を保って既存の先頭スクロールを使う。先頭かつ別日では`swipeHomeDay`と同じ本文遷移（320ms、過去→右から、未来→左から）で今日へ直接戻す。Reduce Motionでは即時とし、今日の先頭では何もしない。別タブからの切替は前回状態を保持する。この分岐を先行のHome再タップ仕様より優先する。
- Home／Calendar日別で共用する`ScheduleTimelineView`で、表示日がローカルの今日なら、予定と同じ`ScheduleTimelineLayout.VerticalMap`上の現在時刻に左端の赤丸と水平赤線を描く。分ごとに更新し、予定0件でも表示する。赤線と赤丸はタップやスクロールを背後の予定表へ通し、VoiceOverでは「現在時刻 H:mm」のラベルで読み上げる。別日には描かない。

## 11. 私用予定の繰返し・元発生日識別（2026-11-10承認済み実装契約）

FR-26の同日追加仕様と基本設計の繰返し節を正とし、9節の単発専用・常に全体編集という契約だけを上書きする。時間予定の`RepeatType`／`EditScope`／`scheduleExceptions`は変更しない。私用専用のrule・scope・occurrenceと純粋導出を既存層へ追加し、汎用反復基盤・別store・新collection・transactionを導入しない。

### 11-1. 既存1文書への任意map追加

既存`PrivateEvent`のid/title/date/endDate/colorHex/memo/createdAt/updatedAtを維持し、`privateRecurrence: PrivateEventRecurrence?`だけを追加する。保存先は`users/{uid}/privateEvents/{seriesID}`のまま。欠落／nullは旧単発としてdecodeする。新mapを読んだ後の通常更新で落とさず、繰返しなしへ変更しても保持対象の個別例外・未来履歴があればonceのruleとmapで保持する。解除できるmapをnilにして保存する場合はupdateDataの省略にせず`privateRecurrence: NSNull()`を明示する。時刻・Record・通知・OS権限のフィールドは持たない。

| map内の項目 | 型・意味・検証 |
|---|---|
| `rule.frequency` | 私用専用のonce／daily／weekly／monthly／yearly。初期once。未知の値は検証失敗とし、単発へ無言で丸めない |
| `rule.weekdays` | weekly時は1個以上の重複を除いた曜日。候補はFoundationの1=日〜7=土で検証済み。既存Weekday表示とは明示変換し、共有enumのraw値を変更しない |
| `rule.until` | 任意の厳密なyyyy-MM-dd。共通生成回の実開始日の包含上限。期間末尾・元日境界・個別編集日の上限として流用しない |
| `originAnchor` | 最初の共通anchorの暦日。共通開始日を変更する前に固定し、以後は元日座標として保持する。mapのない旧文書を開いただけでは書き込まない |
| `future[]` | `from`（元日・包含開始境界）、`template`（共通の予定名・周期anchor・包含日数・色・メモ・rule）、`shiftDays`（明示共通移動の暦日差）。境界は厳密な日付の昇順・一意。次のfromまでの半開範囲で適用区間を1つに定める |
| `exceptions[]` | `originalStart`、明示変更項目だけの`change`、`deleted`。元日はシリーズ内で一意。変更可能項目はstart／span／title／color／memoで、今回だけの周期変更は許可しない。削除印は元日にだけ適用する |
| `deletedFrom` | 任意の元日。以降削除の包含cutoff。周期・共通日付・個別日付を変えても境界を動かさない |

`change`の欠落項目は継承を意味し、明示クリアと区別する。候補どおりmemoの空文字は明示クリア、共通ruleの`clearUntil`は終了なしへ戻す操作とする。保存済みのroot memo/endDateを解除する場合は既存の明示null契約を維持する。title長・memo長・RGB・日付・span>=1・曜日・周期・境界・例外元日の一意性を検証し、不正mapをnilに落として履歴を失う更新を行わない。

### 11-2. 元日と実表示日の分離・範囲展開

`PrivateEventOccurrence`は少なくともseriesID、originalStartDate、実開始／終了、解決済み表示値を持ち、表示IDをseriesID＋元日とする。保存doc IDはseriesIDであり、描画用`PrivateEvent`への投影IDをそのままupdate/deleteへ渡さない。内部の列挙にrank／selectを使っても、ordinalを例外・境界・削除cutoff・公開する回IDへ保存しない。

- 元日から該当する共通区間を1つ選ぶ。deletedFromの対象、またはその元日の削除印なら非表示。それ以外は共通区間のshiftDaysを暦日で適用し、実開始候補と共通周期を解決する。個別changeがあれば明示項目だけを重ねる。
- 通常生成回は実開始<=untilで判定する。個別編集例外は共通周期・untilで消さず、元日に周期がなくても独立解決して実期間が表示範囲と交差する場合に表示する。明示した個別startは共通shiftより優先し、titleだけの個別回は共通shiftに従う。元日cutoffと削除印は例外にも優先する。
- 表示範囲と包含期間lookbackを各共通区間の元日境界・shift・untilへ対応させ、周期に合う次の開始日へ直接進む。元日索引で通常回と保存例外の重複を避け、例外は別途実期間の交差を判定する。日別・週別の各表示範囲で、1文書の生成候補検査または解決済み回が256件を超えた場合、その文書の展開を中断して上限超過の状態を返す。他文書の表示と保存済み履歴は維持する。週帯は表示用3段への配置と日別の超過数だけを求める。
- 新規作成や共通設定の変更時は、変更された共通区間の先頭から最大263候補を確認し、257候補が月曜始まりの同じ暦週に交差した場合に限り、期間・周期・繰返し終了日の調整を促して入力を保持する。全期間の最大値を求める検査ではなく、表示時にも各範囲の上限を適用する。長い単発・疎な周期・早い終了日を期間長だけで拒否しない。この判定は保存時の入力確認であり、既存文書の読取と削除には適用しない。
- 表示結果には通常回と上限超過シリーズを分けて返す。Calendar月側では週ごとの超過をシリーズIDで集約し、100ptの週行と長押し認識の枠外に出す。日別は展開を介さずシリーズを列挙する管理入口も持つ。管理時の共通設定とownerは開いた文書から固定し、同じ編集フォームをシリーズ全体専用で開く。モデルもこの管理コンテキストでは回単位の編集・削除を拒否する。
- 日付は厳密なGregorianのyyyy-MM-dd暦日として扱い、保存に時刻を追加しない。rank／selectや400年cycleの採用自体は必須ではなく、可視範囲だけの日単位Calendar照合で同じ元日・skip・境界契約を満たす最小方式を優先できる。Calendar.dateの月末丸めや秒数による日差へ置き換えない。DatePickerとの変換は端末表示日を1日ずらさないことを確認する。
- Home日別、Calendar日別、月の週帯は共通導出を使う。期間途中に選択された日でもseriesID＋元日のcontextをEditorへ渡す。日次の複数日期間や、未来回を過去へ移動して同一表示日になった回は異なる元日IDで両方残し、既存の段割り・3段＋N・100pt週高へ渡す。

### 11-3. 3範囲・明示変更項目だけの適用

フォームを開いた時点の実回を比較元として保持し、差分を`PrivateEventChange`へ作る。開始日・期間日数・予定名・色・メモ・frequency・曜日・untilと明示解除を区別する。途中日の表示値や、個別上書きの表示値を無条件に共通値へ書き戻さない。

| 操作 | 1文書候補への変更 |
|---|---|
| 今回だけ編集 | 元日をキーに既存changeへ明示項目をmerge。欠落項目は新共通値を継承。周期項目の変更は範囲不正として書き込まず入力保持 |
| 以降すべて編集 | 開いた元日をfromとする境界を追加／使用し、その日以降の共通区間へ明示項目だけを適用する。既存境界の日付と例外配列を保持する |
| すべて編集 | 最初の元日から全共通区間へ明示項目だけを適用する。個別change・削除印・未来境界・deletedFromを保持し、n回目への付替えをしない |
| 今回だけ削除 | 当該元日にdeleted=trueの例外を置く。他の元日を消さない |
| 以降すべて削除 | deletedFromを当該元日との早い方にする。個別履歴は保持し、その元日以降の回を実表示日に関係なく抑止する |
| すべて削除 | 元seriesの1文書を削除する。確認でシリーズ全体が対象と明示する |

共通開始日の明示変更だけ、開いた実回の開始日から新入力までの暦日差を共通anchor／対象区間shiftDaysへ適用する。allの共通anchorを実回の日付で置換しない。frequency／曜日の明示変更と、futureの明示開始日変更だけ必要な位相を再計算する。項目だけのfuture境界追加は従来の生成位相を引き継ぐ。個別値を優先している回では、共通変更後もその明示値を保持する。

必須例：日次元11/4削除→毎週日曜へall変更しても11/8等を削除しない。元11/4を12/10へ動かした例外は新周期に元日がなくても残す。元11/10の未来境界をall周期変更で移動しない。11/15実回→11/16のall日付変更はroot 11/1→11/2。元11/10回を11/1へfuture移動しても元11/1回と別ID。月31日周期外の元2/4個別回から色だけfuture変更しても次の生成は3/31であり3/4を作らない。

### 11-4. 1文書の保存・offline/LWW・owner

- 純粋操作で元文書から保存候補を完成・検証してから、既存privateCRUDでrootとprivateRecurrenceを1回のsetData／updateDataに含める。all削除は1回のdelete。新collection・子collection・ルール変更・全件移行・transaction・新しい競合分離保証は追加しない。既存の存在確認、createdAt保持／updatedAt更新、offline cache・書込みqueue・再同期・LWWを維持する。
- 原子的な1文書書込みと、読取り後に別端末が編集する競合の分離を区別する。LWWによる上書きが起こり得る従来契約を、transaction相当のmerge保証と説明しない。同期注入の「成功後メモリ反映」を実DB／ネットワークで測定済みと扱わない。
- フォームinitでopenedOwnerIDとseriesID／元日を保持する。保存・削除開始時に現在ownerと照合し、別series contextも拒否する。参照パスはopenedOwnerIDで固定する。getDocument／書込み／注入の各await後、次の送信・成功表示・メモリ変更前にownerを再照合し、新ownerへ対象を付け替えない。送信済み旧owner書込みの取消・未commitを保証せず、新ownerの配列へ混ぜないことと区別する。
- メモリfixtureは既存privateEventWrite注入を使い、保存候補を1回の注入成功とowner照合後に配列へ反映する。失敗時は配列・元文書・入力を保持する。DB接続／OS処理を有効にするためにmemory guardを外さない。
- Firestoreの文書容量上限等に到達した場合は明示失敗とし、周期・曜日・終了指定・入力・個別例外・未来履歴を保持する。古い履歴を削って再試行しない。Foundation JSONサイズだけでFirestore wireの容量境界を実証したとは扱わず、Firestore Encoder後の保持・サイズ・エラー経路を後続確認する。新しい任意の容量制限・課金サービスを導入しない。
- 戻した終了指定・memo・endDate・解除可能なprivateRecurrenceは欠落と明示解除を区別して保存し、読戻しで確認する。旧decodeは任意mapの欠落／nullを受理するが、mapが存在して不正な場合はlegacy単発へfallbackしない。既存listenerの`compactMap { try? ... }`によるdecode失敗を正常な単発互換として扱わず、検証失敗と文書不変を区別する。異常周期・重複境界・不正元日を無言で単発化／履歴切捨てする更新を拒否する。

### 11-5. 接点と検証境界

| 接点 | 必要な変更／維持 |
|---|---|
| PrivateEventと私用専用型／純粋導出 | optional map、rule／scope／change／occurrence、安定元日キー、厳密暦日、範囲展開。時間予定共有型を拡張しない |
| FirestoreService | source文書配列と描画回を分離し、Home／Calendar／週帯の範囲導出・1doc更新・owner固定・メモリ注入を接続する |
| 私用form VM／Sheet／Editor | 開いた実回との明示差分、3scope、元日context、指定終了日の意味、取消／失敗保持、編集中owner固定を実装する |
| Home／Calendar VM・CalendarEntry・PrivateEventCard／Row | source contextで編集し、投影idをCRUDへ渡さない。既存日送り／最新タブ保持／固定dock・計測を維持する |
| PrivateEventWeekLayout | 解決済み回を一意IDで投影し、期間・重複回・3段＋N・日付選択を維持する |

事前確認は`.codex/eval/results/private-recurrence-date-identity-feasibility-2026-11-10/report.md`・`result.json`・`Core.swift`・`Prototype.swift`。候補のcompile／run終了0、23ケース・73assertを確認した。前ordinal候補は不採用で、旧19ケース55assertや途中22ケースを新結果へ合算しない。製品入力／旧証拠は不変。実装への取り込み・iOS SDK型検査・Firebase encode／wire・DB認可・remote原子性・offline queue／LWW・UIを確認した結果ではない。

後続では、旧文書decode／新map roundtrip／明示null、4周期・曜日複数・月31日／年2/29skip・開始日包含until・期間跨ぎ、元日例外保持・孤立例外・重複表示・3範囲・dirty fields・clear、遠い表示範囲のbounded展開、保存／容量失敗と再試行・別series拒否・owner切替前／await中を製品sourceとtracked testで確認する。固定Firebase 11.9.0のFirestore Encoder／Decoderを隔離fixtureで実際に通し、旧文書・新map・明示nullの読戻しを確認する。memory早期returnやFoundation Codableだけではこのcodecの証拠としない。本番非接続・メモリ注入のfixtureで、フォーム→日別／月帯→期間途中編集→範囲選択／取消・入力保持・owner切替を確認する。DB通信やoffline再同期の実測がない範囲は未検証として残し、fixture PASSへ読み替えない。

safearea黒帯とCalendarマスからの縦scroll不具合は別debuggerのsource修正済み・fixture実機待ちであり、今回の繰返しの成立証拠には含めない。既存の通常アプリ受入回答「それ以外問題ない」や旧build／review／Securityも、新しい2不具合・新機能のPASSへ拡張しない。旧FR-26最終コミットは未実施。新たな仕様未解決・再承認待ちはない。

## 12. FR-27・FR-28 保存スケジュールと曜日条件（2026-12-06承認同期）

逆算元は要件FR-27／FR-28、基本設計第9節、承認済み操作プレビュー（第3節）および既存の時間・私用予定の実装。次工程は製品実装、隔離Firestore・通知・実機での確認。

### 12-0. 指定日・毎週の適用と操作結果（2026-12-09承認分）

要件FR-27・FR-28の追記、基本設計第10節、`ui-preview/saved-schedule-apply` と承認後のボタン指定に対応する。以下を12-1〜12-4の旧画面・適用方法より優先する。選択表示と動き、候補取得状態、上書き後のカテゴリ削除可否は承認済みプレビュー `d783c97` に同期する。プレビューの「確認条件」と取得状態の手動切替は製品対象外とする。画面の流れ（入口、写しの編集、初めの入れ方、確認の画面）は、17-3で置き換えた（2027-01-01）。

- ホーム・カレンダーの「保存・適用 ⌄」は表示日を固定し、設定は指定日と毎週を選択できる。保存時は対象日とその日に始まる行を表示する。`SavedScheduleApplyViewModel` は選択した保存元のコピーと適用先を持ち、編集結果を保存元へ書き戻さない。適用方法は毎回「両方を残す」で開く。
- `ApplySavedScheduleSheet` の候補表示は、`FirestoreService` の `savedSchedules` の取得結果を使う。未取得・取得中、取得失敗、取得成功を区別し、成功時に件数で一覧と0件表示を切り替える。初期配列、0件のキャッシュ、取得に失敗した結果からは0件を確定しない。再試行は同じ候補一覧で取得をやり直し、一覧を閉じた後に結果が届いても画面は開き直さない。
- 適用方法の選択表示は `SavedScheduleApplyViewModel.mode` と連動させ、選択中の1件にチェック・強調・アクセシビリティの選択状態を付ける。シート・新規行・適用後の新規予定・結果バナーの出現演出には端末の「視差効果を減らす」を適用し、オンでは動きを省いて同じ情報を表示する。
- `SavedScheduleApplyCommand` の `targetDay` は指定日の暦日、毎週なら省略する。新画面では `mode` に `keep / overlap / all` のいずれかを渡す。両フィールドとも省略した旧コマンドのみ旧方式で処理する。昨日以前と空の行は拒否する。今日の開始分より前の行は当日だけ除き、対象行がなければ既存予定も外さない。
- 指定日の追加行は `schedules/saved_{operationID}_{rowID}` の単発予定とする。毎週の新規行は `appliedScheduleRows` の従来のIDに `_{operationID}` を付け、同じUUID文字列を任意項目 `operationID` に格納する。新旧の行を同時に読み、完全一致の回は重ねて追加しない。
- 両コレクションの任意配列 `occurrenceExclusions` は省略時に空として扱う。各要素は開始日 `from`、終了日 `until`（当日を含まず、省略時は無期限）、曜日 `weekday`、祝日条件 `holidayScope`（`any / ordinary / holiday`）で外す範囲を表す。指定日は翌日を終了日とする。毎週では単発を残す。個別の時刻変更を反映した上で、実績・開始済み・前日からの持ち越し・私用を保護する。
- `FirestoreService.deleteCategory(id:)` は、上書き確定後の除外と個別変更を反映した予定の状態で参照先を確認する。上書きで唯一の回が外れた単発予定の元文書が残っている場合、その文書の `categoryId` だけでは使用中と判定しない。残る時間の予定（繰り返しを含む）、保存元の行、記録・履歴などが参照する場合は削除を止める。参照元の取得が未完了、失敗、不完全な場合も削除を止める。この判定をFR-11の旧判定に優先し、`CategoryManagementView` と `CategoryViewModel` の既存の削除経路を使う。
- **製品側の確定順保護**。削除時は利用者ごとの `scheduleWriteState/current.revision` をサーバーから取得し、予定・個別例外・保存元・適用行・記録の5種類をサーバーから再取得して参照を判定する。参照がなければ、トランザクションで更新番号の一致とカテゴリの存在を確認し、削除と番号の加算を一括確定する。先に参照が確定していれば使用中または更新番号の競合で削除を止め、先に削除が確定していれば参照追加側のカテゴリ存在確認で止める。対象経路と記録の例外は12-4に記載する。
- **承認済み①の同期方針**。圏外では記録操作と未同期の一時表示を維持する。同期時にサーバー上の現在の参照を検査し、別端末がカテゴリ変更・上書き・カテゴリ削除を先に確定していた場合は、古い予定をもとにした記録から削除済みカテゴリの使用実績が復活するのを防ぐ。一時表示とサーバーでの同期確定は別に扱う。追加ルール案とMac内試験の範囲は12-4に記載する。
- `occurrencePlan` は追加・除外の明細、当日の経過行、持ち越しの有無を返す。最終確定で再計算し、影響が変わった場合は再確認する。操作結果、変更行、リビジョンを一括確定し、通信失敗時には同じ利用者・操作ID・入力の確定結果を照会してから再試行する。成功時は元の画面で結果を知らせ、失敗時は入力と再試行手段を残す。
- 時間・私用・適用の各フォームでは「平日のみ」に切り替えたときに土日を外して理由を表示する。旧設定の閲覧だけでは書き換えない。検証では3方式の差、同じ分での開始、確認中の時刻変化、祝日、再試行と旧データの保持を確認する。
- 製品経路では、選択状態と視差効果を減らしたときの表示、候補取得中・失敗後の再試行・取得済み0件を確認する。カテゴリは、単発予定が上書きで外れた後に参照がなければ削除でき、他の参照が残る場合や取得が不完全な場合は削除できないことを確認する。

### 12-1. Firestoreと識別子

すべて `users/{uid}` 直下。既定では下表のフィールドを必須とし、任意項目は省略する。曜日は既存の `Weekday` のraw値、暦日は端末ローカルのグレゴリオ暦 `yyyy-MM-dd`、時刻は既存の `HH:mm`。

| パス | フィールドと制約 |
|---|---|
| `savedSchedules/{sourceID}` | `name: String`（前後空白を除いて非空）、`rows: [SavedScheduleRow]`（1件以上、行IDは一意、表示順を保持）。保存操作UUIDを文書IDにする。作成後の直しと削除は17-3（2027-01-01に「読み取り専用」から変更） |
| `appliedScheduleRows/{scheduleID}` | `sourceID: String`、`rowID: String`、`weekday: Weekday`、`versions: [AppliedScheduleVersion]`。文書ID兼計測用IDは `applied_<source UUID>_<row UUID>_<weekday>`。参照先も同一UID。開始日昇順で期間の重複を許さない |
| `savedScheduleOperations/{operationID}` | 適用の確定UUID。 `sourceID: String`、`requestDigest: String`、`effectiveDay: String`、`result: SavedScheduleApplyResult`。作成後は読み取り専用 |
| `scheduleWriteState/current` | `revision: Int64`（未作成は0、更新時に1増やす）。同一UIDの時間予定・時間予定例外の書込みを検知する |

`SavedScheduleRow` は `rowID: UUID文字列`、`title/startTime/endTime/categoryId: String`、`isProtectedTime: Bool`、`preNotifyMinutesList/followUpMinutesList: [Int]`。数値は正の整数。既存の通知の正規化を利用する。保存対象は指定日に開始する例外反映済みの時間の予定。履歴、前日からの続き、私用、元予定ID、誓いカードを保存行へ複製しない。保存元の行IDは新規保存時に採番し、適用画面で固定する。手入力した行も追加時にUUIDを振る。

`AppliedScheduleVersion` は `validFrom: String`（含む）、`validUntil: String?`（含まない、省略は上限なし）、`weekdayCondition: WeeklyDayCondition`、`content: SavedScheduleRow`（外側と同じ行ID）。取り除きは期間を閉じる。再追加では同じ `scheduleID` の新しい期間を開き、間の空白日は空白のまま残す。既存 `records`・`scheduleExceptions` の参照をコピー・削除・振り替えせず、`scheduleId + 元開始日` を使い続ける。期間外の例外は保存したまま発生させない。期間内の個別削除・上書きは引き続き優先する。

既存 `schedules` と `PrivateEventRule` は任意キー `weekdayCondition` を追加する。 `WeeklyDayCondition: String, Codable` の値は `includeHolidays` と `businessDaysOnly`。省略は `includeHolidays`、評価するのは毎週だけ。新規パスと任意キー追加のため旧文書の移行は不要。適用元が確認できない既存文書は手動予定として保護する。`appliedScheduleRows` の `sourceID` は単一フィールド索引で取得し、履歴配列・保存行・結果mapは索引除外候補とする。

手動切替で作成する `schedules` の繰り返し予定は `recurrenceStartDay: String?` に開始境界の暦日を持つ。値は `yyyy-MM-dd` で、その日を含む。既存文書では省略し、単発では `date` を使う。

### 12-2. 適用計画、競合と再試行

1. 確定時のUID、ローカル日付・タイムゾーン・時刻、操作ID、行ID、選択曜日、条件を固定する。各選択曜日で未終了の行を照合し、同一キーの差分だけを更新する。追加だけ、同じ曜日・条件・全保存項目が一致する有効な手動週次予定を一対一で突合し、該当分を重複省略する（承認モックの `planApplication`）。同じ手動予定には書き込まない。「平日のみ」で選択した土日は新規生成せず、以前の適用分があれば期間を閉じる。
2. 確定日より前に開始した回を保護する。同日の既存回も、例外適用後の開始時刻が確定時刻以前、またはその回に計測・実績がある場合は保護し、そのキーの新しい期間を翌日以降とする。対象のレコードは同じIDで残す。新規行は確定日から有効とし、過去時刻の通知は登録しない。非選択曜日、手動予定、別保存元、保存元は書込み対象外。
3. 新版クライアントは時間予定・例外の登録／更新／削除とリビジョン増分を同じ書込みに含める。通常操作の既存オフラインキューには原子的なバッチ＋incrementを使う。適用ではサーバーからリビジョンと候補を読み、トランザクション冒頭で既存操作結果を優先して照合し、続いてリビジョン、保存元、対象行・当日レコード（未作成を含む）を必要分読んでから書く。事前読取や確認表示の内容が古ければERR-35で入力を保持して再計画し、取り除き対象が変わった場合は再確認する。トランザクションで対象行・リビジョン・結果をまとめて確定し、SDKの再実行ブロック内でUUID採番・通知・UI更新をしない。
4. 同じ操作IDの再送は、正規化した同一入力（保存元、行IDと内容、曜日、条件、確定境界）のダイジェストが一致するとき、記録済み結果を返す。IDに異なる入力が来た場合は競合として扱う。失敗後に入力を変更して確定する場合は新しい操作IDを発行する。保存も同じIDの既存文書と内容が一致すれば成功として扱う。オフライン、容量、競合による適用失敗はコミットを分割せずERR-35。保存失敗はERR-34。UID切替後は旧UID分の成功・失敗・通知を現アカウントの状態へ反映しない。
5. 各件数は行×曜日を一度だけ数える。全行を外す場合は取り除き候補の予定名・時刻・曜日・件数を確認し、0件または取消では書き込まない。成功はコミット済みの結果を表示し、通知の更新に失敗した場合は適用を再実行せず通知だけ再構築する。

#### ホームの個別編集で手動予定へ切り替える（FR-27）

1. ホームから起動したSCR-04で編集元が `appliedScheduleRows` の場合、確定した `repeatType` または週次の曜日集合に差分があれば手動予定への切替を行う。曜日の並び順だけの違いは差分に含めない。選択した1行・適用元曜日だけを対象とし、繰り返しの変更は日付限定の `scheduleExceptions` に保存しない。FR-03・FR-28の入力検証を保存前に適用する。
2. 確定日を境界とし、元の行の当日回が開始済みか計測・実績ありなら、12-2の保護判定に従って境界を翌日にする。既存の有効期間は境界以降を閉じ、過去の期間・既存の例外・`records` は元IDと元開始日に残す。新規手動予定は編集内容と新しいUUIDを持つ `schedules/{manualScheduleID}` として作成し、保存元の識別子は持たせない。繰り返しでは任意の暦日キー `recurrenceStartDay` にこの境界を保存し、発生回の元開始日が境界以降の場合に表示・通知の対象とする。キー省略時は既存の `createdAt` 判定を使う。単発は選択した `date` にFR-04の既存ルールを適用する。
3. `FirestoreService` が同じUID内で、対象の適用行・対応する当日レコードと例外・手動予定ID・リビジョンを読んでから、元行の期間終了・手動予定の作成・リビジョン増分を同じトランザクションで確定する。取消や失敗ではどちらの行も変更せず、編集入力を保持する。手動予定IDは再試行にも引き継ぎ、同じ確定内容の作成済み文書を確認できた場合は成功済みとして扱う。別操作で適用元の内容が変わった場合は古い入力で上書きせず再読込する。
4. 確定後は元IDと手動予定IDの通知を発生回から再照合する。以後の再適用は新規手動IDを更新・取り除き候補から外し、新規適用行との重複省略には有効な手動週次予定として扱う。後日同じ適用キーが再追加された場合も、再開するのはそのキーの適用期間だけとする。

### 12-3. SwiftUI、Serviceと共通判定

下表のうち、保存シートと適用シートの画面の流れは17-3で置き換えた（2027-01-01）。保存・計画・適用の契約はそのまま使う。

| 境界 | 契約 |
|---|---|
| Home／Calendar日別 → 保存シート | `savedScheduleRows(on:calendar:)` で指定日をスナップショット化し、名前を先頭に表示。対象なしERR-32、名前ERR-31。保存・適用シートと結果に日付行を設けない |
| Settings → 適用シート | `savedSchedules` で選択前に名前・時刻・予定名を表示。選択後はコピーを編集。追加は07:00〜07:30、カテゴリ未選択、約束・通知なし。予定名・時刻・追加行のカテゴリはFR-03と同じ検証。曜日なしERR-33、「平日のみ」で月〜金なしERR-36。閉じたコピーは破棄し、再選択は保存元から開く |
| `FirestoreService` | `saveSavedSchedule(_:ownerID:) async throws`、`previewSavedScheduleApplication(_:ownerID:) async throws -> SavedScheduleApplyPlan`、`applySavedSchedule(_:confirming:ownerID:) async throws -> SavedScheduleApplyResult`。コマンドは入力と確定境界を持つ。計画はリビジョン・取り除き明細、結果は5件数・曜日・条件・対象の予定IDを持つ。リモート経路と隔離注入で計画関数を共有する |
| `JapaneseHolidayProvider` → 週次判定 | `status(on:)` は `holiday / ordinary / unavailable`。CSVの読込成功かつ1955-01-01〜2027-11-23のみ判定可能。「休日」もholiday。週次判定 `evaluateWeekly(startDay:weekdays:condition:holidays:)` は `included / excluded / unresolved` を返す。選択外、または平日条件の土日は直ちに除外。判定が要る月〜金でunavailableなら保留し、一覧にERR-37を表示。旧祝日表示の名称・配色は既存の経路を使う |
| 発生回 → 各消費先 | `FirestoreService.schedules(on:calendar:)` の解決結果をHome／Calendar／記録・ウィジェット・Live Activity・FR-06〜08へ渡す。時間予定は元開始日で有効期間・`recurrenceStartDay`・曜日条件を判定してから個別例外を適用し、実開始・終了で日別に投影する。翌日まで続く回と計測キーを保持する |
| 通知 | `NotificationService` は発生回と記録から既存の予約期間の希望集合を作り、対象IDの古い予約との差分を取消・再登録する。通知を発火する日ではなく回の開始日を判定し、前日への事前通知と翌日へのフォローアップも対象にする。適用確定、予定／例外の変更通知、前景復帰時に同じ照合を行う。終了済みの実績に対するフォローアップ抑止を継続する |
| 私用の週次 | `PrivateEventRule`、将来セグメントと全体編集の変更差分に任意の条件を追加する。元の暦日・元日IDの計算と上限は既存どおり。通常回と日付移動のない例外はシフト後の開始日で共通判定し、`今回だけ` の明示移動は移動先が土日・祝日でも表示する。削除例外を先に処理し、期間途中の日は再判定しない。私用は通知を作らない |

### 12-4. ルールと実装確認

- 新規4パスすべてで認証UIDとパスUIDを一致させる。保存元・操作結果はownerにread/createだけ、適用行はread/create/update、リビジョンは固定文書 `current` のread/create/updateを許可し、明示した許可に含まれない操作を拒否する。作成時は必須／許可キー、基本型、UUID・曜日・条件、適用行のID一致を確認し、更新時は `diff().affectedKeys()` で適用行の保存元・行・曜日を固定する。リビジョン初回は1、更新は+1。配列の全要素、時刻・期間の整合性はSwift側でも検証し、不正な読み取り値は予定の生成に使用しない。
- 隔離環境で旧Firestore文書の編集・再読込、固定SDKのcodec、新規ルールのowner／他UID／未認証、同時適用・応答喪失後の再試行、確認後の対象変更、時刻境界・例外・計測の保持を検証する。別保存元／手動／別曜日、祝日・振替休日・範囲外、私用の明示移動、通知の取消・日またぎ、ウィジェット・Live Activityを製品経路で確認する。
- 手動切替は、曜日変更、毎日・単発への変更、開始済み・計測済みの当日回、過去の例外と実績の保持、競合・取消・再試行、旧IDと新IDの通知、再適用と重複省略を検証する。`schedules` のルールとSwiftの型は任意の `recurrenceStartDay` に対応させ、既存文書の読取・編集も確認する。
- 旧版端末は適用行を投影せず、旧版の手動予定書込みはリビジョンに参加しない。旧版を同じアカウントで併用する場合、適用分の表示と重複省略の同時更新保護は新版側の範囲に限られる。

**製品側の実装（作業ツリーの `FirestoreService.swift`）**

- 通常の予定作成・更新やカテゴリを指定する個別例外の保存は、対象の書込み、カテゴリ文書の存在を要求する `updateData`、更新番号の加算を同じバッチで確定する。保存元の作成・適用などトランザクションを使う経路では、確定前に対象カテゴリを読み、同じ確定で更新番号を進める。カテゴリ削除は12-0の5種類の再照合を使う。
- 記録の開始・終了などは、端末が参照先を特定できる場合、記録の書込みと端末が把握したカテゴリの存在確認、更新番号の加算をオフライン対応のバッチで行う。既存記録の読取りが必要な場合、参照先を特定できない場合、またはバッチが文書不存在で失敗した場合はトランザクションで再判定する。その経路では実績が新たに生じるときに現在の元予定を読み、唯一の回が外れた単発なら元と有効な個別例外のカテゴリを確認する。元予定が存在しない場合や既に実績がある記録の更新では、この追加のカテゴリ検査を省く。

**承認済み①の追加ルール案（設計とMac内試験まで承認、本番未反映）**

- 現行の `firestore.rules` は `users/{uid}/records/{recordId}` を本人に許可している。追加案では本人による作成・更新の前後を比較し、書込み後の参照先に対する使用実績がこの記録で新たに生じるときに限り、追加検査を行う。`Record.hasRecordedActivity` と同様に、未着手以外の状態、開始・終了時刻、理由、空でない理由メモのいずれかがあれば実績ありと判定する。実績のない書込みと、同じ参照先の既存実績を維持する更新は従来どおり扱う。
- サーバーは書込み後の `scheduleId` から本人の現在の `schedules` 文書を確認する。元予定があり、単発かつ `occurrenceExclusions` が空でなければ、元予定の `categoryId` と、元予定の暦日で特定する `scheduleExceptions/{scheduleId}_{元の暦日}` の有効なカテゴリ上書きの両方について、同じ書込み・バッチの確定後の状態（`getAfter` 等）でカテゴリ文書の存在を要求する。個別例外なし、削除扱い、カテゴリ上書きなしの場合は元カテゴリだけを確認する。必要なカテゴリが削除済みなら記録の確定を拒否する。元予定なし、繰り返し、除外なしの単発は従来の記録経路を維持する。
- 読取り・削除の許可条件と12-0の使用中判定を維持する。既存データの移行は行わず、スキーマと除外配列の形式を維持する。同期時のルール評価で文書読取りが増える可能性があり、削除時のサーバー再照合とあわせて通信・読取の増加要因になる。
- Mac内の隔離試験では、同一利用者の独立したクライアントで参照追加と削除の両順序を確認する。記録は圏外で一時表示されることと、復帰後に確定するかを分けて判定する。端末の把握する旧カテゴリは残し、別クライアントが変更後のカテゴリを上書き後に削除した場合の拒否を確認する。元カテゴリと個別例外カテゴリの欠落は別々に試し、両方が存在する場合、追加検査の対象外となる既存記録・元予定なし、他UIDの拒否、ルールの文書アクセス上限内での動作も確認する。

公式仕様確認（2026-12-06）。Firestoreトランザクションの再試行・オンライン要件・読取先行、ルールのキー／型制約、Firestoreのサイズ制限、暦日計算と通知の取消を参照した。[Firebase iOS SDK 11.9.0のヘッダ](https://raw.githubusercontent.com/firebase/firebase-ios-sdk/11.9.0/Firestore/Source/Public/FirebaseFirestore/FIRFirestore.h)・[トランザクション](https://firebase.google.com/docs/firestore/manage-data/transactions)・[ルール](https://firebase.google.com/docs/firestore/security/rules-fields)・[上限](https://firebase.google.com/docs/firestore/quotas)・[Foundation Calendar](https://developer.apple.com/documentation/foundation/calendar)・[UserNotifications](https://developer.apple.com/documentation/usernotifications/unusernotificationcenter/removependingnotificationrequests(withidentifiers:))・[内閣府の祝日CSV](https://www8.cao.go.jp/chosei/shukujitsu/gaiyou.html)。

---

## 13. 2026-12-26 バグ修正の実装契約（2026-12-26承認）

要件定義書「2026-12-26 バグ修正に伴う仕様変更」を実装する。本章は、2-2・2-4・2-5・2-10・3-2・6章・7-4・11-3・12章の該当箇所より優先する。
`firestore.rules`・App Groupの既存キー・外部依存の版は変更しない。

### 13-1. 予定の過去の内容（FR-04）

`Schedule`へ任意キーを2つ足す。欠落は空として扱い、既存文書の移行はしない。

| キー | 型 | 意味 |
|---|---|---|
| `pastVersions` | 配列／省略 | 変更前の内容。`until`（この日を含まない）、`startTime`、`endTime`、`repeatType`、`repeatDays`、`date`、`weekdayCondition`、`categoryId`、`isProtectedTime`、`recurrenceStartDay`を持つ。`until`の昇順 |
| `endedFrom` | `yyyy-MM-dd`／省略 | 「今後すべて」で削除した境界。この日以降の回はない |

- 発生回の判定は`ScheduleOccurrenceInputs.occurrences(on:)`だけで行う。対象日より後の最初の`until`を持つ版を使い、なければ文書の現在の内容を使う。版を選んだ後に、既存の曜日条件・除外・個別例外を適用する。IDは変えないので、記録・例外・通知・ウィジェットのキーは保たれる。
- 境界は確定日。確定日の回が開始済み、または計測・実績ありなら翌日とする。現在の内容の開始日は直前の`until`以降とし、単発から繰り返しへ変えた場合は`recurrenceStartDay`に境界と元の`date`の遅い方を入れる。
- 境界が最初の回より前なら、`pastVersions`を足さずに直接更新する。同じ境界で再度変更した場合も版を足さない。
- 版を分けるのは、時刻・周期・曜日・曜日条件・単発の日付・カテゴリ・約束の時間のどれかが変わったとき。
- 書込みは既存のバッチ（予定・カテゴリの存在確認・リビジョン加算）のまま。圏外でも動く。
- カテゴリの参照確認（端末・サーバーの両方）は、各版の`categoryId`を履歴として数える。
- 保存スケジュールの計画（`occurrencePlan`・重複の省略・境界の列挙）は、版の境界と`endedFrom`を含める。
- 適用のトランザクションは、更新番号・保存元と、書き換える文書・新しく作る文書だけを読む。予定・例外・記録の書込みはすべて同じ更新番号を進めるため、番号が同じなら読込み時の内容も同じとみなす（12-2の手順3を置き換える）。

事前確認（2026-12-26）：同じ構造の最小コードで、30日分の過去の時刻の保持、2回の変更、単発から毎日への変更、削除、旧データとの相互の読取りの8項目に合格。1000回の変更で約74KB。`schedules`のルールはキーの追加を制限していないことをコードで確認した。エミュレータでの書込みは実装時に確かめる。

### 13-2. フォームの保存（FR-04・FR-27）

- `.all`は、文書の現在の内容を土台にし、開いた時点の値から変わった項目だけを載せる。同じ日の例外からは、今回変えた項目を外す。単発へ変える場合は、その日の例外を同じバッチで消す。
- `overrideFields`へ`repeatType`・`repeatDays`を書かない。既存の例外にある値は読むときに無視する。
- 周期か曜日集合が変わったら`allowsSingleOccurrenceEdit`を`false`にする。
- 予定名の前後の空白は保存時に除く。保存スケジュールとの比較でも除く。
- カレンダーの編集経路にも`allowsAppliedPersonalization: true`を渡す。
- `occurrenceExclusions`は、利用者が選び直した曜日の分だけ境界以降を取り除く。ほかの除外は保つ。

### 13-3. 圏外の書込み（FR-19 #3・FR-09・FR-11・FR-15）

- バッチと単一文書の書込みは、端末に保存した時点で呼出し元へ成功を返す。圏外と分かっているときは応答を待たず、それ以外は最大3秒だけ待つ。「既に削除されています」（ERR-11等）を画面で伝えるため（2026-12-26のプラン承認で追記）。後から届いた拒否は匿名ログとバナーへ渡す。トランザクションの経路は従来どおり待つ。
- ウィジェットの記録の同期は、サーバーの確定を受け取るまで保留を残す。
- 記録の時刻は、押した時刻の`Timestamp`を書く。`serverTimestamp()`は`createdAt`・`updatedAt`だけに使う。
- アプリ内のストップ・キャンセルは、書込みより先に`WidgetRecordStore`の保留を更新する。同期では、`actualEndAt`のない保留を、完了済みの記録へ上書きしない。
- `setExcuse`は、端末の情報だけでバッチを書く。別の端末の完了を上書きしないよう`status`は書かず、`Record`の読取り側で欠落を未着手とみなす。参照先を端末で特定できないときだけトランザクションを使う。
- `schedules`の購読は、未確定のサーバー時刻を推定値で読む。
- `BackgroundTaskRunner`は、猶予が切れる前に`endBackgroundTask`を必ず呼ぶ。

### 13-4. 起動・復帰・日付変更の順序

1. 購読を始め、予定・適用行・例外・記録の最初の結果（端末の控えを含む）を待つ。
2. ウィジェットの保留を反映する。
3. 遅れ計算方法の昇格、未達成の理由の抽出、利用上限の確定、Live Activityの照合、通知とウィジェットの更新を、この順に1回ずつ行う。

- 復帰時と日付変更時も2から行う。同時に来た要求は1つにまとめ、利用者が替わったら捨てる。
- 端末の控えだけがそろった段階では、通知は追加だけを行い、利用上限はサーバーの結果か10秒の経過を待って確定する。
- `HomeViewModel`・`CalendarViewModel`は、直前まで今日を表示していたときだけ新しい今日へ移る。`GardenViewModel`は再集計する。
- 連続日数は、最も古い予定の開始日で走査を止める。

### 13-5. 利用上限（FR-22）

- App Groupへ、枠ごとに「登録済みの対象としきい値」と「上限に達した日付としきい値」を、新しいキーで持つ。既存の`ScreenTimeSettings`は変えない。
- 登録内容が前回と同じなら`startMonitoring`を呼ばない。
- 拡張の`intervalDidStart`は、上限に達した日付が今日ならロックを外さない。
- 当日ロック済みの枠の上限が変わったら、新しい上限−達したときのしきい値を残りとする。残りが0以下ならロックを保ち、正なら解除して残りで登録する。
- 許容時間が0分の枠は、しきい値の通知を待たず、登録時と日付の開始時に直接ロックする。
- 登録し直さない枠でも、今日まだ上限に達していなければロックを外す。0時の開始の通知が届かなかった日に、前日のロックを残さないため。
- 対象を変えた枠が今日すでに上限へ達していた場合も、使った分を差し引く。残りがなければ新しい対象をロックする。
- 監視・ロック・残り時間は、アプリ・カテゴリ・ウェブサイトの3つを同じ選択から作る。
- 登録は`try`で行い、全枠が成功したときだけ登録済みの日付を書く。権限が確定したら、その場で登録し直す。
- 上限の知らせは、上限ちょうどに加えて、その1・2・3・5・10・15・20・30・45・60・90・120分後も登録する。OSが1件を届け損ねても、使い続けている間に次の知らせでロックできるようにするため（2026-12-26の本人の報告「たまに制限時間を過ぎても使える」への対策。届け損ねが原因かは実機では未確認）。どの知らせも同じ処理で、何度届いても結果は変わらない。
- 監視を登録できない枠は、残り時間の代わりに「まだロックされません。監視を登録できていません」を出す。
- 使用時間は秒で合計してから分へ直す。アプリの枠とカテゴリの枠の両方へ加える。

### 13-6. 私用の繰返し（FR-26）

- 毎週で`change.weekdays`がなく`change.start`があるときは、日付差だけ曜日集合を回す。元日・`shiftDays`・例外の規則は11章のまま。
- 毎月・毎年で、例外・`future`・`deletedFrom`のどれかがある系列の共通日付の変更は、保存前に専用エラーで止める。
- 「以降すべて」の回数の検査は、編集した区間を対象にする。
- 新規作成で曜日を触っていない間は、開始日の曜日へ追随する。

### 13-7. ウィジェット・Live Activity・ログイン

- アプリはウィジェットへ7日分の予定を渡す。タイムラインには、7日分の0時と、今日の予定が終わる時刻のエントリを足す。`markStop`は終了済みの保留を変えない。拡張からの`upsertStart`は同じ回の保留を置き換えない。
- 予定が消えた、または開始前に戻ったLive Activityは終了する。予定時刻が変わったら表示も更新する。
- 計測中の停止・取消は、「約束の時間」がオフでも許す。
- ログインの10秒は、Appleの認証が終わってから数える。`users/{uid}`と初期カテゴリは1つのバッチで作り、既存の利用者は、サーバーでカテゴリと予定の両方が0件と確認できた場合に限り補う。

### 13-8. 検証

- 各不具合は、修正前に失敗する自動テストを先に書く。OSの監視・通知・Live Activityは、注入した代役で順序と引数を検査する。
- まとまりごとに対象のテストを実行し、最後に全件を実行する。ルールは既存の隔離エミュレータ試験で`pastVersions`・`endedFrom`の書込みを確かめる。
- 画面が変わる4か所（要件定義書の3か所と、後から断られた保存の知らせ）は、`ui-preview/bugfix-notices`のプレビューを2026-12-26に本人が承認した。
- 実機でだけ確かめられる項目は、残っている実機確認と一緒に扱う：ロックの維持、許容0分のロック、圏外で記録した後の動作、Live Activityのボタンの実行場所。

## 14. 2026-12-26 UIUXの改善の実装契約（2026-12-26承認）

要件定義書「2026-12-26 UIUXの改善に伴う仕様変更」を実装する。4章までの画面の記述と13章に重なる箇所は、本章を優先する。
`firestore.rules`・Firestoreの保存形式・外部依存の版は変更しない。

### 14-1. 記録

- 残り時間は`ScheduleOccurrence.interval.end`と現在時刻から計算する純粋な型（`RemainingTime`）に置く。1分未満の残りは「まもなく終了」、超過は、記録後の遅れのバッジ（`Record.delayMinutes`）と同じ四捨五入とし、30秒未満の超過は出さない。経過時間と同じ更新で動かす。
- 取消の確認は、確認中に記録が変わったら（終了・別の端末）閉じて何もしない。取消の処理は13-3の順序のまま。
- 長さの保持は`ScheduleFormViewModel`で行う。編集では、開始の変化と同じ分だけ終了を動かす。差は時刻の分だけで計算し、日をまたぐ予定も同じ長さを保つ。
- ウィジェットは、終了していない最初の回から並べる。計測中の回が1件でも枠から外れる場合は、計測中の回をすべて先頭に置き、残りを開始順に並べる。前の日から計測中の回も渡す。

### 14-2. 通知のボタン（FR-06〜FR-08）

- `UNNotificationCategory`を2つ登録する（開始・ストップ）。操作には`.foreground`を付けない。
- 押したときは、所有者の照合の後に`WidgetRecordActions`の開始・終了を呼ぶ。保存先はウィジェットと同じApp Groupの保留で、サーバーへは次の起動・復帰で送る（13-4の手順2）。通知の処理の完了は、保存とLive Activityの更新が終わってから返す。
- 予定日・予定のIDは、通知の`userInfo`へ入れる。既に予約済みで`userInfo`がない通知は、ボタンを付けないまま従来の動きにする。内容か種別が変わった予約は登録し直す。
- 「開始」は、未開始の回だけに効く。開始・終了したら、その回の届いたままの通知を消す。0時をまたぐ事前の通知のため、開始の1時間前からは翌日の回も始められる。
- 終了後の通知の「ストップ」は、開始の記録がある回にだけ付ける。記録が変わるたびに通知を更新する既存の経路で付け外しする。

### 14-3. いま／次の約束

- 対象は、今日の「約束の時間」のうち、完了しておらず終了前の回。開始していない回があれば、開始時刻が最も早いものを出す。開始前なら「次の約束」、開始時刻を過ぎていれば「いま」とし、「開始」を付ける。
- 開始していない回がなく、計測中の回だけが残るときは、開始予定が最も遅い回を「いま」とし、「開始」は付けない。
- 計算は純粋な型（`NextPromise`）に置き、毎分更新する。開始は、時間軸の「開始」と同じ経路を通す。

### 14-4. できなかった理由

- 「その他」以外は、`selectReason`から続けて`recordCurrent`を呼ぶ。保存中の連打は既存の`isSaving`で防ぐ。
- 直前の1件は、対象と理由を1件だけ持つ。選び直しは、その対象を先頭へ戻して同じ保存を行う。画面を閉じる・利用者が替わると捨てる。
- 最後の1件の後は、成功のバナーに「選び直す」を付ける。

### 14-5. 減点とロックを外した日

- 未実施1回の減点は`max(枠のmissedPenaltyMinutes, 前日に完了した回の遅れの最大)`。計算は純粋な型（`DelayPenalty`）に置き、上限と内訳の両方がこれを使う。
- 端末の`UserDefaults`へ、許可されたことがあるか、外した日の一覧（日付の文字列。新しい順に60件まで）、許可を戻した日を持つ。`ScreenTimeSettings`の形式は変えない。
- 外したとみなすのは、許可されたことがあり、復帰時の状態が`.denied`のときだけ。`.notDetermined`は、許可済みでも返るAppleの不具合があるため数えない。
- 許可を戻した日の翌日に限り、「遅れた分を引く」枠の減点に`missedPenaltyMinutes`を1回分足す。戻した日の上限は変えない。外したまま日をまたいでも、戻したときに1回分とする。
- 許可を戻したときは、監視が残っていても、使い切った枠のロックを掛け直す。登録に失敗しても、今日使った分の記録は残す。
- 「いまのロック」は、残り分数を出さない（Appleの制限で本体から読めない。2026-12-26に本人が「上限で書く」を選択）。監視を登録できていない枠と、外れている予約は「まだロックされません」とする。
- 戻した翌日にアプリを開かなかった場合、減点は繰り越さない（前日の遅れと同じ扱い）。

### 14-6. 見た目

- 主ボタンの地は専用の色（明暗とも`#2E7D52`→`#1B5137`）を使い、`appLeaf`の暗い表示の値は変えない。
- 警告・誤りの文字は`appDuskText`にそろえる。
- 祝日名は、5文字以上のものを短い名前の表で置き換える（例：建国記念の日→建国記念）。読み上げは正式な名前のまま。
- 月の表示の簡略化は、`dynamicTypeSize`が`.xxLarge`以上のときに行う。

### 14-7. 検証

- 14-1・14-3・14-5の計算は、先に失敗するテストを書き、`Tools/check/mac-xctest.sh`の組へ足す。
- 通知は、注入した代役で種別・題・本文・`userInfo`と、押したときの保存を検査する。
- 実機でだけ確かめられる項目：通知のボタンをアプリの終了中に押した記録、ウィジェットの並び、読み上げ、許可を外して戻したときの表示と翌日の上限。

## 15. 2026-12-30 約束を時間どおりに始めるための実装契約（2026-12-30承認）

要件定義書「2026-12-30 約束を時間どおりに始めるための仕様変更」を実装する。14章までと重なる箇所は、本章を優先する。
`firestore.rules`・Firebaseの版・対応OSは変更しない。

### 15-1. 保存する形

すべて省略できる項目として足し、今ある文書をそのまま読めるようにする。

| 場所 | 足す項目 | 内容 |
|---|---|---|
| `schedules` | `support` | `nag`（間隔・回数）、`code`（名前・種類・値）、`lock`（終わりの時刻。省略は約束の終了まで） |
| `schedules.pastVersions[]` | `support`、`preNotifyMinutesList`、`followUpMinutesList` | 弱めた変更の、明日より前の内容。省略した古い文書は、これまでどおり現在の内容を使う |
| `records` | `startMethod` | `code`または`withoutCode`。バーコードを使わない開始では省く |
| `categories` | `icon` | 12の絵の名前。省略は頭文字 |

- `support`がない約束は、催促だけが5分おき・6回で入っているものとして扱う。「設定」の「初期値」は、新しく作る予定だけに使う。
- 今の`firestore.rules`は、この4か所に項目を足すことを妨げない。`savedSchedules`と`appliedScheduleRows`の行は、項目の追加を拒む（2027-01-02に`support`を足すことにした。この項のこの先は、18-2で置き換える）。このため「いつもの日」から入れた約束で補助を変えたときは、既存の`switchAppliedScheduleToManual`で普通の予定に切り替えてから保存する。切り替わるときも、ほかのくり返しの予定と同じく「どの回を変えますか？」を出す（選べるのは「今後すべて」だけ）。2027-01-01まで、この道だけ何も聞かずに保存していた。
- 「この回だけ」の変更（`overrideFields`）には、補助を含めない。
- 休みにするアプリ（`FamilyActivitySelection`）は、App Groupに予定のIDごとに持つ（`PromiseLockSettings`）。前の内容は「いつまでの回に使うか」の日付を付けて残し（`DatedValue`）、回が始まった日で選ぶ。日付が変わったときに入れ替える形だと、0時をまたいで続く休みが途中で緩むため。
- 登録した物の一覧は端末の`UserDefaults`に置く。入れ直した後は、予定が持つ`code`から作り直す。

### 15-2. 明日からの変更

- 判断は純粋な型（`PromiseChange`）に置く。ウィジェットと共有する`Models/`に置く。元の内容・変更後の内容・今日の回の有無・作成日を渡すと、「今日から効く内容」と「明日から効く内容」を返す。画面と`FirestoreService`の両方がこれを使う。
- 弱める変更があれば、境界を`max(changeBoundary, 明日)`とし、今日から効く内容を`pastVersions`に残す。足す変更だけなら、今の内容を直接変える。明日からの変更が既に決まっているときは、`pastVersions`の最後（`until`が明日）にも足す分を入れる。
- 「元に戻す」で今日と同じ内容になったら、`until`が明日の`pastVersions`を消す。
- 削除は、境界を同じように遅らせて`endingFuture`を使う。
- 今日の回が約束でない場合、作成日が今日の場合、今日の回がない場合は、13-1の境界のまま変えない。
- 「いつもの日」の適用は、今日に約束の回がある行の`boundaries`を明日にする。指定日が今日で、約束が外れる適用は`ERR-43`で断る。
- 0時をまたぐ約束は、回の開始日で判断する。0時を過ぎてからの変更で、前の日に始まった回は変わらない。今日に回がない予定でも、`runningPromise`で続いている回を調べ、弱める変更なら変更前の補助と通知を`pastVersions`に残す。約束の版を足すときは、弱める変更でなくても補助と通知を入れる（同じ日の後の変更で弱められるため）。1回だけの約束は、終わるまで変更も削除もできない。
- 終わる日が決まっている予定（明日から普通の予定に切り替えた「いつもの日」の行、「今後すべて」で消した約束）の今日までの回からは、「今後すべて」の変更と削除を受け付けない（終わりが明日以降なら`ERR-44`、今日以前なら`ERR-11`）。受け付けると、明日からの予定と二重になるか、消した予定が戻る。「この回だけ」の変更はできる。
- 「いつもの日」の行を普通の予定に切り替えるときは、行が始まった日を`createdAt`に引き継ぐ。引き継がないと「今日作った約束」とみなされ、今日のうちに弱められる。
- 名前・カテゴリ・メモだけの変更は、明日からの変更が既に決まっていても、今日から効くものとして扱う。

### 15-3. 催促

- `NotificationService.requests`に、識別子`{scheduleId}_{dateKey}_nag{n}`の通知を足す。時刻は開始＋間隔×nで、終了時刻より前のものだけにする。対象は今日と明日（前日から続く回を含む）。
- 64件の枠は、①今日と明日の開始・開始前・終了後の通知、②今日と明日の催促、③3日目以降の通知の順に、それぞれ早いものから使う（2026-12-30に本人が選択）。予定が多いと、何日もアプリを開かないときに、先の日の開始の通知が届かなくなる。
- 開始を記録する経路はすべて、その回の`_nag`の予約と、届いた通知を、サーバーの応答を待たずに消す。アプリを開かない経路では`WidgetRecordActions`が行う。
- 開始していない回の催促には「開始」のボタンを付ける。バーコードの約束では`.foreground`を付けた別の種別にし、アプリを開いて読み取りの画面を出す。

### 15-4. バーコード

- `AVCaptureMetadataOutput`で読む。種類はEAN-8・EAN-13・UPC-E・Code 39・Code 93・Code 128・ITF-14・QR。写真は保存せず、送らない。
- `NSCameraUsageDescription`を`project.yml`に足す。文は「約束を始めるとき、登録した物のバーコードを読むために使います」。
- 照合と60秒の計算は純粋な型（`StartCheck`）に置く。画面を閉じるか、アプリを離れたら、60秒は数え直す。待っている間は、3分まで画面を自動で消さない（消えると数え直しになるため）。
- 開始の時刻は、読めた時刻か、待った後にボタンを押した時刻とする。
- `WidgetScheduleEntry`とLive Activityの`ContentState`に、読み取りが要るか（`needsCode`）を足す。要る回は、記録するボタンの代わりに、アプリを開くリンクを出す。読んだ値と物の名前は渡さない。
- 照合は種類と値の両方で行う。始めるときは、写っているコードのうち1つでも合えばよい。登録するときは、2つ以上写っていたら決めずに、1つだけ写すよう頼む。`PromiseSupport.code`が同じ物で名前だけ違う変更は、弱める変更とみなさない。
- 開始の入口は`HomeViewModel.startRecord(for:)`にまとめ、読む物を決めた約束では`presentScan`を先に呼ぶ。計り直しも同じ。読み取りの画面は`StartScanPresenter`が一番手前にUIKitで出す（重なる予定の一覧や入力の画面が開いていると、SwiftUIでは2つ目を出せないため）。閉じ終わってから記録する。出し方は`.overFullScreen`（`.fullScreen`は下の画面を外し、閉じたときに起動の処理がもう一度動くため）。閉じるのは出した側から、画面の動きが終わってから行う。別の約束の頼みが来たら、今の画面を閉じて出し直す。できなかった理由の画面（FR-15）は、読み取りの画面が手前にある間、開きも閉じもしない（`ExcuseViewModel.isCovered`）。ほかの確認が出ていて出せないときは、2分まで待つ。
- 古い表示や通知の「開始」で読まずに記録しないよう、`WidgetScheduleEntry.canStart`でも断る。
- アプリの外からの頼みは`StartRequest`で表す。通知のボタンは`schedule.scan`の種別、ウィジェットとロック画面は`timemanager://start`のリンクを使い、`RootView.onOpenURL`で受ける。URLの種類（`CFBundleURLTypes`）は登録しない。ほかのアプリから開けないようにするためでもある。登録なしで渡ることは実機で確かめる。
- 頼みは予定が読めるまで`NotificationService.pendingStart`に持ち、2分で捨てる。もう始めた回、なくなった回、終わった日の回（`WidgetScheduleEntry.canStart`と同じ判定）では、ホームを開くだけにする。読み取りの画面を開いたまま日が変わり、回が終わったときも記録しない（ERR-45）。
- `records.startMethod`は、開始で書き、取消と、読む物を決めていない開始で消す。端末の保留（`WidgetPendingRecord`）にも持ち、送り直しても消えない。知らない値は`nil`として読む。
- 登録した物の一覧は`BarcodeStore`が利用者ごとに持つ。使っている物も消せる（2027-01-01に変更。前は消せなかった）。いつもの日と、いつもの日から入れた予定も調べて外す（18-5）。消すときは、明日から先に回がある約束から`FirestoreService.stopReading`でバーコードを外し、全部外せたら一覧から消す。外すのは弱める変更なので、`updateSchedule`が今日の回を変更前のまま残す（15-2）。途中で失敗したら物を一覧に残し、もう一度押せば残りだけを進める。今日で終わる約束は数えず、今日読む物は約束が持つ内容を使う。名前は20文字まで。予定が前の名前を持っていても、一覧で付け直した名前を画面に出す。
- `PromiseCode`は、文字列にしたときに値を出さない（NF-04）。QRコードには個人の情報が入ることがあるため。
- 振り返りの「くわしく見る」に、期間中に読まずに始めた回数を、予定ごとに多い順で3件まで出す。

### 15-5. アプリ休みとの連動

- 約束の回（今日〜60日先）を、`FirestoreService.schedules(on:)`から取り出す。前の日に始まって続いている休みは、予定から計算し直さず、登録したときの内容のまま終わりまで残す。計算し直すと、0時を過ぎてからの変更・削除で外れ、夜中に足した休みが前の日の分としてその場で掛かる。予定・開始・終わりの時刻が同じ回をまとめ、1つの監視にする（いつもの日から毎週入れた約束は、曜日もまとめる。18-3）。祝日、1回だけの変更、今日と明日で違う時刻は、これで分かれる。まとめる計算は純粋な型（`PromiseLockPlan`）に置く。
- 監視は、時間帯ロック（FR-25）と同じ毎日のくり返しで登録し、対象日の一覧をApp Groupに置く。監視の拡張は、始まった日が一覧にあるときだけロックする。
- 監視の合計が20件を超えるときは、最初の回が近いものから登録する。使える時間と時間帯ロックは、登録済みの監視と、設定にある枠の多いほうで数える（今日は動かない曜日の枠も、明日には場所が要るため）。掛かっている休みは、上限を超えても終わりまで残す。残りは、次にアプリを開いたときに登録する。
- 登録の見直しは、起動・復帰、予定の変更、日付の変更で行う。内容が同じ監視は登録し直さない。
- 約束の枠は、アプリ休みの画面からは変えられない。押すと、予定の設定を開く。
- 「決めた時刻まで」は、開始の後に最初に来るその時刻とする。休みが15分より短い設定は`ERR-46`で断る（iOSに登録できないため）。「この回だけ」の変更では15分より短くでき、その回は休みにしない（範囲を選ぶ画面で知らせる）。予定の設定には、休みの長さを出す。始まると外せず、開始を終わりの直後へ動かすと丸1日近くになるため。
- 足す・延ばす変更は今日から、切る・短くする変更は明日から効かせる。長さは今日の回の時刻で比べる。アプリは、今日の約束の休みでは、今日の内容と新しい内容を合わせたものを今日の分にする。
- 登録は`PromiseLockService`、iOSとのつなぎは`DevicePromiseLockSystem`に置く。拡張は登録した直後に呼ばれることがあるので、App Groupへの書込みを`startMonitoring`より先に行う。外すときも、一覧から消してから、ロックを外す・監視を止める・もう一度外す、の順にする。時間帯が変わったときの登録し直しに失敗したら、前の監視を止めて次にやり直す。登録できなかったものはロックしない（終わりに外す処理が呼ばれないため）。
- 予定が読めるまでと、端末の控えが空でサーバーの結果を待っている間は、何も変えない。
- サインアウトでは、始まっている休みを終わりの時刻まで残し、これからの分を消す。別の利用者でサインインしても同じ。
- アプリを選んでいない端末では登録せず、選び直すよう画面に出す。選び直しを求めるために、ほかの変更の保存は止めない。`ERR-40`は、休みを新しく足したときか、アプリを選び直したときにだけ出す。
- 使える時間・時間帯ロック・約束の休みは、名前の違うロックとして別々に掛かる。どれか1つでも掛かっていれば使えない。
- 防げない点：スクリーンタイムの許可を外す、iPhoneの時計か時間帯を変える。時間帯ロック（FR-25）と同じ。

### 15-6. ホーム

- 7つの絵は、`ui-preview/promise-2026-12/scenes.js`と同じ形・色・座標で書き直す。形の計算はSwiftUIに触れない型に置き、`Canvas`は描くことだけを受け持つ。
- 形は`Scenes/`（`PicturePainter`と7つの絵）、描くのは`PictureCanvas`、止める条件と操作は`HomeSceneView`、予定と記録から絵に渡す値を作る計算は`HomePictureState`に置く。見本と同じ図形になることは、`Tools/check/scene-check.sh`で、絵ごとに400の条件を機械で比べる。
- 描き直しは1秒に30回まで。画面の外、ほかのタブ、下から出た画面に隠れている間、「視差効果を減らす」、低電力モードでは止める。
- 止め方は2つに分ける。隠れている間は、その瞬間の姿のまま待ち、戻ったら雲や煙を続きから動かす（約束の時刻は今に合わせる）。スクリーンタイムの案内の下だけは止まらない。「視差効果を減らす」と低電力モードでは、止まった姿の絵を1分ごとに描き直し、押したときの反応は出さない（季節の動物を見つける操作だけは残す）。
- `NativeTabContainer`は、自分で作る`UIHostingController`に`scenePhase`を渡す。渡さないと、手前にいることがホームに届かず、絵が動かないことがある（2026-12-31のレビュー。届かない場合があることは実機で未確認）。
- 約束の様子は4つ：まだ、待っている（時刻を過ぎて始めていない）、計測中、終わった。始めた時刻と終えた時刻は分に切り捨てる。時刻を持たない古い記録は、予定どおりとみなす。日をまたぐ約束は、始まった日の絵に出す。
- 塔の階と気球の旅の日数は、開いている日より前に約束を全部やった日の合計に、その日の分の1を足す。遅れてもやれば数える。約束がない日は数えない。できない日があっても減らない。
- 前の日の絵は、その日の記録で描いた夜。始めなかった約束があれば、待たせたままの姿にする。先の日は、まだ何もしていない朝にする（6:40か、最初の約束の1分前の早い方。早い約束があれば、夜明け前や夜の空になる）。
- 見本を描いた後に本人が決めた3つ（2026-12-31）は、`scenes.js`とアプリの両方を同じに直した：前の日は待たせた分数の札を出さない、休む絵とお祝いは全部終えたときだけ（飛ばした約束があれば、最後の約束を終えても待ったまま。後で終えたら、そのとき）、夜空は4:45まで続けて6:00に朝焼けにする（猫は、待たせている約束があれば早朝でも起きる）。
- 始めた直後は、絵の中だけ時間を最大14分進めて動きを見せる。次の約束の時刻は越えない。ほかに待たせている約束があるときは進めない（待たせた分数まで増えるため）。猫の部屋の時計は、本物の時刻のままにする。
- 猫のまねは、カテゴリの絵で決める：走る人は運動、本は読書、かばんは勉強、月は歯みがき。ほかは座って待つ。
- 日付は、絵の上の中央に白い札で置く。読み上げでは「今日」「明日」「昨日」を添え、絵の名前と約束の様子も伝える。季節の絵では、読み上げの操作で「隠れている動物を探す」「動物を隠す」を選べる。
- 設定の「ホームの絵」は、この端末にだけ残す（`UserDefaults`の`homePicture`。-1が日替わり）。
- 時間の予定の帯は、終わりの時刻を過ぎたら色の枠線だけにする。早く終えた予定も、終わりの時刻までは塗ったまま。計測中は、終わりの時刻を過ぎても塗ったまま。中にはカードの色を敷き、重なった予定の色が透けないようにする。同じ部品を使うカレンダーの日の予定も、同じ見え方になる。
- 時間の予定の中だけが動くスクロールは、2027-01-01に外した（17-2）。

### 15-7. 書体と見た目

- `TimeManager/Resources/Fonts/`に、IBM Plex Sans JPのRegular・Medium・SemiBoldと、使用条件の文書（SIL OFL 1.1）を置く。ファイルは加工しない（「Plex」は、加工したものに使えない名前のため）。配布元は`github.com/IBM/plex`の`packages/plex-sans-jp/fonts/complete/otf/unhinted`、版は1.004。
- 書体の名前（PostScript名）はファイル名と違う：`IBMPlexSansJP`・`IBMPlexSansJP-Medm`・`IBMPlexSansJP-SmBld`。数字の幅はそろっている。
- `appFont`を`Font.custom(_:size:relativeTo:)`に変え、直接の書体の指定（約80か所。明朝体の指定が残る4ファイルを含む）を`appFont`へまとめる。アイコンの大きさの指定は残す。
- 枠の大きさが決まっている所（月の表示のマス、円グラフの中、時間軸の札）は`appFont(fixed:)`を使い、文字を大きくする設定では変えない。今までと同じ。
- 本体は、最初に書体を使うとき（起動時）に`CTFontManagerRegisterFontsForURL`で登録する。拡張は、それぞれの`Info.plist`の`UIAppFonts`で登録する。ウィジェットは別のプロセスが描くため、こちらが要る。
- ウィジェットにはRegularとSemiBold、残り時間の拡張にはSemiBoldだけを入れる。ない太さは、近い太さで出す。
- 文字の指定がない所にも書体が付くように、`appTextDefaults()`を一番外側・タブの中・UIKitから出す画面に付ける。この書体は行の高さが文字と同じ（17ptで17pt。iOSの書体は20pt）なので、行間を4pt足す。
- 画面の上の題とボタン、タブ、切り替えの選択欄は、UIKitの`appearance()`で渡す。場所の大きさが決まっているので、大きさは変えない。大きい題だけは44ptまで広げ、設定を変えた後は次の起動から効く。
- 何行も書ける入力欄（メモ、理由、誓いの言葉）はiOSの書体のままにする（`multilineInputText()`）。UIKitが描き、この書体の行間の値（文字1つ分）が足されて間延びするため。
- 読めなかったときは、iOSの書体で表示する。
- アイコンはSF Symbolsの線の形を使う。使う名前がiOS 16.2にあることを、テストで確かめる。

### 15-7-1. 予定の設定と約束の変更（2026-12-31）

- 共通の部品は`Views/Components/SettingParts.swift`に置く（白い枠、−と＋、文字のボタンの並び、絵の大きいボタン、絵のカード、下から出る画面、カテゴリの絵）。曜日の欄（`WeekdaySelector`）は、丸から角の丸い四角に替え、使っているすべての画面で同じ形にする。
- 新しい予定は、カテゴリを選ぶまでほかの欄を出さない。選ぶと、名前（カテゴリ名）・長さ30分・約束・開始の10分前・5分おき・終了の5分後が入った状態になる。バーコードとアプリ休みは切ってある。
- 曜日は、押した日だけを選ぶ。7つすべてなら毎日、1つもなければ1回だけ（日付は下から出るカレンダーで選ぶ）。「祝日は休み」は「平日のみ」の条件と同じで、平日だけを選んでいるときに出す。土日を選ぶと外れる。
- 開始を動かすと、新しい予定でも長さを保つ（以前は30分に戻していた）。大きい−と＋は15分、下から出る画面では5分と1分。
- 通知の時刻は、よく使う3つのボタンと「ほかの時刻」（5〜60分、5分きざみ）から選ぶ。「知らせる」を切ると3種類の通知をまとめて切り、入れ直すと元の内容に戻す。
- 流れの図と、「今日」と「明日から」の比べ方は、画面に触れない型（`PromiseFlow`・`PromiseChangeSummary`）で計算する。
- 約束を弱める変更で「保存」を押すと、範囲を聞く代わりに約束の変更（SCR-13）を出す。足すだけの変更と、1回だけの予定では出さない。絵が同じでも弱くなる変更（間隔、回数、休みの終わり、曜日）は、文で書く。今日の側には、足した補助を入れる（今日から効くため）。
- 比較の上の文は、今日から効くものがあれば書き分ける：「バーコードは今日から入ります。ほかは明日から変わります」。見本の「今日は変わりません。明日から変わります」は、弱める変更だけのときに出す（足したアプリ休みは今日の開始から掛かり、外せないため）。保存した後の知らせも同じ。（次の例外は18-4でなくした）「いつもの日」から入れた約束を弱めるときは、明日から普通の予定に切り替わるので、同時に足した補助も明日から入る（行に補助を保存できないため。FR-32の例外）。比較でも、今日の側に入れない。
- 切った補助を入れ直したら、切る前の物・終わりの時刻に戻す。覚えはViewModelが持ち、予定の設定と約束の変更で共有する。
- 曜日を押して開いたときと同じ選び方に戻したら、くり返しの形（毎日か毎週か）も元に戻す。「祝日は休み」は、土日を選んだために外れたときだけ、平日だけに戻すと入り直す。今日の約束を1回だけの予定に変えるときは、日付の初めの値を明日にする。
- 約束の変更では、「保存」が「今後すべて」に当たる。今日以外の回を開いていて、その回だけの変更にできるときは、「この回だけ（日付）」も出す。その日のアプリ休みが掛からなくなるときは、ボタンの上に書く。
- 入力の誤りは、約束の変更の画面に理由を出したまま残す。保存できなかったときは、この画面を閉じ、予定の設定の上に理由と再試行を出す。予定が消えていた知らせ（ERR-11）は、閉じ終わってから出す。
- 残る制限：今日の回が始まった後か記録がある日に、約束の変更で「元に戻す」を押してから補助だけを足すと、「今日から入ります」と出るが、実際に効くのは次の回から。保存される内容は正しい。
- 終わりの日付は「翌」だけで示す（見本のとおり）。基本設計の以前の章にある「保存前に終了年月日・時刻を明示する」は、12章で置き換えた。

### 15-7-2. アプリ休みと設定（2026-12-31）

16-5の画面の並び（2つのタブ、もう一方のタブの知らせ、日時指定と曜日繰り返しの選択）は、本節で置き換える。円を拡張が重ねて描く仕組みと、監視・保存の決まりは変えない。

- 画面の並びと行の形は、17-1で置き換えた（2027-01-01）。
- 許可がオフでも、決めた枠は見せる。消えたと誤解させないため。残り時間の代わりに「停止中」と書き、「＋」は押せなくする。
- 「約束に合わせる」は、アプリ休みを入れた新しい予定を開く。時間の上限は、1時間・遅れた分を減らす形から始める。
- 1日に使える長さは0分〜8時間。0分は、対象の曜日に1日中使えない。−と＋は15分、真ん中を押すと5分ずつ選べる。
- 監視は毎日くり返すので、アプリを開かないまま対象外の曜日になることがある。監視の拡張は、ロックする前に今日が対象の曜日かを確かめる（`AppLockMonitoring.shouldLockAtStart`）。使い切った記録は、対象外の曜日でも残す（その日から対象に加える変更は、アプリを開いたときに反映され、使った分を差し引くため）。残る制限：対象外の曜日にアプリを開くと監視を止めるので、次の対象の日は、アプリを開くまで掛からない（前からある）。
- 新しい時間帯で曜日を1つも選ばないと、始まる日を選ぶカレンダーを出し、1回だけの休みにする。終わる日は、終わりの時刻が始まり以前なら翌日とし、1日ずつ延ばせる（1週間まで）。今ある枠では、曜日を1つ以上選ぶ（`ERR-21`）。
- 設定の一番上に、通知とアプリ休みが動いているかを出す。止まっていれば赤くし、押すとiPhoneの設定か、アプリ休みの画面を開く。まだ許可を聞いていないときは印を付けない。
- 「初期値」は`PromiseDefaults`として端末に保存し、新しい予定の長さと催促にだけ使う。選べない値が入っていたら、30分・5分おき・6回に戻す。
- 「遅れの計算」は、図を押した時点で選び、明日から変える。以前の「変更しますか？」の確認はなくした（明日になるまで戻せるため）。
- 「アカウント」に、アプリの版、使用している書体（使用条件の全文）、サインアウトを置く。サインアウトは確認を1回はさむ。

### 15-7-3. 絵と色・プライベート・いつもの日（2026-12-31）

保存の計算（FR-11・FR-26〜28）は変えず、押す操作だけを足す。

- 絵は`CategoryIcon`の12個。`categories.icon`に名前を保存し、知らない名前は無視する（新しい版で足した絵が入っていても、カテゴリごと読めなくならないように）。画面には`Category.shownIcon`を使う。選んでいなければ、最初からある5つには決まった絵、自分で作ったものには頭文字を出す。
- 最初からあるカテゴリのIDは`default_1`〜`default_5`。IDを固定する前に作られたものはIDがばらばらなので、`isDefault`と名前でも見分ける（4-2では見本データのIDだけを見ていたため、本物のアプリで絵が出なかった）。
- 選べる色は新しい8色に替える（`EventColorPicker.presets`）。前の色を選んである予定とカテゴリは、その色のまま残す。「自由に色を選ぶ」も残す。最初に作られる5つのカテゴリの色は変えない。
- 同じ名前のカテゴリは、新しく作るときと名前を変えるときだけ断る。前から重なっている名前は、絵や色だけを変えて保存できる。
- プライベートの日は`DayRange`で選ぶ：1日だけ選んであるときに後の日を押すと、そこまで。それ以外は、押した日だけにする。開いてから最初の1回は、必ず押した日だけにする（開いたときに選ばれている今日からの期間にしないため。見本の計算とは違う）。月の並びは`MonthGrid`。年は月の名前を押して選ぶ（100年前〜20年後）。
- くり返しの期限は、入っていないときだけ初めの値（開始日の30日後）を入れる。入っている期限は、ボタンを押しただけでは変えない。
- 「祝日は休み」は、平日だけを選んでいるときに出す。土日を選ぶと外れ、平日だけに戻すと入り直す（予定の設定・プライベート・いつもの日で同じ）。
- いつもの日は、開いたときに最初の1つを選んでおく。別のものを押しても、入れる日と入れ方は残す。直した行があるときだけ、捨ててよいかを聞く。
- 曜日を1つでも選ぶと毎週、1つもなければカレンダーで選んだ1日だけにする（`selectDays`）。
- 「今」と「入れた後」の帯は、`schedulesBefore`・`schedulesAfter`で作る。「入れた後」は、計画（`changes`・`manualChanges`）を今の予定に重ね、適用後の表示と同じ計算で求める（`FirestoreService.schedules(on:applying:)`）。計画がまだないか、計算できない間は、帯を出さない。毎週のときは、明日から後で最初に当たる日を例にする（今日は、始まった予定などの例外が混ざるため）。「祝日は休み」のときは祝日を飛ばす。外れる予定は、適用の計画（`SavedScheduleApplyPlan`）から件数を出す。
- 日をまたぐ予定は、帯の左端に続ける（`DayBand.wrapped`）。その日に始まる予定だけを見せ、前の日から続く分は入れない。

### 15-8. 進める順番

区切りごとに、確認とコミットを行う。

| 順 | 内容 | 主な確認 |
|---|---|---|
| 1 | 催促、明日からの変更 | 計算のテスト、通知の件数と順番 |
| 2 | バーコードで開始 | 照合と60秒の計算、実機のカメラ |
| 3 | アプリ休みとの連動 | まとめる計算、実機のロック |
| 4 | 書体と、設定する画面 | プレビューとの見比べ、明暗、文字を大きくする設定 |
| 5 | ホームの7つの絵 | プレビューの絵との一致、実機の滑らかさと電池 |

### 15-9. 検証

- 15-2〜15-5の計算は、先に失敗するテストを書く。計算と、メモリ上の保存・通知の内容・ViewModelのテストは、クラウドの`Tools/check/linux-xctest.py`とMacの両方で動かす。
- クラウドでは、SwiftUI・Screen Timeを使うファイルは文法だけを確かめられる。Firebaseは型の代役で調べる。型の検査と全件テストは、Macで行う。
- `firestore.rules`は変えないが、足した項目の書込みが通ることを`Tools/check/rules-check.py`で確かめる。
- 実機でだけ確かめられる項目：催促が届くことと開始で止まること、通知・ウィジェットからカメラが開くこと、実物のバーコード、開始時刻のロックと決めた時刻の解除、日付をまたぐロック、絵の滑らかさ。
- 新しいファイルを足す区切りごとに、本人のMacで`xcodegen generate`が要る。

## 16. 2026-12-30 UI全体の見直しの実装契約（2026-12-30承認）

要件定義書「2026-12-30 UI全体の見直しに伴う仕様変更」を実装する。14章までの画面の記述と重なる箇所は、本章を優先する。15章と重なる箇所は、後から承認された15章を優先する。
`firestore.rules`・Firestoreの保存形式・外部依存の版は変更しない。

### 16-1. 色と部品

- 色を2つ足す。`appRaised`（浮いた面。明`#FFFFFF`／暗`#2A3A30`）と`appOutline`（浮いた面と入力の縁。明`#748A7B`／暗`#728C7C`）。背景との比は3.29／4.86、`appRaised`との比は3.71／3.30。
- 塗りのボタンは`appButton`（明`#2E7D52`／暗`#4FB27B`）に`appButtonText`（明は白、暗は`#121A15`）を載せる。比は5.03／6.74。14-6で決めた暗い表示の濃い緑は、浮いた面との比が2.39しかないため、この値に変えた。`appButtonDeep`とグラデーションはなくす。
- 削除の赤は、明`#C81E1E`／暗`#F87171`にする。
- `Label`は一覧（`List`・`Form`）の中で記号と文字が離れるので、ボタンの中では`HStack`で組む。

### 16-2. 時間軸と重なる予定

- 開く位置へ動かす計算（`focusTop`・`FocusTarget`）は、中のスクロールと一緒に2027-01-01になくした（17-2）。
- 現在時刻の線は、予定の帯より手前、「重なりN件」のボタンより奥に置く。
- 色の線は最大48ptの幅に段の数で割って並べ、何件重なっても全部を見せる。
- 今日以外では「開始」を出さない代わりに、約束の時間を鍵の印で示す。
- 手前に出す回は`ScheduleTimelineLayout.bands`で決める。計測中の回、約束の時間で未完了の最も早い回、最も早い回の順。
- 隠れる回は、名前の出る高さ（44pt）が手前の回に覆われるときだけ、色の線にする。覆われない回は名前を上に寄せて出す。
- 一覧の行は`Button`で`NavigationStack`の`path`へ積む。`NavigationLink`は一覧の中で矢印が自動で付くため使わない。
- 帯の地は、カードの色にカテゴリの色を明20%・暗14%で重ねる。文字は`appInk`だけを使う（最も悪い色で比8.08）。

### 16-3. 計測中のパネル

- 残りの文は`RemainingTime`のまま。超過は「N分すぎた」、終了から30秒までは「終わりの時刻です」とし、文が消える間を作らない。
- 文字の大きさが`isAccessibilitySize`のときは縦1列にし、残りの文は折り返す。
- パネルの下の余白は、背景の色で埋める（後ろの予定が透けて見えるため）。
- アプリ休みのある約束では、終了時刻の下に1行足す。始まる前は「22:30からロック」、最中は「翌06:00までロック中」、登録できていないか許可がオフなら「まだロックされません」。文は`PromiseLockGroup.panelText`、効いているかは`PromiseLockService.notice`で決める。入りきらなければ、文とアイコンを2行に分ける。ロック画面には出さない。

### 16-4. 結果の知らせ

- `OperationBannerHost`は、内容の上に`overlay`で重ねる。内容の大きさは変えない。
- 成功は3秒、操作つきの成功は6秒、読み上げ中は8秒で消える。上へ払っても消せる。失敗は閉じるまで残す。
- 成功を出すのは、計測の停止（「予定名」：N分の遅れで終わりました）、できなかった理由の記録（最後の1件）、保存スケジュールの保存と適用、今日の約束が残って明日から効く変更・削除（15-2）だけ。計測の取消、予定・カテゴリ・ロックの保存と削除、計算方法の変更では出さない。
- 知らせの部品の地は不透明にする。

### 16-5. アプリロック

- 円の寸法（`frameCardHeight`と直径120pt）は、拡張と共有しているため変えない。円の下にあった計算の箱（116pt）は、「計算のしかた」「編集」のボタンの行（44pt）に替える。高さは`AppLockLayoutMetrics`を本体と拡張の両方が読む。円の中の数字は拡張で42ptにし、言葉を「あと」にそろえる。
- カードの右側は「今日の上限 N分」と、決まった上限との差だけにする（`AppLockStatusText.reduction`）。計算の式と内訳は「計算のしかた」のシートに出す。対象外の曜日と、監視を登録できていない枠では、拡張が文を出すので右側を空ける。
- 曜日は`AppLockStatusText.weekdays`で「毎日」「月〜金」「火・金」の文字にする。「平日」は祝日を除く条件と紛れるため使わない。
- 本体からは残り時間を読めないので、カードに出すのは今日の上限だけにする（14-5の制限のまま）。
- もう一方のタブのロックは、見本と同じく一覧の下に1行で出す。押すとそのタブへ移る。もう一方のタブに枠があるときは行を残し、今日の分がなければ「今日はもうありません」とする（時刻で行を消すと、毎分の更新も止まるため）。
- 時間帯ロックのカードの上には、ロック中と「まだロックされません」（監視が外れた予約）のときだけ文を出す。使える時間の枠は、円と赤い知らせで示す。日時指定と曜日繰り返しのうち、選んでいない側にロック中か効いていない枠があれば、選ぶ欄の下に1行で出す。
- 並びは、効いていないもの、ロック中、その他の順。知らせを押すと、タブだけでなく日時指定と曜日繰り返しの選択も合わせる。

### 16-6. 検証

- 文字のボタンは`TextButtonStyle`で、44pt以上を押せるようにする。`.frame`をボタンの外に付けても、押せる範囲は広がらない。
- 標準の見出しは薄い灰色で、明るい表示の比が3.28しかないため、`Section(titled:)`で`appInkMuted`にする（比は標準の色を`secondaryLabel`とした計算）。

- 16-5の文（`reduction`・`weekdays`）は`DelayPenaltyTests`で検査する。
- 保存と削除で成功の知らせが出ないことは、`ScheduleFormOperationTests`で検査する。

- 16-2・16-3の計算は、先に失敗するテストを書き、`Tools/check/mac-xctest.sh`の組へ入れる。
- 知らせを出す・出さないの区別は、通知を受ける代役で検査する。
- 実機でだけ確かめられる項目：暗い表示での見え方、最大の文字、読み上げ、ロック画面の終了後の表示、知らせが出たときに画面が動かないこと。

### 16-7. 入力の画面

- 決定のボタンは共通の`SaveBar`を`safeAreaInset(edge: .bottom)`で置く。名前は「保存」（適用の画面は「適用内容を確認」「…に適用」）。上のバーには「キャンセル」だけを残す。
- 削除は右上の赤いごみ箱にし、確認を1回はさむ（2027-01-02に変更。18-1。前は入力欄の一番下の赤い文字）。カテゴリの削除も編集画面へ移し、使用中で消せないときは理由を画面の下のほうに書く。
- 曜日は、どの画面も`WeekdaySelector`（直径38pt、押せる範囲44pt）を使う。
- 背景は`appPaper`、行は`appCard`。補足の文字は`.secondary`でなく`appInkMuted`にする。
- できなかった理由の画面は、予定名を大きく、日付をその下に置く。「これで最後です」は出さない。

### 16-8. 振り返り

> 2027-01-01に画面から外した（17-4）。コードと記録は残してある。

- 並びは、期間、できた割合と3つの数字、直したほうがいい予定、カテゴリごと、「くわしく見る」。
- 「くわしく見る」には、割合の数え方（完了率・オンタイム率）、続けて守れた日数の最高、平均の遅れの前の期間との差、遅れが多い順、できなかった理由、ロックを外した日を入れる。計算は変えない。
- 「次の回を直す」は`Button`と`navigationDestination(isPresented:)`で開く。

### 16-9. ウィジェットとロック画面

- 開始・ストップは`RecordButtonLabel`（緑の塗り）にそろえる。ウィジェットの行とDynamic Islandは高さが限られるため28pt、ロック画面は44ptにする。
- 計測中のロック画面は、円をなくし「あと」と34ptのカウントダウンを主役にする。カウントダウンは終了の時刻を過ぎると0:00で止まるため、計測した時間を小さく残す。
- 予定より早く始めたときも残りがアプリと合うように、カウントダウンの下限は、始めた時刻と予定の開始の早いほうにする。
- ウィジェットの行には、計測した時間を出さない。開始時刻は補足の色で書き、赤系を使わない。高さに入る件数だけを`ViewThatFits`で選び、標準の余白は切る。

---

## 17. 2027-01-01 使いにくさの見直しの実装契約（2027-01-01承認）

画面は基本設計14章。監視・保存・ロックの決まりは変えない。

### 17-1. アプリ休み

15-7-2と16-5の画面の並びは、本節で置き換える。

- 一番上の「次に使える時刻」は`LockRelease.entries`（`Utilities/LockList.swift`）で計算する。対象1つごとに、いま掛かっている休みの終わりから始め、重なる休みとすぐ後に続く休みをつなげる。上限を使い切った分は、翌日の0:00まで（`LockRelease.usedUp`）。上限を0分にした曜日が続くときは、その後まで延ばし、毎日0分なら「毎日 休み」と出す。明日からの分は、直した後の内容で見る。監視が外れて効かない休みは入れない。
- 残る制限：前日の遅れで今日だけ0分になった枠は、0時を過ぎても、このアプリを開くまで外れない（監視の拡張が、前の日の登録のまま掛け直すため。前からある）。画面には「〜0:00 あす」と出る。同じアプリを、アプリとカテゴリの両方で選ぶと、2つの時刻が別に並ぶ（カテゴリの中身を本体から読めないため）。
- 約束の休みの対象は、日ごとに読む。アプリの選び直しが、明日から効くことがあるため。
- アプリの名前と使った時間は、Appleの決まりで本体から読めない。そのため、名前順と「残りが少ない順」の並べ替えは作らない。
- 「停止中」の理由と件数は、効いていない休みだけを数える（`AppLockViewModel.status`）。時刻で休みの行では、今日でない分の理由も行の下に出す。
- 時刻の行の状態（これから・最中・終わり・今日はない）と棒の長さは`LockRowState`で決める。前の日の夜に始まった分も見る。

残り時間の拡張との合わせ方：

- 行の高さと余白は`AppLockLayoutMetrics`で、本体と拡張の両方が同じ値を使う。拡張が描くのは、右上の「残り18分」と一番下の棒だけ。アプリの絵と補足は本体が描く。
- 並びは、本体が決めてApp Groupの`appLockDisplayOrder`に書き、その後で画面を変える。拡張は同じ順番を読む。どちらも`AppLockMonitoring.arranged`を通し、順番にない枠は元の順で後ろに置く。1つでもずれると、別の枠の残り時間に見えるため。
- 使い切った記録は監視の拡張が書くので、並びは1分ごと、画面を開いたとき、設定が変わったときに見直す。変わったら、`DeviceActivityReport`の`id`を変えて描き直す。
- 文字の拡大は、どちらも`xxLarge`で止める。時刻の行は拡張が重ならないので、`isAccessibilitySize`では縦に並べて全部を見せる。

### 17-2. ホーム・カレンダー・予定の設定

- 印は`AppSymbol`（`DesignTokens.swift`）の2つだけを使う。画面ごとに記号の名前を書かない。
- 約束の棒は`HomeViewModel.promiseMarks`で決める。始まりの順に1件1区切りとし、表示している日が今日より前で、始めていないものは「できなかった」にする。
- 予定の設定のくり返しは、`ScheduleFormViewModel.chooseRepeat`が、曜日を押す`toggleDay`と同じ`select`を通して変える。「祝日は休み」、外れた曜日、開いたときの形に戻す決まりを、同じ道に通すため。「曜日」に戻すと、前に選んでいた曜日になり、なければ開いている日の曜日から始める。いつもの日の上書きで全部の曜日が外れた予定は、「1回だけ」ではなく「曜日」と見せる。
- 曜日の最後の1つは画面の側で外せないようにする。以前は、全部外すと何も聞かずに1回だけの予定に変わった。
- 時間の予定（`ScheduleTimelineView`）は、自分ではスクロールしない。0時から24:00の行までの高さ（`ScheduleTimelineLayout.contentHeight`）を全部取り、画面全体のスクロールに任せる。ホームとカレンダーで同じ。中の縦位置を覚える・戻すという前の決まり（10章・11章ほか）は、画面全体の縦位置だけに読み替える。
- 予定が1件もない日は軸を出さない。今日だけは、現在時刻の線を見せるために出す。日を変えたときに高さが縮んで位置が飛ばないことは、`HomeView`の`retainedContentHeight`が受け持つ。軸のない日だけは高さを残さず、上に寄せる（空白だけが見えるのを防ぐため。下げていた縦位置は失う）。カレンダーは、日の予定に最小の高さを持たせ、空の日を押しても月の位置が飛ばないようにする。
- 流れの図は`PromiseFlow`が、時刻（`time`）と短い言葉（`text`）を分けて持つ。帯の始まりを「開始」の行にそろえるため、行の高さは同じにする。くり返す知らせは、終わりの時刻より前に鳴る回数だけを出す（`PromiseNag.dates`と同じ決まり。0回なら行を出さない）。約束と一緒に終わる休みの帯は「ストップ」の行で止め、それより長い休みは一番下まで伸ばす。

### 17-3. いつもの日

15-7-3の「いつもの日は、開いたときに最初の1つを…」と「今」「入れた後」の帯は、本節で置き換える。適用の計画と保存の計算（`SavedSchedulePlanner`）は変えない。

- 直しは`FirestoreService.updateSavedSchedule`、削除は`deleteSavedSchedule`。どちらもトランザクションで、受け取ってある内容とサーバーの内容が違えば`conflict`で断る（ほかの端末の直しを消さないため）。同じ内容のやり直しは通す。更新番号を1つ進める。通信が必要。
- `firestore.rules`の`savedSchedules`に、直しと削除を足す。形は作るときと同じ検査をし、更新番号を進めない書込みは断る。**本番への反映が済むまで、直しと削除は断られる**（作ることと、予定に入れることは前から通る）。
- 入れた予定（`appliedScheduleRows`と、その日だけの`schedules`）は中身の写しを持つので、元を直しても消しても変わらない。元が消えた後も、入れた予定の変更と記録はできる（元の有無を調べるのは、入れるときだけ）。
- 画面の状態は`SavedDayViewModel`。保存の途中は届いた内容を画面に出さず、終わったとき（失敗も含む）に、保存してある内容へそろえる。古い表のまま直すと、次の保存でほかの端末の直しを消すため。
- 予定1件の直しと削除は、入力の画面を開いたときの内容と、いまの内容が違えば断る。入力の画面を閉じ、新しい表と理由を見せる。ほかの端末で「いつもの日」ごと消えたときは、その旨だけを出し、保存しない（作り直さない）。入ったのに返事だけが届かず、もう一度押したときは、同じ内容がもう入っていれば済んだことにする。
- 表は`DayTableRow`（`Utilities/DayTable.swift`）。入る・外れる・そのままは、入れる前と後の予定のIDを比べて決める。入れた後の予定は、適用後の表示と同じ計算（`schedules(on:applying:)`）で作る。
- 「入れる」は1回で終わる（`SavedScheduleApplyViewModel.apply`）。サーバーの予定で計画を作り直し、表と違いがなければそのまま入れる。外れる予定・件数・今日の過ぎた予定のどれかが違えば、入れずに新しい表を見せ、もう一度押してもらう。作る予定のIDは計画のたびに変わるので比べない。
- 結果が出るまで、戻る操作を止める。結果が分からないまま条件を変えて押したときは、前の分が入っていたかを先に調べ、入っていれば新しい表を見せてもう一度押してもらう（両方が入るのを防ぐため）。
- 毎週の曜日は、最後の1つを外せない。0個にすると、1日だけ入れる形に変わるため。

### 17-4. 振り返り・設定・ロック画面・ウィジェット

- 振り返りとできなかった理由は、`MainTabView`から外すだけにする。`GardenView`・`GardenViewModel`・`ExcuseRecordView`・`ExcuseViewModel`と`records.reason`は残す（ファイルを消すのは、別に本人へ聞く）。理由を聞かないので、起動・復帰のときの対象の計算もしない。
- 「この1週間」の計算は`WeekReview`（`Utilities/WeekReview.swift`）。終わった回だけを数え、計測中と、まだの回は入れない。遅れは、遅れの数え方（FR-23）の設定に関わらず、始めた時刻だけで見る。
- 「30分遅くする」は`ScheduleEditDestination(movesStartBy:)`で、始まりを動かした形の予定の設定を開く。長さは変わらない。保存の道は、ふつうの編集と同じ。

ロック画面（Live Activity）：

- 開始の30分前（`TimeManagerActivityAttributes.leadTime`）から出す。以前は開始の時刻からだった。出すのは、アプリを開いたときの見直し（`LiveActivityService.reconcile`）。
- 30分前より早く始めた回は、計測中だけ出す。30分前になる前に止めるか取り消したら、その場で終える。
- 始まる前の表示には、`staleDate`に開始の時刻を入れる。iOSはその時刻に表示を「古い」とみなして描き直すので、アプリが動いていなくても「過ぎた」の表示に変わる。開始か終了を記録したら、`staleDate`は入れない。
- 「古い」とされた表示は`activityState`が`stale`になるが、終わってはいない。探すときは`active`と`stale`の両方を見る（`ActivityState.isShown`）。`active`だけを見ると、見失って2枚目を作り、「開始」を押しても変わらない。
- 切り替えの時刻は、iOSが少し遅らせることがある（推測。実機で確かめる）。

---

## 18. 2027-01-02 ボタンの配置と、いつもの日の約束の設定の実装契約（2027-01-02承認）

画面は基本設計15章。17章までと重なる箇所は、本章を優先する。`firestore.rules`を変える。ファイルの変更と本番への反映は、それぞれ先に本人の承認を得る。

### 18-1. ボタン

- 右上のごみ箱は共通の部品（`DeleteToolbarButton`）にする。色は`appDestructive`、押せる範囲は44pt以上。読み上げの名前と、押せるかどうかを渡す。予定の設定とプライベートの今のごみ箱も、この部品に替える。
- 確認の画面と、消す処理は変えない。
- 主なボタンは`SaveBar`を`safeAreaInset(edge: .bottom)`で置く。いつもの日の「この1日を予定に入れる」は、押すと画面を進める。今の`NavigationLink`を、`SaveBar`と`navigationDestination(isPresented:)`に替える。
- 読み取りの画面（`StartScanView`）は、残り秒数の表示を中に残し、ボタンだけを下に置く。押せるかどうかは、今と同じ`StartCheck`で決める。
- 1回だけの休みは`OptionSheet`を使っている。右上に置くものを渡せるようにする。

### 18-2. 保存する形

- `SavedScheduleRow`に、省略できる`support`（`PromiseSupport`。15-1と同じ形）を足す。`savedSchedules.rows[]`と`appliedScheduleRows.versions[].content`の両方に入る。
- 省略は「設定を決めていない」を表し、催促5分おき・6回として扱う（15-1と同じ）。約束でない行には書かない。前からある行は、3つの設定のどれかを変えるまで省略のままにする。新しく約束にした行と、「この日を、いつもの日にする」で写す約束の行には、実際に使っている補助（`promiseSupport`）を必ず書く。入れた予定の変更では、予定の`support`をそのまま移す（省略なら省略のまま）。
- `validated()`で、間隔と回数が1以上、休みの終わりが`PromiseLock.clocks`にあること、休みが15分以上であることを確かめる。
- `AppliedScheduleRow.schedule(for:)`と、1日だけ入れるときに作る`Schedule`に、`support`を渡す。
- 省略した項目は書き出されないので、補助のない内容の`digest()`は変わらない。結果が分からなかった適用の確かめ直しは、今までどおり通る。
- `firestore.rules`：`isSavedRow`が`support`を省略できる項目として受け付ける。中身は、`nag`・`code`・`lock`だけを持つ`map`に限る。ほかの知らない項目は、今までどおり断る。
- 反映の順番は、`firestore.rules`が先、アプリが後。先に反映しても、1.0(6)はそのまま動く。逆にすると、補助のある行の保存が断られる。

### 18-3. 休みにするアプリと、監視の数

- アプリの選択は、今と同じ`PromiseLockSettings.selections`に、名前を分けて持つ。

| 持つもの | 名前 |
|---|---|
| いつもの日の1行 | `savedrow_{sourceID}_{rowID}` |
| 毎週入れた約束（全部の曜日で共通） | 適用行のIDから曜日を除いたもの（共通のID） |
| 毎週入れた約束の、1つの曜日だけ変えたもの | 適用行のID |
| 1日だけ入れた約束 | 予定のID |

- 毎週入れた約束の選択は、自分のIDにあればそれを、なければ共通のIDのものを使う。1つの曜日だけアプリを変えるときは、共通の内容を前の内容として自分のIDに写してから変える（今日の分を緩めないため）。
- `PromiseLockPlan.groups`に渡す回は、自分のIDに選択がなければ、共通のIDでまとめる。時刻が違う曜日は、今までどおり時刻で分かれる。監視の名前が曜日によらないので、ほかの曜日を変えても登録し直さない。
- `PromiseLockService`の`selection(for:)`・`notice(for:)`・`hasRoom(for:)`と、アプリ休みの画面で予定を開く処理も、共通のIDから予定を引けるようにする。一覧では、まとめた約束を1行で出す。
- `refresh(from:)`は、`schedules`に加えて`appliedScheduleRows`のすべての版を見て、休みがありうるかを決める。今は`schedules`だけを見ているので、そのままだと、入れた約束の休みが登録されない。
- 予定に入れるときは、サーバーへ書く前に、行の選択を新しいIDへ写す（書いた直後に届く予定で、休みの登録が先に動くため）。断られたと分かったときだけ消し、結果が分からないときは残す。
- 入れる前に、入れた後の予定で監視の数を計算する。合計が20件を超え、今より増えるときは、書かずに`ERR-41`で断る。アプリを選んでいない行は、登録されないので数えない。
- 行かいつもの日を消したら、その行の選択も消す。

### 18-4. いつもの日と、入れた予定の変更

- 行の入力（`SavedRowDraft`）に`support`と、選んだアプリを足す。3つの行・細かく決める画面・流れの図は、予定の設定の部品を使い回す。ViewModelに結びついている所は、両方から使える形に切り出す。
- アプリだけを変えた保存は、サーバーへ書かずに端末の選択だけを変える。行の内容が同じだと保存を省く今の道（`put`）でも、選択は必ず書く。サーバーへ書くときは、成功した後に選択を書く。
- 「この日を、いつもの日にする」では、行ごとに元の予定のIDを覚え、保存できた後に選択を写す。
- 入れた予定の補助を変えても、普通の予定に切り替えない。`ScheduleFormViewModel.switchesAppliedScheduleToManual`から、補助による条件を外し、`changeAppliedSchedule`で版を足す。弱める変更と一緒に足した補助は、ほかの約束と同じく今日から効く（FR-32の例外がなくなる）。周期か曜日を変えたときは、今までどおり切り替え、補助と選択も引き継ぐ。
- 補助の変更の範囲は「今後すべて」だけ。毎週入れた約束は曜日ごとの行なので、変わるのは開いた曜日だけ（時刻の変更と同じ。前から）。

### 18-5. 重複の判定とバーコードの削除

- `SavedSchedulePlanner`の重複の判定は、約束の行に`support`があれば、予定の`promiseSupport`とも比べる。バーコードは種類と値で比べ、名前の違いは見ない。`support`がない行は、今までどおり比べない。アプリの選択は比べない。判定は1か所にまとめ、`plan`と`occurrencePlan`の両方で使う。
- 毎週入れるとき、今日の約束（`fixedPromise`）と、名前・時刻・カテゴリが同じで補助か通知だけが違う行は、今日の分を`occurrenceExclusions`で除き、明日から始める。入れ方が「全部残す」のときは除かない。
- `FirestoreService.stopReading`は、`schedules`に加えて、終わりが決まっていない適用行と、`savedSchedules`の行からも外す。順番は、予定、適用行、いつもの日。途中で失敗したら物を一覧に残し、もう一度押せば残りだけを進める。適用行といつもの日は通信が必要。
- `BarcodeStore.items`と「使用中」の表示も、適用行といつもの日を含める。含めないと、アプリを入れ直した後に、そこだけで使っている物が一覧から消える。

### 18-6. 検証

| 確かめること | 方法 |
|---|---|
| `support`のない前の内容が同じ形で読み書きされ、`digest()`が変わらないこと | 計算のテスト |
| 曜日のまとめ方、1つの曜日だけ変えたとき、20件の境目 | `PromiseLockPlan`・`PromiseLockService`のテスト（代役） |
| 重複の判定（補助なし・同じ・違う・バーコードの名前だけ違う）、今日の約束が二重にならないこと | 適用の計画のテスト |
| 入れた約束の補助を変えても切り替わらないこと、弱める変更が明日から効くこと | `FirestoreService`のメモリ上のテスト |
| バーコードを消すと、予定・適用行・いつもの日から外れること | 同上 |
| `support`のある行が通り、知らない項目と別の利用者が断られること | `Tools/check/rules-check.py` |
| ごみ箱の位置と読み上げ、固定したボタン、最大の文字、入れた約束の休みが実際に掛かること | 実機 |

- クラウドではビルドとテストができないので、ローカルで`swift-verify`の手順を行う。
