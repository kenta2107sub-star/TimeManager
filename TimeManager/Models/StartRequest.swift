import Foundation

/// 通知・ウィジェット・ロック画面から、アプリを開いて約束を始める頼み（FR-30・詳細設計15-4）。
/// 読む物を決めた約束では、アプリの外で記録できないため、この形でアプリへ渡す
struct StartRequest: Equatable {
    let scheduleId: String
    let dateKey: String

    init(scheduleId: String, dateKey: String) {
        self.scheduleId = scheduleId
        self.dateKey = dateKey
    }

    init?(url: URL) {
        guard url.scheme == "timemanager", url.host == "start",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "schedule" })?.value, !id.isEmpty,
              let day = items.first(where: { $0.name == "day" })?.value, Date.mockDateFormatter.date(from: day) != nil else { return nil }
        self.init(scheduleId: id, dateKey: day)
    }

    var url: URL {
        var components = URLComponents()
        components.scheme = "timemanager"
        components.host = "start"
        components.queryItems = [URLQueryItem(name: "schedule", value: scheduleId), URLQueryItem(name: "day", value: dateKey)]
        return components.url!
    }
}
