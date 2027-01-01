import CoreText
import SwiftUI
import UIKit

/// デザインシステムのトークン定義（basic_design.md「スタイリング方針・デザインシステム」準拠）。
/// カラー・角丸・スペーシングを一元管理し、画面ファイルへの直接ハードコードを避ける。
enum DesignTokens {

    // MARK: - Corner Radius
    // 2026-07-24デザイン刷新：紙の四角さ（4pt）から、やわらかい立体に合う角丸へ変更した。

    static let cornerRadiusMedium: CGFloat = 14
    /// カード面（`.softCard()`）
    static let cornerRadiusCard: CGFloat = 16
    /// ボタン・浮くもの（`.raisedSurface()`）
    static let cornerRadiusButton: CGFloat = 12
    /// チップ・小さな枠（`.insetSurface()`）
    static let cornerRadiusChip: CGFloat = 10

    // MARK: - Depth（やわらかい立体）
    // 影は深緑（`#1F2A22`系）を薄く敷く。黒い影はくすむため使わない。
    // ダークモードでは影が見えないため不透明度を約半分にし、代わりにカード面を背景より明るくして浮きを出す。

    static let shadowSoftRadius: CGFloat = 8
    static let shadowSoftOffsetY: CGFloat = 2
    static let shadowRaisedRadius: CGFloat = 12
    static let shadowRaisedOffsetY: CGFloat = 4

    // MARK: - Spacing（ゆったりめの情報密度）

    static let spacingS: CGFloat = 12
    static let spacingM: CGFloat = 16
    static let spacingL: CGFloat = 24
    static let spacingXL: CGFloat = 32

    // MARK: - Motion

    static let motionDuration: Double = 0.2
    static let completionAnimation: Animation = .spring(response: 0.3, dampingFraction: 0.6)
}

/// 画面をまたいで同じ意味に使う印（2027-01-01に本人が選択）
enum AppSymbol {
    /// 約束
    static let promise = "lock"
    /// アプリ休み。iPhoneのスクリーンタイムと同じ砂時計
    static let rest = "hourglass"
}

private extension Color {
    init(light: String, dark: String) {
        self.init(uiColor: UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }
}

private extension UIColor {
    convenience init(hex: String) {
        let hexString = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var rgbValue: UInt64 = 0
        Scanner(string: hexString).scanHexInt64(&rgbValue)
        let red = CGFloat((rgbValue & 0xFF0000) >> 16) / 255
        let green = CGFloat((rgbValue & 0x00FF00) >> 8) / 255
        let blue = CGFloat(rgbValue & 0x0000FF) / 255
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}

// MARK: - 「育つ帳面」トークン（2026-07-24デザイン刷新：緑基調＋やわらか立体）
// 帳面の骨格（罫線・円相・墨線）は残したまま、基調を朱から緑へ移した。

extension Color {
    /// 若葉色の紙（背景）
    static let appPaper = Color(light: "#EDF3EA", dark: "#121A15")
    /// 浮くカードの面（背景より明るい／ダークでは背景よりわずかに明るい）
    static let appCard = Color(light: "#FFFFFF", dark: "#1E2A22")
    /// 深い森の色（主文字・筆致）
    static let appInk = Color(light: "#1F2A22", dark: "#E6EFE5")
    /// 補助文字 — コントラスト比 5.4:1 / 8.2:1
    static let appInkMuted = Color(light: "#55655A", dark: "#A3B5A6")
    /// 罫線・かすれ（非テキスト装飾用。文字色に使わない）
    static let appInkFaint = Color(light: "#CBD9C9", dark: "#33453A")
    /// 主色の図形（FAB・「誓」印・墨線・タブ・トグル）
    static let appLeaf = Color(light: "#2E7D52", dark: "#4FB27B")
    /// 主色の文字（コントラスト比 6.6:1 / 9.1:1）
    static let appLeafText = Color(light: "#206045", dark: "#6FCB95")
    /// 主色の薄色（帯・下地用）
    static let appLeafFaint = Color(light: "#CFE6D6", dark: "#23402F")
    /// グラデーションの濃い側
    static let appLeafDeep = Color(light: "#1B5137", dark: "#2F6E4C")
    /// 塗りのボタンの地と文字（比 5.0:1 / 6.7:1）。暗い表示では、浮いた面の上でも沈まない明るい緑にする
    static let appButton = Color(light: "#2E7D52", dark: "#4FB27B")
    static let appButtonText = Color(light: "#FFFFFF", dark: "#121A15")
    /// 浮いた面（計測中のパネル・操作の知らせ）と、その縁。面だけでは背景と見分けにくいので、必ず組で使う
    static let appRaised = Color(light: "#FFFFFF", dark: "#2A3A30")
    static let appOutline = Color(light: "#748A7B", dark: "#728C7C")
    /// 朱。時間軸の現在時刻に使う
    static let appSeal = Color(light: "#B23A28", dark: "#E06046")
    static let appSealText = Color(light: "#FFFFFF", dark: "#121A15")
    /// 赤い地に載せる文字
    static let appDestructiveText = Color(light: "#FFFFFF", dark: "#121A15")
    /// 立体の影に敷く色（黒ではなく深緑。くすませないため）
    static let appShadowTint = Color(light: "#1F2A22", dark: "#000000")
    static let privateEventText = Color(light: "#6C496F", dark: "#D3A7D8")
    /// 淡い紫の面上では、ダーク表示でも濃い紫を保つ。
    static let privateEventIcon = Color(uiColor: UIColor(hex: "#6C496F"))
    static let privateEventBackground = Color(uiColor: UIColor(hex: "#F3EAF2"))
}

// MARK: - 「絵日記帳」時間帯パレット
// 一日の時間帯（朝焼け・昼空・夕暮れ・夜）を表す色。図形用と文字用（コントラスト比4.5:1以上）を分ける。

extension Color {
    /// 朝焼け（5〜10時）
    static let appDawn = Color(light: "#E88A3C", dark: "#F0A05A")
    static let appDawnText = Color(light: "#A64515", dark: "#F0A05A")
    /// 昼空（10〜16時）
    static let appDay = Color(light: "#3E8FC4", dark: "#6FB6E8")
    static let appDayText = Color(light: "#1D6FA3", dark: "#6FB6E8")
    /// 月の表示の土曜。選択中・今日の薄い緑の上でも読める濃さにする（5.1:1）
    static let appSaturdayText = Color(light: "#17608E", dark: "#6FB6E8")
    /// 夕暮れ（16〜19時）
    static let appDusk = Color(light: "#D06A4A", dark: "#EE8A70")
    static let appDuskText = Color(light: "#A6402F", dark: "#EE8A70")
    /// 夜（19〜5時）
    static let appNight = Color(light: "#5B679E", dark: "#9BA6E8")
    static let appNightText = Color(light: "#47517E", dark: "#9BA6E8")
    /// 遊びの差し色
    static let appTeal = Color(light: "#2E8B84", dark: "#4FB3AA")
    static let appMustard = Color(light: "#C79102", dark: "#E6C34A")
}

extension DesignTokens {
    /// 遊び心のある差し色パレット（タリー・墨線・紙吹雪などの図形装飾用）
    static let playfulPalette: [Color] = [.appDay, .appTeal, .appMustard, .appDusk, .appNight, .appDawn]
}

/// アプリの書体 IBM Plex Sans JP（詳細設計15-7）。本体は最初に使うときに登録し、拡張は`Info.plist`の`UIAppFonts`でも登録する。
/// 書体の名前はファイル名と違う（`Medium`は`Medm`、`SemiBold`は`SmBld`）
enum AppTypeface {
    static let regular = "IBMPlexSansJP", medium = "IBMPlexSansJP-Medm", semiBold = "IBMPlexSansJP-SmBld"
    static let files = [regular: "IBMPlexSansJP-Regular", medium: "IBMPlexSansJP-Medium", semiBold: "IBMPlexSansJP-SemiBold"]

    /// 使える書体。拡張には、使う太さだけを入れている
    static let available: Set<String> = {
        for (name, file) in files where UIFont(name: name, size: 12) == nil {
            guard let url = Bundle.main.url(forResource: file, withExtension: "otf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return Set(files.keys.filter { UIFont(name: $0, size: 12) != nil })
    }()

    /// 太さに合う書体。その太さがなければ近いもの、1つも読めなければ`nil`（iOSの書体を使う）
    static func name(for weight: Font.Weight, in available: Set<String> = available) -> String? {
        let candidates: [String]
        switch weight {
        case .ultraLight, .thin, .light, .regular: candidates = [regular, semiBold]
        case .medium: candidates = [medium, semiBold, regular]
        default: candidates = [semiBold, medium, regular]
        }
        return candidates.first(where: available.contains)
    }

    /// 文字の大きさの設定が標準のときの大きさ。iOSの書体と同じにする
    static func size(of style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        default: return 17
        }
    }
}

extension Font {
    /// アプリ全体の書体。文字を大きくする設定に従う
    static func appFont(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        guard let name = AppTypeface.name(for: weight) else { return .system(style, design: .default).weight(weight) }
        return .custom(name, size: AppTypeface.size(of: style), relativeTo: style)
    }

    /// 枠の大きさが決まっている所（月の表示のマス、円グラフの中）の文字。文字を大きくする設定では変わらない
    static func appFont(fixed size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard let name = AppTypeface.name(for: weight) else { return .system(size: size, weight: weight) }
        return .custom(name, fixedSize: size)
    }
}

/// 文字の指定がない所にも、アプリの書体を使う。この書体は行の高さが文字と同じで詰まるため、行間も足す
private struct AppTextDefaults: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var lineSpacing: CGFloat = 4

    func body(content: Content) -> some View {
        content.font(.appFont(.body, weight: .regular)).lineSpacing(lineSpacing)
    }
}

extension View {
    /// 画面の一番外側に付ける。UIKitから出す画面とタブの中には伝わらないので、それぞれに付ける
    func appTextDefaults() -> some View { modifier(AppTextDefaults()) }

    /// 何行も書ける入力欄に付ける。UIKitが描き、アプリの書体だと行の間が文字1つ分空くため、iOSの書体を使う
    func multilineInputText() -> some View { font(.body).lineSpacing(0) }
}

extension Color {
    /// カードの縁（面だけでは輪郭が出ない場面の補助線）
    static let appBorder = Color(light: "#DCE7DA", dark: "#2C3B32")
    /// 削除など破壊的操作の赤
    static let appDestructive = Color(light: "#C81E1E", dark: "#F87171")
}

// MARK: - 立体（Depth）

/// 影の階層。basic_design.md「デザイン刷新（2026-07-24）／2. 立体のルール」に対応する。
enum AppDepth {
    /// 面（カード）
    case soft
    /// 浮くもの（FAB・保存ボタン・選択中のチップ）
    case raised
}

private struct AppShadowModifier: ViewModifier {
    let depth: AppDepth
    let isPressed: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// ダークモードでは黒い影がほとんど見えないため不透明度を落とす
    /// （代わりに`appCard`が背景より明るいことで浮きを表現する）
    private var opacity: Double {
        let base: Double
        switch depth {
        case .soft: base = colorScheme == .dark ? 0.30 : 0.12
        case .raised: base = colorScheme == .dark ? 0.42 : 0.22
        }
        return isPressed ? base * 0.45 : base
    }

    private var radius: CGFloat {
        let base = depth == .soft ? DesignTokens.shadowSoftRadius : DesignTokens.shadowRaisedRadius
        return isPressed ? base * 0.5 : base
    }

    private var offsetY: CGFloat {
        let base = depth == .soft ? DesignTokens.shadowSoftOffsetY : DesignTokens.shadowRaisedOffsetY
        return isPressed ? base * 0.4 : base
    }

    func body(content: Content) -> some View {
        content.shadow(color: Color.appShadowTint.opacity(opacity), radius: radius, y: offsetY)
    }
}

extension View {
    /// 影のみを与える（形の指定は呼び出し側で行う）。押している間は沈み込む。
    func appShadow(_ depth: AppDepth, isPressed: Bool = false) -> some View {
        modifier(AppShadowModifier(depth: depth, isPressed: isPressed))
    }

    /// 面：淡い緑の紙の上にふわっと浮く白いカード。行・セクション・入力欄の地に使う。
    func softCard(cornerRadius: CGFloat = DesignTokens.cornerRadiusCard, padding: CGFloat? = nil) -> some View {
        self
            .padding(padding ?? 0)
            .background(Color.appCard)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .appShadow(.soft)
    }

    /// 浮くもの：FAB・保存ボタン・選択中のチップ。`softCard`より強い影を持つ。
    func raisedSurface(cornerRadius: CGFloat = DesignTokens.cornerRadiusButton, isPressed: Bool = false) -> some View {
        self
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .appShadow(.raised, isPressed: isPressed)
    }

    /// 沈むもの：入力欄の内側・未選択の枠。影ではなく、地色を一段落として奥行きを出す。
    func insetSurface(cornerRadius: CGFloat = DesignTokens.cornerRadiusChip) -> some View {
        self
            .background(Color.appPaper)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.appInkFaint.opacity(0.8), lineWidth: 1)
            )
    }
}
