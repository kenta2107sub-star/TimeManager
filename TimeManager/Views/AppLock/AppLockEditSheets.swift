import FamilyControls
import SwiftUI

// アプリ休みの追加と編集で、下から出す画面（基本設計12-1「アプリ休み」）

/// 足す休みの種類
enum LockKind {
    case usageLimit, timeBand, promise
}

/// 「制限を追加」。3つの絵から選ぶ
struct LockKindSheet: View {
    @ObservedObject var viewModel: AppLockViewModel
    let onSelect: (LockKind) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    choice("hourglass", "1日の上限", detail: "1日に使える長さを決めます", isEnabled: viewModel.canAddFrame, kind: .usageLimit)
                    choice("moon", "時間帯", detail: "決めた時刻の間、使えなくします", isEnabled: viewModel.canAddScheduledLockFrame, kind: .timeBand)
                    choice("circle.circle", "約束と連動", detail: "約束の開始から、使えなくします", isEnabled: true, kind: .promise)
                }
                .padding(16)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("制限を追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
                }
            }
        }
        .tint(Color.appLeafText)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func choice(_ symbol: String, _ title: String, detail: String, isEnabled: Bool, kind: LockKind) -> some View {
        Button {
            Haptics.impact(.light)
            onSelect(kind)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(Color.appLeafText).frame(width: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.appFont(.body)).foregroundStyle(Color.appInk)
                    Text(isEnabled ? detail : "10件まで作れます。足すには、ほかを削除してください")
                        .font(.appFont(.footnote, weight: .regular)).foregroundStyle(isEnabled ? Color.appInkMuted : .appDuskText)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 60)
            .settingCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityElement(children: .combine)
    }
}

/// 編集の画面の枠。左上でやめ、下のボタンで保存する
private struct LockEditSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14, content: content).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onCancel) { Image(systemName: "xmark") }.foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
                }
            }
            .safeAreaInset(edge: .bottom) { SaveBar(isDisabled: !canSave, action: onSave) }
        }
        .tint(Color.appLeafText)
    }
}

/// 押すとiPhoneの選択画面が開く
private struct ChooseAppsButton: View {
    let selection: FamilyActivitySelection
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 10) {
                    LockTargets(selection: selection)
                    Spacer(minLength: 0)
                    Text("アプリを選ぶ").font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            // 4つ以上のときは、横に送って全部を見られるようにする
            if selection.targetCount > 3 { SelectedAppsIconRow(selection: selection) }
        }
        .settingCard()
    }
}

private struct LockNote: View {
    let text: String

    var body: some View {
        Text(text).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 1日の上限

struct UsageLimitEditSheet: View {
    @ObservedObject var viewModel: AppLockViewModel
    @State private var isConfirmingSave = false
    @State private var isConfirmingDeletion = false

    var body: some View {
        if let frame = viewModel.editingFrame {
            let isExisting = isExisting(frame)
            LockEditSheet(title: "1日の上限", canSave: viewModel.canConfirmEditingFrame, onCancel: viewModel.closeEditSheet) {
                // 今ある枠は明日から変わるので、保存の前に確かめる。新しい枠はすぐ効く
                if isExisting { isConfirmingSave = true } else { viewModel.confirmEditingFrame() }
            } content: {
                fields(frame)
                LockNote(text: isExisting ? "変更は、明日アプリを最初に開いたときから効きます" : "保存すると、今日から効きます。今日のうちは外せません")
                if isExisting {
                    Button("削除", role: .destructive) { isConfirmingDeletion = true }.buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
                }
            }
            .familyActivityPicker(isPresented: $viewModel.isPickerPresented, selection: Binding(
                get: { viewModel.editingFrame?.restrictedSelection ?? FamilyActivitySelection() }, set: { viewModel.onPickerSelectionChanged($0) }))
            .alert("変更しますか？", isPresented: $isConfirmingSave) {
                Button("やめる", role: .cancel) {}
                Button("保存する") { viewModel.confirmEditingFrame() }
            } message: {
                Text("明日、アプリを最初に開いたときから変わります。")
            }
            .confirmationDialog("削除しますか？", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                Button("削除", role: .destructive) { viewModel.deleteEditingFrame() }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("明日、アプリを最初に開いたときに消えます。それまではロックが続きます。")
            }
        } else {
            // 閉じる動きの間、白い画面を見せない
            Color.appPaper.ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func fields(_ frame: AppLockFrame) -> some View {
        ChooseAppsButton(selection: frame.restrictedSelection) { viewModel.isPickerPresented = true }
        // ERR-17：ほかの枠と重なっている
        if viewModel.hasDuplicateSelectionError { FormErrorText(message: "このアプリは既に別の枠で使用されています。別のアプリを選択してください") }

        OptionHeading(systemName: "hourglass", title: "1日に使える長さ")
        minutes("1日に使える長さ", frame.baseBudgetMinutes, in: 0...480, change: viewModel.changeEditingBudget)
        if frame.baseBudgetMinutes == 0 { LockNote(text: "0分にすると、対象の曜日は1日中使えません") }

        OptionHeading(systemName: "calendar", title: "曜日")
        WeekdaySelector(selectedDays: Binding(get: { viewModel.editingFrame?.activeWeekdays ?? [] }, set: { viewModel.changeEditingWeekdays($0) })).settingCard()
        // ERR-19
        if frame.activeWeekdays.isEmpty { FormErrorText(message: "対象曜日が選択されていません。1日以上選択してください") }

        Toggle(isOn: Binding(get: { viewModel.editingFrame?.mode == .timeLimitWithDelay },
                             set: { viewModel.changeEditingMode($0 ? .timeLimitWithDelay : .timeLimitOnly) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("遅れた分を減らす").font(.appFont(.body)).foregroundStyle(Color.appInk)
                LockNote(text: "きのうの約束の遅れと、できなかった分を、使える長さから引きます")
            }
        }
        .tint(Color.appLeaf)
        .settingCard()
        if frame.mode == .timeLimitWithDelay {
            OptionHeading(systemName: "minus.circle", title: "できなかったら引く分")
            minutes("できなかったら引く分", frame.missedPenaltyMinutes ?? 60, in: 5...300, change: viewModel.changeEditingPenalty)
        }
    }

    /// 15分ずつ動かす。真ん中を押すと、5分ずつ選べる
    private func minutes(_ label: String, _ value: Int, in range: ClosedRange<Int>, change: @escaping (Int) -> Void) -> some View {
        StepperCard(label: label, step: "15分", value: ClockText.length(value), canDecrease: value > range.lowerBound, canIncrease: value < range.upperBound) {
            change(min(max(range.lowerBound, value + $0 * 15), range.upperBound))
        } center: {
            Menu {
                Picker(label, selection: Binding(get: { value }, set: change)) {
                    ForEach(Array(stride(from: range.lowerBound, through: range.upperBound, by: 5)), id: \.self) { Text(ClockText.length($0)).tag($0) }
                }
            } label: {
                Text(ClockText.length(value)).font(.appFont(.title, weight: .medium).monospacedDigit()).foregroundStyle(Color.appInk)
                    .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("\(label)、\(ClockText.length(value))。5分ずつ選ぶ")
        }
    }

    /// 「明日から削除」の枠は編集中の一覧にないので、今日の一覧も見る（2026-08-19）
    private func isExisting(_ frame: AppLockFrame) -> Bool {
        (viewModel.draftFrames + viewModel.activeFrames).contains { $0.id == frame.id }
    }
}

// MARK: - 時間帯

struct TimeLockEditSheet: View {
    @ObservedObject var viewModel: AppLockViewModel
    @State private var isConfirmingDeletion = false
    @State private var isSaving = false

    var body: some View {
        if let frame = viewModel.scheduledLockEditingFrame {
            LockEditSheet(title: "時間帯", canSave: viewModel.canConfirmScheduledLockFrame && !isSaving, onCancel: viewModel.closeScheduledLockEditor) {
                isSaving = true
                Task {
                    await viewModel.confirmScheduledLockFrame()
                    isSaving = false
                }
            } content: {
                fields(frame)
                // 保存しようとして分かった誤り
                if let error = viewModel.scheduledLockRegistrationError {
                    OperationResultBanner(message: error.message, isError: true)
                } else if let error = viewModel.scheduledLockValidationError, viewModel.scheduledLockInputError == nil {
                    FormErrorText(message: error.message)
                }
                if viewModel.isReservation {
                    LockNote(text: "保存した後も、始まる前と休みの最中に削除できます")
                } else if viewModel.isNewScheduledLockFrame {
                    LockNote(text: "保存すると、今日から効きます。今日のうちは外せません")
                } else {
                    LockNote(text: "変更と削除は、明日アプリを最初に開いたときから効きます")
                    Button("削除", role: .destructive) { isConfirmingDeletion = true }.buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
                }
            }
            .familyActivityPicker(isPresented: $viewModel.isScheduledLockPickerPresented, selection: Binding(
                get: { viewModel.scheduledLockEditingFrame?.restrictedSelection ?? FamilyActivitySelection() }, set: { viewModel.changeScheduledLockSelection($0) }))
            .confirmationDialog("削除しますか？", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                Button("削除", role: .destructive) { viewModel.deleteScheduledLockEditingFrame() }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("明日、アプリを最初に開いたときに消えます。それまではロックが続きます。")
            }
        } else {
            Color.appPaper.ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func fields(_ frame: ScheduledLockFrame) -> some View {
        let error = viewModel.scheduledLockInputError
        ChooseAppsButton(selection: frame.restrictedSelection) { viewModel.isScheduledLockPickerPresented = true }
        if error == .missingTargets { FormErrorText(message: ScheduledLockValidationError.missingTargets.message) }

        OptionHeading(systemName: "moon", title: "開始")
        time("開始", frame.startTime, change: viewModel.changeScheduledLockStartTime)
        OptionHeading(systemName: "sun.max", title: "終了")
        time("終了", frame.endTime, change: viewModel.changeScheduledLockEndTime)
        // 1回だけの休みは何日も続くことがあり、1日の帯では表せない。下に日付と時刻で書く
        if !viewModel.isReservation, let start = ScheduleTiming.minutes(frame.startTime), let end = ScheduleTiming.minutes(frame.endTime), start != end {
            LockBandBar(bands: end > start ? [DayBand(start: start, end: end)]
                        : [DayBand(start: 0, end: end), DayBand(start: start, end: 1440)].filter { $0.start < $0.end }, name: "休みの時間")
        }
        if error == .invalidInterval || error == .invalidDateRange { FormErrorText(message: error?.message ?? "") }

        OptionHeading(systemName: "calendar", title: viewModel.isReservation ? "始まる日" : "曜日")
        WeekdaySelector(selectedDays: Binding(get: { viewModel.scheduledLockEditingFrame?.activeWeekdays ?? [] },
                                              set: { viewModel.changeScheduledLockWeekdays($0) })).settingCard()
        if error == .missingWeekdays { FormErrorText(message: ScheduledLockValidationError.missingWeekdays.message) }
        if viewModel.isReservation {
            DatePicker("始まる日", selection: $viewModel.reservationDay, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                .datePickerStyle(.graphical).tint(Color.appLeaf).settingCard()
            if error == .startNotFuture { FormErrorText(message: ScheduledLockValidationError.startNotFuture.message) }
            if let end = viewModel.reservationInterval?.end {
                OptionHeading(systemName: "stop", title: "終わる日")
                StepperCard(label: "終わる日", step: "1日", value: end.formatted(.dateTime.month().day().weekday().locale(Locale(identifier: "ja_JP"))),
                            canDecrease: viewModel.canMoveReservationEnd(by: -1), canIncrease: viewModel.canMoveReservationEnd(by: 1), isClock: true,
                            move: viewModel.moveReservationEnd)
                if let range = viewModel.scheduledLockFrameToSave?.dateRange {
                    Text("休み：\(range.displayText)").font(.appFont(.subheadline).monospacedDigit()).foregroundStyle(Color.appInk)
                }
                LockNote(text: "1回だけの休みです。15分以上、1週間以内で選べます")
            }
        } else if viewModel.isNewScheduledLockFrame {
            LockNote(text: "曜日を1つも選ばないと、日を選ぶ1回だけの休みになります")
        }
    }

    private func time(_ label: String, _ value: String, change: @escaping (String) -> Void) -> some View {
        StepperCard(label: label, step: "15分", value: ClockText.short(value), isClock: true, move: { change(ClockText.hhmm(ClockText.minutes(value) + $0 * 15)) }) {
            DatePicker(label, selection: Binding(get: { ScheduleFormViewModel.date(fromHHmm: value) }, set: { change(ScheduleFormViewModel.hhmm(from: $0)) }),
                       displayedComponents: .hourAndMinute)
                .labelsHidden().tint(Color.appLeafText)
        }
    }
}
