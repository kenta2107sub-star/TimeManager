import Foundation

enum ScheduleTiming {
    static func dateKey(_ date: Date, calendar: Calendar = .current) -> String {
        date.dateKey(in: calendar.timeZone)
    }
    static func minutes(_ value: String) -> Int? {
        let bytes = Array(value.utf8)
        guard bytes.count == 5, bytes[2] == 58,
              [bytes[0], bytes[1], bytes[3], bytes[4]].allSatisfy({ (48...57).contains($0) }) else { return nil }
        let hour = Int(bytes[0] - 48) * 10 + Int(bytes[1] - 48)
        let minute = Int(bytes[3] - 48) * 10 + Int(bytes[4] - 48)
        return hour < 24 && minute < 60 ? hour * 60 + minute : nil
    }

    /// 開始を動かしたときに、予定の長さを保つ終了時刻。日をまたぐ予定も同じ長さにする
    static func end(afterMovingStartFrom oldStart: String, end: String, to newStart: String) -> String? {
        guard let old = minutes(oldStart), let end = minutes(end), let new = minutes(newStart), old != end else { return nil }
        let value = (new + (end - old + 1440) % 1440) % 1440
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    static func currentMinute(on displayDate: Date, at now: Date, calendar: Calendar = .current) -> Int? {
        guard calendar.isDate(displayDate, inSameDayAs: now) else { return nil }
        let clock = calendar.dateComponents([.hour, .minute], from: now)
        guard let hour = clock.hour, let minute = clock.minute else { return nil }
        return hour * 60 + minute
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

    /// 終わった予定か（FR-33）。計測中の間は、終わりの時刻を過ぎても終わりにしない
    func isOver(at date: Date, status: RecordStatus) -> Bool { interval.end <= date && status != .inProgress }
}

struct ScheduleDaySegment: Identifiable, Hashable {
    let occurrence: ScheduleOccurrence
    let visibleStart: Date
    let visibleEnd: Date
    let displayDateKey: String
    let top: Double
    let endMinute: Double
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
        let endParts = calendar.dateComponents([.hour, .minute, .second], from: visibleEnd)
        endMinute = visibleEnd == end ? 1440 : Double(endParts.hour ?? 0) * 60 + Double(endParts.minute ?? 0) + Double(endParts.second ?? 0) / 60
    }

    var height: Double { max(44, visibleEnd.timeIntervalSince(visibleStart) / 60 * 1.5) }
}

enum ScheduleTimelineLayout {
    /// 時間軸の枠の高さ
    static let viewportHeight = 390.0

    /// 開いたときに一番上へ来る位置。今日は現在時刻の赤い線（札の上端）、ほかの日は最初の予定の1時間前
    static func focusTop(firstSegment: ScheduleDaySegment?, currentMinute: Int?, map: VerticalMap) -> Double {
        if let currentMinute { return max(0, map.y(at: Double(currentMinute)) - 10) }
        return map.y(at: Double(max(0, (firstSegment.map { Int($0.top / 90) } ?? 0) - 1) * 60))
    }

    /// 24時の下に足す余白。今日は、夜でも赤い線を一番上まで動かせるように、枠の高さと同じだけ足す
    static func bottomSpace(isToday: Bool) -> Double { isToday ? viewportHeight : 54 }

    /// 時間軸を動かすきっかけ。時刻が進んだだけや、予定が増えただけでは動かさない。
    /// `segmentsDay`は予定が0件なら`nil`。起動直後は0件で始まり、届くと軸が伸びて位置がずれるので、そのときは動かす
    struct FocusTarget: Equatable {
        let day: String
        let segmentsDay: String?
        let request: Int
    }

    struct Placement: Identifiable {
        let segment: ScheduleDaySegment
        let lane: Int
        let laneCount: Int
        let groupIDs: [String]
        let height: Double
        let top: Double
        var horizontalOffset: Double { min(48, Double(lane) * 16) }
        var id: String { segment.id }
    }
    /// 重なる組の中での見せ方（詳細設計16-2）
    struct Band: Identifiable {
        let placement: Placement
        /// 左からの段。手前の回は、いちばん右の段に置く
        let lane: Int
        let isFront: Bool
        /// 名前とボタンを出すか。ほかの回に覆われるときは、色の線だけにする
        let showsLabel: Bool
        /// 1段ごとのずれ。段が多いときは詰めて、どの回の色の線も残す
        let laneStep: Double
        var id: String { placement.id }
        var horizontalOffset: Double { Double(lane) * laneStep }
        var zIndex: Double { Double(lane) }
    }

    /// 計測中の回、終わっていない最も早い約束の時間、最も早い回の順で、手前に出す1件を決める
    static func bands(_ placements: [Placement], status: (ScheduleOccurrence) -> RecordStatus) -> [Band] {
        let byID = Dictionary(uniqueKeysWithValues: placements.map { ($0.id, $0) })
        return placements.filter { $0.id == $0.groupIDs.first }.flatMap { head -> [Band] in
            let group = head.groupIDs.compactMap { byID[$0] }
            let front = group.last { status($0.segment.occurrence) == .inProgress }
                ?? group.first { $0.segment.occurrence.schedule.isProtectedTime && status($0.segment.occurrence) != .done }
                ?? head
            // 手前の回を右端の段へ移す。元の段が空くなら、その右を1段ずつ詰める
            let leavesGap = !group.contains { $0.id != front.id && $0.lane == front.lane }
            let others = group.filter { $0.id != front.id }
            let lanes = Dictionary(uniqueKeysWithValues: others.map { ($0.id, leavesGap && $0.lane > front.lane ? $0.lane - 1 : $0.lane) })
            let frontLane = lanes.values.max().map { $0 + 1 } ?? 0
            func lane(_ item: Placement) -> Int { lanes[item.id] ?? frontLane }
            let laneStep = min(16, 48 / Double(max(1, frontLane)))
            return group.map { item in
                let label = item.top..<(item.top + min(item.height, 44))
                let isCovered = group.contains {
                    lane($0) > lane(item) && $0.top < label.upperBound && $0.top + $0.height > label.lowerBound
                }
                return Band(placement: item, lane: lane(item), isFront: item.id == front.id, showsLabel: !isCovered, laneStep: laneStep)
            }
        }
    }

    struct VerticalMap {
        let minutes: [Double]
        let positions: [Double]

        init(_ segments: [ScheduleDaySegment], hasRecordControls: Bool = false,
             minimumBandHeight: Double = 44, minimumControlHeight: Double = 56) {
            minutes = Array(Set((0...24).map { Double($0 * 60) } + segments.flatMap { [$0.top / 1.5, $0.endMinute] })).sorted()
            var ys: [Double] = [0]
            for index in minutes.indices.dropFirst() {
                let minute = minutes[index]
                var y = ys[index - 1] + (minute - minutes[index - 1]) * 1.5
                for segment in segments where segment.endMinute == minute {
                    let startIndex = minutes.firstIndex(of: segment.top / 1.5)!
                    let minimum = hasRecordControls && segment.occurrence.schedule.isProtectedTime ? minimumControlHeight : minimumBandHeight
                    y = max(y, ys[startIndex] + minimum + 2)
                }
                ys.append(y)
            }
            positions = ys
        }

        func y(at minute: Double) -> Double {
            guard let upper = minutes.firstIndex(where: { $0 >= minute }) else { return positions.last ?? 0 }
            if upper == 0 || minutes[upper] == minute { return positions[upper] }
            let lower = upper - 1
            return positions[lower] + (positions[upper] - positions[lower]) * (minute - minutes[lower]) / (minutes[upper] - minutes[lower])
        }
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
        var laneEnds: [Date] = []
        let map = VerticalMap(segments, hasRecordControls: hasRecordControls,
            minimumBandHeight: minimumBandHeight, minimumControlHeight: minimumControlHeight)
        func finishGroup() -> [Placement] {
            group.map { Placement(segment: $0.segment, lane: $0.lane, laneCount: laneEnds.count,
                                  groupIDs: group.map { $0.segment.id },
                                  height: map.y(at: $0.segment.endMinute) - map.y(at: $0.segment.top / 1.5) - 2,
                                  top: map.y(at: $0.segment.top / 1.5)) }
        }
        for segment in sorted {
            if let end = laneEnds.max(), segment.visibleStart >= end {
                result += finishGroup()
                group = []
                laneEnds = []
            }
            let lane = laneEnds.firstIndex(where: { $0 <= segment.visibleStart }) ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(.distantPast) }
            laneEnds[lane] = segment.visibleEnd
            group.append((segment, lane))
        }
        return result + finishGroup()
    }

    /// Keep the 44pt hit target clear of hour labels, with its 24pt mark below an exact hour.
    static func axisMarkerTops(_ placements: [Placement], hourPositions: [Double]) -> [String: Double] {
        var result: [String: Double] = [:]
        var previous = -44.0
        for placement in placements where placement.groupIDs.count > 1 && placement.id == placement.groupIDs.first {
            let candidates = zip(hourPositions, hourPositions.dropFirst()).compactMap { start, end -> Double? in
                let lower = max(start + 10, previous + 44)
                guard lower <= end - 54 else { return nil }
                return max(lower, min(end - 54, placement.top - 22))
            }
            let y = candidates.min(by: { abs($0 + 22 - placement.top) < abs($1 + 22 - placement.top) })
                ?? max((hourPositions.last ?? placement.top) + 10, previous + 44)
            result[placement.id] = y
            previous = y
        }
        return result
    }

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
