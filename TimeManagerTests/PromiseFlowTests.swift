import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// 予定の設定の流れの図と、「今日」と「明日から」の比べ方（基本設計12-1）
final class PromiseFlowTests: XCTestCase {
    private let paste = PromiseCode(name: "歯磨き粉", kind: "ean13", value: "111")

    private func promise(_ start: String = "22:30", _ end: String = "23:30", support: PromiseSupport? = nil,
                         pre: [Int] = [10], follow: [Int] = [5]) -> Schedule {
        Schedule(id: "s", title: "寝る準備", startTime: start, endTime: end, repeatType: .weekly, repeatDays: [.fri, .mon, .tue, .wed, .thu],
                 categoryId: "c", isProtectedTime: true, preNotifyMinutesList: pre, followUpMinutesList: follow, support: support)
    }

    func testFlowShowsWhatHappensAndWhen() {
        let flow = PromiseFlow(promise(support: PromiseSupport(nag: .standard, code: paste, lock: PromiseLock(until: "06:00"))))
        XCTAssertEqual(flow.steps.map(\.kind), [.notice, .start, .nag, .end, .followUp])
        XCTAssertEqual(flow.steps.map(\.time), ["22:20", "22:30", "22:35", "23:30", "23:35"])
        XCTAssertEqual(flow.steps.map(\.text), ["10分前", "開始", "5分おき", "ストップ", "確認"])
        XCTAssertEqual(flow.nagTimes, 6)
        XCTAssertEqual(flow.lockEnd, "6:00")
        XCTAssertTrue(flow.needsCode)
        XCTAssertEqual(flow.description, "平日、22:30に始まります。10分前に知らせます。始めるまで、5分おきに6回まで知らせます。"
            + "歯磨き粉のバーコードを読むと、開始になります。終わりの5分後にも知らせます。22:30から6:00まで、選んだアプリを使えなくします。")
    }

    func testFlowLeavesOutWhatIsOffAndWrapsAtMidnight() {
        let flow = PromiseFlow(promise("00:05", "00:35", support: PromiseSupport(nag: nil), pre: [10, 30], follow: []))
        XCTAssertEqual(flow.steps.map(\.time), ["23:35", "0:05", "0:35"])
        XCTAssertEqual(flow.steps.first?.text, "30分前・10分前")
        XCTAssertEqual(flow.nagTimes, 0)
        XCTAssertNil(flow.lockEnd)
        XCTAssertFalse(flow.description.contains("分おき"))
        XCTAssertTrue(flow.description.contains("30分前と10分前に"))
    }

    /// 終わりの時刻から後は鳴らないので、図にも出さない
    func testFlowShowsOnlyTheNagsThatActuallyRing() {
        func flow(_ end: String, every: Int = 5) -> PromiseFlow {
            PromiseFlow(promise("07:00", end, support: PromiseSupport(nag: PromiseNag(everyMinutes: every, times: 6)), follow: []))
        }
        XCTAssertEqual(flow("07:05").nagTimes, 0)
        XCTAssertEqual(flow("07:05").steps.map(\.kind), [.notice, .start, .end])
        XCTAssertFalse(flow("07:05").description.contains("分おき"))
        XCTAssertEqual(flow("07:05", every: 10).nagTimes, 0)
        XCTAssertEqual(flow("07:15").nagTimes, 2)
        XCTAssertEqual(flow("07:30").nagTimes, 5)
        XCTAssertEqual(flow("08:00").nagTimes, 6)
        XCTAssertEqual(PromiseFlow(promise("23:50", "00:10", support: .standard)).nagTimes, 3, "0時をまたいでも数える")
    }

    func testRestBandEndsWithTheRowItReallyEnds() {
        XCTAssertEqual(PromiseFlow(promise(support: PromiseSupport(nag: .standard, lock: PromiseLock()))).lockRows, 1...3, "約束の終わりまでの休みは、ストップの行まで")
        XCTAssertEqual(PromiseFlow(promise(support: PromiseSupport(nag: .standard, lock: PromiseLock(until: "06:00")))).lockRows, 1...4)
    }

    func testRepeatText() {
        var schedule = promise()
        XCTAssertEqual(schedule.repeatText, "平日")
        schedule.weekdayCondition = .businessDaysOnly
        XCTAssertEqual(schedule.repeatText, "平日（祝日は休み）")
        schedule.weekdayCondition = nil
        schedule.repeatDays = [.sun, .mon]
        XCTAssertEqual(schedule.repeatText, "月・日")
        schedule.repeatDays = Weekday.allCases
        XCTAssertEqual(schedule.repeatText, "毎日")
        schedule.repeatType = .once
        schedule.date = "2026-12-31"
        XCTAssertEqual(schedule.repeatText, "12月31日だけ")
        XCTAssertEqual(ClockText.length(90), "1時間30分")
        XCTAssertEqual(ClockText.length(60), "1時間")
        XCTAssertEqual(ClockText.length(45), "45分")
        XCTAssertEqual(ClockText.hhmm(-15), "23:45")
    }

    func testSummaryKeepsTodayAndShowsWhatChanges() {
        let current = promise(support: PromiseSupport(nag: .standard, code: paste))
        var edited = current
        edited.startTime = "21:00"
        edited.endTime = "22:00"
        edited.support = PromiseSupport(nag: PromiseNag(everyMinutes: 10, times: 3), code: nil)
        let summary = PromiseChangeSummary(today: current, edited: edited)
        XCTAssertEqual(summary.today.start, "22:30")
        XCTAssertEqual(summary.tomorrow.start, "21:00")
        XCTAssertTrue(summary.today.needsCode)
        XCTAssertFalse(summary.tomorrow.needsCode)
        XCTAssertEqual(summary.details, ["くり返す通知：5分おきに6回 → 10分おきに3回", "バーコード：歯磨き粉 → なし"], "絵が同じでも、弱くなったことを書く")
    }

    func testAddedHelpAppearsOnBothSides() {
        let current = promise(support: .standard)
        var edited = current
        edited.support = PromiseSupport(nag: .standard, code: paste, lock: PromiseLock(until: "06:00"))
        let summary = PromiseChangeSummary(today: current, edited: edited)
        XCTAssertEqual(summary.today, summary.tomorrow, "足した補助は今日から効く")
        XCTAssertTrue(summary.today.needsCode && summary.today.locksApps)
        XCTAssertTrue(summary.details.isEmpty)
        XCTAssertEqual(summary.message, "バーコードとアプリ休みは今日から入ります")

        edited.startTime = "21:00"
        XCTAssertEqual(PromiseChangeSummary(today: current, edited: edited).message, "バーコードとアプリ休みは今日から入ります。ほかは明日から変わります",
                       "今日から効くものがあるのに「今日は変わりません」と書かない")
        let fewer = PromiseChangeSummary(today: current, edited: current, removesApps: true)
        XCTAssertEqual(fewer.details, ["アプリ休みのアプリを減らします"])
        XCTAssertEqual(fewer.message, "今日は変わりません。明日から変わります")
        XCTAssertEqual(PromiseChangeSummary(today: current, edited: current, addsApps: true).message, "増やしたアプリの休みは今日から入ります")
        // 「いつもの日」から入れた約束を弱めると、今日の回には何も足せない
        let switched = PromiseChangeSummary(today: current, edited: edited, addsApps: true, addsToday: false)
        XCTAssertEqual(switched.message, "今日は変わりません。明日から変わります")
        XCTAssertFalse(switched.today.needsCode || switched.today.locksApps)
        XCTAssertEqual(switched.details, ["バーコード：なし → 歯磨き粉", "アプリ休み：なし → 6:00まで", "アプリ休みのアプリを増やします"])
        var longer = edited
        longer.support?.lock = PromiseLock(until: "07:00")
        longer.support?.nag = PromiseNag(everyMinutes: 3, times: 6)
        XCTAssertEqual(PromiseChangeSummary(today: edited, edited: longer).message, "増やした通知と延ばしたアプリ休みは今日から入ります")
        XCTAssertEqual(PromiseChangeSummary(today: current, edited: current).message, "今日の分は変更できません")
    }

    func testReplacingTheItemUnderTheSameNameIsSpelledOut() {
        let current = promise(support: PromiseSupport(nag: .standard, code: paste))
        var edited = current
        edited.support?.code = PromiseCode(name: "歯磨き粉", kind: "ean13", value: "999")
        let summary = PromiseChangeSummary(today: current, edited: edited)
        XCTAssertEqual(summary.details, ["バーコード：同じ名前の、別の「歯磨き粉」に替えます"])
        XCTAssertTrue(summary.addedToday.isEmpty)
    }

    func testStoppingThePromiseIsSpelledOut() {
        let current = promise(support: PromiseSupport(nag: .standard, code: paste))
        var edited = current
        edited.isProtectedTime = false
        edited.support = nil
        edited.preNotifyMinutesList = []
        edited.followUpMinutesList = []
        let summary = PromiseChangeSummary(today: current, edited: edited)
        XCTAssertTrue(summary.today.isPromise && summary.today.notifies)
        XCTAssertFalse(summary.tomorrow.isPromise || summary.tomorrow.notifies || summary.tomorrow.needsCode)
        XCTAssertEqual(summary.details, ["約束ではなくなります"])
    }
}
