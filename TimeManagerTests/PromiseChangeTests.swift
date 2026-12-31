import XCTest
@testable import TimeManager

/// 約束の変更は明日から効き、足した補助だけが今日から効くこと（FR-29・FR-32、詳細設計15-2・15-3）
final class PromiseChangeTests: XCTestCase {
    private let calendar = Calendar.current
    private let today = "2026-12-30", tomorrow = "2026-12-31"

    private func date(_ key: String, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute))!
    }

    private func make(_ type: RepeatType = .daily, days: [Weekday] = [], on day: String? = nil, protected: Bool = true,
                      created: String = "2026-12-01") -> Schedule {
        Schedule(id: "s", title: "寝る準備", startTime: "22:30", endTime: "23:30", repeatType: type, repeatDays: days, date: day,
                 categoryId: "sleep", isProtectedTime: protected, preNotifyMinutesList: [10], followUpMinutesList: [5],
                 createdAt: date(created))
    }

    private func inputs(_ schedule: Schedule, records: [Record] = []) -> ScheduleOccurrenceInputs {
        ScheduleOccurrenceInputs(manual: [schedule], applied: [], exceptions: [], records: records)
    }

    private func occurrence(_ schedule: Schedule, on day: String) throws -> Schedule? {
        inputs(schedule).occurrences(on: try PrivateEventDay(day), calendar: calendar).first?.schedule
    }

    /// `FirestoreService.updateSchedule`と同じ関数で判断する
    private func change(_ schedule: Schedule, now: Date? = nil, records: [Record] = [], _ edit: (inout Schedule) -> Void) throws -> Schedule {
        var edited = schedule
        edit(&edited)
        return try inputs(schedule, records: records).changing(schedule, to: edited, now: now ?? date(today), calendar: calendar)
    }

    // MARK: - 明日から効く変更

    func testMovingTheTimeKeepsTodayAndChangesTomorrow() throws {
        let changed = try change(make()) { $0.startTime = "23:00"; $0.endTime = "23:45" }
        XCTAssertEqual(try occurrence(changed, on: today)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(changed, on: today)?.endTime, "23:30")
        XCTAssertEqual(try occurrence(changed, on: tomorrow)?.startTime, "23:00")
        XCTAssertEqual(try occurrence(changed, on: "2026-12-10")?.startTime, "22:30")
        XCTAssertNil(try occurrence(changed, on: "2026-11-30"), "作る前の日へ広げない")
    }

    func testWeakeningTheSupportStartsTomorrow() throws {
        let edits: [(String, (inout Schedule) -> Void)] = [
            ("催促を切る", { $0.support = PromiseSupport(nag: nil) }),
            ("間隔を延ばす", { $0.support = PromiseSupport(nag: PromiseNag(everyMinutes: 10, times: 6)) }),
            ("回数を減らす", { $0.support = PromiseSupport(nag: PromiseNag(everyMinutes: 5, times: 3)) }),
            ("開始前の通知を消す", { $0.preNotifyMinutesList = [] }),
            ("終了後の通知を消す", { $0.followUpMinutesList = [] }),
            ("約束をやめる", { $0.isProtectedTime = false; $0.preNotifyMinutesList = []; $0.followUpMinutesList = []; $0.support = nil })
        ]
        for (name, edit) in edits {
            let original = make(), changed = try change(original, edit)
            let kept = try XCTUnwrap(occurrence(changed, on: today), name), next = try XCTUnwrap(occurrence(changed, on: tomorrow), name)
            var expected = original
            edit(&expected)
            XCTAssertTrue(kept.isProtectedTime, name)
            XCTAssertEqual(kept.promiseSupport, original.promiseSupport, name)
            XCTAssertEqual(kept.preNotifyMinutesList, [10], name)
            XCTAssertEqual(kept.followUpMinutesList, [5], name)
            XCTAssertEqual(next.isProtectedTime, expected.isProtectedTime, name)
            XCTAssertEqual(next.promiseSupport, expected.promiseSupport, name)
            XCTAssertEqual(next.preNotifyMinutesList, expected.preNotifyMinutesList, name)
            XCTAssertEqual(next.followUpMinutesList, expected.followUpMinutesList, name)
        }
    }

    func testRemovingTodaysWeekdayStartsTomorrow() throws {
        // 2026-12-30は水曜
        let changed = try change(make(.weekly, days: [.mon, .wed])) { $0.repeatDays = [.mon] }
        XCTAssertNotNil(try occurrence(changed, on: today))
        XCTAssertNil(try occurrence(changed, on: "2027-01-06"))
        XCTAssertNotNil(try occurrence(changed, on: "2027-01-04"))
    }

    // MARK: - 今日から効く変更

    func testStrengtheningAndRenamingStartToday() throws {
        let weak = PromiseSupport(nag: PromiseNag(everyMinutes: 10, times: 3))
        var original = make()
        original.support = weak
        let changed = try change(original) {
            $0.title = "寝る"
            $0.categoryId = "rest"
            $0.preNotifyMinutesList = [30, 10]
            $0.support = PromiseSupport(nag: PromiseNag(everyMinutes: 3, times: 6))
        }
        let now = try XCTUnwrap(occurrence(changed, on: today))
        XCTAssertEqual(now.title, "寝る")
        XCTAssertEqual(now.categoryId, "rest")
        XCTAssertEqual(now.preNotifyMinutesList, [30, 10])
        XCTAssertEqual(now.promiseSupport.nag, PromiseNag(everyMinutes: 3, times: 6))
        XCTAssertEqual(try occurrence(changed, on: "2026-12-29")?.categoryId, "sleep", "昨日までの成績のカテゴリは変えない")
    }

    func testMixedChangeAddsOnlyTheStrongerPartToday() throws {
        let changed = try change(make()) {
            $0.title = "寝る"
            $0.startTime = "23:00"
            $0.preNotifyMinutesList = [30]
            $0.support = PromiseSupport(nag: PromiseNag(everyMinutes: 3, times: 3))
        }
        let now = try XCTUnwrap(occurrence(changed, on: today)), next = try XCTUnwrap(occurrence(changed, on: tomorrow))
        XCTAssertEqual(now.title, "寝る")
        XCTAssertEqual(now.startTime, "22:30")
        XCTAssertEqual(Set(now.preNotifyMinutesList), [10, 30])
        XCTAssertEqual(now.promiseSupport.nag, PromiseNag(everyMinutes: 3, times: 6))
        XCTAssertEqual(next.startTime, "23:00")
        XCTAssertEqual(next.preNotifyMinutesList, [30])
        XCTAssertEqual(next.promiseSupport.nag, PromiseNag(everyMinutes: 3, times: 3))
    }

    func testMixedChangeAfterTheStartStillKeepsToday() throws {
        let changed = try change(make(), now: date(today, 22, 40)) {
            $0.startTime = "23:00"
            $0.support = PromiseSupport(nag: nil)
            $0.followUpMinutesList = [5, 15]
        }
        XCTAssertEqual(try occurrence(changed, on: today)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(changed, on: today)?.promiseSupport, .standard)
        XCTAssertEqual(try occurrence(changed, on: today)?.followUpMinutesList, [5, 15])
        XCTAssertNil(try occurrence(changed, on: tomorrow)?.promiseSupport.nag)
    }

    // MARK: - 続けて変えたとき

    func testSecondWeakeningOnTheSameDayStillKeepsToday() throws {
        let first = try change(make()) { $0.startTime = "23:00" }
        let second = try change(first) { $0.startTime = "23:15"; $0.support = PromiseSupport(nag: nil) }
        XCTAssertEqual(second.pastVersions?.count, 1)
        XCTAssertEqual(try occurrence(second, on: today)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(second, on: today)?.promiseSupport, .standard)
        XCTAssertEqual(try occurrence(second, on: tomorrow)?.startTime, "23:15")
        XCTAssertNil(try occurrence(second, on: tomorrow)?.promiseSupport.nag)
    }

    func testStrengtheningAfterAPendingChangeReachesToday() throws {
        let pending = try change(make()) { $0.startTime = "23:00" }
        let stronger = try change(pending) { $0.support = PromiseSupport(nag: PromiseNag(everyMinutes: 3, times: 6)) }
        XCTAssertEqual(try occurrence(stronger, on: today)?.promiseSupport.nag?.everyMinutes, 3)
        XCTAssertEqual(try occurrence(stronger, on: today)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(stronger, on: tomorrow)?.startTime, "23:00")
    }

    /// 毎日の約束でも、0時を過ぎて続いている前の日の回は、カテゴリと一緒に弱めても変わらない
    func testYesterdaysRunningOccurrenceKeepsItsSupportWhenTheCategoryAlsoChanges() throws {
        var overnight = make()
        overnight.startTime = "23:00"
        overnight.endTime = "01:00"
        overnight.support = PromiseSupport(nag: PromiseNag(everyMinutes: 10, times: 3))
        let early = date(today, 0, 10)
        let together = try change(overnight, now: early) { $0.categoryId = "work"; $0.support = PromiseSupport(nag: nil); $0.followUpMinutesList = [] }
        let categoryFirst = try change(overnight, now: early) { $0.categoryId = "work" }
        let inTurn = try change(categoryFirst, now: early) { $0.support = PromiseSupport(nag: nil); $0.followUpMinutesList = [] }
        for changed in [together, inTurn] {
            for day in ["2026-12-29", today] {
                XCTAssertEqual(try occurrence(changed, on: day)?.promiseSupport.nag, PromiseNag(everyMinutes: 10, times: 3), day)
                XCTAssertEqual(try occurrence(changed, on: day)?.followUpMinutesList, [5], day)
            }
            XCTAssertEqual(try occurrence(changed, on: "2026-12-29")?.categoryId, "sleep")
            XCTAssertEqual(try occurrence(changed, on: today)?.categoryId, "work")
            XCTAssertNil(try occurrence(changed, on: tomorrow)?.promiseSupport.nag)
        }
    }

    /// 明日からの変更が決まった後のカテゴリの変更も、始まっていない今日の回に効く
    func testCategoryChangedAfterAPendingChangeReachesToday() throws {
        let pending = try change(make()) { $0.support = PromiseSupport(nag: nil) }
        let changed = try change(pending) { $0.categoryId = "work" }
        XCTAssertEqual(try occurrence(changed, on: today)?.categoryId, "work")
        XCTAssertEqual(try occurrence(changed, on: today)?.promiseSupport.nag, .standard)
        XCTAssertNil(try occurrence(changed, on: tomorrow)?.promiseSupport.nag)
        let started = try change(pending, now: date(today, 22, 40)) { $0.categoryId = "work" }
        XCTAssertEqual(try occurrence(started, on: today)?.categoryId, "sleep", "始まった回は変えない")
        XCTAssertEqual(try occurrence(started, on: tomorrow)?.categoryId, "work")
        // 過去の回は書き換えない。何度変えても、版の区切りは1日ずつ正しく並ぶ
        let twice = try change(changed) { $0.categoryId = "study" }
        for value in [changed, twice, started] {
            for past in ["2026-12-01", "2026-12-29"] {
                XCTAssertEqual(try occurrence(value, on: past)?.categoryId, "sleep", past)
                XCTAssertEqual(try occurrence(value, on: past)?.promiseSupport.nag, .standard, past)
            }
            let untils = (value.pastVersions ?? []).map(\.until)
            XCTAssertEqual(untils, Array(Set(untils)).sorted())
        }
        XCTAssertEqual(try occurrence(twice, on: today)?.categoryId, "study")
        // 催促を元に戻しても、カテゴリの区切りは残る
        let restored = try change(changed) { $0.support = nil }
        XCTAssertEqual(try occurrence(restored, on: "2026-12-29")?.categoryId, "sleep")
        XCTAssertEqual(try occurrence(restored, on: today)?.categoryId, "work")
        XCTAssertEqual(try occurrence(restored, on: tomorrow)?.promiseSupport.nag, .standard)
    }

    /// 開始時刻を過ぎてからカテゴリと一緒に強めても、強めた催促は今日の回に効く
    func testStrengtheningWithTheCategoryAfterTheStartReachesToday() throws {
        let changed = try change(make(), now: date(today, 22, 40)) {
            $0.categoryId = "work"
            $0.support = PromiseSupport(nag: PromiseNag(everyMinutes: 3, times: 6))
            $0.followUpMinutesList = [5, 15]
        }
        XCTAssertEqual(try occurrence(changed, on: today)?.promiseSupport.nag?.everyMinutes, 3)
        XCTAssertEqual(try occurrence(changed, on: today)?.followUpMinutesList, [5, 15])
        XCTAssertEqual(try occurrence(changed, on: today)?.categoryId, "sleep")
        XCTAssertEqual(try occurrence(changed, on: tomorrow)?.categoryId, "work")
    }

    func testRestoringTheOriginalRemovesThePendingChange() throws {
        let original = make()
        let pending = try change(original) { $0.startTime = "23:00"; $0.support = PromiseSupport(nag: nil) }
        let restored = try change(pending) { $0.startTime = "22:30"; $0.support = nil }
        XCTAssertEqual(restored, original)
        // 前からある期間は残す
        let older = make().changingFuture(to: { var s = make(); s.startTime = "21:00"; s.endTime = "22:00"; return s }(),
                                          from: "2026-12-20", createdDay: "2026-12-01")
        let moved = try change(older) { $0.startTime = "21:30" }
        XCTAssertEqual(try change(moved) { $0.startTime = "21:00" }, older)
    }

    // MARK: - 守らない場合

    func testOrdinaryNewAndFinishedDaysFollowTheOldRule() throws {
        let ordinary = try change(make(protected: false)) { $0.startTime = "23:00" }
        XCTAssertEqual(try occurrence(ordinary, on: today)?.startTime, "23:00")
        let new = try change(make(created: today)) { $0.startTime = "23:00" }
        XCTAssertEqual(try occurrence(new, on: today)?.startTime, "23:00", "今日作った約束は直せる")
        let promised = try change(make(protected: false)) { $0.isProtectedTime = true }
        XCTAssertEqual(try occurrence(promised, on: today)?.isProtectedTime, true, "約束にするのは今日から")
        // 今日の回がない予定は、今日から変えてよい
        let other = try change(make(.weekly, days: [.mon])) { $0.startTime = "23:00" }
        XCTAssertEqual(try occurrence(other, on: "2027-01-04")?.startTime, "23:00")
        XCTAssertEqual(other.pastVersions?.last?.until, today)
    }

    func testSinglePromiseTodayCannotBeMovedButCanBeStrengthened() throws {
        let once = make(.once, on: today)
        XCTAssertThrowsError(try change(once) { $0.startTime = "23:00" }) { XCTAssertTrue($0 is PromiseTodayIsFixed) }
        XCTAssertThrowsError(try change(once) { $0.date = "2026-12-31" })
        let stronger = try change(once) { $0.support = PromiseSupport(nag: PromiseNag(everyMinutes: 3, times: 6)) }
        XCTAssertEqual(try occurrence(stronger, on: today)?.promiseSupport.nag?.everyMinutes, 3)
        let daily = try change(once) { $0.repeatType = .daily; $0.date = nil; $0.startTime = "23:00" }
        XCTAssertEqual(try occurrence(daily, on: today)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(daily, on: tomorrow)?.startTime, "23:00")
    }

    // MARK: - いつもの日の適用

    private func plan(_ manual: Schedule, target: String?, weekdays: Set<Weekday>) throws -> SavedScheduleApplyPlan {
        let row = SavedScheduleRow(rowID: UUID().uuidString, title: "読書", startTime: "22:00", endTime: "23:00", categoryId: "study",
                                   isProtectedTime: false, preNotifyMinutesList: [], followUpMinutesList: [])
        let command = SavedScheduleApplyCommand(
            operationID: UUID().uuidString, sourceID: UUID().uuidString, rows: [row], weekdays: weekdays,
            weekdayCondition: .includeHolidays, confirmedAt: date(today), targetDay: target, mode: .all
        )
        return try SavedSchedulePlanner.occurrencePlan(command, revision: 0, inputs: inputs(manual))
    }

    func testApplyingASavedDayDoesNotRemoveTodaysPromise() throws {
        XCTAssertThrowsError(try plan(make(), target: today, weekdays: [.wed])) { XCTAssertEqual($0 as? SavedScheduleError, .promiseToday) }
        XCTAssertNoThrow(try plan(make(created: today), target: today, weekdays: [.wed]))
        XCTAssertEqual(try plan(make(), target: "2027-01-06", weekdays: [.wed]).removals.count, 1)

        let weekly = try plan(make(), target: nil, weekdays: [.wed])
        let changed = try XCTUnwrap(weekly.manualChanges.first { $0.id == "s" })
        XCTAssertNotNil(try occurrence(changed, on: today), "今日の約束は残す")
        XCTAssertNil(try occurrence(changed, on: "2027-01-06"), "次の週からは外れる")
        let ordinary = try XCTUnwrap(plan(make(protected: false), target: nil, weekdays: [.wed]).manualChanges.first { $0.id == "s" })
        XCTAssertNil(try occurrence(ordinary, on: today))
    }

    // MARK: - 催促の時刻と保存の形

    func testNagStopsAtTheCountOrTheEnd() {
        let start = date(today, 22, 30)
        func minutes(_ nag: PromiseNag, _ length: Double) -> [Int] {
            nag.dates(in: DateInterval(start: start, duration: length * 60)).map { Int($0.timeIntervalSince(start) / 60) }
        }
        XCTAssertEqual(minutes(.standard, 60), [5, 10, 15, 20, 25, 30])
        XCTAssertEqual(minutes(.standard, 15), [5, 10], "終了時刻の分は、終了後の通知に任せる")
        XCTAssertEqual(minutes(PromiseNag(everyMinutes: 3, times: 3), 60), [3, 6, 9])
        XCTAssertEqual(minutes(PromiseNag(everyMinutes: 0, times: 6), 60), [])
    }

    func testOldDocumentsUseTheStandardNagAndRoundTrip() throws {
        let old = make()
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("support"))
        XCTAssertEqual(old.promiseSupport.nag, .standard)
        XCTAssertNil(make(protected: false).promiseSupport.nag)
        var off = old
        off.support = PromiseSupport(nag: nil)
        let read = try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(off))
        XCTAssertEqual(read, off)
        XCTAssertNil(read.promiseSupport.nag, "切ったことを、決めていないことと取り違えない")
        let changed = try change(old) { $0.startTime = "23:00" }
        XCTAssertEqual(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(changed)), changed)
    }

    // MARK: - バーコード（FR-30）

    private let paste = PromiseCode(name: "歯磨き粉", kind: "ean13", value: "111")
    private let soap = PromiseCode(name: "洗顔料", kind: "ean13", value: "222")

    func testAddingACodeStartsTodayAndRemovingOrSwappingStartsTomorrow() throws {
        let plain = make()
        let added = try change(plain) { $0.support = PromiseSupport(nag: .standard, code: self.paste) }
        XCTAssertEqual(try occurrence(added, on: today)?.promiseSupport.code, paste, "足すのは今日から")
        XCTAssertNil(added.pastVersions)

        for next in [nil, soap] {
            let changed = try change(added) { $0.support = PromiseSupport(nag: .standard, code: next) }
            XCTAssertEqual(try occurrence(changed, on: today)?.promiseSupport.code, paste)
            XCTAssertEqual(try occurrence(changed, on: tomorrow)?.promiseSupport.code, next)
        }
        // 催促を切るのと同時に足したときは、足す分だけが今日から効く
        let mixed = try change(plain) { $0.support = PromiseSupport(nag: nil, code: self.paste) }
        XCTAssertEqual(try occurrence(mixed, on: today)?.promiseSupport, PromiseSupport(nag: .standard, code: paste))
        XCTAssertEqual(try occurrence(mixed, on: tomorrow)?.promiseSupport, PromiseSupport(nag: nil, code: paste))
    }

    func testTheSameItemUnderANewNameIsNotAWeakerPromise() throws {
        let added = try change(make()) { $0.support = PromiseSupport(nag: .standard, code: self.paste) }
        var renamed = paste
        renamed.name = "はみがき"
        let changed = try change(added) { $0.support = PromiseSupport(nag: .standard, code: renamed) }
        XCTAssertNil(changed.pastVersions)
        XCTAssertEqual(try occurrence(changed, on: today)?.promiseSupport.code?.name, "はみがき")
    }

    /// 明日からの変更が決まった後に、もう一度変えても、今日の回は読む物を持ったまま
    func testChangingTheCodeTwiceInADayKeepsToday() throws {
        let added = try change(make()) { $0.support = PromiseSupport(nag: .standard, code: self.paste) }
        let moved = try change(added) { $0.startTime = "23:00" }
        XCTAssertEqual(try occurrence(moved, on: today)?.startTime, "22:30")
        let removed = try change(moved) { $0.support = .standard }
        XCTAssertEqual(try occurrence(removed, on: today)?.promiseSupport.code, paste)
        XCTAssertEqual(try occurrence(removed, on: today)?.startTime, "22:30")
        XCTAssertNil(try occurrence(removed, on: tomorrow)?.promiseSupport.code)

        var renamed = paste
        renamed.name = "はみがき"
        let named = try change(moved) { $0.support = PromiseSupport(nag: .standard, code: renamed) }
        XCTAssertEqual(try occurrence(named, on: today)?.promiseSupport.code?.isSameItem(as: paste), true)
        XCTAssertEqual(try occurrence(named, on: today)?.startTime, "22:30")
        XCTAssertEqual(try occurrence(named, on: tomorrow)?.promiseSupport.code?.name, "はみがき")
        XCTAssertEqual(try occurrence(named, on: tomorrow)?.startTime, "23:00")
    }

    // MARK: - アプリ休み（FR-31）

    func testLockLengthEndsAtTheFirstClockTimeAfterTheStart() {
        XCTAssertEqual(PromiseLock().minutes(start: "22:30", end: "23:30"), 60)
        XCTAssertEqual(PromiseLock().minutes(start: "23:30", end: "00:30"), 60)
        XCTAssertEqual(PromiseLock(until: "06:00").minutes(start: "22:30", end: "23:30"), 450)
        XCTAssertEqual(PromiseLock(until: "06:00").minutes(start: "05:00", end: "05:30"), 60)
        XCTAssertEqual(PromiseLock.clocks.first, "04:00")
        XCTAssertEqual(PromiseLock.clocks.last, "11:00")
        XCTAssertEqual(PromiseLock.clocks.count, 29)
        var short = make()
        short.support = PromiseSupport(nag: nil, lock: PromiseLock())
        XCTAssertEqual(short.lockTimes?.end, "23:30")
        short.endTime = "22:40"
        XCTAssertNil(short.lockTimes, "15分より短いとiOSに登録できない")
        short.isProtectedTime = false
        XCTAssertNil(short.lockTimes)
    }

    func testAddingOrExtendingTheLockStartsTodayAndWeakeningStartsTomorrow() throws {
        let toEnd = PromiseLock(), toMorning = PromiseLock(until: "06:00")
        func locked(_ lock: PromiseLock?) -> (inout Schedule) -> Void { { $0.support = PromiseSupport(nag: .standard, lock: lock) } }
        let added = try change(make(), locked(toEnd))
        XCTAssertNil(added.pastVersions)
        XCTAssertEqual(try occurrence(added, on: today)?.lockTimes?.end, "23:30")

        let extended = try change(added, locked(toMorning))
        XCTAssertNil(extended.pastVersions)
        XCTAssertEqual(try occurrence(extended, on: today)?.lockTimes?.end, "06:00")

        for (next, end) in [(toEnd, "23:30"), (nil, nil)] as [(PromiseLock?, String?)] {
            let weakened = try change(extended, locked(next))
            XCTAssertEqual(try occurrence(weakened, on: today)?.lockTimes?.end, "06:00")
            XCTAssertEqual(try occurrence(weakened, on: tomorrow)?.lockTimes?.end, end)
        }
        // 約束をやめても、削除しても、今日の休みは残る
        let stopped = try change(extended) { $0.isProtectedTime = false; $0.support = nil }
        XCTAssertEqual(try occurrence(stopped, on: today)?.lockTimes?.end, "06:00")
        XCTAssertNil(try occurrence(stopped, on: tomorrow)?.lockTimes)
        XCTAssertTrue(stopped.mayLockApps)
    }

    func testMovingTheTimeMovesTheLockFromTomorrow() throws {
        let locked = try change(make()) { $0.support = PromiseSupport(nag: .standard, lock: PromiseLock()) }
        let moved = try change(locked) { $0.startTime = "21:00"; $0.endTime = "22:00" }
        XCTAssertEqual(try occurrence(moved, on: today)?.lockTimes?.start, "22:30")
        XCTAssertEqual(try occurrence(moved, on: today)?.lockTimes?.end, "23:30")
        XCTAssertEqual(try occurrence(moved, on: tomorrow)?.lockTimes?.start, "21:00")
        XCTAssertEqual(try occurrence(moved, on: tomorrow)?.lockTimes?.end, "22:00")
    }

    func testSupportWithoutACodeKeepsTheOldShape() throws {
        let old = try JSONDecoder().decode(PromiseSupport.self, from: Data(#"{"nag":{"everyMinutes":5,"times":6}}"#.utf8))
        XCTAssertEqual(old, .standard)
        let text = String(decoding: try JSONEncoder().encode(PromiseSupport.standard), as: UTF8.self)
        XCTAssertFalse(text.contains("code"))
        let kept = PromiseSupport(nag: nil, code: paste)
        XCTAssertEqual(try JSONDecoder().decode(PromiseSupport.self, from: JSONEncoder().encode(kept)), kept)
    }
}
