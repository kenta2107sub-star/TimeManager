import Foundation

enum PrivateEventWeekLayout {
    static let visibleLaneCount = 3

    struct Band: Identifiable {
        let event: PrivateEvent
        let startColumn: Int
        let endColumn: Int
        let lane: Int
        var id: String { event.id }
    }
    static func bands(events: [PrivateEvent], days: [Date]) -> [Band] {
        let dayKeys = days.map(\.dateKey)
        guard let first = dayKeys.first, let last = dayKeys.last else { return [] }
        var laneEnds = Array(repeating: -1, count: visibleLaneCount)
        return events.filter { $0.date <= last && $0.effectiveEndDate >= first }.sorted(by: PrivateEvent.ordered).compactMap { event in
            guard let start = dayKeys.firstIndex(where: event.contains),
                  let end = dayKeys.lastIndex(where: event.contains) else { return nil }
            if let lane = laneEnds.firstIndex(where: { $0 < start }) {
                laneEnds[lane] = end
                return Band(event: event, startColumn: start, endColumn: end, lane: lane)
            }
            return Band(event: event, startColumn: start, endColumn: end, lane: visibleLaneCount)
        }
    }
}
