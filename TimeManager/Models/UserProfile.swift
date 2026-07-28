import Foundation

struct UserProfile: Identifiable, Codable, Hashable {
    var id: String
    var createdAt: Date
}
