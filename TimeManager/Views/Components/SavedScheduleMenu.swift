import SwiftUI

/// カレンダーの日から「いつもの日」を使う入口
struct SavedScheduleMenu: View {
    let date: Date
    let save: () -> Void
    let apply: () -> Void

    var body: some View {
        Menu {
            Button(action: apply) { Label("いつもの日を、この日に入れる", systemImage: "tray.and.arrow.down") }
                .disabled(Calendar.current.compare(date, to: Date(), toGranularity: .day) == .orderedAscending)
            Button(action: save) { Label("この日を、いつもの日にする", systemImage: "bookmark") }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "text.alignleft").font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
                Text("いつもの日").font(.appFont(.subheadline, weight: .semibold))
            }
            .foregroundStyle(Color.appLeafText)
            .padding(.horizontal, 6)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
    }
}
