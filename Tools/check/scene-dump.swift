import Foundation

// scene-check.sh だけが使う。条件の JSON を読み、アプリの絵の図形を、見本と比べられる行にして書き出す

struct Case: Decodable {
    struct Promise: Decodable { let s: Double, l: Double, a: Double?, e: Double?, mimic: String }
    struct Food: Decodable { let x: Double, y: Double, age: Double }
    let picture: Int, t: Double, ps: [Promise], days: Int, season: Int, found: Bool, seconds: Double, still: Bool, past: Bool, tapAge: Double, food: Food?
}

func paint(_ value: PicturePaint?) -> String {
    switch value {
    case nil: return "none"
    case .color(let color): return color.hex
    case .vertical(let top, let low): return "v:\(top.hex):\(low.hex)"
    case .glow: return "glow"
    case .redGlow: return "red"
    case .jellyGlow: return "jelly"
    }
}

func dump(_ nodes: [PictureNode], into lines: inout [String]) {
    for node in nodes {
        let moves = node.transform.map { move -> String in
            switch move {
            case .move(let x, let y): return "move \(x) \(y)"
            case .scale(let x, let y): return "scale \(x) \(y)"
            case .rotate(let angle, let x, let y): return "rotate \(angle) \(x) \(y)"
            }
        }
        let tail = (["fill", paint(node.fill), "line", node.stroke?.hex ?? "none", "\(node.stroke == nil ? 0 : node.lineWidth)", node.hasRoundEnds ? "round" : "butt",
                     "op", "\(node.opacity)", "tf"] + moves).joined(separator: " ")
        switch node.shape {
        case .circle(let x, let y, let r): lines.append("circle \(x) \(y) \(r) \(tail)")
        case .ellipse(let x, let y, let rx, let ry): lines.append("ellipse \(x) \(y) \(rx) \(ry) \(tail)")
        case .rect(let x, let y, let width, let height, let radius): lines.append("rect \(x) \(y) \(width) \(height) \(radius) \(tail)")
        case .path(let d):
            // 画面に描くときと同じ読み取りを通す。読めない線は、途中までしか描かれない
            lines.append(PicturePath.read(d).isComplete ? "path \(tokens(d)) \(tail)" : "読めない線 \(d)")
        case .text(let text, let x, let y, let size, let isCentered): lines.append("text \(x) \(y) \(size) \(isCentered ? "center" : "left") \(tail) text \(text)")
        case .group(let inner):
            lines.append("g \(node.isShadow ? "shadow" : "plain") \(tail)")
            dump(inner, into: &lines)
            lines.append("end")
        case .window(let x, let y, let width, let height, let viewX, let viewWidth, let viewHeight, let inner):
            lines.append("svg \(x) \(y) \(width) \(height) \(viewX) \(viewWidth) \(viewHeight) \(tail)")
            dump(inner, into: &lines)
            lines.append("end")
        }
    }
}

let number = try! NSRegularExpression(pattern: #"[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?"#)
func tokens(_ d: String) -> String {
    number.matches(in: d, range: NSRange(d.startIndex..., in: d)).map { String(d[Range($0.range, in: d)!]) }.joined(separator: " ")
}

@main
enum Dump {
    static func main() throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        var blocks: [String] = []
        let began = Date()
        for item in cases {
            let input = PictureInput(
                t: item.t,
                promises: item.ps.map { PicturePromise(start: $0.s, length: $0.l, mimic: .init(rawValue: $0.mimic) ?? .none, begun: $0.a ?? .infinity, ended: $0.e ?? .infinity) },
                days: item.days, season: item.season, isFound: item.found, seconds: item.seconds, isStill: item.still, isPast: item.past, tapAge: item.tapAge,
                food: item.food.map { .init(x: $0.x, y: $0.y, age: $0.age) })
            var lines: [String] = []
            dump(PicturePainter(input).draw(HomePicture(rawValue: item.picture)!), into: &lines)
            blocks.append(lines.joined(separator: "\n"))
        }
        FileHandle.standardError.write(Data("1枚あたり \(String(format: "%.2f", Date().timeIntervalSince(began) / Double(max(1, cases.count)) * 1000))ミリ秒（書き出しを含む）\n".utf8))
        try blocks.joined(separator: "\n==\n").write(toFile: CommandLine.arguments[2], atomically: false, encoding: .utf8)
    }
}
