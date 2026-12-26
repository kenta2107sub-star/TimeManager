import SwiftUI
import UIKit

/// 「育つ帳面」デザインシステムに沿ったボタンスタイル・ハプティック・共通モディファイア。
/// 2026-07-24デザイン刷新：やわらかい立体（`.softCard()`／`.raisedSurface()`／`.insetSurface()`）を
/// ここに一元定義する。画面ファイルで影の値を直接指定しないこと。

struct PrimaryButtonStyle: ButtonStyle {
    var isDestructive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.appFont(.body))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background {
                if isDestructive {
                    Color.appDestructive
                } else {
                    LinearGradient(
                        colors: [.appButton, .appButtonDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .foregroundStyle(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous))
            .appShadow(.raised, isPressed: configuration.isPressed)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: DesignTokens.motionDuration), value: configuration.isPressed)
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
