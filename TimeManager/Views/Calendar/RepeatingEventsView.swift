import SwiftUI

/// プライベートのくり返しを、まとめて見て直す画面。入口は設定に1つだけ置く（基本設計14-5）
struct RepeatingEventsView: View {
    @ObservedObject var service: FirestoreService
    @State private var editor: PrivateEventEditor?

    var body: some View {
        let events = service.privateSeriesForEditing()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("プライベートのくり返しを、ここでまとめて直せます。1回だけ直すときは、カレンダーでその日を開いてください。")
                    .font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
                if service.loadError {
                    OperationResultBanner(message: "読み込みに失敗しました", isError: true, retry: { service.retryListening() }, retryTitle: "再読み込み")
                } else if events.isEmpty {
                    Text("まだありません").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted).frame(maxWidth: .infinity, minHeight: 66)
                }
                ForEach(events) { event in
                    Button { editor = PrivateEventEditor(occurrence: event, date: Date()) } label: { row(event) }.buttonStyle(.plain)
                }
                DashedAddButton(title: "くり返しの予定を足す") { editor = PrivateEventEditor(date: Date()) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("くり返しの予定")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) {
            PrivateEventFormSheet(event: $0.event, occurrence: $0.occurrence, initialDate: $0.date, startsRepeating: true, service: service)
        }
    }

    private func row(_ event: PrivateEventOccurrence) -> some View {
        let summary = (try? PrivateEventDay(localDate: Date())).flatMap(event.source.seriesSummary)
        return HStack(spacing: 12) {
            Circle().fill(Color(hex: event.event.effectiveColorHex)).overlay { Circle().strokeBorder(Color.appOutline, lineWidth: 1) }
                .frame(width: 12, height: 12).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary?.title ?? event.content.title).font(.appFont(.body)).foregroundStyle(Color.appInk).multilineTextAlignment(.leading)
                if let summary {
                    Text(summary.rule + (summary.isOver ? "（終わりました）" : "")).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    if summary.isChangedMidway {
                        Text("途中から変えた予定です。直す画面には最初の内容が出て、直すと全部の回が変わります。今後だけ変えるときは、カレンダーから開いてください")
                            .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appDuskText).multilineTextAlignment(.leading)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .settingCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
