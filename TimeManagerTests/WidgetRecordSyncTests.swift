import XCTest
@testable import TimeManager

@MainActor
final class WidgetRecordSyncTests: XCTestCase {
    private let owner = "test-owner"
    private let otherOwner = "test-other-owner"
    private let schedule = "test-schedule"
    private let day = "2026-11-20"
    private let start = Date(timeIntervalSince1970: 1_795_126_400)
    private var end: Date { start.addingTimeInterval(90) }

    func testOnlyTheCreatingAccountCanSyncAndRemoveItsCompletedRecord() async throws {
        let store = try makeStore()
        completeRecord(in: store, ownerID: owner)
        var currentOwner: String? = otherOwner
        store.setActiveOwner(currentOwner)
        XCTAssertNil(store.pendingRecord(ownerID: otherOwner, scheduleId: schedule, dateKey: day))
        completeRecord(in: store, ownerID: otherOwner, from: start.addingTimeInterval(3600))

        var writes: [WidgetPendingRecord] = []
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { currentOwner }) {
            writes.append($0)
        }
        XCTAssertEqual(writes.map(\.ownerID), [otherOwner])
        XCTAssertEqual(writes.first?.actualStartAt, start.addingTimeInterval(3600))
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
        XCTAssertTrue(store.pendingRecords(ownerID: otherOwner).isEmpty)

        currentOwner = owner
        store.setActiveOwner(currentOwner)
        XCTAssertEqual(store.pendingRecords(ownerID: owner).count, 1)
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { currentOwner }) {
            writes.append($0)
        }
        XCTAssertEqual(writes.map(\.ownerID), [otherOwner, owner])
        XCTAssertEqual(writes.last?.actualStartAt, start)
        XCTAssertEqual(writes.last?.actualEndAt, end)
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
    }

    func testSignedOutSyncAndStaleActionsLeaveTheOriginalRecordUntouched() async throws {
        let store = try makeStore()
        completeRecord(in: store, ownerID: owner)
        store.setActiveOwner(nil)
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { nil }) { _ in
            XCTFail("Signed-out sync must not call the writer")
        }
        XCTAssertFalse(store.upsertStart(ownerID: nil, scheduleId: schedule, dateKey: day, at: end))

        store.setActiveOwner(otherOwner)
        XCTAssertFalse(store.upsertStart(ownerID: owner, scheduleId: schedule, dateKey: day, at: end))
        XCTAssertFalse(store.markStop(ownerID: owner, scheduleId: schedule, dateKey: day, at: end))
        XCTAssertTrue(store.pendingRecords(ownerID: otherOwner).isEmpty)
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
        store.setActiveOwner(owner)
        XCTAssertEqual(store.pendingRecords(ownerID: owner).first?.actualStartAt, start)
        XCTAssertEqual(store.pendingRecords(ownerID: owner).first?.actualEndAt, end)
    }

    func testOwnerlessRecordIsNeitherSentNorReassigned() async throws {
        let directory = try makeDirectory()
        let store = WidgetRecordStore(directory: directory)
        let queueURL = directory.appendingPathComponent("widget-record-queue.json")
        let unknownRecord: [String: Any] = [
            "scheduleId": schedule, "dateKey": day,
            "actualStartAt": start.timeIntervalSinceReferenceDate,
            "actualEndAt": end.timeIntervalSinceReferenceDate,
        ]
        let original = try JSONSerialization.data(withJSONObject: [
            "activeOwnerID": owner,
            "records": [unknownRecord],
        ])
        try original.write(to: queueURL)

        store.setActiveOwner(owner)
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) { _ in
            XCTFail("A record without a creating account must not be sent")
        }
        XCTAssertFalse(store.upsertStart(ownerID: owner, scheduleId: schedule, dateKey: day, at: start))
        XCTAssertEqual(try Data(contentsOf: queueURL), original)
    }

    func testAccountSwitchDuringWriteKeepsCompletedRecordForRetry() async throws {
        let store = try makeStore()
        completeRecord(in: store, ownerID: owner)
        let nextSchedule = "next-test-schedule"
        XCTAssertTrue(store.upsertStart(ownerID: owner, scheduleId: nextSchedule, dateKey: day, at: start))
        XCTAssertTrue(store.markStop(ownerID: owner, scheduleId: nextSchedule, dateKey: day, at: end))
        var currentOwner = owner
        var writeOwners: [String] = []
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { currentOwner }) { pending in
            writeOwners.append(pending.ownerID)
            await Task.yield()
            currentOwner = self.otherOwner
            store.setActiveOwner(currentOwner)
        }
        XCTAssertEqual(writeOwners, [owner])
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
        XCTAssertTrue(store.pendingRecords(ownerID: otherOwner).isEmpty)

        currentOwner = owner
        store.setActiveOwner(currentOwner)
        XCTAssertEqual(store.pendingRecords(ownerID: owner).count, 2)
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { currentOwner }) { pending in
            writeOwners.append(pending.ownerID)
        }
        XCTAssertEqual(writeOwners, [owner, owner, owner])
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
    }

    func testFailedWriteRemainsPendingAndSuccessfulRetryRemovesIt() async throws {
        let store = try makeStore()
        completeRecord(in: store, ownerID: owner)
        let original = try XCTUnwrap(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day))
        var failedWrites = 0
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) { pending in
            XCTAssertEqual(pending, original)
            failedWrites += 1
            throw URLError(.networkConnectionLost)
        }
        XCTAssertEqual(failedWrites, 1)
        XCTAssertEqual(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day), original)

        var retries = 0
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) { pending in
            XCTAssertEqual(pending.actualEndAt, end)
            retries += 1
        }
        XCTAssertEqual(retries, 1)
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
    }

    func testCategoryRejectionRemovesPendingDisplayAndSkipsTwoLaterSyncs() async throws {
        for completed in [false, true] {
            let store = try makeStore()
            store.setActiveOwner(owner)
            XCTAssertTrue(store.upsertStart(ownerID: owner, scheduleId: schedule, dateKey: day, at: start))
            if completed {
                XCTAssertTrue(store.markStop(ownerID: owner, scheduleId: schedule, dateKey: day, at: end))
            }
            let original = try XCTUnwrap(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day))
            var writes: [WidgetPendingRecord] = []
            for _ in 0..<3 {
                await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) { pending in
                    writes.append(pending)
                    throw WidgetRecordSyncError.missingHistoryCategory
                }
                XCTAssertNil(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day))
            }
            XCTAssertEqual(writes, [original])
        }
    }

    func testAccountSwitchDuringCategoryRejectionKeepsBothOwnersRecords() async throws {
        let store = try makeStore()
        completeRecord(in: store, ownerID: otherOwner, from: start.addingTimeInterval(3600))
        let otherRecord = try XCTUnwrap(store.pendingRecord(ownerID: otherOwner, scheduleId: schedule, dateKey: day))
        completeRecord(in: store, ownerID: owner)
        let original = try XCTUnwrap(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day))
        var currentOwner = owner

        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { currentOwner }) { pending in
            XCTAssertEqual(pending, original)
            await Task.yield()
            // The auth observer can change before the App Group owner is updated.
            currentOwner = self.otherOwner
            throw WidgetRecordSyncError.missingHistoryCategory
        }

        XCTAssertEqual(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day), original)
        store.setActiveOwner(currentOwner)
        XCTAssertEqual(store.pendingRecord(ownerID: otherOwner, scheduleId: schedule, dateKey: day), otherRecord)
    }

    func testCategoryRejectionKeepsNewerOperationOnTheSameKey() async throws {
        for replaceStart in [false, true] {
            let store = try makeStore()
            store.setActiveOwner(owner)
            XCTAssertTrue(store.upsertStart(ownerID: owner, scheduleId: schedule, dateKey: day, at: start))
            let original = try XCTUnwrap(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day))
            let laterStart = end.addingTimeInterval(60)
            await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) { pending in
                XCTAssertEqual(pending, original)
                await Task.yield()
                if replaceStart {
                    XCTAssertTrue(store.upsertStart(ownerID: self.owner, scheduleId: self.schedule,
                                                    dateKey: self.day, at: laterStart))
                } else {
                    XCTAssertTrue(store.markStop(ownerID: self.owner, scheduleId: self.schedule,
                                                  dateKey: self.day, at: self.end))
                }
                throw WidgetRecordSyncError.missingHistoryCategory
            }

            let newer = try XCTUnwrap(store.pendingRecord(ownerID: owner, scheduleId: schedule, dateKey: day))
            if replaceStart {
                XCTAssertNotEqual(newer.id, original.id)
                XCTAssertEqual(newer.actualStartAt, laterStart)
                XCTAssertNil(newer.actualEndAt)
            } else {
                XCTAssertEqual(newer.id, original.id)
                XCTAssertEqual(newer.actualEndAt, end)
            }
            var retried: [WidgetPendingRecord] = []
            await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) {
                retried.append($0)
            }
            XCTAssertEqual(retried, [newer])
        }
    }

    func testRunningRecordCanStopAfterFirstSync() async throws {
        let store = try makeStore()
        store.setActiveOwner(owner)
        XCTAssertTrue(store.upsertStart(ownerID: owner, scheduleId: schedule, dateKey: day, at: start))
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) { pending in
            XCTAssertEqual(pending.actualStartAt, start)
            XCTAssertNil(pending.actualEndAt)
        }
        XCTAssertEqual(store.pendingRecords(ownerID: owner).count, 1)
        XCTAssertTrue(store.markStop(ownerID: owner, scheduleId: schedule, dateKey: day, at: end))
        var writtenEnd: Date?
        await WidgetRecordSyncService.reconcilePendingRecords(store: store, currentOwner: { owner }) {
            writtenEnd = $0.actualEndAt
        }
        XCTAssertEqual(writtenEnd, end)
        XCTAssertTrue(store.pendingRecords(ownerID: owner).isEmpty)
    }

    private func makeStore() throws -> WidgetRecordStore {
        WidgetRecordStore(directory: try makeDirectory())
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func completeRecord(in store: WidgetRecordStore, ownerID: String, from timestamp: Date? = nil) {
        let timestamp = timestamp ?? start
        store.setActiveOwner(ownerID)
        XCTAssertTrue(store.upsertStart(ownerID: ownerID, scheduleId: schedule, dateKey: day, at: timestamp))
        XCTAssertTrue(store.markStop(ownerID: ownerID, scheduleId: schedule, dateKey: day, at: timestamp.addingTimeInterval(90)))
    }
}

/// ウィジェットとLive Activityが、別の表示での操作や日付の変化に気づかないまま記録を壊さないことを確かめる
/// （詳細設計13-7）。
@MainActor
final class WidgetRecordProtectionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_795_126_400)

    private func makeStore() throws -> WidgetRecordStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let store = WidgetRecordStore(directory: directory)
        store.setActiveOwner("o")
        return store
    }

    private func entry(_ day: String, _ from: String, _ to: String, status: RecordStatus = .notStarted) -> WidgetScheduleEntry {
        WidgetScheduleEntry(scheduleId: "s", dateKey: day, startTime: from, endTime: to, title: "朝活", isProtectedTime: true,
                            recordStatus: status, actualStartAt: nil, actualEndAt: nil, ownerID: "o")
    }

    private func date(_ day: String, _ hour: Int) throws -> Date {
        let base = try XCTUnwrap(Date.mockDateFormatter.date(from: day))
        return try XCTUnwrap(Calendar.current.date(byAdding: .hour, value: hour, to: base))
    }

    func testASecondStopAndAStaleStartKeepTheFinishedRecord() throws {
        let store = try makeStore()
        XCTAssertTrue(store.upsertStart(ownerID: "o", scheduleId: "s", dateKey: "d", at: start, replacingExisting: false))
        XCTAssertTrue(store.markStop(ownerID: "o", scheduleId: "s", dateKey: "d", at: start.addingTimeInterval(1800)))
        XCTAssertFalse(store.markStop(ownerID: "o", scheduleId: "s", dateKey: "d", at: start.addingTimeInterval(2400)))
        XCTAssertFalse(store.upsertStart(ownerID: "o", scheduleId: "s", dateKey: "d", at: start.addingTimeInterval(3000), replacingExisting: false))
        XCTAssertEqual(store.pendingRecords(ownerID: "o").map(\.actualEndAt), [start.addingTimeInterval(1800)])
        XCTAssertTrue(store.upsertStart(ownerID: "o", scheduleId: "s", dateKey: "d", at: start.addingTimeInterval(3600)), "アプリ内の記録し直しは置き換える")
    }

    func testYesterdaysOccurrenceIsHiddenAndCannotBeStarted() throws {
        let yesterday = entry("2026-12-25", "07:00", "07:30")
        let overnight = entry("2026-12-25", "23:00", "02:00")
        let running = entry("2026-12-25", "07:00", "07:30", status: .inProgress)
        let morning = try date("2026-12-26", 8), night = try date("2026-12-26", 1)
        XCTAssertFalse(yesterday.isShown(at: morning))
        XCTAssertTrue(overnight.isShown(at: night))
        XCTAssertTrue(running.isShown(at: morning), "計測中の回は終えられるように残す")
        XCTAssertFalse(WidgetScheduleEntry.canStart(dateKey: "2026-12-25", interval: yesterday.interval, now: morning))
        XCTAssertTrue(WidgetScheduleEntry.canStart(dateKey: "2026-12-25", interval: overnight.interval, now: night))
        XCTAssertTrue(WidgetScheduleEntry.canStart(dateKey: "2026-12-26", interval: nil, now: morning))
    }

    func testLiveActivityTextNeverContainsTitlePledgeOrOwner() throws {
        let attributes = TimeManagerActivityAttributes(title: "SECRET-TITLE", scheduleId: "s", dateKey: "2026-12-29", ownerID: "SECRET-OWNER")
        let state = TimeManagerActivityAttributes.ContentState(scheduledStartAt: Date(), scheduledEndAt: Date(), pledge: "SECRET-PLEDGE",
                                                               recordStatus: .notStarted, actualStartAt: nil, actualEndAt: nil)
        var dumped = ""
        dump(attributes, to: &dumped)
        dump(state, to: &dumped)
        for text in ["\(attributes)", String(describing: Optional(attributes)), String(reflecting: attributes),
                     "\(state)", String(describing: Optional(state)), dumped] {
            XCTAssertFalse(text.contains("SECRET"), text)
        }
        let decoded = try JSONDecoder().decode(TimeManagerActivityAttributes.self, from: JSONEncoder().encode(attributes))
        XCTAssertEqual(decoded.title, "SECRET-TITLE")
        XCTAssertEqual(decoded.ownerID, "SECRET-OWNER")
    }

    /// アプリを新しくしたとき、動いている途中の表示を読めなくしない
    func testLiveActivityStateFromTheOldVersionStillReads() throws {
        let old = Data(#"{"scheduledStartAt":0,"scheduledEndAt":60,"recordStatus":"inProgress"}"#.utf8)
        let state = try JSONDecoder().decode(TimeManagerActivityAttributes.ContentState.self, from: old)
        XCTAssertNil(state.needsCode)
        XCTAssertEqual(state.recordStatus, .inProgress)
    }

    func testTimelineSwitchesAtMidnightAndWhenEventsEnd() throws {
        let now = try date("2026-12-26", 6)
        let dates = WidgetScheduleEntry.timelineDates(for: [entry("2026-12-26", "07:00", "08:00"), entry("2026-12-27", "07:00", "08:00")], now: now)
        XCTAssertEqual(dates.first, now)
        XCTAssertTrue(dates.contains(try date("2026-12-26", 8)))
        XCTAssertTrue(dates.contains(try date("2026-12-27", 0)))
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertEqual(dates.count, 8)
    }

    /// 予定より早く始めても、ロック画面の残り時間がアプリと同じだけ減る
    func testCountdownStartsAtTheEarlierOfPlannedAndActualStart() {
        let start = Date(timeIntervalSince1970: 1_800_000_000), end = start.addingTimeInterval(3_600)
        func state(_ actual: Date?) -> TimeManagerActivityAttributes.ContentState {
            .init(scheduledStartAt: start, scheduledEndAt: end, pledge: nil, recordStatus: .inProgress, actualStartAt: actual, actualEndAt: nil)
        }
        XCTAssertEqual(state(start.addingTimeInterval(-180)).countdownRange, start.addingTimeInterval(-180)...end)
        XCTAssertEqual(state(start.addingTimeInterval(180)).countdownRange, start...end)
        XCTAssertEqual(state(nil).countdownRange, start...end)
    }

    /// 始まる前の表示は、開始の時刻に「過ぎた」へ切り替わる（詳細設計17-4）
    func testActivityChangesItsFaceAtTheStart() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func state(_ status: RecordStatus) -> TimeManagerActivityAttributes.ContentState {
            .init(scheduledStartAt: start, scheduledEndAt: start.addingTimeInterval(3_600), pledge: nil, recordStatus: status, actualStartAt: nil, actualEndAt: nil)
        }
        XCTAssertTrue(state(.notStarted).isBeforeStart(at: start.addingTimeInterval(-1)))
        XCTAssertEqual(state(.notStarted).staleDate(at: start.addingTimeInterval(-600)), start)
        XCTAssertFalse(state(.notStarted).isBeforeStart(at: start))
        XCTAssertNil(state(.notStarted).staleDate(at: start), "過ぎた後に、過去の時刻を渡さない")
        XCTAssertNil(state(.inProgress).staleDate(at: start.addingTimeInterval(-600)), "早めに始めたら、切り替えない")
        let scores = [state(.inProgress).relevance(at: start), state(.notStarted).relevance(at: start), state(.notStarted).relevance(at: start.addingTimeInterval(-1))]
        XCTAssertEqual(scores, scores.sorted(by: >), "計測中、過ぎたもの、始まる前の順に出す")
    }

    /// アプリで始めた回の始め方は、送り直しても消えない（FR-30）
    func testPendingStartKeepsHowItWasStarted() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = WidgetPendingRecord(id: UUID(), ownerID: "o", scheduleId: "s", dateKey: "2026-12-31", actualStartAt: start, startMethod: .withoutCode)
        XCTAssertEqual(try JSONDecoder().decode(WidgetPendingRecord.self, from: JSONEncoder().encode(pending)), pending)
        XCTAssertEqual(WidgetRecordSyncService.overlay(records: [], pending: [pending]).first?.startMethod, .withoutCode)
        let old = Data(#"{"id":"\#(UUID().uuidString)","ownerID":"o","scheduleId":"s","dateKey":"d","actualStartAt":0}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(WidgetPendingRecord.self, from: old).startMethod, "前の版が残した保留も読める")
    }

    func testRecordReadsUnknownStartMethodAsNone() throws {
        func record(_ method: String) throws -> Record {
            try JSONDecoder().decode(Record.self, from: Data(#"{"scheduleId":"s","date":"2026-12-31","status":"inProgress"\#(method)}"#.utf8))
        }
        XCTAssertNil(try record("").startMethod)
        XCTAssertEqual(try record(#","startMethod":"code""#).startMethod, .code)
        XCTAssertNil(try record(#","startMethod":"later""#).startMethod, "知らない値で、記録ごと消えない")
    }
}
