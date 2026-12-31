import SwiftUI

/// 日を押して選ぶ1か月のカレンダー（基本設計12-1「プライベート」）。何日間か続く予定は、始まりから終わりまでを帯でつなぐ
struct DayRangeCalendar: View {
    let range: DayRange?
    let colorHex: String
    let onPick: (PrivateEventDay) -> Void
    @State private var month: MonthGrid

    private let today = try? PrivateEventDay(localDate: Date())
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    init(range: DayRange?, colorHex: String, onPick: @escaping (PrivateEventDay) -> Void) {
        self.range = range
        self.colorHex = colorHex
        self.onPick = onPick
        let shown = range?.start ?? (try? PrivateEventDay(localDate: Date()))
        _month = State(initialValue: shown.map(MonthGrid.init(containing:)) ?? MonthGrid(year: 2026, month: 1))
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                arrow("chevron.left", "前の月", by: -1)
                Spacer(minLength: 0)
                // 何年も先の日へは、年を選んで移る
                Menu {
                    Picker("年", selection: Binding(get: { month.year }, set: { month = MonthGrid(year: $0, month: month.month) })) {
                        ForEach(years, id: \.self) { Text(verbatim: "\($0)年").tag($0) }
                    }
                } label: {
                    Text(month.title).font(.appFont(.headline).monospacedDigit()).foregroundStyle(Color.appInk).frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("\(month.title)。押すと、年を選べます")
                Spacer(minLength: 0)
                arrow("chevron.right", "次の月", by: 1)
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Weekday.allCases) { day in
                    Text(day.shortLabel).font(.appFont(.caption, weight: .regular)).foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
                }
                ForEach(0..<month.leadingBlanks, id: \.self) { Color.clear.frame(height: 1).id("blank\($0)").accessibilityHidden(true) }
                ForEach(month.days, id: \.raw) { cell($0) }
            }
        }
        // 1週間を1行に収めるため、文字の拡大に上限を付ける
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// 誕生日や記念日を元の年で入れられるように、100年前まで選べるようにする
    private var years: [Int] {
        let current = today?.parts[0] ?? month.year
        return Array(Set(Array(max(1, current - 100)...min(9999, current + 20)) + [month.year])).sorted()
    }

    private func arrow(_ symbol: String, _ label: String, by months: Int) -> some View {
        Button {
            Haptics.impact(.light)
            month = month.moved(by: months)
        } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Color.appLeafText)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func cell(_ day: PrivateEventDay) -> some View {
        let isEdge = day == range?.start || day == range?.end
        let isInside = range.map { $0.start <= day && day <= $0.end } ?? false
        let color = Color(hex: colorHex)
        return Button {
            Haptics.impact(.light)
            onPick(day)
        } label: {
            Text(verbatim: "\(day.parts[2])")
                .font(.appFont(.body, weight: isEdge || day == today ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(isEdge ? Color.readableTextColor(onHex: colorHex) : .appInk)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background { if isEdge { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color) } }
                .overlay { if day == today, !isEdge { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.appLeafText, lineWidth: 1.5) } }
                .background { if isInside, range?.dayCount ?? 1 > 1 { band(day, color: color) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(day))
        .accessibilityAddTraits(isInside ? .isSelected : [])
    }

    private func label(_ day: PrivateEventDay) -> String {
        var words = ["\(day.parts[1])月\(day.parts[2])日", (Weekday(calendarWeekday: day.weekday)?.shortLabel ?? "") + "曜"]
        if day == today { words.append("今日") }
        if let range, range.dayCount > 1 {
            if day == range.start { words.append("始まり") }
            if day == range.end { words.append("終わり") }
        }
        return words.joined(separator: "、")
    }

    /// 始まりと終わりの日は、内側の半分だけに敷く
    private func band(_ day: PrivateEventDay, color: Color) -> some View {
        HStack(spacing: 0) {
            color.opacity(day == range?.start ? 0 : 0.28)
            color.opacity(day == range?.end ? 0 : 0.28)
        }
        .padding(.vertical, 4)
    }
}
