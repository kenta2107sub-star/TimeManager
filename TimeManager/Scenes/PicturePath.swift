import CoreGraphics
import Foundation

/// 見本の絵と同じ、SVGの`d`の書き方を読む。使う命令だけに対応する（M L H V Q T C A Z と、その小文字）
enum PicturePath {
    static func path(_ d: String) -> CGPath { read(d).path }

    /// - Returns: 線と、最後まで読めたか。読めない所があれば、そこまでの線を返す
    static func read(_ d: String) -> (path: CGPath, isComplete: Bool) {
        let path = CGMutablePath()
        var reader = Reader(Array(d.utf8))
        var command: UInt8 = 0, last = CGPoint.zero, start = CGPoint.zero, control: CGPoint?
        while let next = reader.command(after: command) {
            command = next
            let isRelative = command >= 97, base = isRelative ? last : .zero
            func point() -> CGPoint {
                let x = reader.number(), y = reader.number()
                return CGPoint(x: base.x + x, y: base.y + y)
            }
            var newControl: CGPoint?
            switch command & 0xDF {
            case UInt8(ascii: "M"):
                last = point()
                start = last
                path.move(to: last)
                // 続けて書かれた点は線になる
                command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "L"):
                last = point()
                path.addLine(to: last)
            case UInt8(ascii: "H"):
                last.x = base.x + reader.number()
                path.addLine(to: last)
            case UInt8(ascii: "V"):
                last.y = base.y + reader.number()
                path.addLine(to: last)
            case UInt8(ascii: "Q"):
                let c = point()
                last = point()
                path.addQuadCurve(to: last, control: c)
                newControl = c
            case UInt8(ascii: "T"):
                // 前の曲線をなめらかに続ける
                let c = control.map { CGPoint(x: 2 * last.x - $0.x, y: 2 * last.y - $0.y) } ?? last
                last = point()
                path.addQuadCurve(to: last, control: c)
                newControl = c
            case UInt8(ascii: "C"):
                let a = point(), b = point()
                last = point()
                path.addCurve(to: last, control1: a, control2: b)
            case UInt8(ascii: "A"):
                let radius = reader.number()
                for _ in 0..<2 { _ = reader.number() }
                let isLarge = reader.number() != 0, isSweep = reader.number() != 0, end = point()
                addArc(to: path, from: last, to: end, radius: radius, isLarge: isLarge, isSweep: isSweep)
                last = end
            case UInt8(ascii: "Z"):
                path.closeSubpath()
                last = start
            default:
                return (path, false)
            }
            // 1文字も進めないまま、同じ命令をくり返さない
            guard !reader.isStuck else { return (path, false) }
            control = newControl
        }
        return (path, reader.isAtEnd)
    }

    /// 見本の弧は、すべて正円の一部
    private static func addArc(to path: CGMutablePath, from: CGPoint, to: CGPoint, radius: CGFloat, isLarge: Bool, isSweep: Bool) {
        let dx = to.x - from.x, dy = to.y - from.y, distance = hypot(dx, dy)
        guard distance > 0, radius > 0 else { return }
        let r = max(radius, distance / 2), offset = max(0, r * r - distance * distance / 4).squareRoot() * (isLarge == isSweep ? -1 : 1)
        let center = CGPoint(x: (from.x + to.x) / 2 - offset * dy / distance, y: (from.y + to.y) / 2 + offset * dx / distance)
        path.addArc(center: center, radius: r, startAngle: atan2(from.y - center.y, from.x - center.x),
                    endAngle: atan2(to.y - center.y, to.x - center.x), clockwise: !isSweep)
    }

    /// 毎秒30回読むので、文字列を切り出さずに読む
    private struct Reader {
        let bytes: [UInt8]
        var index = 0
        /// 数字があるはずの所に、なかった
        var isStuck = false
        var isAtEnd: Bool { index >= bytes.count }

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        private mutating func skipSpaces() {
            while index < bytes.count, bytes[index] == 32 || bytes[index] == 44 || bytes[index] == 10 { index += 1 }
        }

        /// 次の命令。数字が続くときは、前の命令をくり返す
        mutating func command(after previous: UInt8) -> UInt8? {
            skipSpaces()
            guard index < bytes.count else { return nil }
            let byte = bytes[index]
            if (65...90).contains(byte) || (97...122).contains(byte) {
                index += 1
                return byte
            }
            return previous == 0 || previous & 0xDF == UInt8(ascii: "Z") ? nil : previous
        }

        mutating func number() -> CGFloat {
            skipSpaces()
            var sign = 1.0, value = 0.0, scale = 1.0, hasPoint = false
            if index < bytes.count, bytes[index] == 45 {
                sign = -1
                index += 1
            }
            let first = index
            while index < bytes.count {
                let byte = bytes[index]
                if (48...57).contains(byte) {
                    value = value * 10 + Double(byte - 48)
                    if hasPoint { scale *= 10 }
                } else if byte == 46, !hasPoint {
                    hasPoint = true
                } else {
                    break
                }
                index += 1
            }
            if index == first { isStuck = true }
            // とても小さい値は「1e-16」の形で書かれる
            if index < bytes.count - 1, bytes[index] == 101, bytes[index + 1] == 45 || (48...57).contains(bytes[index + 1]) {
                index += 1
                let exponent = Double(number())
                return CGFloat(sign * value / scale * pow(10, exponent))
            }
            return CGFloat(sign * value / scale)
        }
    }
}
