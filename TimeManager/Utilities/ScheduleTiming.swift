import Foundation

enum ScheduleTiming {
    static func dateKey(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = Date.mockDateFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: date)
    }
    static func minutes(_ value: String) -> Int? {
        let bytes = Array(value.utf8)
        guard bytes.count == 5, bytes[2] == 58,
              [bytes[0], bytes[1], bytes[3], bytes[4]].allSatisfy({ (48...57).contains($0) }) else { return nil }
        let hour = Int(bytes[0] - 48) * 10 + Int(bytes[1] - 48)
        let minute = Int(bytes[3] - 48) * 10 + Int(bytes[4] - 48)
        return hour < 24 && minute < 60 ? hour * 60 + minute : nil
    }

    static func interval(startDate: Date, startTime: String, endTime: String,
                         calendar: Calendar = .current) -> DateInterval? {
        guard let start = minutes(startTime), let end = minutes(endTime), start != end,
              let endDay = calendar.date(byAdding: .day, value: end < start ? 1 : 0, to: calendar.startOfDay(for: startDate)),
              let startAt = calendar.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: startDate),
              let endAt = calendar.date(bySettingHour: end / 60, minute: end % 60, second: 0, of: endDay), endAt > startAt else { return nil }
        return DateInterval(start: startAt, end: endAt)
    }
}

struct ScheduleOccurrence: Identifiable, Hashable {
    let schedule: Schedule
    let startDateKey: String
    let interval: DateInterval
    var id: String { schedule.id + "_" + startDateKey }
    var date: Date { interval.start }

    init?(schedule: Schedule, startDate: Date, calendar: Calendar = .current) {
        guard let interval = ScheduleTiming.interval(startDate: startDate, startTime: schedule.startTime, endTime: schedule.endTime, calendar: calendar) else { return nil }
        self.schedule = schedule
        self.startDateKey = ScheduleTiming.dateKey(startDate, calendar: calendar)
        self.interval = interval
    }
}

struct ScheduleDaySegment: Identifiable, Hashable {
    let occurrence: ScheduleOccurrence
    let visibleStart: Date
    let visibleEnd: Date
    let displayDateKey: String
    let top: Double
    var id: String { occurrence.id + "_" + displayDateKey }

    init?(occurrence: ScheduleOccurrence, on day: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start),
              occurrence.interval.start < end, occurrence.interval.end > start else { return nil }
        self.occurrence = occurrence
        visibleStart = max(start, occurrence.interval.start)
        visibleEnd = min(end, occurrence.interval.end)
        displayDateKey = ScheduleTiming.dateKey(day, calendar: calendar)
        let parts = calendar.dateComponents([.hour, .minute, .second], from: visibleStart)
        top = (Double(parts.hour ?? 0) * 60 + Double(parts.minute ?? 0) + Double(parts.second ?? 0) / 60) * 1.5
    }

    var height: Double { max(44, visibleEnd.timeIntervalSince(visibleStart) / 60 * 1.5) }
}

enum ScheduleTimelineLayout {
    struct Placement: Identifiable {
        let segment: ScheduleDaySegment
        let lane: Int
        let laneCount: Int
        let groupIDs: [String]
        let height: Double
        var horizontalOffset: Double { min(48, Double(lane) * 16) }
        var id: String { segment.id }
    }
    struct OverlapGroup: Identifiable {
        let ids: [String]
        var id: String { ids.first ?? "" }
        init(placements: [Placement]) { ids = placements.map(\.id) }
        func placements(from latest: [Placement]) -> [Placement] {
            latest.filter { ids.contains($0.id) }
        }
    }
    static func placements(_ segments: [ScheduleDaySegment], hasRecordControls: Bool = false,
                           minimumBandHeight: Double = 44, minimumControlHeight: Double = 56) -> [Placement] {
        let sorted = segments.sorted {
            if $0.visibleStart != $1.visibleStart { return $0.visibleStart < $1.visibleStart }
            if $0.visibleEnd != $1.visibleEnd { return $0.visibleEnd < $1.visibleEnd }
            return $0.occurrence.id < $1.occurrence.id
        }
        var result: [Placement] = []
        var group: [(segment: ScheduleDaySegment, lane: Int)] = []
        var laneEnds: [Double] = []
        func height(_ segment: ScheduleDaySegment) -> Double {
            max(segment.height, hasRecordControls && segment.occurrence.schedule.isProtectedTime ? minimumControlHeight : minimumBandHeight)
        }
        func finishGroup() -> [Placement] {
            group.map { Placement(segment: $0.segment, lane: $0.lane, laneCount: laneEnds.count,
                                  groupIDs: group.map { $0.segment.id }, height: height($0.segment)) }
        }
        for segment in sorted {
            if let end = laneEnds.max(), segment.top >= end {
                result += finishGroup()
                group = []
                laneEnds = []
            }
            let lane = laneEnds.firstIndex(where: { $0 <= segment.top }) ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(0) }
            laneEnds[lane] = segment.top + height(segment)
            group.append((segment, lane))
        }
        return result + finishGroup()
    }

    /// Keep the 44pt hit target clear of hour labels, with its 24pt mark below an exact hour.
    static func axisMarkerTop(_ top: Double) -> Double {
        let hour = floor(top / 90) * 90
        if top == hour { return hour + 10 }
        let hours: [Double] = [hour - 90, hour, hour + 90]
        var closest: Double?
        var closestDistance: Double = .infinity
        for hour in hours {
            let candidate: Double = max(hour + 10, min(hour + 36, top - 22))
            guard candidate >= 10 && candidate <= 2160 - 54 else { continue }
            let distance: Double = abs(candidate + 22 - top)
            if closest == nil || distance < closestDistance {
                closest = candidate
                closestDistance = distance
            }
        }
        return closest ?? hour + 10
    }
}
