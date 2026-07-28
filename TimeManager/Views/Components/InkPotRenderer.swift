import Foundation
import SceneKit
import CoreGraphics

#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

/// カテゴリの色を「3Dのインクの壺」として描く（SCR-04・SCR-07。2026-07-24の3D拡張・
/// basic_design.md「3D拡張 C」）。
///
/// カテゴリは色（`colorHex`）しか持たないため、種類ごとに違うモデルは割り当てられない。
/// そこで**全カテゴリで同じ形の壺**を使い、**色だけ塗り分ける**（既存デザインの「色＝インクの壺」
/// という見立てをそのまま立体にしたもの）。壺は外部の`.usdz`ではなくSceneKitの基本図形
/// （球・円柱・トーラス）の組み合わせで手続き的に作る。
///
/// 一覧に何個も並ぶため`SCNView`は使わず、**`SCNRenderer`で1回だけオフスクリーンに描いた画像を
/// キャッシュ**して使い回す。8個並んでも3Dビューは1つも生成されない。
enum InkPotRenderer {

    private static let cache = NSCache<NSString, PlatformImage>()

    /// - Parameters:
    ///   - colorHex: カテゴリの色（`#RRGGBB`）
    ///   - size: 出力する画像の1辺（pt）
    ///   - scale: 画面のスケール（Retinaなら2〜3）
    static func image(colorHex: String, size: CGFloat, scale: CGFloat) -> PlatformImage? {
        let key = "\(colorHex)_\(Int(size))_\(Int(scale))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let rendered = render(colorHex: colorHex, pixelSize: size * scale) else { return nil }
        cache.setObject(rendered, forKey: key)
        return rendered
    }

    private static func render(colorHex: String, pixelSize: CGFloat) -> PlatformImage? {
        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = makeScene(colorHex: colorHex)
        // 背景を透過させ、カード面の色（ライト／ダークで変わる）にそのまま載せられるようにする
        renderer.scene?.background.contents = nil
        let image = renderer.snapshot(atTime: 0,
                                      with: CGSize(width: pixelSize, height: pixelSize),
                                      antialiasingMode: .multisampling4X)
        return image
    }

    private static func makeScene(colorHex: String) -> SCNScene {
        let scene = SCNScene()
        let base = PlatformColor(hexString: colorHex)

        let pot = SCNNode()
        scene.rootNode.addChildNode(pot)

        // 胴：球をつぶした丸い壺
        let bodyGeometry = SCNSphere(radius: 1.0)
        bodyGeometry.segmentCount = 48
        bodyGeometry.materials = [glaze(base)]
        let body = SCNNode(geometry: bodyGeometry)
        body.scale = SCNVector3(1, 0.78, 1)
        body.position = SCNVector3(0, 0.78, 0)
        pot.addChildNode(body)

        // 底：接地して見えるようにする小さな台
        let footGeometry = SCNCylinder(radius: 0.6, height: 0.14)
        footGeometry.materials = [glaze(base.darkened(by: 0.22))]
        let foot = SCNNode(geometry: footGeometry)
        foot.position = SCNVector3(0, 0.07, 0)
        pot.addChildNode(foot)

        // 首：胴から立ち上がる細い口
        let neckGeometry = SCNCylinder(radius: 0.45, height: 0.34)
        neckGeometry.materials = [glaze(base)]
        let neck = SCNNode(geometry: neckGeometry)
        neck.position = SCNVector3(0, 1.5, 0)
        pot.addChildNode(neck)

        // 口の縁：一段太いリング
        let lipGeometry = SCNTorus(ringRadius: 0.47, pipeRadius: 0.1)
        lipGeometry.materials = [glaze(base.darkened(by: 0.12))]
        let lip = SCNNode(geometry: lipGeometry)
        lip.position = SCNVector3(0, 1.67, 0)
        pot.addChildNode(lip)

        // 中の墨：口の内側に見える暗い面
        let inkGeometry = SCNCylinder(radius: 0.42, height: 0.02)
        let inkMaterial = SCNMaterial()
        inkMaterial.lightingModel = .physicallyBased
        inkMaterial.diffuse.contents = base.darkened(by: 0.68)
        inkMaterial.roughness.contents = 0.25
        inkGeometry.materials = [inkMaterial]
        let ink = SCNNode(geometry: inkGeometry)
        ink.position = SCNVector3(0, 1.63, 0)
        pot.addChildNode(ink)

        // カメラ：やや上から見下ろし、口の中の墨が見える角度にする
        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = 0.1
        camera.zFar = 40
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 2.30, 4.55)
        cameraNode.look(at: SCNVector3(0, 0.84, 0))
        scene.rootNode.addChildNode(cameraNode)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 950
        key.light?.color = PlatformColor(white: 1, alpha: 1)
        key.eulerAngles = SCNVector3(-Float.pi / 4.6, Float.pi / 5, 0)
        scene.rootNode.addChildNode(key)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 620
        fill.light?.color = PlatformColor(red: 0.9, green: 0.94, blue: 1, alpha: 1)
        scene.rootNode.addChildNode(fill)

        return scene
    }

    /// 陶器の釉薬らしい、少しつやのあるマテリアル
    private static func glaze(_ color: PlatformColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = 0.3
        material.metalness.contents = 0.0
        return material
    }
}

private extension PlatformColor {
    convenience init(hexString: String) {
        let hex = hexString.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(
            red: CGFloat((value & 0xFF0000) >> 16) / 255,
            green: CGFloat((value & 0x00FF00) >> 8) / 255,
            blue: CGFloat(value & 0x0000FF) / 255,
            alpha: 1
        )
    }

    /// `amount`の割合だけ暗くした色（縁・底・中の墨の描き分けに使う）
    func darkened(by amount: CGFloat) -> PlatformColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        #if canImport(UIKit)
        getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #else
        let converted = usingColorSpace(.sRGB) ?? self
        converted.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #endif
        let factor = max(0, 1 - amount)
        return PlatformColor(red: red * factor, green: green * factor, blue: blue * factor, alpha: alpha)
    }
}
