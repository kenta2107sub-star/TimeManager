import SwiftUI

/// ホームの絵の図形を、そのまま描く（詳細設計15-6）。形と色は`PicturePainter`が決め、ここでは何も計算しない
struct PictureCanvas: View {
    /// 絵の大きさ。図形の座標はこの中に収まる
    static let size = CGSize(width: 350, height: 130)
    let nodes: [PictureNode]

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / Self.size.width, y: size.height / Self.size.height)
            Self.draw(nodes, in: context)
        }
        .aspectRatio(Self.size, contentMode: .fit)
        // 端の図形は、わざと外まで描いてある
        .clipped()
    }

    private static func draw(_ nodes: [PictureNode], in context: GraphicsContext) {
        for node in nodes { draw(node, in: context) }
    }

    private static func draw(_ node: PictureNode, in outer: GraphicsContext) {
        guard node.opacity > 0 else { return }
        var context = outer
        for move in node.transform {
            switch move {
            case .move(let x, let y): context.translateBy(x: x, y: y)
            case .scale(let x, let y): context.scaleBy(x: x, y: y)
            case .rotate(let angle, let x, let y):
                context.translateBy(x: x, y: y)
                context.rotate(by: .degrees(angle))
                context.translateBy(x: -x, y: -y)
            }
        }
        context.opacity *= node.opacity
        switch node.shape {
        case .circle(let x, let y, let r):
            let center = CGPoint(x: x, y: y)
            paint(node, Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), center: center, radius: r, in: context)
        case .ellipse(let x, let y, let rx, let ry):
            paint(node, Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)), in: context)
        case .rect(let x, let y, let width, let height, let radius):
            let rect = CGRect(x: x, y: y, width: width, height: height)
            // 見本の角は円の一部。初期値の`.continuous`では、少し違う形になる
            paint(node, radius > 0 ? Path(roundedRect: rect, cornerRadius: min(radius, width / 2, height / 2), style: .circular) : Path(rect), in: context)
        case .path(let d):
            paint(node, Path(PicturePath.path(d)), in: context)
        case .text(let text, let x, let y, let size, let isCentered):
            guard case .color(let color) = node.fill else { return }
            let resolved = context.resolve(Text(verbatim: text).font(.appFont(fixed: size, weight: .bold)).foregroundColor(Color(color)))
            let box = resolved.measure(in: CGSize(width: 1000, height: 100))
            context.draw(resolved, at: CGPoint(x: x, y: y - resolved.firstBaseline(in: box)), anchor: isCentered ? .top : .topLeading)
        case .group(let inner):
            if node.isShadow {
                context.addFilter(.colorMultiply(.black))
                context.drawLayer { draw(inner, in: $0) }
            } else if node.opacity < 1 {
                // 重なった所が濃くならないように、まとめてから薄くする
                context.drawLayer { draw(inner, in: $0) }
            } else {
                draw(inner, in: context)
            }
        case .window(let x, let y, let width, let height, let viewX, let viewWidth, let viewHeight, let inner):
            context.clip(to: Path(CGRect(x: x, y: y, width: width, height: height)))
            let scale = max(width / viewWidth, height / viewHeight)
            context.translateBy(x: x + (width - viewWidth * scale) / 2, y: y + (height - viewHeight * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -viewX, y: 0)
            draw(inner, in: context)
        }
    }

    private static func paint(_ node: PictureNode, _ path: Path, center: CGPoint = .zero, radius: Double = 0, in context: GraphicsContext) {
        if let fill = node.fill {
            context.fill(path, with: shading(fill, box: path.boundingRect, center: center, radius: radius))
        }
        if let stroke = node.stroke {
            context.stroke(path, with: .color(Color(stroke)), style: StrokeStyle(lineWidth: node.lineWidth, lineCap: node.hasRoundEnds ? .round : .butt,
                                                                                lineJoin: node.hasRoundEnds ? .round : .miter))
        }
    }

    private static func shading(_ paint: PicturePaint, box: CGRect, center: CGPoint, radius: Double) -> GraphicsContext.Shading {
        func light(_ stops: [(color: PictureColor, opacity: Double, at: Double)]) -> GraphicsContext.Shading {
            .radialGradient(Gradient(stops: stops.map { .init(color: Color($0.color).opacity($0.opacity), location: $0.at) }),
                            center: center, startRadius: 0, endRadius: radius)
        }
        switch paint {
        case .color(let color): return .color(Color(color))
        case .vertical(let top, let low):
            return .linearGradient(Gradient(colors: [Color(top), Color(low)]), startPoint: CGPoint(x: box.midX, y: box.minY), endPoint: CGPoint(x: box.midX, y: box.maxY))
        case .glow: return light([("#ffe9a8", 0.95, 0), ("#ffd97a", 0.35, 0.45), ("#ffd97a", 0, 1)])
        case .redGlow: return light([("#ff7a66", 0.9, 0), ("#ff5d4d", 0, 1)])
        case .jellyGlow: return light([("#a8e6ff", 0.6, 0), ("#a8e6ff", 0, 1)])
        }
    }
}

private extension Color {
    init(_ color: PictureColor) { self.init(.sRGB, red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255) }
}
