import SwiftUI

/// カテゴリの色を表す3Dのインクの壺（SCR-04・SCR-07。2026-07-24の3D拡張）。
/// 実体は`InkPotRenderer`がオフスクリーンに描いてキャッシュした画像で、`SCNView`は生成しない。
///
/// 初回の描画は数十msかかるため**バックグラウンドで描き、描き上がるまでは従来の色の丸を出す**
/// （一覧に8個並ぶと同時に描くことになるため、メインスレッドで待つとスクロールが引っかかる）。
struct InkPotIcon: View {
    let colorHex: String
    var size: CGFloat = 28

    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Circle()
                    .fill(Color(hex: colorHex))
                    .padding(size * 0.14)
            }
        }
        .frame(width: size, height: size)
        .task(id: "\(colorHex)_\(size)_\(displayScale)") {
            let hex = colorHex
            let pointSize = size
            let scale = displayScale
            let rendered = await Task.detached(priority: .userInitiated) {
                InkPotRenderer.image(colorHex: hex, size: pointSize, scale: scale)
            }.value
            image = rendered
        }
    }
}

#Preview("インクの壺") {
    HStack(spacing: 10) {
        ForEach(["#FF6B6B", "#51CF66", "#4DABF7", "#9775FA", "#F4A261"], id: \.self) { hex in
            InkPotIcon(colorHex: hex, size: 44)
        }
    }
    .padding(24)
    .background(Color.appCard)
}
