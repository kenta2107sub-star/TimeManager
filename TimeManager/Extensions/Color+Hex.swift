import SwiftUI

extension Color {
    init(hex: String) {
        var hexString = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexString = hexString.replacingOccurrences(of: "#", with: "")
        var rgbValue: UInt64 = 0
        Scanner(string: hexString).scanHexInt64(&rgbValue)

        let red = Double((rgbValue & 0xFF0000) >> 16) / 255
        let green = Double((rgbValue & 0x00FF00) >> 8) / 255
        let blue = Double(rgbValue & 0x0000FF) / 255

        self.init(red: red, green: green, blue: blue)
    }

    /// 指定した背景色（16進文字列）の上で読みやすい文字色（白 or 黒）を返す（2026-08-01追加）。
    /// カテゴリ色はユーザーが自由に選べるため、固定の白文字だと薄い色でコントラスト不足になる
    /// （SCR-05の月間カレンダーに表示するカテゴリ色チップの文字色に使う）。
    /// 簡易的な知覚輝度（luma）で判定する。厳密なWCAG相対輝度ではないが、白黒どちらかを
    /// 選ぶだけの用途には十分な精度
    static func readableTextColor(onHex hex: String) -> Color {
        var hexString = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexString = hexString.replacingOccurrences(of: "#", with: "")
        var rgbValue: UInt64 = 0
        Scanner(string: hexString).scanHexInt64(&rgbValue)

        let red = Double((rgbValue & 0xFF0000) >> 16) / 255
        let green = Double((rgbValue & 0x00FF00) >> 8) / 255
        let blue = Double(rgbValue & 0x0000FF) / 255

        let luma = 0.299 * red + 0.587 * green + 0.114 * blue
        return luma > 0.6 ? .black : .white
    }
}
