import XCTest
import CoreGraphics
#if canImport(TimeManager)
@testable import TimeManager
#endif

final class ScheduleReturnMotionTests: XCTestCase {
    func testHomeRetapUsesOuterScrollBeforeChangingDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 8)))
        let previous = today.addingTimeInterval(-3 * 86_400)
        let future = today.addingTimeInterval(2 * 86_400)
        let destination = ScheduleReturnGeometry.offset(target: CGRect(x: 0, y: 0, width: 390, height: 800),
            boundsHeight: 400, contentHeight: 800, topInset: 10, bottomInset: 20, centered: false)
        let below = ScheduleReturnGeometry.hasReachedTop(currentOffset: 20, destinationOffset: destination)
        let top = ScheduleReturnGeometry.hasReachedTop(currentOffset: -9.5, destinationOffset: destination)

        XCTAssertFalse(below)
        XCTAssertTrue(top)
        XCTAssertTrue(ScheduleReturnGeometry.hasReachedTop(currentOffset: -14, destinationOffset: destination))
        XCTAssertEqual(HomeDayReturnAction(atTop: below, displayedDate: previous, today: today, calendar: calendar), .scrollToTop)
        XCTAssertEqual(HomeDayReturnAction(atTop: top, displayedDate: previous, today: today, calendar: calendar), .showToday(direction: 1))
        XCTAssertEqual(HomeDayReturnAction(atTop: top, displayedDate: future, today: today, calendar: calendar), .showToday(direction: -1))
        XCTAssertEqual(HomeDayReturnAction(atTop: top, displayedDate: today.addingTimeInterval(3600), today: today, calendar: calendar), .none)
    }

    func testHomeSlideUsesActualWidthAndMatchingNewLayoutOnce() throws {
        for direction in [1, -1] {
            var flow = HomeDaySlideFlow()
            flow.begin(targetKey: "new", direction: direction)
            XCTAssertNil(flow.start(key: "old", width: 390))
            XCTAssertNil(flow.start(key: "new", width: 0))
            XCTAssertNil(flow.start(key: "new", width: .infinity))
            let request = try XCTUnwrap(flow.start(key: "new", width: 390))
            XCTAssertNil(flow.start(key: "new", width: 390))
            let start = flow.offsets(width: 390, progress: 0)
            let end = flow.offsets(width: 390, progress: 1)
            XCTAssertEqual(start.old, 0)
            XCTAssertEqual(start.new, CGFloat(direction) * 390)
            XCTAssertEqual(end.old, -CGFloat(direction) * 390)
            XCTAssertEqual(end.new, 0)
            XCTAssertTrue(flow.finish(request))
            XCTAssertNil(flow.targetKey)
            XCTAssertFalse(flow.finish(request))
        }
    }

    func testHomeSlideCancellationAndLatestCompletion() throws {
        var flow = HomeDaySlideFlow()
        flow.begin(targetKey: "first", direction: 1)
        let first = try XCTUnwrap(flow.start(key: "first", width: 430))
        flow.cancel()
        XCTAssertFalse(flow.finish(first))
        flow.begin(targetKey: "latest", direction: -1)
        let latest = try XCTUnwrap(flow.start(key: "latest", width: 430))
        XCTAssertFalse(flow.finish(first))
        XCTAssertEqual(flow.targetKey, "latest")
        XCTAssertEqual(flow.offsets(width: 430, progress: 0.5).new, -215)
        XCTAssertTrue(flow.finish(latest))
    }

    func testNativeRetapTicketIsLatestProgramCurrentAndConsumedOnce() {
        var gate = NativeTabReturnGate()
        let old = gate.begin(programRevision: 1, index: 1)
        let latest = gate.begin(programRevision: 1, index: 1)
        XCTAssertFalse(gate.consume(old, programRevision: 1, selectedIndex: 1))
        XCTAssertFalse(gate.consume(latest, programRevision: 2, selectedIndex: 1))
        XCTAssertFalse(gate.consume(latest, programRevision: 1, selectedIndex: 0))
        XCTAssertTrue(gate.consume(latest, programRevision: 1, selectedIndex: 1))
        XCTAssertFalse(gate.consume(latest, programRevision: 1, selectedIndex: 1))
        let cancelled = gate.begin(programRevision: 2, index: 0)
        gate.cancel()
        XCTAssertFalse(gate.consume(cancelled, programRevision: 2, selectedIndex: 0))
    }

    func testCalendarStagesReduceMotionAndCancellation() {
        var flow = CalendarReturnFlow()
        let request = flow.begin(direction: 1, monthVisible: false, reduceMotion: false)
        XCTAssertEqual(flow.phase, .revealingMonth)
        XCTAssertFalse(flow.advance(request, from: .slidingMonth))
        XCTAssertTrue(flow.advance(request, from: .revealingMonth))
        XCTAssertEqual(flow.phase, .slidingMonth)
        XCTAssertTrue(flow.advance(request, from: .slidingMonth))
        XCTAssertEqual(flow.phase, .focusingHeading)
        flow.cancel()
        XCTAssertFalse(flow.advance(request, from: .focusingHeading))
        _ = flow.begin(direction: 0, monthVisible: false, reduceMotion: false)
        XCTAssertEqual(flow.phase, .focusingHeading)
        _ = flow.begin(direction: -1, monthVisible: true, reduceMotion: false)
        XCTAssertEqual(flow.phase, .slidingMonth)
        let reduced = flow.begin(direction: -1, monthVisible: false, reduceMotion: true)
        XCTAssertEqual(flow.phase, .focusingHeading)
        XCTAssertTrue(flow.advance(reduced, from: .focusingHeading))
        XCTAssertEqual(flow.phase, .idle)
    }

    func testCalendarMonthDirectionAndScrollClamping() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9)))
        let previous = try XCTUnwrap(calendar.date(byAdding: .month, value: -2, to: today))
        let future = try XCTUnwrap(calendar.date(byAdding: .month, value: 2, to: today))
        XCTAssertEqual(CalendarReturnFlow.direction(from: previous, to: today, calendar: calendar), 1)
        XCTAssertEqual(CalendarReturnFlow.direction(from: future, to: today, calendar: calendar), -1)
        XCTAssertEqual(CalendarReturnFlow.direction(from: today, to: today, calendar: calendar), 0)
        let bounds = CGRect(x: 0, y: 100, width: 390, height: 400)
        XCTAssertTrue(ScheduleReturnGeometry.monthIsVisible(CGRect(x: 0, y: 100, width: 390, height: 100), in: bounds))
        XCTAssertFalse(ScheduleReturnGeometry.monthIsVisible(CGRect(x: 390, y: 100, width: 390, height: 100), in: bounds))
        XCTAssertEqual(ScheduleReturnGeometry.offset(target: CGRect(x: 0, y: 0, width: 390, height: 100), boundsHeight: 400, contentHeight: 200, topInset: 10, bottomInset: 20, centered: false), -10)
        XCTAssertEqual(ScheduleReturnGeometry.offset(target: CGRect(x: 0, y: 1000, width: 390, height: 100), boundsHeight: 400, contentHeight: 1200, topInset: 10, bottomInset: 20, centered: false), 820)
    }
}

#if canImport(TimeManager)
@MainActor
final class ScheduleReturnRouterTests: XCTestCase {
    func testNativeSelectionAndSameTabProgramRequestHaveDifferentRevisions() {
        let router = TabRouter()
        let initial = router.programmaticSelectionRevision
        router.selectFromNativeUser(.calendar)
        XCTAssertEqual(router.selectedTab, .calendar)
        XCTAssertEqual(router.programmaticSelectionRevision, initial)
        router.selectedTab = .calendar
        XCTAssertEqual(router.programmaticSelectionRevision, initial + 1)
        router.selectedTab = .home
        XCTAssertEqual(router.programmaticSelectionRevision, initial + 2)
    }
}
#endif
