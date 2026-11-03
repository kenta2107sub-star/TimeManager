import Foundation

enum PrivateEventWeekLayout {
    struct Band: Identifiable {
        let event: PrivateEvent
        let startColumn: Int
        let endColumn: Int
        let lane: Int
        var id: String { event.id }
    }
    static func bands(events: [PrivateEvent], days: [Date]) -> [Band] {
        guard let first = days.first?.dateKey, let last = days.last?.dateKey else { return [] }
        var laneEnds: [Int] = []
        return events.filter { $0.date <= last && $0.effectiveEndDate >= first }.sorted(by: PrivateEvent.ordered).compactMap { event in
            guard let start = days.firstIndex(where: { event.contains($0.dateKey) }),
                  let end = days.lastIndex(where: { event.contains($0.dateKey) }) else { return nil }
            let lane = laneEnds.firstIndex(where: { $0 < start }) ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(-1) }
            laneEnds[lane] = end
            return Band(event: event, startColumn: start, endColumn: end, lane: lane)
        }
    }
}
