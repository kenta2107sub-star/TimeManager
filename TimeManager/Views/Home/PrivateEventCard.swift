import SwiftUI

struct PrivateEventCard: View {
    let today: [PrivateEvent]
    let onAdd: () -> Void
    let onEdit: (PrivateEvent) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("プライベートの予定", systemImage: "calendar")
                    .font(.appFont(.headline, weight: .bold))
                    .foregroundStyle(Color.privateEventText)
                Spacer()
                Button(action: onAdd) {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("プライベートの予定を追加")
            }
            if today.isEmpty {
                Text("本日の予定はありません").foregroundStyle(Color.appInkMuted)
            } else {
                ForEach(today) { event in
                    Button { onEdit(event) } label: {
                        PrivateEventRow(event: event)
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .softCard()
        .tint(Color.privateEventText)
    }
}

struct PrivateEventRow: View {
    let event: PrivateEvent
    var showDate = false
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "calendar")
                .foregroundStyle(Color(hex: event.effectiveColorHex))
                .padding(8)
                .background(Color.privateEventBackground, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                if showDate || event.endDate != nil { Text(event.dateRangeText).font(.caption).foregroundStyle(Color.appInkMuted) }
                Text(event.title).font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appInk)
                if let memo = event.memo, !memo.isEmpty {
                    Text(memo).font(.appFont(.footnote)).foregroundStyle(Color.appInkMuted)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.appInkMuted)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
