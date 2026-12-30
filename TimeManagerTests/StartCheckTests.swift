import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// 約束を始めるときの読み取りと、60秒の待ち（FR-30・詳細設計15-4）
final class StartCheckTests: XCTestCase {
    private let paste = PromiseCode(name: "歯磨き粉", kind: "org.gs1.EAN-13", value: "4901234567894")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testOnlyTheRegisteredItemMatches() {
        let check = StartCheck(code: paste)
        XCTAssertTrue(check.matches(kind: "org.gs1.EAN-13", value: "4901234567894"))
        XCTAssertFalse(check.matches(kind: "org.gs1.EAN-13", value: "4901234567801"), "違う物")
        XCTAssertFalse(check.matches(kind: "org.iso.QRCode", value: "4901234567894"), "数字が同じでも、種類の違うコードは別の物")
        XCTAssertFalse(check.matches(kind: "org.gs1.EAN-13", value: ""))
    }

    func testStartingWithoutTheCodeNeedsAFullMinute() {
        var check = StartCheck(code: paste)
        XCTAssertNil(check.secondsLeft(at: start), "待ち始めるまでは数えない")
        XCTAssertFalse(check.canStartWithoutCode(at: start.addingTimeInterval(600)))
        check.beginWaiting(at: start)
        XCTAssertEqual(check.secondsLeft(at: start), 60)
        XCTAssertEqual(check.secondsLeft(at: start.addingTimeInterval(0.4)), 60)
        XCTAssertEqual(check.secondsLeft(at: start.addingTimeInterval(59.2)), 1)
        XCTAssertFalse(check.canStartWithoutCode(at: start.addingTimeInterval(59.9)))
        XCTAssertEqual(check.secondsLeft(at: start.addingTimeInterval(60)), 0)
        XCTAssertTrue(check.canStartWithoutCode(at: start.addingTimeInterval(60)))
    }

    func testLeavingRestartsTheMinuteAndPressingAgainDoesNot() {
        var check = StartCheck(code: paste)
        check.beginWaiting(at: start)
        check.beginWaiting(at: start.addingTimeInterval(30))
        XCTAssertEqual(check.secondsLeft(at: start.addingTimeInterval(30)), 30, "もう一度押しても延びない")
        check.reset()
        XCTAssertNil(check.secondsLeft(at: start.addingTimeInterval(90)))
        check.beginWaiting(at: start.addingTimeInterval(90))
        XCTAssertFalse(check.canStartWithoutCode(at: start.addingTimeInterval(120)))
        XCTAssertEqual(check.secondsLeft(at: start.addingTimeInterval(60)), 60, "時計が戻っても、60秒より長くは待たせない")
    }

    func testStartRequestSurvivesTheURL() throws {
        let request = StartRequest(scheduleId: "applied_A-1_B-2_mon", dateKey: "2026-12-31")
        XCTAssertEqual(StartRequest(url: request.url), request)
        for text in ["timemanager://start", "timemanager://start?schedule=a", "timemanager://start?schedule=&day=2026-12-31",
                     "timemanager://stop?schedule=a&day=2026-12-31", "https://start?schedule=a&day=2026-12-31", "timemanager://start?schedule=a&day=today"] {
            XCTAssertNil(StartRequest(url: try XCTUnwrap(URL(string: text))), text)
        }
    }

    /// 読んだ値は、文字列にしたときに出さない（NF-04）
    func testCodeValueIsNotPrinted() {
        let support = PromiseSupport(nag: nil, code: paste)
        for text in ["\(paste)", String(reflecting: paste), "\(support)", String(reflecting: support), String(describing: Optional(paste))] {
            XCTAssertFalse(text.contains("4901234567894"), text)
        }
        var dumped = ""
        dump(paste, to: &dumped)
        XCTAssertFalse(dumped.contains("4901234567894"), dumped)
    }

    /// 古い表示や古い通知の「開始」では、読まずに記録しない
    func testOldButtonsCannotSkipTheCode() {
        func entry(_ needsCode: Bool?) -> WidgetScheduleEntry {
            WidgetScheduleEntry(scheduleId: "s", dateKey: "2026-12-31", startTime: "22:30", endTime: "23:30", title: "寝る準備",
                                isProtectedTime: true, recordStatus: .notStarted, needsCode: needsCode)
        }
        let now = Date.mockDateFormatter.date(from: "2026-12-31")!.addingTimeInterval(22 * 3600)
        XCTAssertFalse(WidgetScheduleEntry.canStart(entry(true), dateKey: "2026-12-31", now: now))
        XCTAssertTrue(WidgetScheduleEntry.canStart(entry(false), dateKey: "2026-12-31", now: now))
        XCTAssertTrue(WidgetScheduleEntry.canStart(entry(nil), dateKey: "2026-12-31", now: now), "前の版が書いた一覧")
    }
}
