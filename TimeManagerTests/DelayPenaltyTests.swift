import XCTest
@testable import TimeManager

/// 未実施の減点と、ロックを外した日の扱い（詳細設計14-5）
final class DelayPenaltyTests: XCTestCase {
    func testMissingIsNeverCheaperThanTheLargestDelayOfTheDay() {
        XCTAssertEqual(DelayPenalty.missedMinutes(configured: 60, completedDelays: [90, 5]), 90)
        XCTAssertEqual(DelayPenalty.missedMinutes(configured: 60, completedDelays: [20]), 60)
        XCTAssertEqual(DelayPenalty.missedMinutes(configured: 60, completedDelays: []), 60)
    }

    // MARK: - ロックを外した日

    func testRevocationIsLoggedOncePerDayAndRestoredOnce() {
        var log = AppLockRevocationLog()
        XCTAssertFalse(log.update(isApproved: true, isDenied: false, today: "2026-12-24"))
        log.update(isApproved: false, isDenied: true, today: "2026-12-25")
        log.update(isApproved: false, isDenied: true, today: "2026-12-25")
        log.update(isApproved: false, isDenied: true, today: "2026-12-26")
        XCTAssertEqual(log.days, ["2026-12-26", "2026-12-25"])
        XCTAssertTrue(log.isRevoked)

        XCTAssertTrue(log.update(isApproved: true, isDenied: false, today: "2026-12-26"))
        XCTAssertFalse(log.isRevoked)
        XCTAssertFalse(log.update(isApproved: true, isDenied: false, today: "2026-12-26"), "戻ったことを知らせるのは1回だけ")
        XCTAssertTrue(log.isPenalized(yesterday: "2026-12-26"), "戻した翌日に1回分を引く")
        XCTAssertFalse(log.isPenalized(yesterday: "2026-12-27"))
        XCTAssertFalse(log.isPenalized(yesterday: "2026-12-25"), "戻した当日の上限は変えない")
    }

    func testRefusingTheFirstRequestIsNotARevocation() {
        var log = AppLockRevocationLog()
        log.update(isApproved: false, isDenied: true, today: "2026-12-25")
        XCTAssertFalse(log.isRevoked)
        XCTAssertTrue(log.days.isEmpty)
    }

    func testUnknownStatusChangesNothing() {
        var log = AppLockRevocationLog()
        log.update(isApproved: true, isDenied: false, today: "2026-12-24")
        let approved = log
        XCTAssertFalse(log.update(isApproved: false, isDenied: false, today: "2026-12-25"))
        XCTAssertEqual(log, approved)
    }

    func testOldDaysAreDropped() {
        var log = AppLockRevocationLog()
        log.update(isApproved: true, isDenied: false, today: "d0")
        for index in 1...70 { log.update(isApproved: false, isDenied: true, today: "d\(index)") }
        XCTAssertEqual(log.days.count, 60)
        XCTAssertEqual(log.days.first, "d70")
    }

    // MARK: - 文

    func testStatusTextSeparatesTheReasons() {
        XCTAssertEqual(AppLockStatusText.usageLimit(allowance: 100, isReached: false, subtractsDelay: true), "今日は100分まで使えます")
        XCTAssertEqual(AppLockStatusText.usageLimit(allowance: 100, isReached: true, subtractsDelay: true), "今日の100分を使い切りました")
        XCTAssertEqual(AppLockStatusText.usageLimit(allowance: 0, isReached: true, subtractsDelay: true), "きのうの遅れで、今日は使えません")
        XCTAssertEqual(AppLockStatusText.usageLimit(allowance: nil, isReached: false, subtractsDelay: true), "今日は対象の曜日ではありません")
    }

    func testCardShowsTheReductionFromTheDecidedLimit() {
        XCTAssertEqual(AppLockStatusText.reduction(base: 60, allowance: 40, subtractsDelay: true), "きのうの遅れで、20分へっています")
        XCTAssertEqual(AppLockStatusText.reduction(base: 60, allowance: 0, subtractsDelay: true), "きのうの遅れで、60分へっています")
        XCTAssertEqual(AppLockStatusText.reduction(base: 60, allowance: 60, subtractsDelay: true), "きのうの遅れは引かれていません")
        XCTAssertNil(AppLockStatusText.reduction(base: 60, allowance: 60, subtractsDelay: false))
    }

    func testWeekdaysAreShownInShortWords() {
        XCTAssertEqual(AppLockStatusText.weekdays(Set(Weekday.allCases)), "毎日")
        XCTAssertEqual(AppLockStatusText.weekdays([.mon, .tue, .wed, .thu, .fri]), "月〜金")
        XCTAssertEqual(AppLockStatusText.weekdays([.sun, .sat]), "土・日")
        XCTAssertEqual(AppLockStatusText.weekdays([.fri, .tue]), "火・金")
    }

    func testFormulaIsShownOnlyWhenItMatchesTheLimit() {
        XCTAssertEqual(AppLockStatusText.formula(base: 120, delay: 20, allowance: 100), "120分 − きのうの遅れ 20分")
        XCTAssertEqual(AppLockStatusText.formula(base: 120, delay: 180, allowance: 0), "120分 − きのうの遅れ 180分")
        XCTAssertEqual(AppLockStatusText.formula(base: 120, delay: 60, allowance: 100), "今日最初に開いたときの記録で決まっています")
    }
}
