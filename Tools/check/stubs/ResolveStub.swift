import Foundation
@MainActor final class FirestoreService {
    nonisolated static func resolving(_ exception: ScheduleException?, for schedule: Schedule) -> Schedule? {
        guard let exception else { return schedule }
        guard exception.overrideFields["isDeleted"] != "true" else { return nil }
        var result = schedule
        if let v = exception.overrideFields["title"] { result.title = v }
        if let v = exception.overrideFields["startTime"] { result.startTime = v }
        if let v = exception.overrideFields["endTime"] { result.endTime = v }
        return result
    }
}
