import XCTest
import Foundation
#if canImport(TimeManager)
@testable import TimeManager
#endif

final class PrivateEventRecurrenceTests: XCTestCase {
    private func day(_ raw: String) -> PrivateEventDay { try! PrivateEventDay(raw) }
    private func event(_ start: String = "2026-11-01", span: Int = 1, rule: PrivateEventRule = .init(frequency: .daily)) -> PrivateEvent {
        let d = day(start)
        return PrivateEvent(id: "series", title: "base", date: start, endDate: span == 1 ? nil : try! d.adding(span - 1).raw,
            colorHex: "#112233", memo: "base memo", privateRecurrence: .init(rule: rule, originAnchor: d))
    }
    private func occurrence(_ event: PrivateEvent, _ origin: String) throws -> PrivateEventOccurrence { try XCTUnwrap(event.resolve(day(origin))) }
    private func rows(_ event: PrivateEvent, _ from: String, _ through: String) throws -> [PrivateEventOccurrence] { try event.occurrences(from: day(from), through: day(through)) }

    func testLongDailyExpansionStopsBeforeBuildingWeekBands() throws {
        let first = day("1900-01-01")
        let extreme = event(first.raw, span: first.distance(to: day("2200-01-01")) + 1)
        try extreme.validatePrivateEvent()
        XCTAssertThrowsError(try rows(extreme, "2026-11-09", "2026-11-15"))
        let span = PrivateEvent.privateOccurrenceDisplayLimit - 6
        let boundary = event("2025-01-01", span: span)
        XCTAssertEqual(try rows(boundary, "2026-11-09", "2026-11-15").count, 256)
        XCTAssertThrowsError(try rows(event("2025-01-01", span: span + 1), "2026-11-09", "2026-11-15"))
    }

    func testSaveLimitRequiresARealMondayThroughSundayWeek() throws {
        let tuesday = event("2025-01-07", span: 251, rule: .init(frequency: .daily, until: day("2025-09-20")))
        let previous = PrivateEvent(id: "series", title: "old", date: tuesday.date)
        for monday in ["2025-09-01", "2025-09-08", "2025-09-15", "2025-09-22", "2025-09-29"] {
            let sunday = try day(monday).adding(6)
            XCTAssertTrue(try rows(tuesday, monday, sunday.raw).count <= 256)
        }
        XCTAssertEqual(try rows(tuesday, "2025-09-15", "2025-09-21").count, 256)
        XCTAssertEqual(try rows(tuesday, "2025-09-20", "2025-09-20").count, 251)
        try tuesday.validatePrivateExpansion(changedFrom: previous)

        // One more start puts 257 candidates in the September 15–21 Calendar week.
        let extended = event("2025-01-07", span: 251, rule: .init(frequency: .daily, until: day("2025-09-21")))
        XCTAssertThrowsError(try extended.validatePrivateExpansion(changedFrom: previous))
        XCTAssertThrowsError(try rows(extended, "2025-09-15", "2025-09-21"))

        let old = event("1900-01-01", span: day("1900-01-01").distance(to: day("2200-01-01")) + 1)
        XCTAssertThrowsError(try old.validatePrivateExpansion(changedFrom: previous))
        XCTAssertThrowsError(try rows(old, "2026-11-09", "2026-11-15"))
    }

    func testLongSpanWithFewStartsRemainsValid() throws {
        let first = day("1900-01-01")
        let span = first.distance(to: day("2027-01-01")) + 1
        let legacy = PrivateEvent(id: "legacy", title: "legacy", date: first.raw, endDate: "2027-01-01")
        let yearly = event(first.raw, span: span, rule: .init(frequency: .yearly))
        let limited = event(first.raw, span: span, rule: .init(frequency: .daily, until: day("1900-01-03")))
        for (source, count) in [(legacy, 1), (yearly, 127), (limited, 3)] {
            try source.validatePrivateExpansion(changedFrom: legacy)
            XCTAssertEqual(try rows(source, "2026-11-09", "2026-11-15").count, count)
        }
        let short = event("2026-11-01", span: 3)
        XCTAssertEqual(try rows(short, "2026-11-09", "2026-11-15").count, 9)
    }

    func testWeekLayoutOnlyAllocatesVisibleLanesAndKeepsEveryOverflowSpan() throws {
        let first = day("2026-11-09")
        let days = try (0...6).map { try first.adding($0).localDate }
        let inputs = (0..<1_024).map { PrivateEvent(id: String($0), title: "overlap", date: first.raw, endDate: "2026-11-15") }
        let bands = PrivateEventWeekLayout.bands(events: inputs, days: days)
        let visible = PrivateEventWeekLayout.visibleLaneCount
        XCTAssertEqual(bands.prefix(visible).map(\.lane), [0, 1, 2])
        XCTAssertEqual(bands.filter { $0.lane == visible && $0.startColumn == 0 && $0.endColumn == 6 }.count, 1_021)
    }
    func testOccurrenceCheckSkipsImpossibleDatesAfterDeletedFirstStart() throws {
        let cases: [(PrivateEventRule.Frequency, String, String, String)] = [
            (.monthly, "2026-01-31", "2026-03-30", "2026-03-31"),
            (.yearly, "2096-02-29", "2104-02-28", "2104-02-29")
        ]
        for (frequency, start, tooEarly, firstPossible) in cases {
            let source = event(start, rule: .init(frequency: frequency, until: day(tooEarly)))
            var candidate = try XCTUnwrap(source.deleting(occurrence(source, start), scope: .thisOnly))
            XCTAssertFalse(try candidate.hasOccurrence())
            candidate.privateRecurrence?.rule.until = day(firstPossible)
            XCTAssertTrue(try candidate.hasOccurrence())
        }
    }

    func testLegacyNullAndNewSchemaRoundtrip() throws {
        for text in [##"{"id":"old","title":"old","date":"2026-11-01"}"##, ##"{"id":"old","title":"old","date":"2026-11-01","privateRecurrence":null}"##] {
            let old = try JSONDecoder().decode(PrivateEvent.self, from: Data(text.utf8))
            XCTAssertNil(old.privateRecurrence)
            XCTAssertEqual(try rows(old, "2026-11-01", "2026-11-30").count, 1)
            XCTAssertEqual(try JSONDecoder().decode(PrivateEvent.self, from: JSONEncoder().encode(old)), old)
        }
        let source = event()
        let edited = try source.editing(occurrence(source, "2026-11-04"), with: .init(memo: ""), scope: .thisOnly)
        XCTAssertEqual(try JSONDecoder().decode(PrivateEvent.self, from: JSONEncoder().encode(edited)), edited)
    }

    func testPresentMalformedMapCannotBecomeLegacy() throws {
        let valid = event()
        let data = try JSONEncoder().encode(valid)
        let initial = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for bad in ["unknown", "bad-date", "duplicate-boundary", "duplicate-exception", "negative-span", "extreme-shift", "repeat-override"] {
            var object = initial
            var recurrence = object["privateRecurrence"] as! [String: Any]
            var rule = recurrence["rule"] as! [String: Any]
            if bad == "unknown" { rule["frequency"] = "unsupported"; recurrence["rule"] = rule }
            if bad == "bad-date" { recurrence["originAnchor"] = "2026-02-30" }
            if bad == "duplicate-boundary" || bad == "negative-span" || bad == "extreme-shift" {
                var template: [String: Any] = ["start": "2026-11-10", "span": 1, "title": "future", "color": "#112233", "rule": rule]
                if bad == "negative-span" { template["span"] = -1 }
                let segment: [String: Any] = ["from": "2026-11-10", "template": template, "shiftDays": bad == "extreme-shift" ? Int.max : 0]
                recurrence["future"] = bad == "duplicate-boundary" ? [segment, segment] : [segment]
            }
            if bad == "repeat-override" { recurrence["exceptions"] = [["originalStart": "2026-11-04", "deleted": false, "change": ["frequency": "weekly"]]] }
            if bad == "duplicate-exception" {
                let exception: [String: Any] = ["originalStart": "2026-11-04", "deleted": false, "change": [String: String]()]
                recurrence["exceptions"] = [exception, exception]
            }
            object["privateRecurrence"] = recurrence
            let bytes = try JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try JSONDecoder().decode(PrivateEvent.self, from: bytes))
        }
        var invalid = valid
        invalid.privateRecurrence?.future = [PrivateEventSegment(from: day("2026-11-10"), template: try valid.segments[0].template, shiftDays: Int.min)]
        XCTAssertThrowsError(try invalid.occurrences(from: day("2026-11-01"), through: day("2026-11-30")))
    }

    func testFourPeriodsSkipAndInclusiveUntilWithRange() throws {
        let monthly = event("2026-01-31", span: 3, rule: .init(frequency: .monthly))
        let monthRows = try rows(monthly, "2026-01-01", "2026-06-30")
        XCTAssertEqual(monthRows.map { $0.content.start.raw }, ["2026-01-31", "2026-03-31", "2026-05-31"])
        XCTAssertEqual(monthRows.last?.end.raw, "2026-06-02")
        let yearly = event("2096-02-29", rule: .init(frequency: .yearly))
        XCTAssertEqual(try rows(yearly, "2096-01-01", "2105-01-01").map { $0.content.start.raw }, ["2096-02-29", "2104-02-29"])
        let weekly = event("2026-11-02", span: 2, rule: .init(frequency: .weekly, weekdays: [2, 4, 6], until: day("2026-11-09")))
        let weekRows = try rows(weekly, "2026-11-01", "2026-12-01")
        XCTAssertEqual(weekRows.map { $0.content.start.raw }, ["2026-11-02", "2026-11-04", "2026-11-06", "2026-11-09"])
        XCTAssertEqual(weekRows.last?.end.raw, "2026-11-10")
        let daily = event("2026-12-31", span: 4, rule: .init(frequency: .daily, until: day("2027-01-02")))
        XCTAssertEqual(try rows(daily, "2026-12-31", "2027-01-06").last?.end.raw, "2027-01-05")
    }

    func testOriginalDateDeletionAndMovedOrphanSurviveNewCadence() throws {
        let source = event()
        let deleted = try XCTUnwrap(source.deleting(occurrence(source, "2026-11-04"), scope: .thisOnly))
        let weekly = try deleted.editing(occurrence(deleted, "2026-11-01"), with: .init(frequency: .weekly, weekdays: [1]), scope: .all)
        XCTAssertEqual(try rows(weekly, "2026-11-01", "2026-11-30").map { $0.content.start.raw }, ["2026-11-01", "2026-11-08", "2026-11-15", "2026-11-22", "2026-11-29"])
        let moved = try source.editing(occurrence(source, "2026-11-04"), with: .init(start: day("2026-12-10"), span: 3, title: "individual"), scope: .thisOnly)
        let changed = try moved.editing(occurrence(moved, "2026-11-01"), with: .init(color: "#AABBCC", frequency: .weekly, weekdays: [1]), scope: .all)
        let middle = try XCTUnwrap(rows(changed, "2026-12-11", "2026-12-11").first { $0.originalStartDate == "2026-11-04" })
        XCTAssertEqual(middle.id, "series:2026-11-04")
        XCTAssertEqual(middle.content.title, "individual")
        XCTAssertEqual(middle.content.color, "#AABBCC")
        XCTAssertFalse(try rows(changed, "2026-11-04", "2026-11-04").contains { $0.id == middle.id })
    }

    func testFutureDateBoundaryAndBackwardOverlapRemainDistinct() throws {
        let source = event()
        let future = try source.editing(occurrence(source, "2026-11-10"), with: .init(title: "future"), scope: .future)
        let weekly = try future.editing(occurrence(future, "2026-11-01"), with: .init(frequency: .weekly, weekdays: [1]), scope: .all)
        XCTAssertEqual(weekly.privateRecurrence?.future.first?.from.raw, "2026-11-10")
        XCTAssertEqual(try occurrence(weekly, "2026-11-08").content.title, "base")
        XCTAssertEqual(try occurrence(weekly, "2026-11-15").content.title, "future")
        let back = try source.editing(occurrence(source, "2026-11-10"), with: .init(start: day("2026-11-01")), scope: .future)
        let overlap = try rows(back, "2026-11-01", "2026-11-01")
        XCTAssertEqual(Set(overlap.map(\.originalStartDate)), Set(["2026-11-01", "2026-11-10"]))
        let days = try (0..<7).map { try day("2026-11-01").adding($0).localDate }
        XCTAssertEqual(Set(PrivateEventWeekLayout.bands(events: overlap.map(\.event), days: days).map(\.lane)).count, 2)
        let cut = try XCTUnwrap(back.deleting(occurrence(back, "2026-11-10"), scope: .future))
        XCTAssertEqual(try rows(cut, "2026-11-01", "2026-11-01").count, 1)
    }

    func testDirtyFieldsAndCommonDateDeltaNeverCopyExceptionValues() throws {
        let source = event("2026-11-01", span: 3)
        let custom = try source.editing(occurrence(source, "2026-11-15"), with: .init(start: day("2026-12-10"), title: "individual", memo: "individual memo"), scope: .thisOnly)
        let opened = try occurrence(custom, "2026-11-15")
        var input = opened.content; input.color = "#AABBCC"
        let changed = try custom.editing(opened, with: custom.privateChange(from: opened.content, to: input), scope: .all)
        XCTAssertEqual(changed.date, "2026-11-01")
        XCTAssertEqual(try occurrence(changed, "2026-11-01").content.title, "base")
        XCTAssertEqual(try occurrence(changed, "2026-11-15").content.memo, "individual memo")
        let normal = try occurrence(source, "2026-11-15")
        let shifted = try source.editing(normal, with: .init(start: day("2026-11-16")), scope: .all)
        XCTAssertEqual(shifted.date, "2026-11-02")
        XCTAssertEqual(try occurrence(shifted, "2026-11-15").id, normal.id)
    }

    func testMemoClearOrphanAndScopeRejection() throws {
        let source = event()
        let clear = try source.editing(occurrence(source, "2026-11-06"), with: .init(memo: ""), scope: .thisOnly)
        let until = try clear.editing(occurrence(clear, "2026-11-01"), with: .init(memo: "common", until: day("2026-11-03")), scope: .all)
        XCTAssertNil(try occurrence(until, "2026-11-06").content.memo)
        let unlimited = try until.editing(occurrence(until, "2026-11-01"), with: .init(clearUntil: true), scope: .all)
        XCTAssertNil(unlimited.privateRecurrence?.rule.until)
        XCTAssertThrowsError(try source.editing(occurrence(source, "2026-11-01"), with: .init(frequency: .monthly), scope: .thisOnly))
        var other = source; other.id = "other"
        XCTAssertThrowsError(try other.deleting(occurrence(source, "2026-11-01"), scope: .all))
        XCTAssertNil(try source.deleting(occurrence(source, "2026-11-01"), scope: .all))
    }

    func testFieldOnlyOrphanBoundaryKeepsMonthlyPhaseAndBoundedWindow() throws {
        let source = event("2026-01-31")
        let custom = try source.editing(occurrence(source, "2026-02-04"), with: .init(title: "orphan"), scope: .thisOnly)
        let month = try custom.editing(occurrence(custom, "2026-01-31"), with: .init(frequency: .monthly), scope: .all)
        let future = try month.editing(occurrence(month, "2026-02-04"), with: .init(color: "#AABBCC"), scope: .future)
        XCTAssertEqual(try occurrence(future, "2026-03-31").content.color, "#AABBCC")
        XCTAssertNil(try future.resolve(day("2026-03-04")))
        let far = event("2000-01-01", span: 3)
        XCTAssertEqual(try rows(far, "9000-01-07", "9000-01-14").count, 10)
        for text in ["2026-12-31", "2027-01-01", "2028-02-29"] { XCTAssertEqual(try PrivateEventDay(localDate: day(text).localDate), day(text)) }
    }
}

@MainActor
final class PrivateEventRecurrenceFormTests: XCTestCase {
    func testOversizedSeriesCanBeRepairedFromOutsideDisplayWindow() async throws {
        let first = try PrivateEventDay("1900-01-01")
        let extreme = PrivateEvent(id: "extreme", title: "long", date: first.raw, endDate: "2200-01-01",
                                   privateRecurrence: .init(rule: .init(frequency: .daily), originAnchor: first))
        let date = try PrivateEventDay("2026-11-09").localDate
        let ordinary = PrivateEvent(id: "normal", title: "normal", date: "2026-11-09")
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [extreme, ordinary], privateEventUserID: "test-owner")
        let display = store.privateOccurrenceDisplay(from: date, through: date)
        XCTAssertEqual(display.occurrences.map(\.seriesID), ["normal"])
        XCTAssertEqual(display.limited.map(\.seriesID), ["extreme"])
        XCTAssertEqual(store.privateEvents, [extreme, ordinary])
        let earlier = try PrivateEventDay("1899-11-09").localDate
        XCTAssertTrue(store.privateOccurrenceDisplay(from: earlier, through: earlier).limited.isEmpty)
        let context = try XCTUnwrap(store.privateSeriesForEditing().first)
        XCTAssertEqual(context.source, extreme)
        XCTAssertEqual(context.owner?.id, "test-owner")
        XCTAssertTrue(context.isWholeSeriesContext)
        let form = PrivateEventFormViewModel(occurrence: context, service: store)
        XCTAssertNil(form.originalStartDate)
        form.setEndDate("2150-01-01")
        var saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertNotNil(form.errorMessage)
        XCTAssertEqual(form.endDate, "2150-01-01")
        XCTAssertEqual(store.privateEvents, [extreme, ordinary])
        form.setEndDate("1900-01-02")
        saved = await form.save(scope: .thisOnly)
        XCTAssertFalse(saved)
        saved = await form.save(scope: .future)
        XCTAssertFalse(saved)
        let partialDelete = await form.delete(scope: .thisOnly)
        XCTAssertFalse(partialDelete)
        let futureDelete = await form.delete(scope: .future)
        XCTAssertFalse(futureDelete)
        XCTAssertEqual(store.privateEvents, [extreme, ordinary])
        saved = await form.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.privateOccurrences(on: date).filter { $0.seriesID == "extreme" }.count, 2)
        let reread = store.privateOccurrenceDisplay(from: date, through: try PrivateEventDay("2026-11-15").localDate)
        XCTAssertTrue(reread.limited.isEmpty)
        XCTAssertEqual(reread.occurrences.filter { $0.seriesID == "extreme" }.count, 8)
        let repaired = try XCTUnwrap(store.privateSeriesForEditing().first)
        let deleteForm = PrivateEventFormViewModel(occurrence: repaired, service: store)
        let deleted = await deleteForm.delete()
        XCTAssertTrue(deleted)
        XCTAssertEqual(store.privateEvents, [ordinary])
    }

    func testWeekOnlyLimitRetainsNormalBandsAndDirectSeriesContext() throws {
        let start = try PrivateEventDay("2025-01-01")
        let weekStart = try PrivateEventDay("2026-11-09")
        let weekEnd = try weekStart.adding(6)
        let dense = PrivateEvent(id: "dense", title: "dense", date: start.raw, endDate: try start.adding(250).raw,
                                 privateRecurrence: .init(rule: .init(frequency: .daily), originAnchor: start))
        let ordinary = PrivateEvent(id: "normal", title: "normal", date: weekStart.raw, endDate: weekEnd.raw)
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [dense, ordinary], privateEventUserID: "test-owner")
        for offset in 0...6 {
            let date = try weekStart.adding(offset).localDate
            let display = store.privateOccurrenceDisplay(from: date, through: date)
            XCTAssertTrue(display.limited.isEmpty)
            XCTAssertEqual(display.occurrences.filter { $0.seriesID == "dense" }.count, 251)
            XCTAssertTrue(display.occurrences.allSatisfy { !$0.isWholeSeriesContext })
        }
        let display = store.privateOccurrenceDisplay(from: weekStart.localDate, through: weekEnd.localDate)
        XCTAssertEqual(display.occurrences.map(\.seriesID), ["normal"])
        let context = try XCTUnwrap(display.limited.first)
        XCTAssertTrue(context.isWholeSeriesContext)
        XCTAssertEqual(context.seriesID, "dense")
        XCTAssertEqual(context.owner?.id, "test-owner")
        let days = try (0...6).map { try weekStart.adding($0).localDate }
        let bands = PrivateEventWeekLayout.bands(events: display.occurrences.map(\.event), days: days)
        XCTAssertEqual(bands.map(\.lane), [0])
        XCTAssertEqual(bands.first?.startColumn, 0)
        XCTAssertEqual(bands.first?.endColumn, 6)
        XCTAssertEqual(store.privateEvents, [dense, ordinary])
    }

    func testWholeSeriesContextDoesNotAdoptChangedOwner() async throws {
        let event = source()
        var writes = 0
        let store = service(event) { _ in writes += 1 }
        let context = try XCTUnwrap(store.privateSeriesForEditing().first)
        store.stopListening()
        let newStore = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [event], privateEventUserID: "different-owner") { _ in writes += 1 }
        let form = PrivateEventFormViewModel(occurrence: context, service: newStore)
        form.title = "change"
        let saved = await form.save()
        let deleted = await form.delete()
        XCTAssertFalse(saved)
        XCTAssertFalse(deleted)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(newStore.privateEvents, [event])
    }

    func testNewDenseSeriesIsRejectedBeforeWriteAndKeepsInputs() async throws {
        let first = try PrivateEventDay("1900-01-01")
        var writes = 0
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [], privateEventUserID: "test-owner") { _ in writes += 1 }
        let form = PrivateEventFormViewModel(initialDate: first.localDate, service: store)
        form.title = "new"
        form.frequency = .daily
        form.setEndDate("2200-01-01")
        let saved = await form.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(form.endDate, "2200-01-01")
        XCTAssertEqual(form.frequency, .daily)
        XCTAssertNotNil(form.errorMessage)
    }
    private func source() -> PrivateEvent {
        let day = try! PrivateEventDay("2026-11-01")
        return PrivateEvent(id: "series", title: "base", date: day.raw, memo: "memo", privateRecurrence: .init(rule: .init(frequency: .daily), originAnchor: day))
    }
    private func service(_ event: PrivateEvent, write: @escaping (FirestoreService.PrivateEventMutation) async throws -> Void) -> FirestoreService {
        FirestoreService(schedules: [], categories: [], records: [], privateEvents: [event], privateEventUserID: "isolated", privateEventWrite: write)
    }
    func testFailureRetryAndThisOnlyRuleChangeKeepAllInput() async throws {
        var calls = 0
        let event = source()
        let store = service(event) { _ in calls += 1; if calls == 1 { throw URLError(.notConnectedToInternet) } }
        let opened = try XCTUnwrap(event.resolve(PrivateEventDay("2026-11-15")))
        let form = PrivateEventFormViewModel(occurrence: opened, service: store)
        form.title = "draft"; form.memo = "memo draft"; form.frequency = .weekly; form.repeatWeekdays = [2, 4]
        form.endsOnDate = true; form.repeatUntil = "2026-12-31"
        var saved = await form.save(scope: .thisOnly)
        XCTAssertFalse(saved); XCTAssertEqual(calls, 0)
        saved = await form.save(scope: .all)
        XCTAssertFalse(saved); XCTAssertEqual(store.privateEvents, [event])
        XCTAssertEqual(form.title, "draft"); XCTAssertEqual(form.memo, "memo draft")
        XCTAssertEqual(form.repeatWeekdays, [2, 4]); XCTAssertEqual(form.repeatUntil, "2026-12-31")
        saved = await form.save(scope: .all)
        XCTAssertTrue(saved); XCTAssertEqual(calls, 2)
        XCTAssertEqual(store.privateEvents.first?.id, "series"); XCTAssertEqual(store.privateEvents.first?.date, "2026-11-01")
        XCTAssertEqual(store.privateEvents.first?.privateRecurrence?.rule.frequency, .weekly)
    }

    func testNewSeriesRequiresAStartOnOrBeforeTheRepeatEnd() async throws {
        var writes = 0
        let store = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [], privateEventUserID: "isolated", privateEventWrite: { _ in writes += 1 })
        let form = PrivateEventFormViewModel(initialDate: try PrivateEventDay("2026-11-02").localDate, service: store)
        form.title = "draft"
        form.memo = "keep this"
        form.frequency = .weekly
        form.repeatWeekdays = [5]
        form.endsOnDate = true

        for end in ["2026-11-01", "2026-11-04"] {
            form.repeatUntil = end
            let saved = await form.save()
            XCTAssertFalse(saved)
            XCTAssertEqual(writes, 0)
            XCTAssertTrue(store.privateEvents.isEmpty)
            XCTAssertNotNil(form.validationErrors["repeatUntil"])
            XCTAssertEqual(form.date, "2026-11-02")
            XCTAssertEqual(form.repeatWeekdays, [5])
            XCTAssertEqual(form.repeatUntil, end)
            XCTAssertEqual(form.memo, "keep this")
        }

        form.repeatUntil = "2026-11-05"
        let saved = await form.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(writes, 1)
        let event = try XCTUnwrap(store.privateEvents.first)
        XCTAssertNotNil(try event.resolve(PrivateEventDay("2026-11-05")))
    }

    func testSeriesEditRequiresAnEntryPointAndCanKeepPastOrIndividualOccurrences() async throws {
        let base = source()
        let opened = try XCTUnwrap(base.resolve(PrivateEventDay("2026-11-04")))
        var writes = 0
        let store = service(base) { _ in writes += 1 }
        let form = PrivateEventFormViewModel(occurrence: opened, service: store)
        form.endsOnDate = true
        form.repeatUntil = "2026-10-31"
        var saved = await form.save(scope: .all)
        XCTAssertFalse(saved)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(store.privateEvents, [base])
        XCTAssertEqual(form.repeatUntil, "2026-10-31")

        saved = await form.save(scope: .future)
        XCTAssertTrue(saved)
        XCTAssertEqual(writes, 1)
        let future = try XCTUnwrap(store.privateEvents.first)
        XCTAssertNotNil(try future.resolve(PrivateEventDay("2026-11-03")))
        XCTAssertNil(try future.resolve(PrivateEventDay("2026-11-04")))

        let withIndividual = try base.editing(opened, with: .init(title: "individual"), scope: .thisOnly)
        let other = service(withIndividual) { _ in writes += 1 }
        let individual = try XCTUnwrap(withIndividual.resolve(PrivateEventDay("2026-11-04")))
        let edit = PrivateEventFormViewModel(occurrence: individual, service: other)
        edit.endsOnDate = true
        edit.repeatUntil = "2026-10-31"
        saved = await edit.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertEqual(writes, 2)
        let result = try XCTUnwrap(other.privateEvents.first)
        XCTAssertEqual(try result.resolve(PrivateEventDay("2026-11-04"))?.content.title, "individual")
        XCTAssertNil(try result.resolve(PrivateEventDay("2026-11-03")))
    }
    func testOwnerChangeBeforeAndDuringWriteCannotResurrectOldData() async throws {
        let event = source(), opened = try XCTUnwrap(event.resolve(PrivateEventDay("2026-11-04")))
        var calls = 0
        let before = service(event) { _ in calls += 1 }
        let oldForm = PrivateEventFormViewModel(occurrence: opened, service: before)
        before.stopListening()
        var saved = await oldForm.save(scope: .all)
        XCTAssertFalse(saved); XCTAssertEqual(calls, 0)
        var during: FirestoreService!
        during = service(event) { _ in calls += 1; during.stopListening() }
        let pending = PrivateEventFormViewModel(occurrence: opened, service: during)
        pending.title = "held"
        saved = await pending.save(scope: .all)
        XCTAssertFalse(saved); XCTAssertTrue(during.privateEvents.isEmpty)
        XCTAssertEqual(pending.title, "held"); XCTAssertNotNil(pending.errorMessage)
    }
    func testCapacityFailureRetainsHistoryAndDraft() async throws {
        enum Capacity: Error { case full }
        let event = source(), opened = try XCTUnwrap(event.resolve(PrivateEventDay("2026-11-04")))
        let store = service(event) { _ in throw Capacity.full }
        let form = PrivateEventFormViewModel(occurrence: opened, service: store)
        form.title = "kept"; form.memo = "kept memo"; form.setEndDate("2026-11-08")
        let saved = await form.save(scope: .thisOnly)
        XCTAssertFalse(saved); XCTAssertEqual(store.privateEvents, [event])
        XCTAssertEqual(form.title, "kept"); XCTAssertEqual(form.endDate, "2026-11-08"); XCTAssertEqual(form.memo, "kept memo")
    }
    func testRepeatOffWithoutHistoryClearsMapAndKeepsRootIdentity() async throws {
        let event = source()
        let store = service(event) { _ in }
        let opened = try XCTUnwrap(event.resolve(PrivateEventDay("2026-11-01")))
        let form = PrivateEventFormViewModel(occurrence: opened, service: store)
        form.frequency = .once
        let saved = await form.save(scope: .all)
        XCTAssertTrue(saved)
        XCTAssertNil(store.privateEvents.first?.privateRecurrence)
        XCTAssertEqual(store.privateEvents.first?.id, "series")
        XCTAssertEqual(store.privateEvents.first?.date, "2026-11-01")
    }
    func testStaleRenderedOccurrenceCannotBindToAnotherOwnerAtFormInit() async throws {
        let event = source()
        let oldStore = service(event) { _ in }
        let shown = try XCTUnwrap(oldStore.privateOccurrences(on: PrivateEventDay("2026-11-04").localDate).first)
        var writes = 0
        let other = FirestoreService(schedules: [], categories: [], records: [], privateEvents: [event], privateEventUserID: "other-owner", privateEventWrite: { _ in writes += 1 })
        let form = PrivateEventFormViewModel(occurrence: shown, service: other)
        form.title = "old draft"
        let saved = await form.save(scope: .all)
        XCTAssertFalse(saved)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(other.privateEvents, [event])
        XCTAssertEqual(form.title, "old draft")
    }
    func testNormalizationDoesNotPinUneditedExceptionFields() async throws {
        var event = source(); event.colorHex = "#aabbcc"; event.memo = " memo "
        let store = service(event) { _ in }
        let opened = try XCTUnwrap(event.resolve(PrivateEventDay("2026-11-04")))
        let form = PrivateEventFormViewModel(occurrence: opened, service: store)
        form.title = "individual"
        let saved = await form.save(scope: .thisOnly)
        XCTAssertTrue(saved)
        let result = try XCTUnwrap(store.privateEvents.first)
        XCTAssertNil(result.privateRecurrence?.exceptions.first?.change.color)
        XCTAssertNil(result.privateRecurrence?.exceptions.first?.change.memo)
        let first = try XCTUnwrap(result.resolve(PrivateEventDay("2026-11-01")))
        let common = try result.editing(first, with: .init(color: "#112233", memo: "new common"), scope: .all)
        let individual = try XCTUnwrap(common.resolve(PrivateEventDay("2026-11-04")))
        XCTAssertEqual(individual.content.title, "individual")
        XCTAssertEqual(individual.content.memo, "new common")
        XCTAssertEqual(individual.content.color, "#112233")
    }

    func testUnchangedThisOnlySaveDoesNotPreserveUnrelatedOriginAfterRuleChange() async throws {
        let base = source()
        let individual = try XCTUnwrap(base.resolve(PrivateEventDay("2026-11-05")))
        let event = try base.editing(individual, with: .init(title: "individual", memo: ""), scope: .thisOnly)
        let store = service(event) { _ in }
        let opened = try XCTUnwrap(event.resolve(PrivateEventDay("2026-11-04")))
        let form = PrivateEventFormViewModel(occurrence: opened, service: store)
        let saved = await form.save(scope: .thisOnly)
        XCTAssertTrue(saved)
        let result = try XCTUnwrap(store.privateEvents.first)
        XCTAssertEqual(result.privateRecurrence?.exceptions, event.privateRecurrence?.exceptions)

        let first = try XCTUnwrap(result.resolve(PrivateEventDay("2026-11-01")))
        let weekly = try result.editing(first, with: .init(frequency: .weekly, weekdays: [1]), scope: .all)
        XCTAssertNil(try weekly.resolve(PrivateEventDay("2026-11-04")))
        let kept = try XCTUnwrap(weekly.resolve(PrivateEventDay("2026-11-05")))
        XCTAssertEqual(kept.content.title, "individual")
        XCTAssertNil(kept.content.memo)
    }
}
