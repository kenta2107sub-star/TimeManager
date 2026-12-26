import SwiftUI

/// 入力を変えたまま閉じるときに、捨ててよいかを確かめる（要件定義書「2026-12-26 UIUXの改善に伴う仕様変更」）。
/// 下へのスワイプは、変更がある間だけ止める。「キャンセル」から確かめる
struct DiscardConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let hasChanges: Bool
    let isSaving: Bool
    let discard: () -> Void

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(isSaving || hasChanges)
            .confirmationDialog("変更を捨てますか？", isPresented: $isPresented, titleVisibility: .visible) {
                Button("変更を捨てる", role: .destructive, action: discard)
                Button("編集を続ける", role: .cancel) {}
            } message: {
                Text("まだ保存していません。")
            }
    }
}
