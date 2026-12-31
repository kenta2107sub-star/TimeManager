import SwiftUI

/// アプリ休みの1日の帯（基本設計12-1）。地は夜・昼・夜の空の色、濃い所が休みの時間、赤い線がいま
struct LockBandBar: View {
    let bands: [DayBand]
    /// 0:00からの分。`nil`なら線を出さない
    var now: Int?
    /// 読み上げに使う、帯の名前
    var name = "今日の、時刻で決めた休み"

    private static let night = Color(hex: "#2B3568"), dawn = Color(hex: "#8FC7EA"), noon = Color(hex: "#BFE6F7")
    private static let sky = Gradient(stops: [.init(color: night, location: 0), .init(color: dawn, location: 0.28), .init(color: noon, location: 0.5),
                                              .init(color: dawn, location: 0.72), .init(color: night, location: 1)])

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .topLeading) {
                    LinearGradient(gradient: Self.sky, startPoint: .leading, endPoint: .trailing)
                    ForEach(bands, id: \.start) { band in
                        let length = width * CGFloat(band.end - band.start) / 1440
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(hex: "#1D2650"))
                            .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white, lineWidth: 2) }
                            .overlay { if length >= 22 { Image(systemName: "lock").font(.system(size: 13, weight: .medium)).foregroundStyle(.white) } }
                            .frame(width: length)
                            .offset(x: width * CGFloat(band.start) / 1440)
                    }
                    if let now {
                        Rectangle().fill(Color(hex: "#FF4B3A")).frame(width: 5).padding(.horizontal, 2).background(.white)
                            .offset(x: min(max(0, width * CGFloat(now) / 1440 - 4.5), width - 9))
                    }
                }
            }
            .frame(height: 30)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous))
            DayAxis()
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bands.isEmpty ? "\(name)はありません"
            : "\(name)、" + bands.map { "\(ClockText.text($0.start))から\($0.end == 1440 ? "24:00" : ClockText.text($0.end))まで" }.joined(separator: "、"))
    }
}

/// 1日の帯の下に付ける時刻
struct DayAxis: View {
    var body: some View {
        HStack {
            ForEach(["0時", "6", "12", "18", "24"], id: \.self) { text in
                Text(text)
                if text != "24" { Spacer(minLength: 0) }
            }
        }
        .font(.appFont(.caption, weight: .regular).monospacedDigit()).foregroundStyle(Color.appInkMuted)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(true)
    }
}

/// 1日の予定を、カテゴリの色の帯で見せる（基本設計12-1「いつもの日」）
struct ScheduleBandBar: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        let start: String
        let end: String
        let colorHex: String
    }

    let items: [Item]

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ForEach(items) { item in
                    ForEach(DayBand.wrapped(start: item.start, end: item.end), id: \.start) { band in
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(hex: item.colorHex))
                            // 重なる予定と薄い色の予定も、形が分かるようにする
                            .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.appInk.opacity(0.35), lineWidth: 1) }
                            .frame(width: max(4, geometry.size.width * CGFloat(band.end - band.start) / 1440))
                            .offset(x: min(geometry.size.width * CGFloat(band.start) / 1440, geometry.size.width - 4))
                    }
                }
            }
        }
        .frame(height: 30)
        .background(Color.appPaper)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(items.isEmpty ? "予定なし" : items.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            .map { "\(ClockText.short($0.start))から\(ClockText.short($0.end))、\($0.title)" }.joined(separator: "。"))
    }
}

/// 対象の曜日を、7つの小さい文字で見せる
struct WeekdayDots: View {
    let days: Set<Weekday>

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Weekday.allCases) { day in
                let isOn = days.contains(day)
                Text(day.shortLabel).font(.appFont(.caption, weight: isOn ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(isOn ? Color.appLeafText : Color.appInkMuted)
                    .frame(maxWidth: 24, minHeight: 24)
                    .background(isOn ? Color.appLeafFaint : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("対象の曜日、\(AppLockStatusText.weekdays(days))")
    }
}
