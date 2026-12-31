import SwiftUI

struct PrivateEventCard: View {
    @Environment(\.scheduleInteractionsSuppressed) private var interactionsSuppressed
    @State private var showSeries = false
    let display: PrivateEventDisplay
    let hasSeries: Bool
    let series: () -> [PrivateEventOccurrence]
    let onAdd: () -> Void
    let onEdit: (PrivateEventOccurrence) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("プライベートの予定")
                    .font(.appFont(.headline, weight: .bold))
                    .foregroundStyle(Color.appInk)
                if display.occurrences.isEmpty && display.limited.isEmpty {
                    Text("なし").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
                Spacer()
                Button(action: onAdd) {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("プライベートの予定を追加")
                .disabled(interactionsSuppressed)
            }
            ForEach(display.occurrences) { event in
                Button { onEdit(event) } label: {
                    PrivateEventRow(event: event.event)
                }.buttonStyle(.plain)
                    .disabled(interactionsSuppressed)
            }
            if !display.limited.isEmpty {
                PrivateSeriesLimitNotice(series: display.limited, onEdit: onEdit)
            }
            if hasSeries {
                DisclosureGroup("繰り返しシリーズを管理", isExpanded: $showSeries) {
                    if showSeries {
                        ForEach(series()) { context in
                            Button { onEdit(context) } label: {
                                PrivateEventRow(event: context.event)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .disabled(interactionsSuppressed)
            }
        }
        .padding(16)
        .softCard()
        .tint(Color.appLeafText)
    }
}

struct PrivateSeriesLimitNotice: View {
    @Environment(\.scheduleInteractionsSuppressed) private var interactionsSuppressed
    let series: [PrivateEventOccurrence]
    let onEdit: (PrivateEventOccurrence) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("表示範囲の繰り返し候補が上限を超えたシリーズがあります。期間・周期・終了日を調整できます。")
                .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(series) { context in
                Button { onEdit(context) } label: {
                    Label(context.content.title, systemImage: "pencil")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .tint(Color.appLeafText)
                .accessibilityHint("シリーズ全体を編集または削除")
                .disabled(interactionsSuppressed)
            }
        }
    }
}

struct PrivateEventRow: View {
    let event: PrivateEvent
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(Color(hex: event.effectiveColorHex))
                .overlay { Circle().strokeBorder(Color.appOutline, lineWidth: 1) }
                .frame(width: 12, height: 12).padding(.top, 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title).font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appInk)
                detail(event.shortDateRangeText)
                    .accessibilityLabel(event.dateRangeText)
                if let memo = event.memo, !memo.isEmpty { detail(memo) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
        .font(.appFont(.footnote)).foregroundStyle(Color.appInkMuted)
    }
}
