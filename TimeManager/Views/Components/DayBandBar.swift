import SwiftUI

/// 時刻を決めるときに見せる、1日の帯（基本設計12-1）。地は夜・昼・夜の空の色、濃い所が休みの時間
struct LockBandBar: View {
    let bands: [DayBand]
    /// 読み上げに使う、帯の名前
    let name: String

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
                            .overlay { if length >= 22 { Image(systemName: AppSymbol.rest).font(.system(size: 13, weight: .medium)).foregroundStyle(.white) } }
                            .frame(width: length)
                            .offset(x: width * CGFloat(band.start) / 1440)
                    }
                }
            }
            .frame(height: 30)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous))
            HStack {
                ForEach(["0時", "6", "12", "18", "24"], id: \.self) { text in
                    Text(text)
                    if text != "24" { Spacer(minLength: 0) }
                }
            }
            .font(.appFont(.caption, weight: .regular).monospacedDigit()).foregroundStyle(Color.appInkMuted)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bands.isEmpty ? "\(name)はありません"
            : "\(name)、" + bands.map { "\(ClockText.text($0.start))から\($0.end == 1440 ? "24:00" : ClockText.text($0.end))まで" }.joined(separator: "、"))
    }
}
