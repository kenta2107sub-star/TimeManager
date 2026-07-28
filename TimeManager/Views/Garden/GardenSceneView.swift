import SwiftUI
import SceneKit

/// SCR-10「誓いの庭」の3D描画（FR-21）。`GardenBuilder`が組んだシーンをSwiftUIに載せる。
/// iOS 16.1ターゲットのため`RealityView`（iOS 18+）は使えず、iOS 14から使えるSceneKitを採用する。
///
/// カメラは`SCNView.allowsCameraControl`ではなく自前のジェスチャーで動かす。以前
/// `allowsCameraControl`を使った際「地面の外まで見えてしまう」問題が起きたため、
/// 可動範囲を制限した自前のジェスチャー処理にしている（2026-07-24、詳細はbasic_design.md SCR-10参照）。
///
/// 2026-07-24（6回目の変更）：縦ドラッグで**庭（回転台＝`GardenBuilder.turntableName`ノード）を
/// 手前に傾ける**方式。上にスワイプするほど傾きが増し、庭を真横（水平）に近い角度で見られる
/// ようになる。カメラは常に固定（デフォルトの仰角・方位角）で、ピンチによるズームのみ引き続き扱う。
///
/// 傾きの回転軸は**単純なX軸ではなく、カメラの方位角（45°固定）に合わせた対角線上の軸**
/// （`(cos45°, 0, -sin45°)`）にしている。単純なX軸で試したところ、正方形の庭がひし形に歪んで
/// 見えたり柵の外に土台がはみ出したりして「真横に近づく」という見え方にならなかったため、
/// カメラの向きに対して正しい軸を計算して使っている。
///
/// 正方形の庭には対角線が2本あり、どちらを回転軸に選ぶかで「手前・奥の角が動くか」
/// 「左右の角が動くか」が変わる（軸上の2点は回転しても動かないため）。実機確認を2回
/// 行って初めて、手前の角を上げるには「左右の角を通る対角線」を軸にする必要があると判明した
/// （最初に選んだ軸は手前・奥の角を通る対角線で、これでは原理的に手前の角は動かせなかった）。
/// 4隅に色マーカーを立てたmacOSレンダリングでどの軸・符号が正しいかを検証済み。
struct GardenSceneView: UIViewRepresentable {
    let health: PlantHealth
    var reduceMotion: Bool = false
    /// 光の時間帯を決める時刻（0〜23）。画面を開いた時点の時刻を渡す
    /// （2026-07-24の3D拡張。開いている間に時間帯をまたいでも切り替えない）
    var hour: Int = 12

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        // 背景は透過させ、アプリ側の背景をそのまま透かす（空色の板が出ないようにする）
        scnView.scene = GardenBuilder.makeScene(health: health, reduceMotion: reduceMotion, background: nil, hour: hour)
        scnView.allowsCameraControl = false
        scnView.autoenablesDefaultLighting = false
        scnView.antialiasingMode = .multisampling4X
        scnView.backgroundColor = .clear
        scnView.isOpaque = false
        context.coordinator.currentHealth = health
        context.coordinator.cameraNode = scnView.scene?.rootNode.childNodes.first { $0.camera != nil }
        context.coordinator.turntableNode = scnView.scene?.rootNode.childNode(withName: GardenBuilder.turntableName, recursively: false)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        scnView.addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        scnView.addGestureRecognizer(pinch)

        return scnView
    }

    func updateUIView(_ scnView: SCNView, context: Context) {
        guard context.coordinator.currentHealth != health else { return }
        context.coordinator.currentHealth = health
        guard let turntable = context.coordinator.turntableNode else { return }
        // 植物のマテリアル・傾きだけを更新する（シーン全体は作り直さない）
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.8
        GardenBuilder.applyHealth(health, to: turntable)
        SCNTransaction.commit()
    }

    final class Coordinator {
        var currentHealth: PlantHealth?
        weak var cameraNode: SCNNode?
        weak var turntableNode: SCNNode?

        /// 庭の傾き（0°＝現在のアイソメトリック構図、35.26°＝真横（水平）に近い構図）
        var tilt = Float(0)
        var scale = GardenBuilder.Camera.defaultOrthographicScale

        /// ジェスチャー開始時点のスナップショット（差分計算の基準）
        private var tiltAtGestureStart: Float = 0
        private var scaleAtGestureStart: CGFloat = 0

        /// 1ポイントのドラッグで何度動かすか
        private let degreesPerPoint: Float = 0.18
        /// 傾きの上限（カメラの仰角と同じ35.26°まで＝真横相当）
        private let maxTilt = GardenBuilder.Camera.maxElevationDegrees

        /// カメラの方位角（45°固定）に合わせた傾きの回転軸。
        /// 正方形の庭の対角線は2本あり、`(cos(azimuth), 0, sin(azimuth))`側の対角線は
        /// 手前・奥の角を通る軸（＝この軸で回すと手前・奥の角は動かず、左右の角だけが
        /// 上下する）、`(cos(azimuth), 0, -sin(azimuth))`側は左右の角を通る軸（＝手前・奥の
        /// 角が上下する）。「手前の角を上げたい」という要望には後者が必要だとコーナーに
        /// 色マーカーを立てたレンダリングで検証済み
        private static let tiltAxis: SCNVector3 = {
            let azimuth = GardenBuilder.Camera.maxAzimuthDegrees * .pi / 180
            return SCNVector3(cos(azimuth), 0, -sin(azimuth))
        }()

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let turntableNode = turntableNode else { return }
            switch gesture.state {
            case .began:
                tiltAtGestureStart = tilt
            case .changed, .ended:
                // 上にスワイプする（translation.yが負）ほど傾きが増え、庭が真横に近づく
                let translation = gesture.translation(in: gesture.view)
                let newTilt = tiltAtGestureStart - Float(translation.y) * degreesPerPoint
                tilt = min(max(newTilt, 0), maxTilt)
                // マーカー検証済みの軸・符号の組み合わせ（手前の角が上がる）
                let axis = Coordinator.tiltAxis
                turntableNode.rotation = SCNVector4(axis.x, axis.y, axis.z, -tilt * .pi / 180)
            default:
                break
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let cameraNode = cameraNode else { return }
            switch gesture.state {
            case .began:
                scaleAtGestureStart = scale
            case .changed, .ended:
                // ピンチのscaleは指を広げると1より大きくなる＝寄る（orthographicScaleは小さくする）
                let newScale = scaleAtGestureStart / gesture.scale
                scale = min(max(newScale, GardenBuilder.Camera.minOrthographicScale), GardenBuilder.Camera.defaultOrthographicScale)
                GardenBuilder.updateCamera(cameraNode,
                                           elevationDegrees: GardenBuilder.Camera.maxElevationDegrees,
                                           azimuthDegrees: GardenBuilder.Camera.maxAzimuthDegrees,
                                           orthographicScale: scale)
            default:
                break
            }
        }
    }
}
