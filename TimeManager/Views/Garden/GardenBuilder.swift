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

/// SCR-03（ホーム画面）完了お祝いの挿絵内の花（`IllustrationBloom`）を組み立てる。
///
/// ⚠️ 2026-08-01：旧SCR-10「誓いの庭」本体の3Dシーン（芝26配置・柵・小屋・ベンチを含む
/// メインシーン）はユーザー要望により全面廃止した（詳細はdesign/TimeManager_basic_design.md
/// SCR-10参照。旧`makeScene`・`GardenSceneView`・カメラのドラッグ回転/ピンチズームは削除済み。
/// git履歴に残る）。
///
/// ⚠️ 2026-08-01（同日・3回目）：SCR-03の空状態（予定0件）に表示していたミニ3D庭
/// （`EmptyGardenSceneView`・`makeMiniScene`・`Mini`・`applyHealth`・`PlantHealth`・カメラ/ライト
/// 共有基盤等）もユーザー要望により撤去した。残るのは完了お祝いの挿絵内の花（`IllustrationBloom`）
/// とその専用のモデル読み込み基盤（`loadModel`等）のみ。
///
/// UIKit非依存のSceneKitのみで構成しているため、macOS上のスクリプトから同じコードで
/// レンダリングして見た目を検証できる。
enum GardenBuilder {

    /// テスト描画時にモデルの読み込み元を差し替えるための上書き先（通常はnil＝アプリのバンドル）
    static var resourceDirectoryOverride: URL?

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
        // `SCNNode.clone()`はgeometry/materialを既定で共有するため、配置ごとに独立させる
        // （`modelTemplateCache`を介して複数箇所で使い回すモデルが、将来マテリアルを直接
        // 書き換える演出を持った場合にも安全なように独立させたまま維持している）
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
            // 白い花（デイジー）のみを使う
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
