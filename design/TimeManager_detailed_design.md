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
| `endTime` | string (HH:mm) | ✅ | - | `startTime`より後（NF-03） |
| `repeatType` | string enum(`daily`\|`weekly`\|`once`) | ✅ | `daily` | 2026-07-24：`once`（単発）追加 |
| `repeatDays` | array\<string\>（`Weekday.rawValue`） | ❌ | `[]` | `repeatType`が`weekly`の場合のみ意味を持つ |
| `date` | string (YYYY-MM-DD) \| null | ❌ | `null` | `repeatType`が`once`の場合のみ意味を持つ、単発予定の対象日（2026-07-24追加） |
| `categoryId` | string | ✅ | - | `categories`コレクションへの参照（外部キー相当） |
| `isProtectedTime` | boolean | ✅ | `false` | |
| `preNotifyEnabled` | boolean | ✅ | `false` | 2026-07-22変更：旧`preNotifyMinutes`単一値を廃止しフォローアップ通知と同形式に統一 |
| `preNotifyCount` | number \| null | ❌ | `null` | `preNotifyEnabled=true`の場合のみ1以上の整数 |
| `preNotifyIntervalMinutes` | number \| null | ❌ | `null` | 同上。開始時刻の`interval×n`分前にn回目を送る |
| `followUpEnabled` | boolean | ✅ | `false` | |
| `followUpCount` | number \| null | ❌ | `null` | `followUpEnabled=true`の場合のみ1以上の整数 |
| `followUpIntervalMinutes` | number \| null | ❌ | `null` | 同上 |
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

#### `users/{uid}/records/{scheduleId}_{date}`（Record、FR-09/FR-15/FR-10）

| フィールド | 型 | 必須 | デフォルト | 説明 |
|---|---|---|---|---|
| `scheduleId` | string | ✅ | - | |
| `date` | string (YYYY-MM-DD) | ✅ | - | |
| `status` | string enum(`done`\|`notDone`) | ✅ | `notDone` | |
| `reason` | string enum(`busy`\|`forgot`\|`notMotivated`\|`other`) \| null | ❌ | `null` | FR-15 |
| `reasonNote` | string \| null | ❌ | `null` | `reason=other`の場合のみ1〜100文字 |
| `completedAt` | Timestamp \| null | ❌ | サーバータイムスタンプ（`status`が`done`に変わるたび更新） | 2026-07-23：`Record`構造体に`Date?`として追加した（FR-21「誓いの庭」の遅れ算出で使用）。`Date`はプレーンなFoundation型のため`Record.swift`にFirebase importは不要で、Widget Extension共有制約に抵触しない |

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
| `GeminiClient` | FR-12/16/17/18 | 空のシングルトン | `FirebaseAI`初期化＋構造化出力の共通呼び出しメソッド追加 |
| `ScheduleParserService` | FR-12 | 固定レスポンス | `GeminiClient`経由の実呼び出し |
| `AIFeedbackService` | FR-16/17 | 固定レスポンス | 同上 |
| `PledgeService` | FR-18 | 固定レスポンス | 同上 |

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

    // MARK: - Records（FR-09/FR-15/FR-10）

    /// users/{uid}/records/{scheduleId}_{date} に setData(merge: true)
    /// statusがdoneに変わる場合はcompletedAtにサーバータイムスタンプを設定し、
    /// NotificationService.cancelFollowUpNotifications(scheduleId:date:) を呼び出す（FR-08 Step3・FR-09 Step5）
    func setRecord(scheduleId: String, date: String, status: RecordStatus) async throws

    /// 同上のreason/reasonNoteをmerge（FR-15 Step4）
    func setExcuse(scheduleId: String, date: String, reason: ExcuseReason, reasonNote: String?) async throws

    func record(scheduleId: String, date: String) -> Record?

    /// 指定日の該当スケジュール（繰り返し設定＋scheduleExceptionsの反映）をstartTime昇順で返す。
    /// クライアント側フィルタ（モックの実装ロジックをそのまま踏襲する）
    func schedules(on date: Date) -> [Schedule]

    /// FR-15：前日以前でfollowUpEnabled=true・当日分status!=done・reason未記録の(scheduleId, date)組を抽出する
    func unrecordedFollowUpTargets(asOf date: Date) -> [(scheduleId: String, date: String)]
}

enum FirestoreServiceError: Error {
    case documentNotFound   // ERR-11（FR-04 Step4：同時編集等で対象が既に削除されている）
    case writeFailed(Error) // オフライン以外の書込み失敗（セキュリティルール違反等）
}
```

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
| 事前通知（FR-07） | `_preNotify{n}` | `.active` | `"まもなく{title}の時間です（{preNotifyIntervalMinutes×n}分前）"` |
| フォローアップ（FR-08） | `_followUp{n}` | `.timeSensitive` | `"{title}はまだ完了していません（{n}回目のお知らせ）"` |

通知タイトルは全種別共通で `"TimeManager"`（FR-19共通ルール#1）。

### 2-5. `LiveActivityService`（FR-13）

```swift
final class LiveActivityService {
    static let shared: LiveActivityService
    private init()

    /// FR-13 Step1：isProtectedTime=trueのスケジュールのstartTime到達時に呼び出す。
    /// pledgeが存在する場合はTimeManagerActivityAttributes.ContentStateに含める
    func start(for schedule: Schedule) async throws

    /// FR-13 Step3：endTime到達時に呼び出す
    func end(for schedule: Schedule) async

    /// FR-13 Step5：ActivityAuthorizationInfo().areActivitiesEnabled
    var areActivitiesEnabled: Bool { get }
}

enum LiveActivityServiceError: Error {
    case activitiesDisabled  // 呼び出し元はこれを無視してよい（エラー表示なし。FR-13 Step5）
    case requestFailed(Error)
}
```

`TimeManagerActivityAttributes`／`ContentState`は`TimeManagerWidget/TimeManagerLiveActivity.swift`に
定義済み（モックのまま変更不要）。

### 2-6. `GeminiClient`（FR-12/16/17/18の共通基盤）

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

`ScheduleParserService`・`AIFeedbackService`・`PledgeService`はすべてこの
`generateStructuredContent`経由でGemini APIを呼び出す（`architecture.md`の設計方針どおり）。

### 2-7. `ScheduleParserService`（FR-12）

```swift
final class ScheduleParserService {
    static let shared: ScheduleParserService
    private init()

    /// - Parameter inputText: 1〜200文字の自然言語入力
    /// - Parameter existingCategoryNames: プロンプトに含める登録済みカテゴリ名一覧（FR-12 Step2）
    /// - Throws: `ScheduleParseError.failed`（ERR-06。Gemini呼び出し失敗・スキーマ不一致・App Check失敗を包括する）
    func parse(inputText: String, existingCategoryNames: [String]) async throws -> ParsedScheduleResponse
}

enum ScheduleParseError: Error {
    case failed
}

/// FR-12 Step3のGemini構造化出力スキーマ（JSON Schema：object、6フィールド）
struct ParsedScheduleResponse: Decodable {
    var title: String
    var startTime: String            // "HH:mm"。読み取れない場合は空文字（FR-12 Step6）
    var endTime: String?             // 読み取れない場合はnil
    var repeatType: String           // "daily" | "weekly"
    var repeatDays: [String]         // Weekday.rawValueの配列（例："mon"）
    var categoryName: String?        // 既存カテゴリ名のいずれとも一致しない場合はnil（FR-12 Step5）
}
```

`ParsedScheduleResponse`は`ScheduleFormViewModel`側で`RepeatType(rawValue:)`・
`Weekday(rawValue:)`・`categories.first(where: { $0.name == categoryName })`によって
既存のドメイン型（`RepeatType`・`Weekday`・`categoryId`）に変換する（モックの`parseWithAI()`実装と同一ロジック）。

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
（`ReviewViewModel`）が`FirestoreService`から取得済みの`records`/`schedules`を引数で渡す形に変更する
（`AIFeedbackService`自身がFirestoreに依存しないようにするため。責務分離）。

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
| SCR-04 | `ScheduleFormView` | `ScheduleFormViewModel` | FR-03/FR-04/FR-12/FR-18 |
| SCR-05 | `CalendarView` | `CalendarViewModel` | FR-05 |
| SCR-06 | `ReviewView` | `ReviewViewModel` | FR-10/FR-16/FR-17 |
| SCR-07 | `CategoryManagementView` | `CategoryViewModel` | FR-11 |
| SCR-08 | `ScheduleDetailView` | （なし。`FirestoreService`を直接購読） | FR-04（2026-07-22：FR-09の過去分実施記録UIはこの画面から廃止） |
| SCR-09 | `ExcuseRecordView` | `ExcuseViewModel` | FR-15 |
| SCR-10 | `GardenView` | `GardenViewModel` | FR-21（2026-07-23追加。タブバーに新設） |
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

#### `HomeViewModel`

```swift
@Published private(set) var isOffline: Bool = false                    // FirestoreService.isOfflineを購読して反映
@Published private(set) var notificationPermissionDenied: Bool = false // 新規追加。ERR-13バナー用（下記参照）
```

`toggleStatus(for:)`は`Task { try? await firestoreService.setRecord(...) }`に変更する
（オフライン時も例外を投げない設計のため、`try?`で十分。1-6参照）。

`init`または`onAppear`相当のタイミングで`NotificationService.shared.authorizationStatus`
（2-4）を確認し、`.denied`の場合に`notificationPermissionDenied = true`とする。`HomeView`は
既存の`showOfflineBanner`と同じ表示位置で、このプロパティに応じてERR-13のバナー
（「通知が許可されていないため、リマインドは届きません。設定アプリから許可してください」）を表示する。

#### `ScheduleFormViewModel`

- `parseWithAI()`：`ScheduleParserService.parse(inputText:existingCategoryNames:)`の`async throws`に対応し、
  失敗時に`naturalLanguageErrorMessage`へERR-06文言を設定する処理は現行のまま維持する
- `save(scope:)`：`firestoreService.addSchedule`/`updateSchedule`/`addScheduleException`が
  `async throws`になるため、失敗時（`FirestoreServiceError.writeFailed`）の扱いを追加する。
  ただしNF-04方針上、通常のオフラインでは例外が発生しないため、UIへのエラー表示は行わず
  ログ記録のみとする（FR-19共通ルール#5）
- 保存成功後、`NotificationService.rescheduleNotifications(for:scope:)`を呼び出す（現行の
  `NotificationService.shared.rescheduleNotifications(for:)`から引数`scope`を追加）

#### `ReviewViewModel`

- `loadAIComment()`：`AIFeedbackService.generateExcuseComment(records:schedules:)`に
  `firestoreService.records`・`firestoreService.schedules`を渡す形に変更する
- `loadWeeklyReport()`：同様に`generateWeeklyReport(records:schedules:categories:)`を呼び出す
- `overallRate`/`categoryRates`/`scheduleRates`：モックでは`MockData`の固定値を直接束縛しているが、
  本実装では`FirestoreService`の`records`/`schedules`購読から`FR-10`の集計ロジック（1-5参照）で
  算出する`@Published`プロパティに変更する
- **AI利用の説明ダイアログ（NF-06・FR-16 Step6、basic_design.md SCR-06に追記済み）**：以下を新規追加する

```swift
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
```

`ReviewView`は`.task`で`checkAIDisclosure()`を呼び、`shouldShowAIDisclosure`を`.alert`のバインディングに
使う。「表示済みか」をFirestoreではなく`UserDefaults`に持つのは、端末ローカルの一度きりの確認事項であり
アカウント間・端末間で同期する必要がないため（basic_design.md SCR-06参照）。

#### `GardenViewModel`（FR-21「誓いの庭」。2026-07-23追加。SCR-10専用の新規ViewModel）

`ReviewViewModel`とは独立した`periodType`（週/月）を持つ。花は**一輪**のため、対象期間内の
`isProtectedTime`の**全該当回**の遅れを1つに集約し、単一の`PlantHealth`・平均遅れ分数を返す。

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
                if record?.status == .done, let completedAt = record?.completedAt {
                    delays.append(max(0, completedAt.timeIntervalSince(startDate)) / 60)
                } else {
                    delays.append(Self.maxDelayPenaltyMinutes)
                }
            }
        }

        hasProtectedSchedule = firestoreService.schedules.contains { $0.isProtectedTime }
        averageDelayMinutes = delays.isEmpty ? nil : delays.reduce(0, +) / Double(delays.count)
        health = Self.health(for: averageDelayMinutes)
    }

    private static func health(for avg: Double?) -> PlantHealth {
        guard let avg else { return .bud }
        if avg <= 5 { return .thriving }
        if avg <= 30 { return .wilting }
        return .withered
    }
}
```

`gardenCalendar`・`periodDays(for:referenceDate:calendar:)`・`combine(date:timeString:calendar:)`は
`ReviewViewModel`にある同名private staticメソッドと同じ実装を`GardenViewModel`内に複製する
（2画面共通の小さな日付ユーティリティのため、共有化はせず既存の重複方針を踏襲する）。

#### `FlowerSceneView`（SCR-10の3D描画。SceneKit）

`SCNView`を`UIViewRepresentable`で包む。iOS 16.1ターゲットのため`RealityView`（iOS 18+）は使えず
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

#### `CalendarViewModel`／`CategoryViewModel`／`ExcuseViewModel`

Firestore接続化に伴うメソッドの`async throws`化以外の構造変更はない。
`ExcuseViewModel`の`init`は`unrecordedFollowUpTargets(asOf:)`（2-3）の結果を`pendingTargets`の初期値として使う
（モックの`MockData.unrecordedExcuseTargets`固定値から置き換える）。

### 3-3. `TabRouter` / `MainTabView`

変更なし。`ExcuseViewModel.pendingTargets`が1件以上ある間、`SCR-09`をモーダル表示する現行の
仕組み（`.sheet(isPresented: .constant(!excuseViewModel.pendingTargets.isEmpty))`）をそのまま使う。

---

## 4. 型定義とバリデーション

### 4-1. エンティティ型（Firestoreドキュメント⇄Swift構造体）

`TimeManager/Models/`配下の5構造体（`Schedule`・`Category`・`Record`・`ScheduleException`・
`UserProfile`）は**そのまま本実装でも使用**する。1-3の指示どおり、以下2点のみ追加する。

```swift
// Models/Schedule.swift に追加
var createdAt: Date
var updatedAt: Date

// Models/Record.swift に追加
var completedAt: Date?
```

いずれも既存の初期化箇所（`MockData.swift`・各ViewModelでの`Schedule(...)`/`Record(...)`生成）に
デフォルト値なしで追加すると呼び出し側がすべてビルドエラーになるため、追加時は
`MockData.swift`のダミーデータ生成箇所（`schedules`・`records`）にも値を補うこと。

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
| `endTime`が`startTime`以前 | 同上 | ERR-03 |
| `preNotifyCount`/`preNotifyIntervalMinutes`/`followUpCount`/`followUpIntervalMinutes`が1未満 | 同上 | ERR-04 |
| `name`（カテゴリ）が空文字 | `CategoryManagementView.CategoryFormSheet`内のインライン検証（`CategoryViewModel.validateName(_:)`は定義済みだが未使用。本実装で置き換える） | ERR-09 |
| `reasonNote`が空文字（`other`選択時） | `ExcuseViewModel.recordCurrent()` | ERR-12 |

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
| ERR-06 | `ScheduleParserService.parse(...)` | `ScheduleParseError.failed` |
| ERR-07 | `FirestoreService`（`CalendarView`の取得） | `FirestoreServiceError.writeFailed`相当の読み取り版（本実装で`readFailed`を追加） |
| ERR-08 | `AIFeedbackService.generateWeeklyReport(...)` | `AIFeedbackError.failed` |
| ERR-09 | `CategoryViewModel.validateName(_:)` | （バリデーション。Errorではなく`String?`） |
| ERR-10 | `FirestoreService.deleteCategory(id:)` | `Bool`の戻り値`false`（例外ではない。既存モック実装のまま） |
| ERR-11 | `FirestoreService`（`ScheduleDetailView`の取得） | `FirestoreServiceError.documentNotFound` |
| ERR-12 | `ExcuseViewModel.recordCurrent()` | （バリデーション。Errorではなく`validationErrorMessage`） |
| ERR-13 | `NotificationService.authorizationStatus` | 例外ではなく`HomeViewModel.notificationPermissionDenied`フラグで表現（3-2） |

---

## 5. 本実装着手前に確認が必要な事項

- `Schedule.createdAt`/`updatedAt`・`Record.completedAt`の追加（4-1）は、`basic_design.md` Section 6の
  データモデル表には含まれていない。architecture.mdの処理フロー記述に基づく追加であり、
  画面表示・操作仕様には影響しないため`basic_design.md`の改訂は不要と判断したが、実装着手前に
  この判断でよいか確認すること
- `FirestoreServiceError.readFailed`（ERR-07用、4-4）は本書で新規に定義した型でありモックには存在しない。
  実装時に`FirestoreServiceError`enumへ追加すること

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
