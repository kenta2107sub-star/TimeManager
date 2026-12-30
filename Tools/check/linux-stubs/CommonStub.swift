// Linuxの検査だけで使う、CryptoKitのSHA256とApp Groupの置き場所の代役。
import Foundation
extension FileManager { func containerURL(forSecurityApplicationGroupIdentifier id: String) -> URL? { let u = temporaryDirectory.appendingPathComponent(id); try? createDirectory(at: u, withIntermediateDirectories: true); return u } }
enum SHA256 { static func hash(data: Data) -> [UInt8] {
  func primes(_ n: Int) -> [Int] { var p: [Int] = []; var c = 2; while p.count < n { if !p.contains(where: { c % $0 == 0 }) { p.append(c) }; c += 1 }; return p }
  func frac(_ x: Double) -> UInt32 { UInt32((x - x.rounded(.down)) * 4294967296) }
  let k = primes(64).map { frac(Foundation.cbrt(Double($0))) }; var h = primes(8).map { frac(Double($0).squareRoot()) }
  func r(_ x: UInt32, _ n: UInt32) -> UInt32 { x >> n | x << (32 - n) }
  var m = [UInt8](data); let bits = UInt64(m.count) * 8; m.append(0x80); while m.count % 64 != 56 { m.append(0) }
  m += (0..<8).map { UInt8(truncatingIfNeeded: bits >> (56 - 8 * UInt64($0))) }
  for b in stride(from: 0, to: m.count, by: 64) {
    var w = (0..<16).map { i in (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(m[b + i * 4 + $1]) } }
    for i in 16..<64 { let a = w[i-15], c = w[i-2]; w.append(w[i-16] &+ (r(a,7)^r(a,18)^(a>>3)) &+ w[i-7] &+ (r(c,17)^r(c,19)^(c>>10))) }
    var v = h
    for i in 0..<64 {
      let s1 = r(v[4],6)^r(v[4],11)^r(v[4],25), ch = (v[4] & v[5]) ^ (~v[4] & v[6]), t1 = v[7] &+ s1 &+ ch &+ k[i] &+ w[i]
      let s0 = r(v[0],2)^r(v[0],13)^r(v[0],22), mj = (v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2])
      v = [t1 &+ s0 &+ mj, v[0], v[1], v[2], v[3] &+ t1, v[4], v[5], v[6]]
    }
    h = zip(h, v).map { $0 &+ $1 }
  }
  return h.flatMap { x in (0..<4).map { UInt8(truncatingIfNeeded: x >> (24 - 8 * UInt32($0))) } } } }

/// 日付の書式。使っている組み合わせだけを、DateFormatterで作る
extension Date {
    struct FormatStyle {
        enum Symbol { case abbreviated, wide, narrow, defaultDigits, twoDigits }
        var template = ""
        static var dateTime: FormatStyle { FormatStyle() }
        func adding(_ s: String) -> FormatStyle { FormatStyle(template: template + s) }
        func year() -> FormatStyle { adding("y") }
        func month(_ s: Symbol = .abbreviated) -> FormatStyle { adding("M") }
        func day() -> FormatStyle { adding("d") }
        func weekday(_ s: Symbol = .abbreviated) -> FormatStyle { adding("EEE") }
        func hour() -> FormatStyle { adding("H") }
        func minute() -> FormatStyle { adding("mm") }
        func locale(_ l: Locale) -> FormatStyle { self }
    }
    func formatted(_ style: FormatStyle) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.setLocalizedDateFormatFromTemplate(style.template)
        return f.string(from: self)
    }
}
