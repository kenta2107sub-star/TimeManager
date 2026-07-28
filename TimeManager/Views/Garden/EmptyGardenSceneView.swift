import SwiftUI
import SceneKit

/// SCR-03 空状態（予定0件）に表示するミニ3D庭（2026-07-24の3D拡張・3回目）。
/// 「済」0件のミニ庭（芝＋じょうろ）を表示する。もともとの2Dイラスト
/// （`EmptyScheduleIllustration`。晴れ・曇り・点線の＋マーク）はこの画面では廃止し、
/// この3D表現に置き換えた（カレンダー画面の空状態には引き続き使う）。
/// 2026-07-27：庭の上空に浮かべていた3Dの「＋」マークは、ユーザー判断で撤回した。
struct EmptyGardenSceneView: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.scene = GardenBuilder.makeEmptyPromptScene()
        scnView.backgroundColor = .clear
        scnView.isOpaque = false
        scnView.allowsCameraControl = false
        scnView.autoenablesDefaultLighting = false
        scnView.antialiasingMode = .multisampling4X
        scnView.isUserInteractionEnabled = false
        // 動きのない静止シーンのため、継続的な再生は不要
        scnView.isPlaying = false
        return scnView
    }

    func updateUIView(_ scnView: SCNView, context: Context) {}
}
