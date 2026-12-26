import SwiftUI

/// Rendering and callbacks only: isolated fixtures can own their own Record store.
struct RunningRecordDockView: View {
    let occurrences: [ScheduleOccurrence]
    let records: [Record]
    let now: Date
    let selectedID: String?
    let onSelect: (String) -> Void
    let onStop: (ScheduleOccurrence) -> Void
    let onCancel: (ScheduleOccurrence) -> Void
    var allowsRecording = true
    /// 取り消してよいかを確認している回
    @State private var cancelTarget: ScheduleOccurrence?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let occurrence = occurrences.first(where: { $0.id == selectedID }) ?? occurrences.first,
           let index = occurrences.firstIndex(where: { $0.id == occurrence.id }) {
            // A page TabView has no intrinsic height; measure the same cards without input or accessibility.
            ZStack {
                ForEach(Array(occurrences.enumerated()), id: \.element.id) { index, item in
                    card(item, index: index)
                        .disabled(true).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .hidden()
            .overlay {
                TabView(selection: Binding(get: { occurrence.id }, set: onSelect)) {
                    ForEach(Array(occurrences.enumerated()), id: \.element.id) { index, item in
                        card(item, index: index)
                            .tag(item.id)
                            .allowsHitTesting(item.id == occurrence.id)
                            .accessibilityHidden(item.id != occurrence.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .transaction { if reduceMotion { $0.disablesAnimations = true } }
            }
            .alert("計測を取り消しますか？", isPresented: Binding(get: { cancelTarget != nil }, set: { if !$0 { cancelTarget = nil } }),
                   presenting: cancelTarget) { target in
                Button("計測を取り消す", role: .destructive) {
                    if isRunning(target) { onCancel(target) }
                }
                Button("計測を続ける", role: .cancel) {}
            } message: { target in
                Text(cancelMessage(target))
            }
            .onChange(of: occurrences.map(\.id)) { ids in
                // 確認している間に、別の端末などで終わったら閉じる
                if let target = cancelTarget, !ids.contains(target.id) { cancelTarget = nil }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("計測中の予定 \(index + 1)/\(occurrences.count)")
            .accessibilityAdjustableAction { direction in
                if direction == .increment { move(from: index, by: 1) }
                if direction == .decrement { move(from: index, by: -1) }
            }
            .background {
                // iOS has no onMoveCommand; shortcuts avoid taking focus from form inputs.
                HStack {
                    Button("前の計測") { move(from: index, by: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                    Button("次の計測") { move(from: index, by: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                }
                .hidden().frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }

    private func card(_ occurrence: ScheduleOccurrence, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(occurrence.schedule.title).font(.caption.bold()).fixedSize(horizontal: false, vertical: true)
                    metadata(occurrence, index: index)
                }
            } else {
                HStack(spacing: 8) {
                    Text(occurrence.schedule.title).font(.caption.bold()).lineLimit(1)
                    Spacer(minLength: 0)
                    metadata(occurrence, index: index)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    elapsed(occurrence)
                    remaining(occurrence)
                    Spacer(minLength: 0)
                    actions(occurrence)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        elapsed(occurrence)
                        remaining(occurrence)
                    }
                    actions(occurrence)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(Color.appPaper, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color.appInkFaint) }
        .contentShape(Rectangle())
    }

    private func metadata(_ occurrence: ScheduleOccurrence, index: Int) -> some View {
        HStack(spacing: 8) {
            Text(occurrence.date.formatted(.dateTime.month().day().locale(Locale(identifier: "ja_JP"))))
                .accessibilityLabel("元開始日 \(occurrence.startDateKey)")
            Text("〜\(occurrence.schedule.endTime)").monospacedDigit()
            Text("\(index + 1)/\(occurrences.count)").monospacedDigit()
        }
        .font(.caption2).fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(occurrence.schedule.title)、元開始日\(occurrence.startDateKey)、\(occurrence.schedule.endTime)まで、\(index + 1)/\(occurrences.count)")
    }

    private func elapsed(_ occurrence: ScheduleOccurrence) -> some View {
        let start = records.first { $0.id == occurrence.id }?.actualStartAt ?? now
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        let value = String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        return Text(value).font(.body.bold().monospacedDigit()).fixedSize()
            .accessibilityLabel("\(occurrence.schedule.title)、経過\(value)")
    }

    @ViewBuilder
    private func remaining(_ occurrence: ScheduleOccurrence) -> some View {
        let remaining = RemainingTime(end: occurrence.interval.end, now: now)
        if let text = remaining.text {
            Text(text).font(.footnote.bold().monospacedDigit()).fixedSize()
                .foregroundStyle(remaining.isOver ? Color.appDuskText : Color.appLeafText)
        }
    }

    private func isRunning(_ occurrence: ScheduleOccurrence) -> Bool {
        occurrences.contains { $0.id == occurrence.id }
    }

    private func cancelMessage(_ occurrence: ScheduleOccurrence) -> String {
        guard let start = records.first(where: { $0.id == occurrence.id })?.actualStartAt else {
            return "「\(occurrence.schedule.title)」の開始の記録は消え、未実施に戻ります。"
        }
        return "「\(occurrence.schedule.title)」の\(start.formatted(date: .omitted, time: .shortened))の開始の記録は消え、未実施に戻ります。"
    }

    private func actions(_ occurrence: ScheduleOccurrence) -> some View {
        HStack(spacing: 8) {
            Button { onStop(occurrence) } label: {
                Text("ストップ").font(.caption.bold()).padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
                    .foregroundStyle(.white).background(Color.appLeafDeep, in: Capsule())
            }
            .accessibilityLabel("\(occurrence.schedule.title)、元開始日\(occurrence.startDateKey)、ストップ")
            Button { cancelTarget = occurrence } label: {
                Text("取り消す").font(.caption).padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("\(occurrence.schedule.title)、元開始日\(occurrence.startDateKey)、計測を取り消す")
        }
        .buttonStyle(.plain).disabled(!allowsRecording)
    }

    private func move(from index: Int, by offset: Int) {
        let next = max(0, min(occurrences.count - 1, index + offset))
        if next != index { onSelect(occurrences[next].id) }
    }
}
