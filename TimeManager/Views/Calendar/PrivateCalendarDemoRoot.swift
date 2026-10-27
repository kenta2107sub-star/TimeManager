#if DEBUG
import SwiftUI

/// Explicit opt-in only. No Auth, Firebase listener, notifications, or Screen Time root.
struct PrivateCalendarDemoRoot: View {
    @StateObject private var service: FirestoreService
    init() {
        let today = Date().dateKey
        let events = [
            PrivateEvent(id: "demo-shopping", title: "買い物", date: today, memo: "帰りにスーパーへ", createdAt: .distantPast),
            PrivateEvent(id: "demo-hospital", title: "病院", date: today, memo: "保険証を忘れずに", createdAt: Date()),
            PrivateEvent(id: "demo-future", title: "週末のお出かけ", date: Calendar.current.date(byAdding: .day, value: 2, to: Date())!.dateKey)
        ]
        var failNext = ProcessInfo.processInfo.arguments.contains("--private-calendar-save-failure")
        _service = StateObject(wrappedValue: FirestoreService(schedules: [], categories: [], records: [],
            privateEvents: ProcessInfo.processInfo.arguments.contains("--private-calendar-empty") ? [] : events,
            privateEventUserID: "local-demo", privateEventWrite: { _ in
                if failNext { failNext = false; throw URLError(.notConnectedToInternet) }
            }))
    }
    var body: some View {
        TabView {
            NavigationStack {
                HomeView(viewModel: HomeViewModel(firestoreService: service, checkNotificationPermission: false), allowsScheduleEditing: false)
            }.tabItem { Label("ホーム", systemImage: "house") }
            NavigationStack {
                CalendarView(viewModel: CalendarViewModel(firestoreService: service), allowsScheduleEditing: false)
            }.tabItem { Label("カレンダー", systemImage: "calendar") }
        }
    }
}
#endif
