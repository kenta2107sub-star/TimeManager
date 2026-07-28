import Foundation
import SceneKit
import CoreGraphics
import QuartzCore

#if canImport(UIKit)
import UIKit
typealias PlatformColor = UIColor
#else
import AppKit
typealias PlatformColor = NSColor
#endif

/// 「誓いの時間」の平均遅れ分数を表す4段階の庭の状態。
enum PlantHealth {
    case bud, thriving, wilting, withered

    var label: String {
        switch self {
        case .bud: return "つぼみ"
        case .thriving: return "満開"
        case .wilting: return "萎れ気味"
        case .withered: return "枯れている"
        }
    }
}

/// SCR-10「誓いの庭」の3Dシーンを組み立てる（FR-21）。
///
/// UIKit非依存のSceneKitのみで構成しているため、macOS上のスクリプトから同じコードで
/// レンダリングして見た目を検証できる（`GardenSceneView`はこれをSwiftUIに載せるだけ）。
///
/// 設計方針：花や草を一様にばらまくと「適当に置いた」印象になるため、実際の庭と同じく
/// **花壇（bed）・小道（path）・芝生（lawn）の区画**に分け、同じ植物はまとめて植える。
/// 草むらは芝生の上には置かず、花壇の縁と柵ぎわにだけ配置する。
enum GardenBuilder {

    /// 庭の広さ（正方形の一辺の半分）。
    /// 2026-07-23：置く物を大きくする要望に対し、物のサイズを上げると同時に庭自体を少し狭めて
    /// 相対的な大きさを約2倍にしている（物だけ大きくすると庭からはみ出すため）
    /// 2026-07-23（続報）：「家をさらに1.5倍、それを基準に他も調整」との要望に対し、
    /// レイアウト全体を1.3倍・物のサイズを1.5倍にスケール（サイズの伸びをレイアウトの伸びより
    /// 大きくすることで、物が相対的にさらに大きく見えるようにしている）
    static let halfSize: CGFloat = 6.5
    /// 花壇の高さ（縁石ぶんの立ち上がり）
    private static let bedHeight: CGFloat = 0.12

    /// テスト描画時にモデルの読み込み元を差し替えるための上書き先（通常はnil＝アプリのバンドル）
    static var resourceDirectoryOverride: URL?

    // MARK: - 区画の定義

    /// 長方形の花壇（中心x, 中心z, 幅, 奥行）
    /// 2026-07-23：土（花壇）の面積を減らし芝生を増やす要望に対し、幅を絞って外周の花壇を細くした
    private static let rectBeds: [(x: Float, z: Float, w: CGFloat, d: CGFloat)] = [
        (-5.46, -0.65, 1.95,  9.88),   // 左の縁取り花壇
        // 2026-07-23：柵の角あたりで土が途切れて芝生が見えていたため、奥行きを伸ばして角まで埋めた
        ( 5.46,  0.00, 1.95, 12.60),   // 右の縁取り花壇（主役のひまわりもここに移動）
        // 2026-07-23：ひまわりの群生モデルが正方形の footprint のため奥行きを広げて収まるようにした
        ( 0.40, -5.40, 4.68,  2.00),   // 奥の花壇（山小屋とトラックの間）
        (-3.71,  5.26, 3.38,  1.69),   // 手前左（小道の左）
        ( 3.71,  5.26, 3.38,  1.69),   // 手前右（小道の右）
    ]

    /// 2026-07-23：主役のひまわりを移設したため、芝生に浮いていた円形花壇（島）は廃止し
    /// 右の縁取り花壇（土の上）に統合した
    private static let roundBeds: [(x: Float, z: Float, r: CGFloat)] = []

    /// 小道の始点と終点（門から山小屋の入口へ向かう）
    private static let pathStart = (x: Float(0.13), z: Float(6.17))
    private static let pathEnd = (x: Float(-2.47), z: Float(-2.47))

    // MARK: - 配置定義

    private struct Placement {
        let resource: String
        /// 正規化後の「最大辺」の長さ。モデルごとに縦横比が極端に違う（平たいモデルなど）ため、
        /// 高さ基準ではなく最大辺基準で揃える
        let maxDimension: CGFloat
        let position: SCNVector3
        let yaw: Float
        let isPlant: Bool
        /// 地面に埋める深さ。モデル同梱の土台（芝生の楕円や水面など）を隠すために使う
        var sink: CGFloat = 0.02
        /// 枯れたときに傾けてよいか。土台つきのモデルは傾けると埋めた土台が地面から浮き出るためfalseにする
        var canTilt: Bool = true
    }

    /// 花壇の上に置く高さ
    private static let onBed = Float(bedHeight)

    private static let layout: [Placement] = [
        // ---------- 奥：建物と乗り物（庭の主役。家をさらに1.5倍） ----------
        // 2026-07-24：ユーザー指示でさらに1.5倍に拡大。sinkも比例して拡大
        // 2026-07-24：ユーザー指示で少し手前（z を増やす方向）に移動
        .init(resource: "garden_cottage", maxDimension: 14.0, position: SCNVector3(-2.6, 0, -2.7), yaw: 24, isPlant: false, sink: 2.60),
        // トラック：山小屋・奥の花壇から離した開けた場所に置き、正面（グリル）が
        // 庭の中央・小道側を向くように角度を調整（旧yaw=-108は横腹が見える向きだった）
        // 2026-07-23：ユーザー指示で現在サイズの1/2に縮小
        // 2026-07-23：ユーザー指示で右斜め上（画面上で右上に見える方向＝z を減らす方向）にずらした
        // 2026-07-23：ユーザー指示でさらに1.3倍に拡大
        .init(resource: "garden_truck", maxDimension: 4.68, position: SCNVector3(2.5, 0, -1.8), yaw: 0, isPlant: false),

        // ---------- 樹木：四隅に高さを出して庭に立体感を与える ----------
        // 2026-07-27：オークの木が地面から浮いて見える不具合を修正。モデル自身のbounding boxが
        // 視覚上の幹の底より下（根本の余白）まで伸びており、既定のsink(0.02)では浮いて見えていた
        // （単体レンダリングで実測し、sink 1.2で接地することを確認済み）
        .init(resource: "garden_tree_oak", maxDimension: 6.9, position: SCNVector3(5.4, onBed, -5.4), yaw: 20, isPlant: true, sink: 1.2),
        .init(resource: "garden_tree", maxDimension: 5.7, position: SCNVector3(-5.4, onBed, -4.55), yaw: -40, isPlant: true),
        .init(resource: "garden_tree", maxDimension: 4.5, position: SCNVector3(-5.46, onBed, 5.14), yaw: 150, isPlant: true),

        // ---------- 左の縁取り花壇 ----------
        .init(resource: "garden_lavender", maxDimension: 3.6, position: SCNVector3(-5.4, onBed, -1.56), yaw: -30, isPlant: true),
        .init(resource: "garden_bush", maxDimension: 2.4, position: SCNVector3(-5.4, onBed, 0.78), yaw: 20, isPlant: true),
        // 2026-07-23：チューリップ（横向きyaw=90）が花壇の幅(1.95)から何箇所もはみ出していたため、
        // 花壇の幅に収まるサイズまで縮小
        .init(resource: "garden_tulips", maxDimension: 1.6, position: SCNVector3(-5.4, onBed, 2.86), yaw: 90, isPlant: true),

        // ---------- 右の縁取り花壇：主役のひまわりを移設 ----------
        // 2026-07-23：ユーザー指示でこの花壇の草花のみ現在サイズの0.7倍に縮小
        .init(resource: "garden_rosebush", maxDimension: 2.94, position: SCNVector3(5.46, onBed, -1.56), yaw: -25, isPlant: true),
        // 2026-07-23：バラの奥（土が空いていた箇所）にラベンダーを追加
        .init(resource: "garden_lavender", maxDimension: 2.6, position: SCNVector3(5.46, onBed, -3.7), yaw: 35, isPlant: true),
        .init(resource: "garden_bush", maxDimension: 1.68, position: SCNVector3(5.46, onBed, 0.91), yaw: 140, isPlant: true),
        // 元は芝生に浮いた円形花壇の島に置いていたが、「端の土の上に」との要望で
        // 右の縁取り花壇（土）に移設。2026-07-23：ユーザー指示でさらに縮小
        // 2026-07-23：ユーザー指示でもう1株追加し、小道方向へ縦に2個並べる
        .init(resource: "garden_sunflower", maxDimension: 2.3, position: SCNVector3(5.46, onBed, 3.3), yaw: 8, isPlant: true),
        .init(resource: "garden_sunflower", maxDimension: 2.3, position: SCNVector3(5.46, onBed, 1.7), yaw: -6, isPlant: true),
        .init(resource: "garden_succulent", maxDimension: 0.69, position: SCNVector3(5.0, onBed, 2.5), yaw: 0, isPlant: true),
        .init(resource: "garden_succulent", maxDimension: 0.69, position: SCNVector3(5.9, onBed, 2.5), yaw: 120, isPlant: true),

        // ---------- 奥の花壇：ひまわりの群生 ----------
        // 2026-07-23：モデルの footprint が正方形で花壇の奥行きから大きくはみ出していたため、
        // 花壇の奥行きを広げるのと合わせてサイズも縮小し、土の範囲に収まるようにした
        // 2026-07-23：1株が花壇中央に寄って見えたため2株に分けて花壇の幅いっぱいに広げた
        .init(resource: "garden_sunflower_field", maxDimension: 1.9, position: SCNVector3(-0.9, onBed, -5.4), yaw: 6, isPlant: true, sink: 0.36, canTilt: false),
        .init(resource: "garden_sunflower_field", maxDimension: 1.9, position: SCNVector3(1.6, onBed, -5.4), yaw: -8, isPlant: true, sink: 0.36, canTilt: false),

        // ---------- 手前左の花壇：チューリップを並べる ----------
        // 2026-07-23：花壇の奥行き(1.69)からはみ出していたため縮小
        .init(resource: "garden_tulips", maxDimension: 1.5, position: SCNVector3(-4.55, onBed, 5.26), yaw: 0, isPlant: true),
        .init(resource: "garden_tulips", maxDimension: 1.5, position: SCNVector3(-2.86, onBed, 5.26), yaw: 0, isPlant: true),

        // ---------- 手前右の花壇：デイジーを並べる ----------
        // 2026-07-23：ユーザー指示で少し縮小
        .init(resource: "garden_daisy", maxDimension: 1.7, position: SCNVector3(2.86, onBed, 5.26), yaw: -10, isPlant: true),
        .init(resource: "garden_daisy", maxDimension: 1.7, position: SCNVector3(4.55, onBed, 5.26), yaw: 8, isPlant: true),

        // ---------- 芝生の上の小物 ----------
        // ベンチ：長辺(X)が斜め45°付近だと真横からの潰れた見た目になるため、
        // 長辺を柵と平行（yaw=90）にして正面が広い芝生側を向くように置く
        // 2026-07-23：ユーザー指示でベンチ・立て札は現在サイズの1/2に縮小
        .init(resource: "garden_bench", maxDimension: 2.25, position: SCNVector3(-3.77, 0, 1.37), yaw: 90, isPlant: false),
        .init(resource: "garden_sign", maxDimension: 1.8, position: SCNVector3(-1.49, 0, 5.92), yaw: 6, isPlant: false),
        // じょうろ：奥の花壇（ひまわりの群生）と右の縁取り花壇の間、芝生が空いている
        // 隙間に配置。正面が手前（カメラ側）を向くように角度を調整
        // 2026-07-23：ユーザー指示で縮小・再配置
        .init(resource: "garden_wateringcan", maxDimension: 1.5, position: SCNVector3(3.6, 0, -5.0), yaw: 60, isPlant: false),
        // 2026-07-23：ユーザー指示でウサギは削除
        // 手押し車：モデル同梱の緑の台座（芝生の板）を隠すためsinkで埋める。
        // 2026-07-23：山小屋と被っていたため、ベンチ（-3.77, 1.37）の下側（手前）、
        // かつ小道（この付近ではx≈-1.3）には被らない位置へ移動
        .init(resource: "garden_wheelbarrow", maxDimension: 2.2, position: SCNVector3(-3.3, 0, 3.3), yaw: -35, isPlant: false, sink: 0.3),
        // 農夫：庭の中央からやや右下（画面手前側）、トラックとは被らない開けた芝生に配置
        // 2026-07-23：ユーザー追加、正面を向くように角度調整、ほんの少し左下へ移動
        .init(resource: "garden_farmer", maxDimension: 2.6, position: SCNVector3(1.5, 0, 1.3), yaw: 0, isPlant: false),
    ]

    /// 草むら。2026-07-23：土（花壇）を減らし芝生を主役にする要望に対し、柵ぎわ・花壇の縁に加えて
    /// 開けた芝生の上にも点在させ、庭の見た目の大半を「枯れ具合が分かる草」にした
    private static let grassSpots: [(x: Float, z: Float, size: CGFloat, yaw: Float)] = [
        // 柵ぎわ
        (-6.05, -5.98, 1.55, 200), (-2.47, -6.05, 1.38,  40), ( 1.95, -6.05, 1.44, 300), ( 6.05, -5.98, 1.49, 120),
        (-6.11,  5.98, 1.49,  60), (-0.78,  6.05, 1.32, 150), ( 0.98,  6.05, 1.26, 330), ( 6.11,  5.98, 1.49, 240),
        (-6.11,  1.17, 1.38, 160), ( 6.11, -0.26, 1.32,  80),
        // 花壇の縁
        (-4.09, -0.78, 1.15,  90), (-4.09,  2.86, 1.09, 260), ( 4.09, -1.82, 1.15,  10), ( 4.09, 3.25, 1.09, 180),
        (-1.62,  4.09, 1.03, 210), ( 1.49,  4.09, 1.03,  30), (-2.73, -4.88, 1.09, 140), ( 2.67, -5.00, 1.06, 320),
        // 開けた芝生の上（庭の見た目を「草」中心にするため点在させる）
        (-2.08, -0.78, 0.98,  55), ( 1.76, -2.08, 0.92, 170), (-0.52,  2.99, 0.92, 250), ( 0.39, -2.99, 0.86,  95),
        (-2.73,  2.08, 0.80, 300), ( 5.90,  1.50, 0.86,  15), (-1.17,  1.17, 0.75, 200), ( 2.47,  3.90, 0.80, 110),
    ]

    // MARK: - シーン構築

    /// 横ドラッグで庭を回転させる「回転台」ノードの名前（カメラ・ライトは含まず、
    /// 地面・柵・花壇・配置物だけをまとめる。2026-07-24：カメラではなく庭側を回転させる方式に変更）
    static let turntableName = "turntable"

    /// - Parameters:
    ///   - background: 背景色。`nil`で透過（アプリ側の背景を透かす）
    ///   - hour: 光の時間帯を決める時刻（0〜23）。省略時は真昼の光
    static func makeScene(health: PlantHealth,
                          reduceMotion: Bool,
                          background: PlatformColor? = nil,
                          hour: Int = 12) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = background

        scene.rootNode.addChildNode(makeCamera())
        addLights(to: scene, phase: LightPhase.from(hour: hour))

        let turntable = SCNNode()
        turntable.name = turntableName
        scene.rootNode.addChildNode(turntable)

        turntable.addChildNode(makeGround())
        turntable.addChildNode(makeBeds())
        turntable.addChildNode(makePath())
        turntable.addChildNode(makeFence())

        for placement in layout {
            guard let node = loadModel(named: placement.resource,
                                       maxDimension: placement.maxDimension,
                                       sink: placement.sink) else { continue }
            node.position = placement.position
            // eulerAnglesの成分型がiOS(Float)とmacOS(CGFloat)で異なるため、常に全体を代入する
            node.eulerAngles = SCNVector3(0, placement.yaw * .pi / 180, 0)
            node.setValue(placement.isPlant, forKey: Keys.isPlant)
            node.setValue(placement.canTilt, forKey: Keys.canTilt)
            turntable.addChildNode(node)
        }

        for spot in grassSpots {
            guard let node = loadModel(named: "garden_grass", maxDimension: spot.size) else { continue }
            node.position = SCNVector3(spot.x, 0, spot.z)
            node.eulerAngles = SCNVector3(0, spot.yaw * .pi / 180, 0)
            node.setValue(true, forKey: Keys.isPlant)
            node.setValue(true, forKey: Keys.canTilt)
            turntable.addChildNode(node)
        }

        addCreatures(to: turntable, reduceMotion: reduceMotion)
        applyHealth(health, to: turntable)
        return scene
    }

    private enum Keys {
        static let isPlant = "tm_isPlant"
        static let canTilt = "tm_canTilt"
    }

    /// カメラ操作（ドラッグ回転・ピンチ拡大）の初期値・可動範囲。
    /// 2026-07-24：範囲を制限したドラッグ回転・ピンチ拡大に対応するため定数を公開した
    /// （`GardenSceneView`がジェスチャーのクランプ計算に使う）。
    enum Camera {
        /// 原点からカメラまでの距離。(24,24,24) の大きさ（24×√3）と一致させ、
        /// デフォルト角度で従来と全く同じカメラ位置になるようにしている
        static let radius: Float = 24 * 1.7320508
        /// 仰角：35.26°＝従来のアイソメトリック見下ろし、0°＝真横（水平）視点
        static let maxElevationDegrees: Float = 35.264389
        static let minElevationDegrees: Float = 0
        /// 方位角：45°＝従来の庭の角から見る構図、0°＝小道側の辺に正対する真正面
        static let maxAzimuthDegrees: Float = 45
        static let minAzimuthDegrees: Float = 0
        /// ズーム：デフォルト（庭全体が収まる）〜その0.35倍（寄れる限界）
        static let defaultOrthographicScale: CGFloat = 9.95
        static let minOrthographicScale: CGFloat = 9.95 * 0.35
        static let lookAt = SCNVector3(0, -1.5, 0)
    }

    /// アイソメトリック（平行投影・45°見下ろし）のカメラ。
    /// 「ポケットワールド」のようなミニチュア模型の見え方にするため、遠近法をなくし
    /// 正方形の庭を角から見る構図にする（遠近の歪みが無いほど模型らしく見える）。
    private static func makeCamera() -> SCNNode {
        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        // 平行投影では画面に写る範囲をorthographicScaleで決める（横基準＝半分の幅）
        camera.projectionDirection = .horizontal
        camera.zNear = 1
        camera.zFar = 200
        cameraNode.camera = camera
        updateCamera(cameraNode,
                     elevationDegrees: Camera.maxElevationDegrees,
                     azimuthDegrees: Camera.maxAzimuthDegrees,
                     orthographicScale: Camera.defaultOrthographicScale)
        return cameraNode
    }

    /// 仰角・方位角・ズームからカメラの位置と向きを再計算する。
    /// 原点を中心とした球面座標（`elevation`・`azimuth`）→ 直交座標への変換。
    /// `elevation=35.26°, azimuth=45°`を代入すると従来の`(24,24,24)`と一致することを確認済み
    static func updateCamera(_ cameraNode: SCNNode, elevationDegrees: Float, azimuthDegrees: Float, orthographicScale: CGFloat) {
        let elevation = elevationDegrees * .pi / 180
        let azimuth = azimuthDegrees * .pi / 180
        let r = Camera.radius
        let x = r * cos(elevation) * sin(azimuth)
        let y = r * sin(elevation)
        let z = r * cos(elevation) * cos(azimuth)
        cameraNode.position = SCNVector3(x, y, z)
        cameraNode.look(at: Camera.lookAt)
        cameraNode.camera?.orthographicScale = orthographicScale
    }

    // MARK: - 時間帯の光（2026-07-24の3D拡張）

    /// 庭の光の時間帯。`JournalVisuals.DayPhase`と同じ区切りだが、`GardenBuilder`は
    /// SwiftUI非依存（macOS上のレンダリング検証で単体コンパイルする）ためここに別途定義する。
    enum LightPhase {
        case dawn, day, dusk, night

        static func from(hour: Int) -> LightPhase {
            switch hour {
            case 5..<10: return .dawn
            case 10..<16: return .day
            case 16..<19: return .dusk
            default: return .night
            }
        }

        /// 太陽（月）の色・強さ・仰角・方位角・影の濃さ
        var sun: (color: PlatformColor, intensity: CGFloat, elevation: Float, azimuth: Float, shadowAlpha: CGFloat) {
            switch self {
            case .dawn:
                return (PlatformColor(red: 1.00, green: 0.79, blue: 0.54, alpha: 1), 900, 18, 41, 0.34)
            case .day:
                // 従来の見え方（仰角58°・方位角41°）をそのまま残す
                return (PlatformColor(red: 1.00, green: 0.97, blue: 0.90, alpha: 1), 1050, 58, 41, 0.40)
            case .dusk:
                // 反対側から低く差し、影が長く伸びる
                return (PlatformColor(red: 1.00, green: 0.60, blue: 0.42, alpha: 1), 800, 15, -50, 0.45)
            case .night:
                return (PlatformColor(red: 0.56, green: 0.66, blue: 0.88, alpha: 1), 260, 40, 10, 0.25)
            }
        }

        /// 環境光の色と強さ
        var ambient: (color: PlatformColor, intensity: CGFloat) {
            switch self {
            case .dawn:  return (PlatformColor(red: 1.00, green: 0.92, blue: 0.82, alpha: 1), 380)
            case .day:   return (PlatformColor(red: 0.82, green: 0.88, blue: 1.00, alpha: 1), 480)
            case .dusk:  return (PlatformColor(red: 0.95, green: 0.78, blue: 0.70, alpha: 1), 330)
            case .night: return (PlatformColor(red: 0.50, green: 0.58, blue: 0.85, alpha: 1), 190)
            }
        }
    }

    /// 小屋の灯りを置く位置（小屋の配置座標に合わせる。窓のマテリアルはusdzの中身に依存して
    /// 狙い撃ちできないため、小屋のまわりを暖色で照らすオムニライトで代用する）
    private static let cottageLightPosition = SCNVector3(-2.6, 3.4, -1.2)

    private static func addLights(to scene: SCNScene, phase: LightPhase = .day) {
        let spec = phase.sun
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = spec.intensity
        sun.light?.color = spec.color
        sun.light?.castsShadow = true
        sun.light?.shadowMode = .deferred
        sun.light?.shadowRadius = 4
        sun.light?.shadowColor = PlatformColor(white: 0, alpha: spec.shadowAlpha)
        sun.light?.shadowSampleCount = 16
        // 仰角が低いほど影が長く伸びるため、写す範囲を広げないと影が途中で切れる
        sun.light?.orthographicScale = spec.elevation < 25 ? 20 : 13
        sun.light?.zFar = 80
        sun.eulerAngles = SCNVector3(-spec.elevation * .pi / 180, spec.azimuth * .pi / 180, 0)
        scene.rootNode.addChildNode(sun)

        let ambientSpec = phase.ambient
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = ambientSpec.intensity
        ambient.light?.color = ambientSpec.color
        scene.rootNode.addChildNode(ambient)

        // 夜だけ、小屋のまわりに窓明かりに見立てた暖色の灯りをともす
        guard phase == .night else { return }
        let lamp = SCNNode()
        lamp.light = SCNLight()
        lamp.light?.type = .omni
        lamp.light?.intensity = 900
        lamp.light?.color = PlatformColor(red: 1.00, green: 0.82, blue: 0.52, alpha: 1)
        lamp.light?.attenuationStartDistance = 1
        lamp.light?.attenuationEndDistance = 11
        lamp.position = cottageLightPosition
        scene.rootNode.addChildNode(lamp)
    }

    /// 正方形の芝生の地面と、その下に続く土の台座。
    /// 台座を厚く・下へ向かって細くすることで「切り出した土の塊に作られたミニチュア」に見せる。
    private static func makeGround() -> SCNNode {
        let side = CGFloat(halfSize * 2)

        let grass = SCNMaterial()
        grass.lightingModel = .lambert
        grass.diffuse.contents = lawnColor(for: .thriving)
        // 枯れ具合で色そのものを差し替えるため印を付けておく（multiplyでは緑→枯れ草色にできない）
        grass.name = lawnMaterialName
        let topSoil = SCNMaterial()
        topSoil.lightingModel = .lambert
        topSoil.diffuse.contents = PlatformColor(red: 0.42, green: 0.32, blue: 0.22, alpha: 1)

        let container = SCNNode()
        container.name = "ground"

        // 芝生の層（上面が y = 0）
        let turf = SCNBox(width: side, height: 0.5, length: side, chamferRadius: 0)
        turf.materials = [topSoil, topSoil, topSoil, topSoil, grass, topSoil]
        let turfNode = SCNNode(geometry: turf)
        turfNode.position = SCNVector3(0, -0.25, 0)
        container.addChildNode(turfNode)

        // 土の塊。箱を積むと「段々のケーキ」に見えてしまうため、なめらかに先細りする
        // 四角錐台（frustum）1つで作り、地層は側面のテクスチャの色帯で表現する
        let earth = SCNMaterial()
        earth.lightingModel = .lambert
        earth.diffuse.contents = strataTexture()
        earth.diffuse.wrapS = .clamp
        earth.diffuse.wrapT = .clamp

        let frustum = makeFrustum(topHalf: side / 2, bottomHalf: side / 2 - 2.1,
                                  yTop: -0.45, yBottom: -6.2)
        frustum.materials = [earth]
        container.addChildNode(SCNNode(geometry: frustum))
        return container
    }

    /// 上面と底面の大きさが違う四角柱（四角錐台）。側面は上→下でv=0→1のテクスチャ座標を持つ。
    private static func makeFrustum(topHalf a: CGFloat, bottomHalf b: CGFloat,
                                    yTop: CGFloat, yBottom: CGFloat) -> SCNGeometry {
        let ta = Float(a), tb = Float(b), yT = Float(yTop), yB = Float(yBottom)
        let top = [
            SCNVector3(-ta, yT,  ta), SCNVector3( ta, yT,  ta),
            SCNVector3( ta, yT, -ta), SCNVector3(-ta, yT, -ta),
        ]
        let bottom = [
            SCNVector3(-tb, yB,  tb), SCNVector3( tb, yB,  tb),
            SCNVector3( tb, yB, -tb), SCNVector3(-tb, yB, -tb),
        ]

        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var uvs: [CGPoint] = []
        var indices: [Int32] = []

        /// 表向き（反時計回り）で四角形を1枚足す。頂点は共有せず面ごとの法線にする
        func addQuad(_ p0: SCNVector3, _ p1: SCNVector3, _ p2: SCNVector3, _ p3: SCNVector3,
                     _ uv: [CGPoint]) {
            let base = Int32(positions.count)
            let ux = Float(p1.x - p0.x), uy = Float(p1.y - p0.y), uz = Float(p1.z - p0.z)
            let vx = Float(p3.x - p0.x), vy = Float(p3.y - p0.y), vz = Float(p3.z - p0.z)
            var nx = uy * vz - uz * vy
            var ny = uz * vx - ux * vz
            var nz = ux * vy - uy * vx
            let len = max(sqrtf(nx * nx + ny * ny + nz * nz), 0.0001)
            nx /= len; ny /= len; nz /= len
            let n = SCNVector3(nx, ny, nz)

            positions.append(contentsOf: [p0, p1, p2, p3])
            normals.append(contentsOf: [n, n, n, n])
            uvs.append(contentsOf: uv)
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        // 側面：上→下がv=0→1になるようにし、外から見て反時計回りに並べる
        for i in 0..<4 {
            let j = (i + 1) % 4
            addQuad(top[i], bottom[i], bottom[j], top[j],
                    [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 1),
                     CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 0)])
        }
        // 底面（下から見て反時計回り）。テクスチャは最下層の岩の色を使う
        let bottomUV = [CGPoint(x: 0, y: 1), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 1)]
        addQuad(bottom[0], bottom[3], bottom[2], bottom[1], bottomUV)

        let geometry = SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: positions),
                SCNGeometrySource(normals: normals),
                SCNGeometrySource(textureCoordinates: uvs),
            ],
            elements: [
                SCNGeometryElement(indices: indices, primitiveType: .triangles)
            ]
        )
        return geometry
    }

    /// 土の断面（地層）を表す縦方向の色帯テクスチャ。上が表土、下へ行くほど岩盤に近づく。
    private static func strataTexture() -> Any? {
        let width = 8
        let height = 256
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return PlatformColor(red: 0.45, green: 0.34, blue: 0.23, alpha: 1)
        }

        // (上端からの割合, 色)。境目は少しずつ重ねてなじませる
        let bands: [(from: CGFloat, to: CGFloat, rgb: (CGFloat, CGFloat, CGFloat))] = [
            (0.00, 0.16, (0.36, 0.26, 0.17)),   // 表土（芝の直下・濃い）
            (0.16, 0.34, (0.52, 0.38, 0.24)),   // 上層の土
            (0.34, 0.55, (0.46, 0.34, 0.23)),
            (0.55, 0.74, (0.38, 0.30, 0.24)),   // 下層の土
            (0.74, 1.00, (0.29, 0.26, 0.25)),   // 岩盤
        ]
        for band in bands {
            ctx.setFillColor(red: band.rgb.0, green: band.rgb.1, blue: band.rgb.2, alpha: 1)
            // CGContextはy=0が下端なので、上端からの割合を反転して置く
            let y = CGFloat(height) * (1 - band.to)
            ctx.fill(CGRect(x: 0, y: y, width: CGFloat(width), height: CGFloat(height) * (band.to - band.from)))
        }
        // 細かい横縞を薄く重ねて地層らしさを出す
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 0.06)
        for i in stride(from: 0, to: height, by: 17) {
            ctx.fill(CGRect(x: 0, y: CGFloat(i), width: CGFloat(width), height: 3))
        }
        return ctx.makeImage()
    }

    /// 花壇（掘り起こした土の区画）。ここに植物をまとめて植えることで「区画された庭」に見せる
    private static func makeBeds() -> SCNNode {
        let soil = SCNMaterial()
        soil.lightingModel = .lambert
        soil.diffuse.contents = PlatformColor(red: 0.35, green: 0.26, blue: 0.18, alpha: 1)

        let container = SCNNode()
        container.name = "beds"

        for bed in rectBeds {
            let box = SCNBox(width: bed.w, height: bedHeight, length: bed.d, chamferRadius: 0.03)
            box.materials = [soil]
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(bed.x, Float(bedHeight) / 2, bed.z)
            container.addChildNode(node)
        }

        for bed in roundBeds {
            let cyl = SCNCylinder(radius: bed.r, height: bedHeight)
            cyl.materials = [soil]
            let node = SCNNode(geometry: cyl)
            node.position = SCNVector3(bed.x, Float(bedHeight) / 2, bed.z)
            container.addChildNode(node)
        }
        return container
    }

    /// 門から山小屋へ続く飛び石の小道。庭に「動線」を与えて構造を感じさせる
    private static func makePath() -> SCNNode {
        let stone = SCNMaterial()
        stone.lightingModel = .lambert
        stone.diffuse.contents = PlatformColor(red: 0.68, green: 0.66, blue: 0.60, alpha: 1)

        let container = SCNNode()
        container.name = "path"

        let steps = 15
        for i in 0..<steps {
            let t = Float(i) / Float(steps - 1)
            // 単調な直線に見えないよう、わずかに横へ振る
            let wobble = sinf(t * .pi * 2) * 0.16
            let x = pathStart.x + (pathEnd.x - pathStart.x) * t + wobble
            let z = pathStart.z + (pathEnd.z - pathStart.z) * t

            let slab = SCNBox(width: 0.62, height: 0.06, length: 0.46, chamferRadius: 0.05)
            slab.materials = [stone]
            let node = SCNNode(geometry: slab)
            node.position = SCNVector3(x, 0.03, z)
            // 飛び石ごとに向きを少し変えて手作り感を出す
            let jitter = sinf(t * 9.1) * 0.28
            node.eulerAngles = SCNVector3(0, -0.28 + jitter, 0)
            container.addChildNode(node)
        }
        return container.flattenedClone()
    }

    /// 庭を囲う白木の柵。モデル同梱のフェンスは内部が部品パックで連続配置できないため、
    /// 確実に綺麗に並ぶよう箱で自前に組む（組み上げ後にflattenedCloneで1ジオメトリに統合）
    private static func makeFence() -> SCNNode {
        let wood = SCNMaterial()
        wood.lightingModel = .lambert
        wood.diffuse.contents = PlatformColor(red: 0.85, green: 0.78, blue: 0.66, alpha: 1)

        let postWood = SCNMaterial()
        postWood.lightingModel = .lambert
        postWood.diffuse.contents = PlatformColor(red: 0.71, green: 0.61, blue: 0.47, alpha: 1)

        let container = SCNNode()
        let half = Float(halfSize)
        let picketHeight: CGFloat = 0.8
        let spacing: Float = 0.52

        // 小道が柵を抜ける位置（門）。この範囲だけ柵を作らず開口部にする。
        // makeSideのローカルt軸は、pathStart側の辺（yaw=pi/2, z=+half）では回転により
        // そのままワールドXに一致するため、pathStart.xを中心に開ければよい
        let gateCenter = pathStart.x
        let gateHalfWidth: Float = 0.85

        func makeSide(gate: (center: Float, halfWidth: Float)? = nil) -> SCNNode {
            let side = SCNNode()
            func inGate(_ t: Float) -> Bool {
                guard let gate = gate else { return false }
                return abs(t - gate.center) < gate.halfWidth
            }

            var t = -half + 0.26
            while t <= half - 0.26 {
                if !inGate(t) {
                    let picket = SCNBox(width: 0.06, height: picketHeight, length: 0.15, chamferRadius: 0.01)
                    picket.materials = [wood]
                    let n = SCNNode(geometry: picket)
                    n.position = SCNVector3(0, Float(picketHeight) / 2, t)
                    side.addChildNode(n)
                }
                t += spacing
            }

            // 横木（レール）：開口部があれば手前・奥の2本に分けて作る
            let railSegments: [(from: Float, to: Float)]
            if let gate = gate {
                railSegments = [(-half + 0.1, gate.center - gate.halfWidth), (gate.center + gate.halfWidth, half - 0.1)]
            } else {
                railSegments = [(-half + 0.1, half - 0.1)]
            }
            for railY in [Float(0.28), Float(0.6)] {
                for seg in railSegments {
                    let length = CGFloat(seg.to - seg.from)
                    guard length > 0.05 else { continue }
                    let rail = SCNBox(width: 0.05, height: 0.07, length: length, chamferRadius: 0)
                    rail.materials = [postWood]
                    let n = SCNNode(geometry: rail)
                    n.position = SCNVector3(-0.05, railY, (seg.from + seg.to) / 2)
                    side.addChildNode(n)
                }
            }

            for postZ in stride(from: -half, through: half, by: Float(2.4)) {
                if !inGate(postZ) {
                    let post = SCNBox(width: 0.14, height: 1.05, length: 0.14, chamferRadius: 0.01)
                    post.materials = [postWood]
                    let n = SCNNode(geometry: post)
                    n.position = SCNVector3(0, 0.52, postZ)
                    side.addChildNode(n)
                }
            }
            // 開口部の両脇には必ず門柱を1本ずつ置き、口が開けっぱなしに見えないようにする
            if let gate = gate {
                for postZ in [gate.center - gate.halfWidth, gate.center + gate.halfWidth] {
                    let post = SCNBox(width: 0.16, height: 1.15, length: 0.16, chamferRadius: 0.01)
                    post.materials = [postWood]
                    let n = SCNNode(geometry: post)
                    n.position = SCNVector3(0, 0.58, postZ)
                    side.addChildNode(n)
                }
            }
            return side.flattenedClone()
        }

        let angles: [(Float, SCNVector3, Bool)] = [
            (0,           SCNVector3(-half, 0, 0), false),
            (Float.pi,    SCNVector3( half, 0, 0), false),
            (Float.pi/2,  SCNVector3(0, 0,  half), true),   // 小道の入口（門）
            (-Float.pi/2, SCNVector3(0, 0, -half), false),
        ]
        for (yaw, pos, isGateSide) in angles {
            let side = makeSide(gate: isGateSide ? (gateCenter, gateHalfWidth) : nil)
            side.position = pos
            side.eulerAngles = SCNVector3(0, yaw, 0)
            container.addChildNode(side)
        }
        container.name = "fence"
        return container
    }

    // MARK: - モデル読み込み（最大辺で正規化）

    private static func modelURL(named resource: String) -> URL? {
        if let dir = resourceDirectoryOverride {
            let url = dir.appendingPathComponent("\(resource).usdz")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        return Bundle.main.url(forResource: resource, withExtension: "usdz")
    }

    /// 同じ`.usdz`ファイルをディスクから読み込み・パースするのは初回のみにするキャッシュ
    /// （2026-07-24追加。庭画面の表示が遅いとの指摘で判明：`garden_grass`だけで庭1つあたり
    /// 26箇所に配置しており、キャッシュ無しでは同じ3.3MBのファイルを26回読み直し・
    /// パースし直していた。`garden_bush`・`garden_lavender`・`garden_tree`・`garden_bee`も
    /// 複数箇所で使い回すため同様に無駄な再読み込みが発生していた）
    private static var modelTemplateCache: [String: SCNNode] = [:]

    /// `.usdz`を読み込み、**最大辺**が`maxDimension`になるよう正規化し、底面がy=0に接するよう補正する。
    /// 高さ基準で正規化すると、極端に平たいモデルが巨大化してしまうため最大辺を使う。
    private static func loadModel(named resource: String, maxDimension: CGFloat, sink: CGFloat = 0.02) -> SCNNode? {
        let content: SCNNode
        if let template = modelTemplateCache[resource] {
            content = template.clone()
        } else {
            guard let url = modelURL(named: resource),
                  let scene = try? SCNScene(url: url, options: [.checkConsistency: false]) else {
                return nil
            }
            let template = SCNNode()
            for child in scene.rootNode.childNodes {
                template.addChildNode(child.clone())
            }
            modelTemplateCache[resource] = template
            content = template.clone()
        }
        // `SCNNode.clone()`はgeometry/materialを既定で共有するため、配置ごとに独立させる。
        // `applyHealth`が枯れ演出でマテリアルを直接書き換えるため、共有したままだと
        // 同じリソースを使う他の配置（例：草むら26箇所）にも意図せず波及してしまう
        deepCopyMaterials(of: content)

        let (minVec, maxVec) = content.boundingBox
        let w = CGFloat(maxVec.x - minVec.x)
        let h = CGFloat(maxVec.y - minVec.y)
        let d = CGFloat(maxVec.z - minVec.z)
        let longest = max(w, max(h, d))
        guard longest > 0.0001 else { return nil }
        let scale = maxDimension / longest
        content.scale = SCNVector3(Float(scale), Float(scale), Float(scale))

        let wrapper = SCNNode()
        wrapper.addChildNode(content)
        // 底面をy=0のわずかに下へ沈める（モデル同梱の土台を地面に埋めて目立たなくする）
        content.position = SCNVector3(
            -Float((CGFloat(minVec.x + maxVec.x) / 2) * scale),
            -Float(CGFloat(minVec.y) * scale) - Float(sink),
            -Float((CGFloat(minVec.z + maxVec.z) / 2) * scale)
        )
        wrapper.name = resource
        return wrapper
    }

    /// ノード階層のgeometryとmaterialsをすべて複製し、キャッシュしたテンプレートを`clone()`した
    /// 際に発生するgeometry/material共有を断ち切る（頂点データ自体はコピーしないため軽量）
    private static func deepCopyMaterials(of node: SCNNode) {
        node.enumerateHierarchy { child, _ in
            guard let geometry = child.geometry?.copy() as? SCNGeometry else { return }
            geometry.materials = geometry.materials.map { ($0.copy() as? SCNMaterial) ?? $0 }
            child.geometry = geometry
        }
    }

    // MARK: - 蜂

    /// 蜂を2匹、それぞれ別の花のまわりに飛ばす。
    /// （収集した蝶のモデルは実体が平たい緑のポリゴン数枚で蝶に見えなかったため不採用）
    private static func addCreatures(to parent: SCNNode, reduceMotion: Bool) {
        let bees: [(center: SCNVector3, radius: Float, period: Double, clockwise: Bool)] = [
            (SCNVector3(5.46, 3.5, 3.3), 1.6, 10, false),
            (SCNVector3(-3.4, 1.8, 5.0), 1.3, 13, true),
        ]

        for spec in bees {
            guard let bee = loadModel(named: "garden_bee", maxDimension: 0.5) else { continue }
            let orbit = SCNNode()
            orbit.position = spec.center
            bee.position = SCNVector3(spec.radius, 0, 0)
            orbit.addChildNode(bee)
            parent.addChildNode(orbit)
            guard !reduceMotion else { continue }
            let turn = Float.pi * 2 * (spec.clockwise ? -1 : 1)
            orbit.runAction(.repeatForever(.rotateBy(x: 0, y: CGFloat(turn), z: 0, duration: spec.period)))
            bee.runAction(.repeatForever(.sequence([
                .moveBy(x: 0, y: 0.15, z: 0, duration: 0.9),
                .moveBy(x: 0, y: -0.15, z: 0, duration: 0.9)
            ])))
        }
    }

    // MARK: - 枯れの反映

    /// 植物ノードだけに枯れ具合を反映する。テクスチャを潰さないよう`diffuse`は差し替えず、
    /// `multiply`に色を掛けて退色させる。
    static func applyHealth(_ health: PlantHealth, to root: SCNNode) {
        let tint = witherTint(for: health)
        let tilt = witherTilt(for: health)

        for node in root.childNodes {
            guard let isPlant = node.value(forKey: Keys.isPlant) as? Bool, isPlant else { continue }
            node.enumerateHierarchy { child, _ in
                child.geometry?.materials.forEach { $0.multiply.contents = tint }
            }
            // 既存のyaw（向き）を保ったまま、枯れによる傾きだけを差し替える
            let canTilt = (node.value(forKey: Keys.canTilt) as? Bool) ?? true
            node.eulerAngles = SCNVector3(0, Float(node.eulerAngles.y), canTilt ? tilt : 0)
        }

        // 芝生は面積が大きく、ここが変わらないと枯れたことが伝わらないため色そのものを差し替える。
        // 土（台座・花壇）はテクスチャがあるのでmultiplyで軽く退色させるにとどめる。
        for name in ["ground", "beds"] {
            guard let node = root.childNode(withName: name, recursively: false) else { continue }
            node.enumerateHierarchy { child, _ in
                child.geometry?.materials.forEach { material in
                    if material.name == lawnMaterialName {
                        material.diffuse.contents = lawnColor(for: health)
                    } else {
                        material.multiply.contents = groundTint(for: health)
                    }
                }
            }
        }
    }

    private static let lawnMaterialName = "tm_lawn"

    /// 芝生の色。緑 →（黄ばむ）→ 枯れ草色へ。multiplyでは赤みを足せないため色を直接差し替える
    private static func lawnColor(for health: PlantHealth) -> PlatformColor {
        switch health {
        case .thriving: return PlatformColor(red: 0.48, green: 0.68, blue: 0.30, alpha: 1)
        case .bud:      return PlatformColor(red: 0.52, green: 0.66, blue: 0.34, alpha: 1)
        case .wilting:  return PlatformColor(red: 0.66, green: 0.62, blue: 0.28, alpha: 1)
        // 2026-07-24：ユーザー指示で「もっと枯れさせたい」との要望に対し、より暗くくすんだ色に変更
        case .withered: return PlatformColor(red: 0.47, green: 0.38, blue: 0.22, alpha: 1)
        }
    }

    private static func witherTint(for health: PlantHealth) -> PlatformColor {
        switch health {
        case .thriving: return PlatformColor(white: 1, alpha: 1)
        case .bud:      return PlatformColor(red: 0.93, green: 0.96, blue: 0.90, alpha: 1)
        case .wilting:  return PlatformColor(red: 0.80, green: 0.66, blue: 0.40, alpha: 1)
        case .withered: return PlatformColor(red: 0.34, green: 0.26, blue: 0.17, alpha: 1)
        }
    }

    private static func groundTint(for health: PlantHealth) -> PlatformColor {
        switch health {
        case .thriving: return PlatformColor(white: 1, alpha: 1)
        case .bud:      return PlatformColor(white: 0.98, alpha: 1)
        case .wilting:  return PlatformColor(red: 0.92, green: 0.86, blue: 0.72, alpha: 1)
        case .withered: return PlatformColor(red: 0.66, green: 0.58, blue: 0.44, alpha: 1)
        }
    }

    private static func witherTilt(for health: PlantHealth) -> Float {
        switch health {
        case .thriving, .bud: return 0
        case .wilting:        return 0.13
        case .withered:       return 0.44
        }
    }

    // MARK: - ミニ庭（SCR-03 ホーム上部・2026-07-24デザイン刷新）

    /// ホーム画面のヘッダーに載せる小さな庭。
    /// SCR-10の`makeScene`は芝26配置・柵・小屋・ベンチを含み重いため**流用しない**。
    /// ここでは手続き的な円柱（芝＋土）と、軽量な花のモデルだけで組む
    /// （`garden_grass`は3.3MB・`garden_bench`は4.6MBあるため使わない）。
    enum Mini {
        /// 咲かせる花の最大数（今日の「済」が6件以上でも5輪で打ち止め）
        static let maxBlooms = 5
        static let orthographicScale: CGFloat = 1.95
        /// 芝の円盤の半径
        static let turfRadius: CGFloat = 1.7
    }

    /// 咲かせる花。「1本の茎に1輪」という同じシルエットのモデルだけを交互に使う。
    /// `garden_tulips`は鉢植えの群れの形をしており、この大きさでは何か分からないため採用しない。
    /// `maxDimension`はモデルごとに実測して見た目の背丈が揃うよう個別に決めている
    /// （デイジーは最大辺＝背丈、ひまわりは最大辺＝葉の広がりのため同じ値だと背丈が揃わない）。
    private static let miniBloomResources: [(resource: String, maxDimension: CGFloat)] = [
        ("garden_daisy", 0.86),
        ("garden_sunflower", 0.94),
    ]

    /// 画面上での花の並び（`u`＝画面の横方向、`v`＝画面の奥行き方向）。
    /// 本数ごとに手で調整している。円周上に均等配置すると本数によって重なったり
    /// 端に寄ったりして構図が崩れるため。
    private static let miniBloomLayouts: [[(u: Float, v: Float)]] = [
        [(0, 0)],
        [(-0.55, 0.15), (0.55, -0.15)],
        [(-0.70, 0.25), (0.00, -0.55), (0.70, 0.25)],
        [(-0.78, 0.35), (-0.28, -0.50), (0.36, -0.46), (0.80, 0.38)],
        [(-0.88, 0.38), (-0.46, -0.46), (0.04, 0.52), (0.46, -0.50), (0.90, 0.34)],
    ]

    /// 「済」が0件のとき、まだ何も咲いていない芝の上に置くじょうろ。
    /// 多肉植物（`garden_succulent`）も試したが、この大きさでは「鉢が置いてある」としか読めず、
    /// 「これから育てる」という意味が伝わらなかったため、空状態のイラストと同じじょうろにした。
    private static let miniSproutResource = "garden_wateringcan"

    /// - Parameters:
    ///   - bloomCount: 今日の「済」の数。1件につき花が1輪咲く（0件のときは芽が1本だけ）
    ///   - health: 庭の健康度。SCR-10と同じ配色になるよう`applyHealth`を通す
    static func makeMiniScene(bloomCount: Int, health: PlantHealth) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = nil

        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.projectionDirection = .horizontal
        camera.zNear = 1
        camera.zFar = 200
        cameraNode.camera = camera
        updateCamera(cameraNode,
                     elevationDegrees: Camera.maxElevationDegrees,
                     azimuthDegrees: Camera.maxAzimuthDegrees,
                     orthographicScale: Mini.orthographicScale)
        // 土台の下端まで写す必要はないので、少しだけ上を見る
        cameraNode.look(at: SCNVector3(0, 0.46, 0))
        scene.rootNode.addChildNode(cameraNode)

        addLights(to: scene)

        let turntable = SCNNode()
        turntable.name = turntableName
        scene.rootNode.addChildNode(turntable)
        turntable.addChildNode(makeMiniGround())
        addMiniPlants(to: turntable, bloomCount: bloomCount)
        applyHealth(health, to: turntable)
        return scene
    }

    /// 芝の円盤＋その下の土。`applyHealth`が芝の色を差し替えられるよう、
    /// ノード名は`makeGround`と同じ`ground`、芝のマテリアル名は`lawnMaterialName`に揃える。
    private static func makeMiniGround() -> SCNNode {
        let node = SCNNode()
        node.name = "ground"

        let turf = SCNCylinder(radius: Mini.turfRadius, height: 0.28)
        let lawn = SCNMaterial()
        lawn.name = lawnMaterialName
        lawn.diffuse.contents = lawnColor(for: .thriving)
        lawn.lightingModel = .physicallyBased
        lawn.roughness.contents = 0.95
        turf.materials = [lawn]
        let turfNode = SCNNode(geometry: turf)
        turfNode.position = SCNVector3(0, -0.14, 0)
        node.addChildNode(turfNode)

        // 下へ向かってわずかに細くなる土の台座（切り出したミニチュアに見せる）
        let soil = SCNCylinder(radius: Mini.turfRadius * 0.94, height: 0.7)
        let soilMaterial = SCNMaterial()
        soilMaterial.diffuse.contents = PlatformColor(red: 0.42, green: 0.31, blue: 0.22, alpha: 1)
        soilMaterial.lightingModel = .physicallyBased
        soilMaterial.roughness.contents = 1.0
        soil.materials = [soilMaterial]
        let soilNode = SCNNode(geometry: soil)
        soilNode.position = SCNVector3(0, -0.63, 0)
        node.addChildNode(soilNode)

        return node
    }

    /// 「済」の数だけ花を円周上に並べる。0件のときは中央に芽を1本だけ置く。
    private static func addMiniPlants(to parent: SCNNode, bloomCount: Int) {
        let count = min(max(bloomCount, 0), Mini.maxBlooms)

        guard count > 0 else {
            // じょうろのモデルは石畳の土台を同梱しているため、`sink`で土台ぶんを芝に埋める
            if let sprout = loadModel(named: miniSproutResource, maxDimension: 1.05, sink: 0.20) {
                sprout.position = SCNVector3(0, 0, 0)
                sprout.setValue(true, forKey: Keys.isPlant)
                sprout.setValue(true, forKey: Keys.canTilt)
                parent.addChildNode(sprout)
            }
            return
        }

        let layout = miniBloomLayouts[count - 1]
        for (index, spot) in layout.enumerated() {
            let bloom = miniBloomResources[index % miniBloomResources.count]
            guard let flower = loadModel(named: bloom.resource, maxDimension: bloom.maxDimension) else { continue }
            // 画面座標(u,v)→ワールド座標(x,z)。カメラは方位角45°に固定されているため、
            // 画面の横方向は(x-z)、奥行き方向は(x+z)に対応する
            let diagonal = Float(0.7071068)
            flower.position = SCNVector3((spot.u + spot.v) * diagonal, 0, (spot.v - spot.u) * diagonal)
            // 花の向き。カメラは方位角45°に固定されているため、その向き（≒0.88rad）に揃えると
            // 花が正面を向く。index倍で回すと後ろ向きの花が出てしまうため、わずかな揺らぎだけ与える
            flower.eulerAngles = SCNVector3(0, 0.88 + Float(index % 3) * 0.11 - 0.11, 0)
            flower.setValue(true, forKey: Keys.isPlant)
            flower.setValue(true, forKey: Keys.canTilt)
            parent.addChildNode(flower)
        }
    }

    // MARK: - 空状態のミニ庭（SCR-03・2026-07-24の3D拡張・3回目）

    /// SCR-03で予定が0件のときに表示するミニ庭。「済」0件の状態（芝＋じょうろ）をそのまま使う。
    /// もともとの2Dイラスト（空・雲・点線の＋マーク）はこれに置き換えて廃止した。
    /// 2026-07-27：庭の上空に浮かべていた3Dの「＋」マークは、ユーザー判断で撤回した
    /// （`makePlusMarker`は使用箇所がなくなったため削除済み）。
    static func makeEmptyPromptScene() -> SCNScene {
        makeMiniScene(bloomCount: 0, health: .bud)
    }

    // MARK: - 挿絵の中の3D花（SCR-03・2026-07-24の3D拡張・5回目で作り直し）

    /// 「済」を捺すたびに画面中央へ大きな3D花や3D庭を出す演出（4回目）は、ユーザーの
    /// イメージと異なっていた。正しくは「空の挿絵の中で咲く花」（もともと2Dで丘の縁に
    /// 並んでいたもの）を3D化してほしい、という要望だった。旧2D版と同じ横位置に、
    /// 旧版より一回り大きく・より中央寄りに配置し、常にそよ風でゆれ続けるようにする。
    enum IllustrationBloom {
        /// 旧2D版（`JournalVisuals.swift`の`bloomSlots`）と同じ最大件数
        static let maxCount = 7
        /// 横位置（0=左端 1=右端）。旧2D版のx位置をそのまま踏襲する
        static let slotFractions: [Double] = [0.08, 0.2, 0.34, 0.48, 0.6, 0.74, 0.88]
        /// 花を並べる順番。旧2D版は左端から順に埋めていたが、「もっと中央寄りに」との要望を受け、
        /// **中央（index 3）から左右交互に外側へ**広がるように変更した（`slotFractions`のindexを指す）。
        /// 済んだ数が少ない日（大半の日）ほど、花が画面中央に集まって見える
        static let fillOrder: [Int] = [3, 4, 2, 5, 1, 6, 0]
    }

    static let illustrationBloomRootName = "illustrationBloomRoot"

    /// - Parameter bloomCount: 今日の「済」の数（最大`IllustrationBloom.maxCount`まで表示）
    static func makeIllustrationBloomScene(bloomCount: Int) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = nil

        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 50
        camera.zNear = 0.1
        camera.zFar = 40
        cameraNode.camera = camera
        // 「位置をもう少し下に」との指摘を受け、2026-07-24時点の0.55から引き上げた
        // （見上げる角度になり、花の位置が画面のより下（丘の上）に見えるようになる）
        cameraNode.position = SCNVector3(0, 1.95, 6.0)
        cameraNode.look(at: SCNVector3(0, 1.95, 0))
        scene.rootNode.addChildNode(cameraNode)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 950
        key.light?.color = PlatformColor(red: 1, green: 0.98, blue: 0.93, alpha: 1)
        key.eulerAngles = SCNVector3(-Float.pi / 5, Float.pi / 6, 0)
        scene.rootNode.addChildNode(key)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 720
        ambient.light?.color = PlatformColor(white: 1, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        let root = SCNNode()
        root.name = illustrationBloomRootName
        scene.rootNode.addChildNode(root)
        addIllustrationBlooms(to: root, from: 0, upTo: min(max(bloomCount, 0), IllustrationBloom.maxCount), animated: false)

        return scene
    }

    /// 「済」の数が変わったときに、シーンを作り直さず**増えた分の花だけ**を追加する
    /// （既存の花のゆれ・位置を壊さないため）。数が減った場合（記録の取り消し等）は作り直す。
    /// - Parameter animated: trueなら新しく追加する花がぽんっと生えるスプリングで現れる
    static func updateIllustrationBlooms(in root: SCNNode, bloomCount: Int, animated: Bool) {
        let count = min(max(bloomCount, 0), IllustrationBloom.maxCount)
        let existingCount = root.childNodes.count
        if count > existingCount {
            addIllustrationBlooms(to: root, from: existingCount, upTo: count, animated: animated)
        } else if count < existingCount {
            root.childNodes.forEach { $0.removeFromParentNode() }
            addIllustrationBlooms(to: root, from: 0, upTo: count, animated: false)
        }
    }

    private static func addIllustrationBlooms(to root: SCNNode, from startIndex: Int, upTo count: Int, animated: Bool) {
        guard startIndex < count else { return }
        // カメラの画角(50°)・距離(6.0)から実測した、横位置0〜1が収まる世界座標の半幅
        let worldHalfWidth: Float = 3.9

        for index in startIndex..<count {
            let fraction = IllustrationBloom.slotFractions[IllustrationBloom.fillOrder[index]]
            let x = Float((fraction - 0.5) * 2) * worldHalfWidth
            // 「完了したときに表示される花はすべて白の花に統一して」との指摘を受け、
            // 白い花（デイジー）のみを使う（`miniBloomResources`のひまわり循環はここでは使わない）
            guard let flower = loadModel(named: "garden_daisy", maxDimension: 2.0, sink: 0) else { continue }
            flower.position = SCNVector3(x, 0, 0)
            // 花の向きをカメラの正面に揃えつつ、個体差を出すためわずかに振る
            flower.eulerAngles = SCNVector3(0, 0.15 + Float(index % 3) * 0.12, 0)
            root.addChildNode(flower)

            // 常にそよ風にゆれ続ける（「通常時にゆらゆら」との要望。停止させず継続する）
            let angle: CGFloat = 0.06 + CGFloat(index % 3) * 0.012
            let duration = 0.9 + Double(index % 3) * 0.2
            let swayRight = SCNAction.rotate(by: angle, around: SCNVector3(0, 0, 1), duration: duration)
            swayRight.timingMode = .easeInEaseOut
            let cycle = SCNAction.sequence([swayRight, swayRight.reversed(), swayRight.reversed(), swayRight])

            if animated {
                flower.scale = SCNVector3(0.02, 0.02, 0.02)
                let popUp = SCNAction.scale(to: 1.08, duration: 0.3)
                popUp.timingMode = .easeOut
                let settle = SCNAction.scale(to: 1.0, duration: 0.14)
                settle.timingMode = .easeInEaseOut
                flower.runAction(.sequence([popUp, settle, .repeatForever(cycle)]))
            } else {
                flower.runAction(.repeatForever(cycle))
            }
        }
    }

    /// 全達成の瞬間だけ、挿絵の中の花がひときわ大きく揺れる一瞬の変化（約0.6秒）。
    /// 画面中央に別のシーンを出す演出（4回目・撤回済み）の代わりに、挿絵そのものの中で
    /// ワンポイントだけ変化をつける
    static func playIllustrationFlourish(in root: SCNNode?) {
        guard let root else { return }
        for (index, flower) in root.childNodes.enumerated() {
            let grow = SCNAction.scale(to: 1.28, duration: 0.28)
            grow.timingMode = .easeOut
            let back = SCNAction.scale(to: 1.0, duration: 0.32)
            back.timingMode = .easeInEaseOut
            flower.runAction(.sequence([
                .wait(duration: Double(index) * 0.04),
                grow,
                back,
            ]))
        }
    }
}
