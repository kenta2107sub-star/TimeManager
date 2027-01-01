import SwiftUI

/// その日のプライベートの予定を、1件ずつ1行のカードで出す。なければ何も出さない（基本設計14-2）
struct PrivateEventRows: View {
    @Environment(\.scheduleInteractionsSuppressed) private var interactionsSuppressed
    let display: PrivateEventDisplay
    let onEdit: (PrivateEventOccurrence) -> Void

    var body: some View {
        ForEach(display.occurrences) { event in
            Button { onEdit(event) } label: {
                HStack(spacing: 8) {
                    PrivateEventRow(event: event.event)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
                }
                .padding(.horizontal, 16).padding(.vertical, 4)
                .softCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(interactionsSuppressed)
        }
        if !display.limited.isEmpty {
            PrivateSeriesLimitNotice(series: display.limited, onEdit: onEdit).padding(16).softCard()
        }
    }
}

/// 「＋」1つで、時間の予定かプライベートの予定を選んで足す
struct AddPlanMenu: View {
    let onSchedule: () -> Void
    let onPrivate: () -> Void

    var body: some View {
        Menu {
            Button(action: onSchedule) { Label("時間の予定・約束", systemImage: "clock") }
            Button(action: onPrivate) { Label("プライベートの予定", systemImage: "calendar") }
        } label: {
            Image(systemName: "plus").font(.system(size: 20, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .tint(Color.appLeafText)
        .accessibilityLabel("予定を足す")
    }
}

struct PrivateSeriesLimitNotice: View {
    @Environment(\.scheduleInteractionsSuppressed) private var interactionsSuppressed
    let series: [PrivateEventOccurrence]
    let onEdit: (PrivateEventOccurrence) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("くり返しが多すぎて、全部は出せない予定があります。期間・くり返し・終わりの日を直せます。")
                .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(series) { context in
                Button { onEdit(context) } label: {
                    Label(context.content.title, systemImage: "pencil")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .tint(Color.appLeafText)
                .accessibilityHint("すべての回を編集または削除")
                .disabled(interactionsSuppressed)
            }
        }
    }
}

struct PrivateEventRow: View {
    let event: PrivateEvent
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle().fill(Color(hex: event.effectiveColorHex))
                .overlay { Circle().strokeBorder(Color.appOutline, lineWidth: 1) }
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                // 1行に入らなければ、日付を下の行に送る
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { title.lineLimit(1); date }
                    VStack(alignment: .leading, spacing: 4) { title; date }
                }
                if let memo = event.memo, !memo.isEmpty { detail(memo) }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(event.title).font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appInk)
    }

    private var date: some View {
        detail(event.shortDateRangeText).accessibilityLabel(event.dateRangeText)
    }

    private func detail(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
        .font(.appFont(.footnote)).foregroundStyle(Color.appInkMuted)
    }
}
