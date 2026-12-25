import Foundation

/// 予定・適用行・例外・記録の読込み状況
enum DataReadiness: Int, Comparable {
    /// 最初の結果がまだそろっていない
    case waiting
    /// 端末の控えを含めて、すべての最初の結果がそろった
    case local
    /// すべてサーバーの結果がそろった
    case server

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension Notification.Name {
    /// 起動・復帰・日付変更の直後。データの読込みは待たない
    static let timeManagerDayMayHaveChanged = Notification.Name("timeManager.dayMayHaveChanged")
    /// データがそろい、ウィジェットの記録を反映した後
    static let timeManagerDataRefreshed = Notification.Name("timeManager.dataRefreshed")
    /// 通知の許可を利用者に確認した直後
    static let timeManagerNotificationPermissionAsked = Notification.Name("timeManager.notificationPermissionAsked")
}

/// 起動・復帰・日付変更のときの処理を、データがそろってから決まった順に1回ずつ動かす（詳細設計13-4）。
///
/// 以前は起動直後の空のデータで1回だけ処理し、届いた後にやり直さなかった。そのため、Live Activityが
/// 始まらない、完了済みの予定に理由を聞く、アプリロックの上限がずれる、という不具合があった（2026-12-26）。
@MainActor
final class ForegroundRefresh {
    struct Actions {
        var ownerID: () -> String?
        var readiness: () -> DataReadiness
        var dayMayHaveChanged: () -> Void
        var reconcileWidgetRecords: () async -> Void
        var dataRefreshed: () -> Void
        var reconcileLiveActivities: () async -> Void
        var updateNotificationsAndWidget: () -> Void
        var updateScreenTime: () async -> Void
    }

    private let actions: Actions
    private let serverWait: TimeInterval
    private var isRequested = false
    private var isRunning = false
    private var needsScreenTime = false
    private var isUpdatingScreenTime = false
    private var screenTimeDeadline: Task<Void, Never>?

    init(actions: Actions, serverWait: TimeInterval = 10) {
        self.actions = actions
        self.serverWait = serverWait
    }

    /// 起動・復帰・日付変更のたびに呼ぶ。続けて呼ばれた分は1回にまとめる。
    func request() {
        actions.dayMayHaveChanged()
        guard actions.ownerID() != nil else { return }
        isRequested = true
        runIfReady()
    }

    /// 読込み状況が変わるたびに呼ぶ。
    func readinessChanged() {
        guard actions.ownerID() != nil else {
            cancel()
            return
        }
        runIfReady()
        if needsScreenTime, actions.readiness() == .server { updateScreenTime() }
    }

    /// サインアウト・利用者の切替。待っている処理を捨てる。
    func cancel() {
        isRequested = false
        needsScreenTime = false
        screenTimeDeadline?.cancel()
        screenTimeDeadline = nil
    }

    private func runIfReady() {
        guard isRequested, !isRunning, actions.readiness() >= .local, let owner = actions.ownerID() else { return }
        isRequested = false
        isRunning = true
        Task { @MainActor in
            await run(for: owner)
            isRunning = false
            runIfReady()
        }
    }

    private func run(for owner: String) async {
        await actions.reconcileWidgetRecords()
        guard actions.ownerID() == owner else { return }
        actions.dataRefreshed()
        await actions.reconcileLiveActivities()
        guard actions.ownerID() == owner else { return }
        actions.updateNotificationsAndWidget()
        requestScreenTime()
    }

    /// 上限は1日に1回だけ確定するため、控えではなくサーバーの結果を待つ。圏外では待つ時間を区切る。
    private func requestScreenTime() {
        needsScreenTime = true
        if actions.readiness() == .server { return updateScreenTime() }
        guard screenTimeDeadline == nil else { return }
        screenTimeDeadline = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: UInt64(serverWait * 1_000_000_000)) } catch { return }
            screenTimeDeadline = nil
            if needsScreenTime, actions.readiness() >= .local { updateScreenTime() }
        }
    }

    private func updateScreenTime() {
        guard !isUpdatingScreenTime else { return }
        needsScreenTime = false
        screenTimeDeadline?.cancel()
        screenTimeDeadline = nil
        isUpdatingScreenTime = true
        Task { @MainActor in
            await actions.updateScreenTime()
            isUpdatingScreenTime = false
            if needsScreenTime { updateScreenTime() }
        }
    }
}
