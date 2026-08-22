import Foundation

/// FR-15未記録分の抽出・記録ロジック。
@MainActor
final class ExcuseViewModel: ObservableObject {
    struct Target: Identifiable {
        let scheduleId: String
        let date: String
        var id: String { "\(scheduleId)_\(date)" }
    }

    @Published private(set) var pendingTargets: [Target]
    @Published var selectedReason: ExcuseReason?
    @Published var reasonNote = ""
    @Published var validationErrorMessage: String?

    private let firestoreService: FirestoreService

    var currentTarget: Target? { pendingTargets.first }

    /// `targets`のデフォルト値（`MockData.unrecordedExcuseTargets`）はPreview専用。
    /// 実アプリでは`MainTabView`が`targets: []`を渡し、直後に`refreshPendingTargets()`で
    /// 実データに置き換える
    init(firestoreService: FirestoreService = .shared, targets: [(scheduleId: String, date: String)] = MockData.unrecordedExcuseTargets) {
        self.firestoreService = firestoreService
        pendingTargets = targets.map { Target(scheduleId: $0.scheduleId, date: $0.date) }
    }

    /// FR-15 Step1（2026-07-30追加）：アプリのフォアグラウンド復帰のたびに呼び出し、実データで
    /// 対象を更新する（MainTabView参照）
    func refreshPendingTargets(asOf date: Date = Date()) {
        pendingTargets = firestoreService.unrecordedFollowUpTargets(asOf: date).map { Target(scheduleId: $0.scheduleId, date: $0.date) }
    }

    func scheduleTitle(for target: Target) -> String {
        firestoreService.schedules.first { $0.id == target.scheduleId }?.title ?? ""
    }

    func displayDate(for target: Target) -> String {
        guard let date = Date.mockDateFormatter.date(from: target.date) else { return target.date }
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        formatter.locale = Locale(identifier: "ja_JP")
        return formatter.string(from: date)
    }

    func selectReason(_ reason: ExcuseReason) {
        selectedReason = reason
        validationErrorMessage = nil
    }

    @discardableResult
    func recordCurrent() -> Bool {
        guard let target = currentTarget, let reason = selectedReason else { return false }
        if reason == .other && reasonNote.trimmingCharacters(in: .whitespaces).isEmpty {
            validationErrorMessage = "理由を入力してください"
            return false
        }
        // NF-03：reasonNoteは1〜100文字（2026-07-30：上限チェック未実装だった箇所を追加）
        if reason == .other && reasonNote.count > 100 {
            validationErrorMessage = "理由は100文字以内で入力してください"
            return false
        }
        // 保存直後にアプリがバックグラウンドに回っても中断されず完了するよう保護する
        // （2026-07-24のHomeViewModel.startRecord等と同種の対策。fire-and-forgetのため
        // Viewからの呼び出し自体は同期のままにできる）
        let noteToSave = reason == .other ? reasonNote : nil
        BackgroundTaskRunner.run(name: "setExcuse") { [firestoreService] in
            try? await firestoreService.setExcuse(
                scheduleId: target.scheduleId,
                date: target.date,
                reason: reason,
                reasonNote: noteToSave
            )
        }
        pendingTargets.removeFirst()
        selectedReason = nil
        reasonNote = ""
        validationErrorMessage = nil
        return true
    }
}
