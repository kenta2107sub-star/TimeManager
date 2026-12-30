import XCTest
@testable import TimeManager

/// 圏外ではサーバーの応答が届かない。その間も画面と端末の記録が正しく進むことを確かめる
/// （詳細設計13-3。2026-12-26）。
@MainActor
final class OfflineWriteTests: XCTestCase {
    private struct Rejected: Error {}
    private let owner = "test-owner"
    private let start = Date(timeIntervalSince1970: 1_795_126_400)
    private var stop: Date { start.addingTimeInterval(1800) }
    private var target: RecordOperationRunner.Target {
        .init(ownerID: owner, scheduleId: "test-schedule", dateKey: "2026-11-20")
    }

    // MARK: - ServerWrite

    func testUnansweredWriteReturnsWithoutWaitingForTheServer() async {
        await expectFinish("応答のない書込みから戻る") {
            try await ServerWrite.submit(grace: 0, onLateAnswer: { _ in }) { _ in }
        }
    }

    func testOnlineWriteStopsWaitingAfterTheGracePeriod() async {
        await expectFinish("猶予の後に戻る") {
            try await ServerWrite.submit(grace: 0.05, onLateAnswer: { _ in }) { _ in }
        }
    }

    func testRejectionWithinTheGracePeriodIsThrown() async {
        var late = 0
        do {
            try await ServerWrite.submit(grace: 5, onLateAnswer: { _ in late += 1 }) { $0(Rejected()) }
            XCTFail("猶予内の拒否は呼出し元へ伝える")
        } catch { XCTAssertTrue(error is Rejected) }
        XCTAssertEqual(late, 0)
    }

    func testLateRejectionIsReportedOnce() async {
        var answer: ((Error?) -> Void)?
        let reported = expectation(description: "後から届いた拒否")
        await expectFinish("先に戻る") {
            try await ServerWrite.submit(grace: 0, onLateAnswer: { if $0 is Rejected { reported.fulfill() } }) { answer = $0 }
        }
        answer?(Rejected())
        await fulfillment(of: [reported], timeout: 2)
    }

    // MARK: - 記録の操作

    func testOfflineStopIsNotRevertedToRunningBySync() async throws {
        let written = try await sync(afterOffline: .done)
        XCTAssertFalse(written.contains { $0.actualEndAt == nil }, "完了した記録を計測中で上書きしない")
        XCTAssertEqual(written.last?.actualEndAt, stop, "終了は押した時刻で送る")
    }

    func testOfflineCancelIsNotRevertedToRunningBySync() async throws {
        let written = try await sync(afterOffline: .notStarted)
        XCTAssertTrue(written.isEmpty, "取り消した記録を計測中で復活させない")
    }

    func testFailedCancelRestoresTheRunningRecord() async throws {
        let store = try makeStore()
        store.upsertStart(ownerID: owner, scheduleId: target.scheduleId, dateKey: target.dateKey, at: start)
        let accepted = await run(.notStarted, store: store) { throw Rejected() }
        XCTAssertFalse(accepted)
        XCTAssertEqual(store.pendingRecords(ownerID: owner).map(\.actualStartAt), [start])
    }

    func testAcceptedStopLeavesNothingToResend() async throws {
        let store = try makeStore()
        store.upsertStart(ownerID: owner, scheduleId: target.scheduleId, dateKey: target.dateKey, at: start)
        let accepted = await run(.done, store: store) {}
        XCTAssertTrue(accepted)
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
    }

    /// 読んで始めたかは保留にも残り、読まない開始で計り直すと消える（FR-30）
    func testStartKeepsHowItWasStartedUntilTheNextStart() async throws {
        let store = try makeStore()
        func started(_ method: StartMethod?) async -> StartMethod? {
            await RecordOperationRunner.run(.inProgress, target: target, at: start, method: method, store: store,
                                            currentOwner: { self.owner }, localStateChanged: {}, write: {})
            return store.pendingRecords(ownerID: owner).first?.startMethod
        }
        let withCode = await started(.code)
        XCTAssertEqual(withCode, .code)
        let plain = await started(nil)
        XCTAssertNil(plain)
        XCTAssertEqual(store.pendingRecords(ownerID: owner).count, 1)
    }

    func testRunningTimeIsShownBeforeTheServerAnswers() async throws {
        let store = try makeStore()
        var shown: [Date?] = []
        let task = Task {
            await run(.inProgress, store: store, localStateChanged: {
                shown.append(store.pendingRecord(ownerID: self.owner, scheduleId: self.target.scheduleId,
                                                 dateKey: self.target.dateKey)?.actualStartAt)
            }, write: Self.neverAnswers)
        }
        try await settle()
        XCTAssertEqual(shown, [start])
        task.cancel()
        _ = await task.value
    }

    func testRunningLeftoverIsDroppedWhenAnotherDeviceFinishedTheRecord() async throws {
        let store = try makeStore()
        store.upsertStart(ownerID: owner, scheduleId: target.scheduleId, dateKey: target.dateKey, at: start)
        await WidgetRecordSyncService.reconcilePendingRecords(
            store: store, currentOwner: { self.owner }, isSuperseded: { _ in true }
        ) { _ in XCTFail("完了済みの記録を計測中で上書きしない") }
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
    }

    func testUnconfirmedWidgetRecordIsKeptUntilTheServerConfirms() async throws {
        let store = try makeStore()
        store.upsertStart(ownerID: owner, scheduleId: target.scheduleId, dateKey: target.dateKey, at: start)
        store.markStop(ownerID: owner, scheduleId: target.scheduleId, dateKey: target.dateKey, at: stop)
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { self.owner }) { _ in
            throw WidgetRecordSyncError.unconfirmed
        }
        XCTAssertEqual(store.pendingRecords(ownerID: owner).map(\.actualEndAt), [stop])
    }

    func testReasonSavedWithoutStatusIsReadAsNotStarted() throws {
        let json = #"{"scheduleId":"s","date":"2026-11-20","reason":"forgot"}"#
        let record = try JSONDecoder().decode(Record.self, from: Data(json.utf8))
        XCTAssertEqual(record.status, .notStarted)
        XCTAssertEqual(record.reason, .forgot)
        let done = Record(scheduleId: "s", date: "2026-11-20", status: .done, actualStartAt: start, actualEndAt: stop)
        XCTAssertEqual(try JSONDecoder().decode(Record.self, from: JSONEncoder().encode(done)), done)
    }

    func testLateFailureNamesTheChangeAndWhatItReturnedTo() {
        XCTAssertEqual(LateFailureMessage.edited("朝活", restoredTime: "07:00"),
                       "「朝活」の変更を保存できず、07:00に戻りました。もう一度変更してください")
        XCTAssertTrue(LateFailureMessage.edited("朝活", restoredTime: nil).contains("元の内容に戻りました"))
        XCTAssertTrue(LateFailureMessage.recorded(nil).hasPrefix("記録を保存できませんでした"))
    }

    // MARK: - バックグラウンドの猶予

    func testExpiredBackgroundTimeIsReturnedExactlyOnce() {
        var expire: (@MainActor @Sendable () -> Void)?
        var ended: [Int] = []
        let lease = BackgroundTaskLease(begin: { expire = $0; return 7 }, end: { ended.append($0) }, invalid: 0)
        expire?()
        XCTAssertEqual(ended, [7], "時間切れで返さないと、OSがアプリを終了させる")
        lease.end()
        XCTAssertEqual(ended, [7])
    }

    // MARK: - 補助

    private static func neverAnswers() async throws {
        try await Task.sleep(nanoseconds: 60_000_000_000)
    }

    private func settle() async throws { try await Task.sleep(nanoseconds: 100_000_000) }

    /// 計測中の記録を圏外で操作し、応答がないまま復帰時の同期が送る内容を返す
    private func sync(afterOffline operation: RecordStatus) async throws -> [WidgetPendingRecord] {
        let store = try makeStore()
        XCTAssertTrue(store.upsertStart(ownerID: owner, scheduleId: target.scheduleId, dateKey: target.dateKey, at: start))
        XCTAssertEqual(store.pendingRecords(ownerID: owner).count, 1)
        let task = Task { await run(operation, store: store, write: Self.neverAnswers) }
        try await settle()
        var written: [WidgetPendingRecord] = []
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { self.owner }) { written.append($0) }
        // 打ち切った取消は計測中の記録を書き戻す。待たないと、後片付けで消すフォルダへ書き込む
        task.cancel()
        _ = await task.value
        return written
    }

    @discardableResult
    private func run(_ operation: RecordStatus, store: WidgetRecordStore,
                     localStateChanged: @MainActor () async -> Void = {},
                     write: @MainActor () async throws -> Void) async -> Bool {
        await RecordOperationRunner.run(operation, target: target, at: operation == .inProgress ? start : stop, store: store,
                                        currentOwner: { self.owner }, localStateChanged: localStateChanged, write: write)
    }

    private func expectFinish(_ description: String, _ work: @escaping @MainActor () async throws -> Void) async {
        let finished = expectation(description: description)
        let task = Task { @MainActor in
            try await work()
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 1)
        task.cancel()
    }

    private func makeStore() throws -> WidgetRecordStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let store = WidgetRecordStore(directory: directory)
        store.setActiveOwner(owner)
        return store
    }
}
