import Foundation
import Combine

enum EditScope {
    case thisOnly
    case all
}

enum ScheduleFormField: Hashable {
    case category
    case title
    case endTime
}

/// FR-03登録・FR-04編集・FR-18誓いカード生成呼び出し・バリデーション。
/// 2026-08-12：FR-12（自然言語解析）はGemini未接続のモックスタブのまま放置されていたため撤去した
/// （`naturalLanguageInput`・`parseWithAI()`等。`ScheduleFormView.swift`参照）。
@MainActor
final class ScheduleFormViewModel: ObservableObject {
    @Published var title = ""
    @Published var startTime = ScheduleFormViewModel.defaultStartTime
    @Published var endTime = ScheduleFormViewModel.defaultEndTime
    /// 繰り返す予定かどうか（2026-07-24追加）。falseの場合、保存時の`repeatType`は`.once`になり
    /// `onceDate`が対象日として使われる。この値自体は毎日／曜日指定のどちらを選んでいたかとは
    /// 独立して保持し、トグルがONの間だけ`repeatType`（`.daily`/`.weekly`のみ）を有効に使う。
    /// 新規作成時のデフォルトはOFF（2026-07-24：ユーザー要望によりON→OFFへ変更）
    @Published var repeatsEnabled = false
    @Published var repeatType: RepeatType = .daily
    @Published var repeatDays: Set<Weekday> = []
    /// 単発予定（`repeatsEnabled == false`）の対象日（2026-07-24追加）
    @Published var onceDate = Date()
    @Published var categoryId: String
    @Published var isProtectedTime = false
    /// 事前通知の時刻リスト（開始の何分前か）。2026-08-04改訂：トグル＋回数＋等間隔を廃止し、
    /// 「＋」ボタンで1件ずつ追加する個別の配列に変更した（空＝事前通知なし）
    @Published var preNotifyMinutesList: [Int] = []
    /// フォローアップ通知の時刻リスト（終了の何分後か）。同上
    @Published var followUpMinutesList: [Int] = []
    @Published var motivationText = ""

    @Published var validationErrors: [ScheduleFormField: String] = [:]
    @Published var isSaving = false
    @Published private(set) var saveErrorMessage: String?
    @Published var pendingEditScopeSchedule: Schedule?
    /// FR-04 Step4・ERR-11（2026-07-30追加）：編集対象のドキュメントが同時編集等で
    /// 既に削除されていた場合にtrueになる。Viewはこれをトリガーにアラートを表示し、
    /// 確認後に一覧へ戻す
    @Published var showDocumentNotFoundAlert = false
    @Published private(set) var categories: [Category] = []

    let editingSchedule: Schedule?
    private let firestoreService: FirestoreService
    /// 「この回のみ」編集の対象日（ホーム画面からは今日、カレンダー画面からは選択日が渡される）
    private let targetDate: Date
    /// 直近でカテゴリ選択によって自動入力した`title`の値。ユーザーが手動でこの値以外に編集した後は、
    /// 別カテゴリを選んでも`title`を上書きしない（2026-07-22追加）
    private var lastAutoFilledTitle: String?

    var isEditMode: Bool { editingSchedule != nil }

    init(editing schedule: Schedule? = nil, firestoreService: FirestoreService = .shared, targetDate: Date = Date()) {
        editingSchedule = schedule
        self.firestoreService = firestoreService
        self.targetDate = targetDate
        onceDate = targetDate
        if let schedule {
            title = schedule.title
            startTime = Self.date(fromHHmm: schedule.startTime)
            endTime = Self.date(fromHHmm: schedule.endTime)
            repeatsEnabled = schedule.repeatType != .once
            repeatType = schedule.repeatType == .once ? .daily : schedule.repeatType
            repeatDays = Set(schedule.repeatDays)
            if let dateString = schedule.date, let parsedDate = Date.mockDateFormatter.date(from: dateString) {
                onceDate = parsedDate
            }
            categoryId = schedule.categoryId
            isProtectedTime = schedule.isProtectedTime
            preNotifyMinutesList = schedule.preNotifyMinutesList
            followUpMinutesList = schedule.followUpMinutesList
            motivationText = schedule.motivationText ?? ""
        } else {
            // 2026-08-01：先頭カテゴリの自動選択をやめ、未選択（空文字）から始める
            // （ユーザー要望。保存時にvalidate()で未選択エラーとする）
            categoryId = ""
            onceDate = targetDate
        }
        firestoreService.$categories
            .receive(on: DispatchQueue.main)
            .assign(to: &$categories)
    }

    /// カテゴリ選択欄からの選択を反映する。`title`が空、またはユーザーが未編集（直近の自動入力値のまま）
    /// の場合に限り、`title`へカテゴリ名をデフォルト入力する（2026-07-22追加）
    func selectCategory(_ id: String) {
        categoryId = id
        guard let category = categories.first(where: { $0.id == id }) else { return }
        if title.isEmpty || title == lastAutoFilledTitle {
            title = category.name
            lastAutoFilledTitle = category.name
        }
    }

    /// 開始時刻の変更に合わせて、終了時刻を「開始時刻の30分後」に自動更新する（2026-07-24追加）。
    /// Viewの`.onChange(of:)`から呼ぶ想定。初期表示時の値設定（`init`での読み込み）ではViewの
    /// `onChange`が発火しないため、既存スケジュールの元の終了時刻を上書きしてしまう心配はない
    func startTimeDidChange() {
        endTime = Calendar.current.date(byAdding: .minute, value: 30, to: startTime) ?? endTime
    }

    /// 2026-08-01：事前通知・フォローアップ通知の回数・間隔がホイールピッカー入力になったため、
    /// 0以下・非整数の値が構造上発生しなくなり、count/intervalのバリデーションは不要になった
    /// （SCR-12 FR-22のホイールピッカー化・ERR-16廃止と同じ理由）。2026-08-04：`preNotifyMinutesList`／
    /// `followUpMinutesList`も同じくプリセット（5〜60分・5分刻み）からしか値が入らないため、
    /// この方針は配列化後も変わらず有効
    var resolvedInterval: DateInterval? {
        ScheduleTiming.interval(startDate: repeatsEnabled ? targetDate : onceDate, startTime: Self.hhmm(from: startTime), endTime: Self.hhmm(from: endTime))
    }

    @discardableResult
    func validate() -> Bool {
        validationErrors.removeAll()
        if categoryId.isEmpty {
            validationErrors[.category] = "カテゴリを選択してください"
        }
        if title.trimmingCharacters(in: .whitespaces).isEmpty {
            validationErrors[.title] = "スケジュール名を入力してください"
        } else if title.count > 50 {
            // NF-03：スケジュールタイトルは1〜50文字（2026-07-30：上限チェック未実装だった箇所を追加）
            validationErrors[.title] = "スケジュール名は50文字以内で入力してください"
        }
        if Self.hhmm(from: endTime) == Self.hhmm(from: startTime) {
            validationErrors[.endTime] = "開始時刻と終了時刻は別の時刻にしてください"
        }
        return validationErrors.isEmpty
    }

    /// 保存を実行する。既存スケジュールの編集時は`scope`未指定のまま呼び出し、
    /// Viewが`pendingEditScopeSchedule`の非nil化を検知して`EditScopeActionSheet`を表示したうえで
    /// 再度`scope`を指定して呼び出す。
    /// 単発予定（`repeatsEnabled == false`、または編集前の元の予定が単発だった場合）には
    /// 「この回のみ／今後すべて」の区別が無いため、この選択をスキップして直接保存する
    /// （`.all`と同じ扱い。2026-07-24追加）。
    ///
    /// 2026-07-24修正：「元が単発・変更後は繰り返し」のケースでも選択をスキップする必要がある。
    /// 元が単発のまま`editingSchedule?.repeatType != .once`を見ずに`repeatsEnabled`（変更後の値）
    /// だけで判定していたため、単発→繰り返しへの変更時に誤って「この回のみ」を選べてしまい、
    /// `scheduleExceptions`に日付限定の上書きが作られるだけで元のスケジュール自体（`repeatType`）は
    /// 更新されず、結果的に「繰り返しに変更したのに反映されない」不具合があった
    @discardableResult
    func save(scope: EditScope? = nil) async -> Bool {
        guard !isSaving, validate() else { return false }
        saveErrorMessage = nil

        if isEditMode, scope == nil, repeatsEnabled, editingSchedule?.repeatType != .once {
            pendingEditScopeSchedule = editingSchedule
            return false
        }

        isSaving = true
        var didSucceed = true

        // 保存直後にアプリがバックグラウンドに回っても、Firestoreへの書き込みと通知の
        // 再スケジューリングがOSに中断されず完了するよう保護する（2026-07-24。
        // HomeViewModel.toggleStatusと同種の不具合対策）
        await BackgroundTaskRunner.withProtection(name: "ScheduleForm.save", enabled: !firestoreService.isMemoryOnly) { [firestoreService] in
            let generatedPledge = firestoreService.isMemoryOnly ? editingSchedule?.pledge : await PledgeService.shared.generatePledge(
                motivationText: motivationText.isEmpty ? nil : motivationText
            )
            let schedule = buildSchedule(pledge: generatedPledge)

            if let editingSchedule {
                switch scope ?? .all {
                case .thisOnly:
                    do { try await firestoreService.addScheduleException(
                        ScheduleException(
                            originalScheduleId: editingSchedule.id,
                            date: targetDate.dateKey,
                            overrideFields: FirestoreService.overrideFields(from: schedule)
                        )
                    ) } catch { didSucceed = false }
                case .all:
                    // FR-04 Step4・ERR-11（2026-07-30追加）：同時編集等で対象ドキュメントが
                    // 既に削除されていた場合はアラートを出し、一覧（Firestoreの実データを
                    // 反映するリスナー駆動の画面）へ戻す
                    do {
                        try await firestoreService.updateSchedule(schedule)
                    } catch FirestoreServiceError.documentNotFound {
                        didSucceed = false
                        await MainActor.run { self.showDocumentNotFoundAlert = true }
                    } catch {
                        didSucceed = false
                    }
                }
            } else {
                do { try await firestoreService.addSchedule(schedule) } catch { didSucceed = false }
            }

            if didSucceed && !firestoreService.isMemoryOnly {
                await NotificationService.shared.rescheduleNotifications(for: schedule, scope: scope, notBefore: editingSchedule == nil ? Date() : nil)
            }
        }

        isSaving = false
        pendingEditScopeSchedule = nil
        if !didSucceed && !showDocumentNotFoundAlert {
            saveErrorMessage = "保存に失敗しました。入力は残っています。もう一度お試しください。"
        }
        return didSucceed
    }

    /// 削除を実行する（編集モードのみ）。SCR-08廃止に伴いScheduleDetailViewから移設した
    /// （2026-07-22）。「この回のみ」はscheduleExceptionsへの追加、「今後すべて」は
    /// ドキュメント自体の削除として扱う。いずれも対応する通知の再計算・取消を行う。
    /// 削除直後にアプリがバックグラウンドに回っても中断されず完了するよう保護する（2026-07-24）
    func delete(scope: EditScope) async {
        guard let editingSchedule else { return }
        await BackgroundTaskRunner.withProtection(name: "ScheduleForm.delete", enabled: !firestoreService.isMemoryOnly) { [firestoreService] in
            switch scope {
            case .thisOnly:
                try? await firestoreService.addScheduleException(
                    ScheduleException(originalScheduleId: editingSchedule.id, date: targetDate.dateKey, overrideFields: ["isDeleted": "true"])
                )
                if !firestoreService.isMemoryOnly { await NotificationService.shared.rescheduleNotifications(for: editingSchedule, scope: .thisOnly) }
            case .all:
                try? await firestoreService.deleteSchedule(id: editingSchedule.id)
                if !firestoreService.isMemoryOnly { await NotificationService.shared.cancelAllNotifications(scheduleId: editingSchedule.id) }
            }
        }
    }

    private func buildSchedule(pledge: String?) -> Schedule {
        Schedule(
            id: editingSchedule?.id ?? "sch_\(UUID().uuidString.prefix(8))",
            title: title,
            startTime: Self.hhmm(from: startTime),
            endTime: Self.hhmm(from: endTime),
            repeatType: repeatsEnabled ? repeatType : .once,
            repeatDays: (repeatsEnabled && repeatType == .weekly) ? Array(repeatDays) : [],
            date: repeatsEnabled ? nil : onceDate.dateKey,
            categoryId: categoryId,
            isProtectedTime: isProtectedTime,
            preNotifyMinutesList: isProtectedTime ? preNotifyMinutesList : [],
            followUpMinutesList: isProtectedTime ? followUpMinutesList : [],
            motivationText: motivationText.isEmpty ? nil : motivationText,
            pledge: pledge,
            // 編集時は元の作成日時をそのまま引き継ぐ（新規作成時はnilのままFirestore書き込み時に
            // サーバータイムスタンプが付与される。2026-07-24追加）
            createdAt: editingSchedule?.createdAt
        )
    }

    private static let defaultStartTime = date(fromHHmm: "07:00")
    private static let defaultEndTime = date(fromHHmm: "07:30")

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "ja_JP")
        return formatter
    }()

    private static func date(fromHHmm string: String) -> Date {
        timeFormatter.date(from: string) ?? Date()
    }

    private static func hhmm(from date: Date) -> String {
        timeFormatter.string(from: date)
    }

}
