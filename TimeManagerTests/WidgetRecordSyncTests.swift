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
