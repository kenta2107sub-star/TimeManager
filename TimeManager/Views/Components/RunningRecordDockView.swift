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
    var colorHex: (ScheduleOccurrence) -> String = { _ in "#CED4DA" }
    /// その回のアプリ休み。なければ何も出さない（FR-31）
    var lock: (ScheduleOccurrence) -> PromiseLockService.Notice? = { _ in nil }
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
                    card(item, index: index, isMeasuring: true)
                        .disabled(true).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .hidden()
            .overlay {
                TabView(selection: Binding(get: { occurrence.id }, set: onSelect)) {
                    ForEach(Array(occurrences.enumerated()), id: \.element.id) { index, item in
                        card(item, index: index)
                            // 高さは一番高いカードに合わせてある。低いカードも上にそろえる
                            .frame(maxHeight: .infinity, alignment: .top)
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

    /// - Parameter isMeasuring: 高さを測るための、見えない写し。アプリのアイコンは描かず、場所だけ取る
    private func card(_ occurrence: ScheduleOccurrence, index: Int, isMeasuring: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: colorHex(occurrence))).frame(width: 12, height: 12)
                    .overlay { Circle().stroke(Color.appOutline) }
                    .accessibilityHidden(true)
                Text(occurrence.schedule.title).font(.appFont(.body)).foregroundStyle(Color.appInk)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                Spacer(minLength: 0)
                if occurrences.count > 1 { otherButton(index) }
                moreMenu(occurrence)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    time(occurrence)
                    stopButton(occurrence)
                }
            } else {
                // 狭い画面では数字を1段小さくし、それでも入らなければボタンを下に置く
                ViewThatFits(in: .horizontal) {
                    timeRow(occurrence, font: .title)
                    timeRow(occurrence, font: .title2)
                    VStack(alignment: .leading, spacing: 8) {
                        time(occurrence)
                        stopButton(occurrence)
                    }
                }
            }
            if let notice = lock(occurrence) { lockRow(notice, isMeasuring: isMeasuring).padding(.top, 10) }
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.top, 4).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appRaised, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(Color.appOutline) }
        .padding(1)
        .contentShape(Rectangle())
        // 画面の下に置くので、最大の文字でも予定の一覧が見える大きさで止める
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// いつからいつまで、どのアプリがロックされるか。入りきらなければ、文とアイコンを2行に分ける
    @ViewBuilder
    private func lockRow(_ notice: PromiseLockService.Notice, isMeasuring: Bool) -> some View {
        let apps = lockedApps(notice, isMeasuring: isMeasuring)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) { lockText(notice); apps }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { lockText(notice).fixedSize(); apps; Spacer(minLength: 0) }
                VStack(alignment: .leading, spacing: 6) { lockText(notice); apps }
            }
        }
    }

    private func lockText(_ notice: PromiseLockService.Notice) -> some View {
        HStack(spacing: 6) {
            Image(systemName: notice.isStopped ? "exclamationmark.circle.fill" : AppSymbol.rest).accessibilityHidden(true)
            Text(notice.text).monospacedDigit()
        }
        .font(.appFont(.subheadline, weight: .regular))
        .foregroundStyle(notice.isStopped ? Color.appDuskText : Color.appInkMuted)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func lockedApps(_ notice: PromiseLockService.Notice, isMeasuring: Bool) -> some View {
        let count = notice.selection.targetCount
        if count > 0 {
            HStack(spacing: 8) {
                if isMeasuring {
                    ForEach(0..<min(count, Self.shownApps), id: \.self) { _ in Color.clear.frame(width: 34, height: 34) }
                } else {
                    SelectedAppsIconRow(selection: notice.selection, limit: Self.shownApps)
                }
                if count > Self.shownApps {
                    Text("ほか\(count - Self.shownApps)個").font(.appFont(.footnote, weight: .regular))
                        .foregroundStyle(Color.appInkMuted).fixedSize()
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("ロックするアプリ、\(count)個")
        }
    }

    private static let shownApps = 4

    private func timeRow(_ occurrence: ScheduleOccurrence, font: Font.TextStyle) -> some View {
        HStack(spacing: 12) {
            time(occurrence, font: font)
            Spacer(minLength: 0)
            stopButton(occurrence)
        }
    }

    /// いちばん大きく出すのは、いつ止めればよいか。経過時間は出さない（2026-12-30に本人が選択）
    private func time(_ occurrence: ScheduleOccurrence, font: Font.TextStyle = .title) -> some View {
        let remaining = RemainingTime(end: occurrence.interval.end, now: now)
        return VStack(alignment: .leading, spacing: 2) {
            Text(remaining.text)
                .font(.appFont(font, weight: .bold)).monospacedDigit()
                .foregroundStyle(remaining.isOver ? Color.appDuskText : Color.appInk)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
            Text(endText(occurrence))
                .font(.appFont(.subheadline, weight: .regular)).monospacedDigit()
                .foregroundStyle(Color.appInkMuted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(occurrence.schedule.title)、\(remaining.text)、\(endText(occurrence))")
    }

    /// 前の日に始まった回は「昨日から」、翌日に終わる回は「翌」を添える
    private func endText(_ occurrence: ScheduleOccurrence) -> String {
        let calendar = Calendar.current
        let startDay = calendar.startOfDay(for: occurrence.date), today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: startDay, to: today).day ?? 0
        let origin = days == 0 ? "" : days == 1 ? "昨日から " : occurrence.date.formatted(.dateTime.month().day().locale(Locale(identifier: "ja_JP"))) + "から "
        let endsLater = calendar.startOfDay(for: occurrence.interval.end) > today
        return origin + (endsLater ? "翌" : "") + occurrence.schedule.endTime + "まで"
    }

    private func otherButton(_ index: Int) -> some View {
        Button { onSelect(occurrences[(index + 1) % occurrences.count].id) } label: {
            Text("ほか\(occurrences.count - 1)件").font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appLeafText)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("次の計測を表示、\(index + 1)/\(occurrences.count)")
    }

    /// 取り消すと開始の時刻が消えるので、ストップから離して置く
    private func moreMenu(_ occurrence: ScheduleOccurrence) -> some View {
        Menu {
            Button(role: .destructive) { cancelTarget = occurrence } label: { Text("計測を取り消す") }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(Color.appInkMuted)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(!allowsRecording)
        .accessibilityLabel("\(occurrence.schedule.title)、その他の操作")
    }

    private func stopButton(_ occurrence: ScheduleOccurrence) -> some View {
        Button {
            Haptics.impact(.medium)
            onStop(occurrence)
        } label: {
            Text("ストップ").font(.appFont(.body, weight: .bold)).lineLimit(1).padding(.horizontal, 20)
                .frame(minWidth: 112, minHeight: 52)
                .foregroundStyle(Color.appButtonText).background(Color.appButton, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(!allowsRecording)
        .accessibilityLabel("\(occurrence.schedule.title)、ストップ")
    }

    private func isRunning(_ occurrence: ScheduleOccurrence) -> Bool {
        occurrences.contains { $0.id == occurrence.id }
    }

    private func cancelMessage(_ occurrence: ScheduleOccurrence) -> String {
        guard let start = records.first(where: { $0.id == occurrence.id })?.actualStartAt else {
            return "「\(occurrence.schedule.title)」の開始の記録は消え、始める前に戻ります。"
        }
        return "「\(occurrence.schedule.title)」の\(start.formatted(date: .omitted, time: .shortened))の開始の記録は消え、始める前に戻ります。"
    }

    private func move(from index: Int, by offset: Int) {
        let next = max(0, min(occurrences.count - 1, index + offset))
        if next != index { onSelect(occurrences[next].id) }
    }
}
