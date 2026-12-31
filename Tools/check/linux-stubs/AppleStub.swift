// Linuxの検査だけで使う、iOSの部品の代役。通知は、登録する内容だけを確かめる。
import Foundation

struct Logger {
    enum Privacy { case `public`, `private` }
    init(subsystem: String, category: String) {}
    func error(_ m: LogText) {}
    func info(_ m: LogText) {}
    func debug(_ m: LogText) {}
    struct LogText: ExpressibleByStringInterpolation {
        init(stringLiteral v: String) {}
        init(stringInterpolation: Parts) {}
        struct Parts: StringInterpolationProtocol {
            init(literalCapacity: Int, interpolationCount: Int) {}
            mutating func appendLiteral(_ s: String) {}
            mutating func appendInterpolation<T>(_ v: T, privacy: Privacy = .private) {}
        }
    }
}

struct UIBackgroundTaskIdentifier { var rawValue: Int; static let invalid = UIBackgroundTaskIdentifier(rawValue: 0) }
@MainActor final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, inactive, background }
    var applicationState: State { .background }
    func beginBackgroundTask(withName: String?, expirationHandler: (@MainActor @Sendable () -> Void)?) -> UIBackgroundTaskIdentifier { .init(rawValue: 1) }
    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) {}
}
final class WidgetCenter { static let shared = WidgetCenter(); func reloadTimelines(ofKind: String) {}; func reloadAllTimelines() {} }

let UNNotificationDefaultActionIdentifier = "default"
enum UNAuthorizationStatus { case notDetermined, denied, authorized, provisional, ephemeral }
enum UNNotificationInterruptionLevel { case passive, active, timeSensitive, critical }
struct UNAuthorizationOptions: OptionSet { let rawValue: Int; static let alert = Self(rawValue: 1), sound = Self(rawValue: 2), badge = Self(rawValue: 4) }
struct UNNotificationPresentationOptions: OptionSet { let rawValue: Int; static let banner = Self(rawValue: 1), sound = Self(rawValue: 2), badge = Self(rawValue: 4) }
struct UNNotificationActionOptions: OptionSet { let rawValue: Int; static let foreground = Self(rawValue: 4) }
final class UNNotificationSound { static let `default` = UNNotificationSound() }
class UNNotificationTrigger {}
final class UNCalendarNotificationTrigger: UNNotificationTrigger {
    let dateComponents: DateComponents
    init(dateMatching: DateComponents, repeats: Bool) { dateComponents = dateMatching }
}
class UNNotificationContent {
    var title = "", body = "", categoryIdentifier = "", userInfo: [AnyHashable: Any] = [:]
    var sound: UNNotificationSound?
    var interruptionLevel = UNNotificationInterruptionLevel.active
    func mutableCopy() -> Any { let c = UNMutableNotificationContent(); c.title = title; c.body = body; c.categoryIdentifier = categoryIdentifier; c.userInfo = userInfo; return c }
}
final class UNMutableNotificationContent: UNNotificationContent {}
final class UNNotificationRequest {
    let identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?
    init(identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?) { self.identifier = identifier; self.content = content; self.trigger = trigger }
}
final class UNNotification { let request: UNNotificationRequest; init(_ r: UNNotificationRequest) { request = r } }
final class UNNotificationResponse { let notification: UNNotification, actionIdentifier: String; init(_ n: UNNotification, _ a: String) { notification = n; actionIdentifier = a } }
final class UNNotificationAction { let identifier: String; init(identifier: String, title: String, options: UNNotificationActionOptions = []) { self.identifier = identifier } }
final class UNNotificationCategory: Hashable {
    let identifier: String
    init(identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String]) { self.identifier = identifier }
    static func == (l: UNNotificationCategory, r: UNNotificationCategory) -> Bool { l.identifier == r.identifier }
    func hash(into h: inout Hasher) { h.combine(identifier) }
}
struct UNNotificationSettings { var authorizationStatus = UNAuthorizationStatus.denied }
protocol UNUserNotificationCenterDelegate: AnyObject {}
final class UNUserNotificationCenter {
    private static let instance = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { instance }
    weak var delegate: UNUserNotificationCenterDelegate?
    private var pending: [UNNotificationRequest] = []
    func setNotificationCategories(_ c: Set<UNNotificationCategory>) {}
    func notificationSettings() async -> UNNotificationSettings { .init() }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { false }
    func pendingNotificationRequests() async -> [UNNotificationRequest] { pending }
    func deliveredNotifications() async -> [UNNotification] { [] }
    func add(_ r: UNNotificationRequest) async throws { pending.removeAll { $0.identifier == r.identifier }; pending.append(r) }
    func removePendingNotificationRequests(withIdentifiers ids: [String]) { pending.removeAll { ids.contains($0.identifier) } }
    func removeDeliveredNotifications(withIdentifiers: [String]) {}
    func removeAllPendingNotificationRequests() { pending = [] }
    func removeAllDeliveredNotifications() {}
}

/// 選んだアプリの代役。本物は中身の見えない印を持つ
struct FamilyActivitySelection: Codable, Equatable {
    var applicationTokens: Set<String> = [], categoryTokens: Set<String> = [], webDomainTokens: Set<String> = []
    var hasTargets: Bool { !(applicationTokens.isEmpty && categoryTokens.isEmpty && webDomainTokens.isEmpty) }
}
struct DevicePromiseLockSystem: PromiseLockSystem {
    var monitored: [String] { [] }
    var reservedPlaces: Int { 0 }
    func start(_ group: PromiseLockGroup) throws {}
    func stop(_ names: [String]) {}
    func shield(_ selection: FamilyActivitySelection, named name: String) {}
    func unshield(_ name: String) {}
}

// 画面と端末の機能に触れる部品
final class LiveActivityService {
    static let shared = LiveActivityService()
    func dismissActivities(except: String?) {}
    func syncAfterRecordChange(for: Schedule, ownerID: String, startDate: Date) async {}
    func reconcile(occurrences: [ScheduleOccurrence]) async {}
}
enum LiveActivityRecordUpdater {
    static func applyStart(ownerID: String, scheduleId: String, dateKey: String, at: Date) async {}
    static func applyStop(ownerID: String, scheduleId: String, dateKey: String, at: Date) async {}
}
final class FirebaseAuthService { static let shared = FirebaseAuthService(); var currentUserId: String? { nil } }
extension ForegroundRefresh { static let shared = ForegroundRefresh(actions: .init(ownerID: { nil }, readiness: { .waiting }, dayMayHaveChanged: {},
    reconcileWidgetRecords: {}, dataRefreshed: {}, reconcileLiveActivities: {}, updateNotificationsAndWidget: {}, updateScreenTime: {})) }
