import Combine
import Foundation

/// FR-15未記録分の抽出・記録ロジック。
@MainActor
final class ExcuseViewModel: ObservableObject {
    struct Target: Identifiable {
        let scheduleId: String
        let date: String
        var id: String { "\(scheduleId)_\(date)" }
    }

    @Published private(set) var pendingTargets: [Target] { didSet { updatePresentation() } }
    /// 理由の画面を出すか
    @Published private(set) var isPresented: Bool
    /// 読み取りの画面（FR-30）が手前にある間は、開きも閉じもしない。同時に出すとどちらかが出ず、先に閉じると手前も一緒に閉じるため
    @Published var isCovered = false { didSet { updatePresentation() } }
    @Published var selectedReason: ExcuseReason?
    @Published var reasonNote = ""
    @Published var validationErrorMessage: String?
    @Published private(set) var isSaving = false
    @Published private(set) var saveFailed = false
    @Published private(set) var savedPrevious = false
    /// 直前に理由を記録した予定。押し間違いを1件だけ選び直せる（詳細設計14-4）
    @Published private(set) var previousTarget: Target?
    private var previousOwnerID: String?
    /// 選び直している予定。理由が記録済みでも、対象から外さない
    private var redoneTargetID: String?

    private let firestoreService: FirestoreService
    private var recordsCancellable: AnyCancellable?

    var currentTarget: Target? { pendingTargets.first }

    /// `targets`のデフォルト値（`MockData.unrecordedExcuseTargets`）はPreview専用。
    /// 実アプリでは`MainTabView`が`targets: []`を渡し、直後に`refreshPendingTargets()`で
    /// 実データに置き換える
    init(firestoreService: FirestoreService = .shared, targets: [(scheduleId: String, date: String)] = MockData.unrecordedExcuseTargets) {
        self.firestoreService = firestoreService
        pendingTargets = targets.map { Target(scheduleId: $0.scheduleId, date: $0.date) }
        isPresented = !targets.isEmpty
        // 表示中に完了や理由の記録が届いた予定は、対象から外す
        recordsCancellable = firestoreService.$records
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.removeSettledTargets() }
    }

    /// FR-15 Step1（2026-07-30追加）：アプリのフォアグラウンド復帰のたびに呼び出し、実データで
    /// 対象を更新する（MainTabView参照）
    func refreshPendingTargets(asOf date: Date = Date()) {
        let targets = firestoreService.unrecordedFollowUpTargets(asOf: date).map { Target(scheduleId: $0.scheduleId, date: $0.date) }
        let redone = pendingTargets.filter { $0.id == redoneTargetID }
        if (pendingTargets.isEmpty && !targets.isEmpty) || previousOwnerID != firestoreService.privateEventOwnerID { previousTarget = nil }
        setTargets(redone + targets.filter { $0.id != redoneTargetID })
    }

    private func updatePresentation() {
        guard !isCovered, isPresented == pendingTargets.isEmpty else { return }
        isPresented = !pendingTargets.isEmpty
    }

    private func removeSettledTargets() {
        guard !isSaving, !pendingTargets.isEmpty else { return }
        let records = firestoreService.recordsIncludingUnsent
        setTargets(pendingTargets.filter { target in
            if target.id == redoneTargetID { return true }
            let record = records.first { $0.scheduleId == target.scheduleId && $0.date == target.date }
            return record?.status != .done && record?.reason == nil
        })
    }

    /// 先頭の対象が替わったら、前の予定への入力を持ち越さない
    private func setTargets(_ targets: [Target]) {
        if targets.first?.id != currentTarget?.id {
            selectedReason = nil
            reasonNote = ""
            validationErrorMessage = nil
            saveFailed = false
        }
        pendingTargets = targets
    }

    /// 保存に失敗したときの「あとで」。画面を閉じ、次の起動・復帰でもう一度対象を選ぶ（FR-15）
    func postpone() {
        guard !isSaving else { return }
        savedPrevious = false
        previousTarget = nil
        redoneTargetID = nil
        setTargets([])
    }

    /// 理由を押したとき。「その他」は文を書いてから記録し、ほかはその場で記録する
    func choose(_ reason: ExcuseReason) {
        guard !isSaving else { return }
        selectReason(reason)
        if reason != .other { recordCurrent() }
    }

    /// 直前の1件を、もう一度選ぶ
    func redoPrevious() {
        guard !isSaving, let previousTarget, previousOwnerID == firestoreService.privateEventOwnerID else { return }
        redoneTargetID = previousTarget.id
        self.previousTarget = nil
        savedPrevious = false
        setTargets([previousTarget] + pendingTargets.filter { $0.id != previousTarget.id })
    }

    func scheduleTitle(for target: Target) -> String {
        if let day = Date.mockDateFormatter.date(from: target.date),
           let occurrence = firestoreService.schedules(on: day).first(where: { $0.id == target.scheduleId }) {
            return occurrence.title
        }
        return firestoreService.schedules.first { $0.id == target.scheduleId }?.title ?? ""
    }

    func displayDate(for target: Target) -> String {
        guard let date = Date.mockDateFormatter.date(from: target.date) else { return target.date }
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        formatter.locale = Locale(identifier: "ja_JP")
        return formatter.string(from: date)
    }

    func selectReason(_ reason: ExcuseReason) {
        savedPrevious = false
        selectedReason = reason
        validationErrorMessage = nil
    }

    @discardableResult
    func recordCurrent() -> Bool {
        guard !isSaving, let target = currentTarget, let reason = selectedReason else { return false }
        if reason == .other && reasonNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validationErrorMessage = "理由を入力してください"
            return false
        }
        // NF-03：reasonNoteは1〜100文字（2026-07-30：上限チェック未実装だった箇所を追加）
        if reason == .other && reasonNote.count > 100 {
            validationErrorMessage = "理由は100文字以内で入力してください"
            return false
        }
        // 保存直後にアプリがバックグラウンドに回っても中断されず完了するよう保護する
        let noteToSave = reason == .other ? reasonNote : nil
        let owner = firestoreService.privateEventOwnerID
        isSaving = true
        saveFailed = false
        BackgroundTaskRunner.run(name: "setExcuse", enabled: !firestoreService.isMemoryOnly) { [self] in
            defer { isSaving = false }
            do {
                try await firestoreService.setExcuse(scheduleId: target.scheduleId, date: target.date,
                                                     reason: reason, reasonNote: noteToSave)
                guard owner == firestoreService.privateEventOwnerID else { return }
                redoneTargetID = nil
                previousTarget = target
                previousOwnerID = owner
                pendingTargets.removeAll { $0.id == target.id }
                selectedReason = nil
                reasonNote = ""
                validationErrorMessage = nil
                if pendingTargets.isEmpty {
                    OperationBanner.success("できなかった理由を記録しました", action: .init(title: "選び直す") { [weak self] in self?.redoPrevious() })
                }
                else { savedPrevious = true }
            } catch { saveFailed = owner == firestoreService.privateEventOwnerID }
        }
        return true
    }
}
