import XCTest
@testable import TimeManager

/// TimeManager/Extensions/Date+TimeManager.swiftのテスト。
/// `dateKey`（"yyyy-MM-dd"文字列化）と`weekday`（Calendar.Component.weekday → Weekday enum変換）を検証する。
final class DateTimeManagerExtensionTests: XCTestCase {

    /// `Date.mockDateFormatter`はja_JPロケール固定・グレゴリオ暦だが、タイムゾーンは明示していない
    /// （実行環境のデフォルトタイムゾーンに依存する）ため、テスト側もCalendar.current基準でDateを構築し、
    /// 実行環境のタイムゾーンに依存させたまま整合させる
    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour // 正午にして日付境界(タイムゾーンによる日跨ぎ)の影響を避ける
        return Calendar.current.date(from: components)!
    }

    // MARK: - dateKey（正常系）

    func test_dateKey_formatsAsYYYYMMDD() {
        let date = makeDate(year: 2026, month: 7, day: 30)

        XCTAssertEqual(date.dateKey, "2026-07-30")
    }

    func test_dateKey_padsSingleDigitMonthAndDay() {
        let date = makeDate(year: 2026, month: 1, day: 5)

        XCTAssertEqual(date.dateKey, "2026-01-05")
    }

    // MARK: - weekday（正常系：2026-07-27(月)〜2026-08-02(日)の1週間で全曜日を検証）

    func test_weekday_monday() {
        XCTAssertEqual(makeDate(year: 2026, month: 7, day: 27).weekday, .mon)
    }

    func test_weekday_tuesday() {
        XCTAssertEqual(makeDate(year: 2026, month: 7, day: 28).weekday, .tue)
    }

    func test_weekday_wednesday() {
        XCTAssertEqual(makeDate(year: 2026, month: 7, day: 29).weekday, .wed)
    }

    func test_weekday_thursday() {
        XCTAssertEqual(makeDate(year: 2026, month: 7, day: 30).weekday, .thu)
    }

    func test_weekday_friday() {
        XCTAssertEqual(makeDate(year: 2026, month: 7, day: 31).weekday, .fri)
    }

    func test_weekday_saturday() {
        XCTAssertEqual(makeDate(year: 2026, month: 8, day: 1).weekday, .sat)
    }

    // MARK: - weekday（エッジケース：Calendar.Component.weekday==1のケース。sun分岐の直接検証）

    func test_weekday_sunday() {
        XCTAssertEqual(makeDate(year: 2026, month: 8, day: 2).weekday, .sun)
    }
}
