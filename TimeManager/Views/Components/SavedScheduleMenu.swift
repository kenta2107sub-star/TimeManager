import SwiftUI

struct SavedScheduleMenu: View {
    let date: Date
    let save: () -> Void
    let apply: () -> Void

    var body: some View {
        Menu {
            Button(action: save) { Label("この日の予定を保存", systemImage: "bookmark") }
            Button(action: apply) { Label("この日に適用", systemImage: "calendar") }
                .disabled(Calendar.current.compare(date, to: Date(), toGranularity: .day) == .orderedAscending)
        } label: {
            HStack(spacing: 4) {
                Text("保存・適用").font(.appFont(.subheadline, weight: .semibold))
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .foregroundStyle(Color.appLeafText)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.appLeaf.opacity(0.15), in: Capsule())
            .frame(minHeight: 44)
        }
        .accessibilityLabel("保存・適用")
    }
}
