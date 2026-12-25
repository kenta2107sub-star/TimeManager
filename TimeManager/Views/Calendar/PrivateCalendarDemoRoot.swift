#if DEBUG
import SwiftUI

/// Explicit opt-in only. No Auth, Firebase listener, notifications, or Screen Time root.
struct PrivateCalendarDemoRoot: View {
    @StateObject private var service: FirestoreService
    private let showsSavedSchedules: Bool

    init(showsSavedSchedules: Bool = false) {
        self.showsSavedSchedules = showsSavedSchedules
        let today = Date().dateKey
        let events = [
            PrivateEvent(id: "demo-shopping", title: "買い物", date: today, memo: "帰りにスーパーへ", createdAt: .distantPast),
            PrivateEvent(id: "demo-hospital", title: "病院", date: today, memo: "保険証を忘れずに", createdAt: Date()),
            PrivateEvent(id: "demo-future", title: "週末のお出かけ", date: Calendar.current.date(byAdding: .day, value: 2, to: Date())!.dateKey)
        ]
        let categories = showsSavedSchedules ? MockData.categories : []
        let schedules = showsSavedSchedules ? Self.exampleSchedules(on: today) : []
        var failNext = ProcessInfo.processInfo.arguments.contains("--private-calendar-save-failure")
        _service = StateObject(wrappedValue: FirestoreService(schedules: schedules, categories: categories, records: [],
            privateEvents: ProcessInfo.processInfo.arguments.contains("--private-calendar-empty") ? [] : events,
            privateEventUserID: "local-demo", privateEventWrite: { _ in
                if failNext { failNext = false; throw URLError(.notConnectedToInternet) }
            }, savedScheduleUserID: showsSavedSchedules ? "local-demo" : nil))
    }
    var body: some View {
        TabView {
            NavigationStack {
                HomeView(viewModel: HomeViewModel(firestoreService: service, checkNotificationPermission: false), allowsScheduleEditing: showsSavedSchedules)
            }.tabItem { Label("ホーム", systemImage: "house") }
            NavigationStack {
                CalendarView(viewModel: CalendarViewModel(firestoreService: service), allowsScheduleEditing: showsSavedSchedules)
            }.tabItem { Label("カレンダー", systemImage: "calendar") }
            if showsSavedSchedules {
                NavigationStack { SettingsView(service: service) }
                    .tabItem { Label("設定", systemImage: "gearshape") }
            }
        }
    }

    private static func exampleSchedules(on day: String) -> [Schedule] {
        [
            Schedule(id: "demo-study", title: "英語", startTime: "08:00", endTime: "08:30", repeatType: .once,
                     repeatDays: [], date: day, categoryId: "cat_study", isProtectedTime: true,
                     preNotifyMinutesList: [15], followUpMinutesList: [5]),
            Schedule(id: "demo-reading", title: "読書", startTime: "18:00", endTime: "18:30", repeatType: .once,
                     repeatDays: [], date: day, categoryId: "cat_other", isProtectedTime: false,
                     preNotifyMinutesList: [], followUpMinutesList: [])
        ]
    }
}
#endif
