import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// アプリ休みの画面の計算（基本設計12-1「アプリ休み」）
final class LockListTests: XCTestCase {
    /// 2027-01-01は金曜日
    private func day(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)))
    }

    private func span(_ targets: Set<String>, _ start: Date, _ end: Date) -> LockRelease.Span<String> {
        LockRelease.Span(targets: targets, interval: DateInterval(start: start, end: end))
    }

    // MARK: - 次に使える時刻

    func testOverlappingAndConnectedLocksAreCountedAsOne() throws {
        let spans = [span(["Y", "N"], try day(1, 20), try day(1, 23)),
                     span(["Y"], try day(1, 22, 30), try day(2, 6)),
                     // 上限を使い切った分は0時まで。夜の休みにつながる
                     span(["G"], try day(1, 18), try day(2)), span(["G"], try day(1, 22, 30), try day(2, 6)),
                     // すぐ後に始まる休みも、間に使える時間がないのでつなげる
                     span(["N"], try day(1, 23), try day(1, 23, 30))]
        let entries = LockRelease.entries(spans, at: try day(1, 20, 50))
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: entries.map { ($0.target, $0.until) }),
                       ["Y": try day(2, 6), "G": try day(2, 6), "N": try day(1, 23, 30)])
        XCTAssertEqual(entries.first?.target, "N", "早く使えるものから並べる")
    }

    func testOnlyRunningLocksAreListed() throws {
        let spans = [span(["A"], try day(1, 9), try day(1, 12)), span(["B"], try day(1, 13), try day(1, 15))]
        XCTAssertEqual(LockRelease.entries(spans, at: try day(1, 12)).count, 0, "終わりの時刻ちょうどは、もう使える")
        XCTAssertEqual(LockRelease.entries(spans, at: try day(1, 9)).map(\.target), ["A"])
        // 間が空く休みはつなげない
        XCTAssertEqual(LockRelease.entries([span(["A"], try day(1, 9), try day(1, 12)), span(["A"], try day(1, 12, 1), try day(1, 15))], at: try day(1, 10)).first?.until,
                       try day(1, 12))
        XCTAssertEqual(LockRelease.entries([LockRelease.Span<String>](), at: try day(1)).count, 0)
    }

    func testUsedUpLimitLastsWhileTheNextDaysAreClosed() throws {
        let now = try day(1, 20, 50)
        func end(_ closed: Set<Weekday>) -> Date { LockRelease.usedUp(at: now, closedDays: closed).end }
        XCTAssertEqual(end([]), try day(2), "ふつうの上限は、日付が変われば使える")
        XCTAssertEqual(end([.fri]), try day(2), "今日だけ0分")
        XCTAssertEqual(end([.fri, .sat, .sun]), try day(4), "土日も0分なら、月曜から")
        XCTAssertEqual(end(Set(Weekday.allCases)), try day(9))
        let everyDay = LockRelease.text(end(Set(Weekday.allCases)), now: now)
        XCTAssertEqual([everyDay.time, everyDay.day], ["毎日", "休み"])
    }

    func testReleaseTextAddsTheDay() throws {
        let now = try day(1, 20, 50)
        func text(_ date: Date) -> [String?] { let text = LockRelease.text(date, now: now); return [text.time, text.day] }
        XCTAssertEqual(text(try day(1, 23)), ["〜23:00", nil])
        XCTAssertEqual(text(try day(2)), ["〜0:00", "あす"])
        XCTAssertEqual(text(try day(2, 6)), ["〜6:00", "あす"])
        XCTAssertEqual(text(try day(4, 12, 5)), ["〜12:05", "1/4"])
    }

    // MARK: - 1件の状態

    func testRowStateFollowsTheClock() throws {
        let interval = [DateInterval(start: try day(1, 20), end: try day(1, 23))]
        XCTAssertEqual(LockRowState(interval, at: try day(1, 19)).phase, .upcoming)
        let running = LockRowState(interval, at: try day(1, 21))
        XCTAssertEqual(running.phase, .running)
        XCTAssertEqual(running.fraction, 1.0 / 3, accuracy: 0.001)
        XCTAssertFalse(running.isDimmed)
        let finished = LockRowState(interval, at: try day(1, 23))
        XCTAssertEqual(finished.phase, .finished)
        XCTAssertEqual(finished.fraction, 1)
        XCTAssertTrue(finished.isDimmed)
    }

    func testRowStateForNightLock() throws {
        let every = LockDay.repeating(start: "22:30", end: "06:00", weekdays: Set(Weekday.allCases), around: try day(1, 1), days: -1...7)
        let atNight = LockRowState(every, at: try day(1, 1))
        XCTAssertEqual(atNight.phase, .running, "前の日の夜から続く分")
        XCTAssertEqual(atNight.start, try day(0, 22, 30))
        let morning = LockRowState(every, at: try day(1, 9))
        XCTAssertEqual(morning.phase, .upcoming, "朝に終わっていても、今夜の分を待つ")
        XCTAssertEqual(morning.start, try day(1, 22, 30))
    }

    func testRowStateOnOtherDays() throws {
        // 土曜だけの休みを、金曜に見る
        let saturday = LockDay.repeating(start: "09:00", end: "12:00", weekdays: [.sat], around: try day(1, 10), days: -1...7)
        let state = LockRowState(saturday, at: try day(1, 10))
        XCTAssertEqual(state.phase, .notToday)
        XCTAssertEqual(state.start, try day(2, 9))
        XCTAssertEqual(LockRowState([], at: try day(1, 10)).start, .distantFuture)
        // 木曜の夜だけの休みが、金曜の朝に終わった後
        let thursday = LockDay.repeating(start: "22:00", end: "06:00", weekdays: [.thu], around: try day(1, 10), days: -1...7)
        XCTAssertEqual(LockRowState(thursday, at: try day(1, 10)).phase, .finished)
    }

    // MARK: - 並べ替え

    func testLimitOrder() {
        let ids = (0..<5).map { _ in UUID() }
        let items = [(id: ids[0], minutes: 90, isLocked: false, isToday: true), (id: ids[1], minutes: 15, isLocked: false, isToday: false),
                     (id: ids[2], minutes: 120, isLocked: true, isToday: true), (id: ids[3], minutes: 30, isLocked: false, isToday: true),
                     (id: ids[4], minutes: 30, isLocked: false, isToday: true)]
        XCTAssertEqual(LockSort.soon.limits(items), [ids[2], ids[3], ids[4], ids[0], ids[1]])
        XCTAssertEqual(LockSort.made.limits(items), ids)
    }

    func testTimeOrder() throws {
        let items = [(item: "夜", start: try day(1, 22)), (item: "朝", start: try day(1, 9)), (item: "朝2", start: try day(1, 9)), (item: "なし", start: Date.distantFuture)]
        XCTAssertEqual(LockSort.soon.times(items), ["朝", "朝2", "夜", "なし"])
        XCTAssertEqual(LockSort.made.times(items), ["夜", "朝", "朝2", "なし"])
    }
}
