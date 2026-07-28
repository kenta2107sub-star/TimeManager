import Foundation

struct Category: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var colorHex: String
    var isDefault: Bool
}
