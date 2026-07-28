import SwiftUI
import SceneKit

/// SCR-03 空の挿絵（`SkyScene`）に重ねる3Dの花（2026-07-24の3D拡張・5回目で作り直し）。
///
/// 「済」1件につき1輪、挿絵の中に3Dの花が並ぶ（旧2D版`FlowerBloom`の位置を踏襲しつつ、
/// 一回り大きく・より中央寄りに配置し直した）。花は表示されている間、常にそよ風にゆれ続ける。
/// このファイルは`HomeView`専用（`JournalVisuals.swift`と違いウィジェット側のビルド対象には
/// 含まれない）ため、`SceneKit`を安心して使える。
struct IllustrationBloomOverlay: UIViewRepresentable {
    /// 今日の「済」の数
    let bloomCount: Int
    /// 全達成の瞬間に増える値。増えるたびに、既存の花がひときわ大きく揺れる一瞬の変化を再生する
    let achievementFlourishToken: Int

    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.scene = GardenBuilder.makeIllustrationBloomScene(bloomCount: bloomCount)
        scnView.backgroundColor = .clear
        scnView.isOpaque = false
        scnView.allowsCameraControl = false
        scnView.autoenablesDefaultLighting = false
        scnView.antialiasingMode = .multisampling4X
        scnView.isUserInteractionEnabled = false
        // 花が常にそよ風でゆれ続けるため、表示されている間は再生し続ける
        scnView.isPlaying = true
        context.coordinator.bloomCount = bloomCount
        context.coordinator.achievementFlourishToken = achievementFlourishToken
        context.coordinator.root = scnView.scene?.rootNode.childNode(
            withName: GardenBuilder.illustrationBloomRootName,
            recursively: false
        )
        return scnView
    }

    func updateUIView(_ scnView: SCNView, context: Context) {
        guard let root = context.coordinator.root else { return }

        if context.coordinator.bloomCount != bloomCount {
            context.coordinator.bloomCount = bloomCount
            GardenBuilder.updateIllustrationBlooms(in: root, bloomCount: bloomCount, animated: true)
        }
        if context.coordinator.achievementFlourishToken != achievementFlourishToken {
            context.coordinator.achievementFlourishToken = achievementFlourishToken
            GardenBuilder.playIllustrationFlourish(in: root)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var bloomCount = 0
        var achievementFlourishToken = 0
        weak var root: SCNNode?
    }
}
