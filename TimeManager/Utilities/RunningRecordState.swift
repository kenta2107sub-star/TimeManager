import Foundation

enum RunningRecordOccurrences {
    static func resolve(records: [Record], schedulesOn: (Date) -> [Schedule]) -> [ScheduleOccurrence] {
        let occurrences: [ScheduleOccurrence] = records.filter { $0.status == .inProgress }.compactMap { record -> ScheduleOccurrence? in
            guard let origin = Date.mockDateFormatter.date(from: record.date),
                  let schedule = schedulesOn(origin).first(where: { $0.id == record.scheduleId }) else { return nil }
            return ScheduleOccurrence(schedule: schedule, startDate: origin)
        }
        return occurrences.sorted { $0.interval.start == $1.interval.start ? $0.id < $1.id : $0.interval.start < $1.interval.start }
    }
}

struct RunningRecordSelection {
    private(set) var id: String?
    private(set) var ids: [String] = []

    mutating func update(_ newIDs: [String]) {
        let previousIndex = id.flatMap { ids.firstIndex(of: $0) } ?? 0
        ids = newIDs
        if let id, newIDs.contains(id) { return }
        id = newIDs.isEmpty ? nil : newIDs[min(previousIndex, newIDs.count - 1)]
    }

    mutating func select(_ newID: String) {
        guard ids.contains(newID) else { return }
        id = newID
    }
}

enum RecordOperationPolicy {
    static func allows(_ operation: RecordStatus, occurrence: ScheduleOccurrence, record: Record?,
                       isDisplayingToday: Bool, isMemoryOnly: Bool) -> Bool {
        guard !isMemoryOnly else { return false }
        // 「約束の時間」は新しい計測の条件。計測中に外しても、止める・取り消すことはできる
        if operation == .inProgress { return occurrence.schedule.isProtectedTime && isDisplayingToday }
        return record?.scheduleId == occurrence.schedule.id
            && record?.date == occurrence.startDateKey && record?.status == .inProgress
    }
}
