import Foundation

// ホームの絵（FR-33）の図形。画面にもSwiftUIにも触れない。見本（ui-preview/promise-2026-12/scenes.js）が出す
// SVGの図形と1つずつ対応させ、Tools/check/scene-check.sh で位置・大きさ・色が同じことを確かめる

/// 0〜255の色。見本は混ぜるたびに整数へ丸めるので、同じ所で丸める
struct PictureColor: Equatable, ExpressibleByStringLiteral {
    var r: Int, g: Int, b: Int

    init(_ r: Double, _ g: Double, _ b: Double) {
        func clamp(_ value: Double) -> Int { Int(max(0, min(255, (value + 0.5).rounded(.down)))) }
        self.r = clamp(r)
        self.g = clamp(g)
        self.b = clamp(b)
    }

    /// 「#rgb」か「#rrggbb」
    init(stringLiteral value: String) {
        var digits = value.utf8.dropFirst().map { byte -> Int in
            switch byte {
            case 48...57: return Int(byte) - 48
            case 97...102: return Int(byte) - 87
            case 65...70: return Int(byte) - 55
            default: return 0
            }
        }
        if digits.count == 3 { digits = digits.flatMap { [$0, $0] } }
        guard digits.count == 6 else {
            (r, g, b) = (0, 0, 0)
            return
        }
        (r, g, b) = (digits[0] * 16 + digits[1], digits[2] * 16 + digits[3], digits[4] * 16 + digits[5])
    }

    func mixed(with other: PictureColor, _ k: Double) -> PictureColor {
        PictureColor(Double(r) * (1 - k) + Double(other.r) * k, Double(g) * (1 - k) + Double(other.g) * k, Double(b) * (1 - k) + Double(other.b) * k)
    }

    /// 光の色を掛け合わせる。灰色を混ぜるより色が残る
    func lit(by light: PictureColor) -> PictureColor {
        PictureColor(Double(r) * Double(light.r) / 255, Double(g) * Double(light.g) / 255, Double(b) * Double(light.b) / 255)
    }

    var hex: String { String(format: "#%02x%02x%02x", r, g, b) }
}

/// 塗り方
enum PicturePaint: Equatable {
    case color(PictureColor)
    /// 上から下へ変わる
    case vertical(PictureColor, PictureColor)
    /// 中心から外へ消える光
    case glow, redGlow, jellyGlow
}

enum PictureTransform: Equatable {
    case move(Double, Double)
    case scale(Double, Double)
    /// 角度（度）と中心
    case rotate(Double, Double, Double)
}

struct PictureNode {
    enum Shape {
        case circle(x: Double, y: Double, r: Double)
        case ellipse(x: Double, y: Double, rx: Double, ry: Double)
        case rect(x: Double, y: Double, width: Double, height: Double, radius: Double)
        /// SVGの`d`と同じ書き方
        case path(String)
        case text(String, x: Double, y: Double, size: Double, isCentered: Bool)
        case group([PictureNode])
        /// 窓の外の景色。`view`の範囲を、窓いっぱいに切り取って見せる
        case window(x: Double, y: Double, width: Double, height: Double, viewX: Double, viewWidth: Double, viewHeight: Double, [PictureNode])
    }

    var shape: Shape
    var fill: PicturePaint?
    var stroke: PictureColor?
    var lineWidth = 0.0
    var hasRoundEnds = false
    var opacity = 1.0
    var transform: [PictureTransform] = []
    /// 中身を真っ黒にして、影に使う
    var isShadow = false
}

/// 図形を下から順に重ねる。関数の名前と引数の順は、見本とそろえてある
struct PictureLayer {
    private(set) var nodes: [PictureNode] = []

    static func f1(_ value: Double) -> Double { (value * 10 + 0.5).rounded(.down) / 10 }
    static func op(_ value: Double) -> Double { (max(0, min(1, value)) * 100 + 0.5).rounded(.down) / 100 }

    mutating func add(_ node: PictureNode) { nodes.append(node) }
    mutating func add(_ layer: PictureLayer) { nodes += layer.nodes }

    mutating func cir(_ x: Double, _ y: Double, _ r: Double, _ color: PictureColor, op: Double = 1) {
        cir(x, y, r, paint: .color(color), op: op)
    }

    mutating func cir(_ x: Double, _ y: Double, _ r: Double, paint: PicturePaint, op: Double = 1) {
        add(PictureNode(shape: .circle(x: Self.f1(x), y: Self.f1(y), r: Self.f1(r)), fill: paint, opacity: Self.op(op)))
    }

    /// 縁だけの円
    mutating func ring(_ x: Double, _ y: Double, _ r: Double, _ color: PictureColor, _ width: Double, op: Double = 1) {
        add(PictureNode(shape: .circle(x: Self.f1(x), y: Self.f1(y), r: Self.f1(r)), stroke: color, lineWidth: width, opacity: Self.op(op)))
    }

    mutating func ell(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ color: PictureColor, op: Double = 1, _ transform: PictureTransform? = nil) {
        add(PictureNode(shape: .ellipse(x: Self.f1(x), y: Self.f1(y), rx: Self.f1(rx), ry: Self.f1(ry)), fill: .color(color), opacity: Self.op(op),
                        transform: transform.map { [$0] } ?? []))
    }

    mutating func rec(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: PictureColor, _ radius: Double = 0, op: Double = 1,
                      _ transform: PictureTransform? = nil) {
        rec(x, y, w, h, paint: .color(color), radius, op: op, transform)
    }

    mutating func rec(_ x: Double, _ y: Double, _ w: Double, _ h: Double, paint: PicturePaint, _ radius: Double = 0, op: Double = 1,
                      _ transform: PictureTransform? = nil) {
        add(PictureNode(shape: .rect(x: Self.f1(x), y: Self.f1(y), width: Self.f1(w), height: Self.f1(h), radius: radius), fill: paint,
                        opacity: Self.op(op), transform: transform.map { [$0] } ?? []))
    }

    mutating func pa(_ d: String, _ color: PictureColor, op: Double = 1) {
        add(PictureNode(shape: .path(d), fill: .color(color), opacity: Self.op(op)))
    }

    /// 端を丸くした線
    mutating func ln(_ d: String, _ color: PictureColor, _ width: Double, op: Double = 1, _ transform: PictureTransform? = nil) {
        add(PictureNode(shape: .path(d), stroke: color, lineWidth: width, hasRoundEnds: true, opacity: Self.op(op), transform: transform.map { [$0] } ?? []))
    }

    /// 端を丸めない線
    mutating func line(_ d: String, _ color: PictureColor, _ width: Double, op: Double = 1, _ transform: PictureTransform? = nil) {
        add(PictureNode(shape: .path(d), stroke: color, lineWidth: width, opacity: Self.op(op), transform: transform.map { [$0] } ?? []))
    }

    mutating func txt(_ x: Double, _ y: Double, _ text: String, _ color: PictureColor, size: Double = 11, op: Double = 1, isCentered: Bool = false) {
        add(PictureNode(shape: .text(text, x: Self.f1(x), y: Self.f1(y), size: size, isCentered: isCentered), fill: .color(color), opacity: Self.op(op)))
    }

    mutating func group(_ transform: [PictureTransform] = [], op: Double = 1, isShadow: Bool = false, _ body: (inout PictureLayer) -> Void) {
        var inner = PictureLayer()
        body(&inner)
        add(PictureNode(shape: .group(inner.nodes), opacity: Self.op(op), transform: transform, isShadow: isShadow))
    }

    mutating func glow(_ x: Double, _ y: Double, _ r: Double, _ opacity: Double = 1, red: Bool = false) {
        cir(x, y, r, paint: red ? .redGlow : .glow, op: opacity)
    }

    mutating func star5(_ x: Double, _ y: Double, _ r: Double, _ color: PictureColor, op: Double = 1) {
        let points = (0..<10).map { i -> String in
            let a = Double(i) * .pi / 5 - .pi / 2, q = i % 2 == 1 ? r * 0.45 : r
            return "\(Self.f1(x + cos(a) * q)) \(Self.f1(y + sin(a) * q))"
        }
        pa("M" + points.joined(separator: "L") + "Z", color, op: op)
    }

    /// 札。文字は11で、端からはみ出さない
    mutating func label(_ x: Double, _ y: Double, _ text: String, _ color: PictureColor = "#a6402f", tail: Double = 0) {
        let w = text.unicodeScalars.reduce(14.0) { $0 + ((32...126).contains($1.value) ? 6.6 : 11.2) }
        let q = max(w / 2 + 4, min(346 - w / 2, x))
        rec(q - w / 2, y, w, 19, "#fff", 9.5)
        if tail != 0 { pa("M\(Self.f1(x - 4)) \(y + 18)h8l\(tail) 6z", "#fff") }
        txt(q, y + 13.6, text, color, isCentered: true)
    }

    mutating func heart(_ x: Double, _ y: Double, _ k: Double, op: Double) {
        group([.move(Self.f1(x), Self.f1(y)), .scale(k, k)]) { $0.pa("M0 3C-6 -2 -4 -7 0 -4C4 -7 6 -2 0 3Z", "#ff6f91", op: op) }
    }
}
