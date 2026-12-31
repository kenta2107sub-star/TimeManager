import SwiftUI
import UIKit

/// 「育つ帳面」デザインシステムに沿ったボタンスタイル・ハプティック・共通モディファイア。
/// 2026-07-24デザイン刷新：やわらかい立体（`.softCard()`／`.raisedSurface()`／`.insetSurface()`）を
/// ここに一元定義する。画面ファイルで影の値を直接指定しないこと。

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var isDestructive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.appFont(.body))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(isDestructive ? Color.appDestructive : Color.appButton)
            .foregroundStyle(isDestructive ? Color.appDestructiveText : Color.appButtonText)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous))
            .appShadow(.raised, isPressed: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: DesignTokens.motionDuration), value: configuration.isPressed)
    }
}

/// 入力画面の決定ボタン。どの画面でも`safeAreaInset(edge: .bottom)`で画面の下に置く（詳細設計16-7）
struct SaveBar: View {
    var title = "保存"
    var busyTitle = "保存中…"
    var isBusy = false
    var isDisabled = false
    var isDestructive = false
    var identifier = "save-bar"
    let action: () -> Void

    var body: some View {
        Button(isBusy ? busyTitle : title) {
            Haptics.impact()
            action()
        }
        .buttonStyle(PrimaryButtonStyle(isDestructive: isDestructive))
        .disabled(isBusy || isDisabled)
        .accessibilityIdentifier(identifier)
        .padding(.horizontal).padding(.vertical, 10)
        .background(Color.appPaper)
    }
}

/// 行やカードの中に置く塗りのボタン（開始・ストップなど）
struct CapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.appFont(.subheadline, weight: .bold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minWidth: 76, minHeight: 44)
            .foregroundStyle(Color.appButtonText)
            .background(Color.appButton, in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: DesignTokens.motionDuration), value: configuration.isPressed)
    }
}

/// 地も枠もない文字のボタン。文字の外側まで、44pt以上を押せるようにする
struct TextButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var color = Color.appLeafText
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.appFont(.subheadline, weight: .bold))
            .foregroundStyle(color)
            .frame(minWidth: 44, maxWidth: fillsWidth ? .infinity : nil, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
    }
}

/// 入力のまちがいを、直す所のすぐ下に出す文
struct FormErrorText: View {
    let message: String

    var body: some View {
        Text(message).font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appDuskText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension Section where Parent == Text, Content: View, Footer == EmptyView {
    /// 標準の見出しは灰色が薄く、明るい表示で読みにくいので、補足の文字の色で書く
    init(titled title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title).font(.appFont(.footnote, weight: .regular)).foregroundColor(Color.appInkMuted) })
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.appFont(.body))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(Color.appInk)
            .background(Color.appCard)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous)
                    .stroke(Color.appBorder, lineWidth: 1)
            )
            .appShadow(.soft, isPressed: configuration.isPressed)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: DesignTokens.motionDuration), value: configuration.isPressed)
    }
}

extension View {
    /// カード背景（`softCard`の別名。既存呼び出し互換のため残す）
    func appCardBackground() -> some View {
        softCard()
    }

    /// 「約束の時間」スケジュール行の視覚的区別（緑の左罫＋薄い緑の下地）
    func protectedTimeRowStyle(isProtected: Bool) -> some View {
        self
            .padding(.leading, isProtected ? DesignTokens.spacingS : 0)
            .background(isProtected ? Color.appLeafFaint.opacity(0.3) : Color.clear)
            .overlay(alignment: .leading) {
                if isProtected {
                    Rectangle()
                        .fill(Color.appLeaf)
                        .frame(width: 3)
                }
            }
    }
}

enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
