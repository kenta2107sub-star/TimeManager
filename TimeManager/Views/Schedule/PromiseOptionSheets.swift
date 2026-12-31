import SwiftUI

/// 予定の設定と約束の変更で、下から出す選び直しの画面
enum PromiseOption: String, Identifiable {
    case time, date, notices, code, lock
    var id: String { rawValue }
}

/// 「知らせる」「バーコード」「アプリ休み」の入り切り。予定の設定と約束の変更で、同じ動きにする
@MainActor
final class PromiseSwitches: ObservableObject {
    /// 下から出している画面
    @Published var option: PromiseOption?
    /// スクリーンタイムの許可がなく、アプリ休みを入れられなかった
    @Published private(set) var needsPermission = false
    private var isAskingPermission = false

    func toggleCode(_ viewModel: ScheduleFormViewModel) {
        let service = viewModel.firestoreService, isTurningOn = viewModel.code == nil
        viewModel.toggleCode(registered: BarcodeStore.shared.items(ownerID: service.privateEventOwnerID ?? "", schedules: service.schedules))
        // 登録した物がなければ、登録から始める
        if isTurningOn, viewModel.code == nil { option = .code }
    }

    func toggleLock(_ viewModel: ScheduleFormViewModel) {
        needsPermission = false
        guard viewModel.lock == nil else { return viewModel.toggleLock() }
        // 許可を聞いている間にもう一度押しても、二重に入り切りしない
        guard !isAskingPermission else { return }
        isAskingPermission = true
        Task {
            defer { isAskingPermission = false }
            if ScreenTimeService.shared.authorizationStatus != .approved { await ScreenTimeService.shared.requestAuthorizationIfNeeded() }
            guard ScreenTimeService.shared.authorizationStatus == .approved else { return needsPermission = true }
            viewModel.toggleLock()
            if !viewModel.lockApps.hasTargets { option = .lock }
        }
    }
}

/// 許可がない、アプリを選んでいないなど、アプリ休みが使えない理由
struct PromiseLockNotice: View {
    @ObservedObject var viewModel: ScheduleFormViewModel
    @ObservedObject var switches: PromiseSwitches
    var showsInputError = true
    @ObservedObject private var screenTime = ScreenTimeService.shared

    init(viewModel: ScheduleFormViewModel, switches: PromiseSwitches, showsInputError: Bool = true) {
        self.viewModel = viewModel
        self.switches = switches
        self.showsInputError = showsInputError
    }

    var body: some View {
        if switches.needsPermission || (viewModel.lock != nil && screenTime.authorizationStatus == .denied) {
            VStack(alignment: .leading, spacing: 0) {
                FormErrorText(message: "スクリーンタイムの許可がオフのため、アプリ休みを使えません。設定でオンにしてください")
                Button("設定を開く") { CameraSettings.open() }.buttonStyle(TextButtonStyle())
            }
        }
        if showsInputError, let message = viewModel.validationErrors[.lock] { FormErrorText(message: message) }
    }
}

struct PromiseOptionSheet: View {
    let option: PromiseOption
    @ObservedObject var viewModel: ScheduleFormViewModel

    var body: some View {
        switch option {
        case .time: OptionSheet(title: "時刻") { times }
        case .date: OptionSheet(title: "日付", detents: [.large]) { date }
        case .notices: OptionSheet(title: "通知", detents: [.large]) { notices }
        case .code: OptionSheet(title: "バーコード") { StartCodeOptions(code: $viewModel.code, service: viewModel.firestoreService) }
        case .lock: OptionSheet(title: "アプリ休み", detents: [.large]) { PromiseLockOptions(viewModel: viewModel) }
        }
    }

    // MARK: - 時刻

    @ViewBuilder
    private var times: some View {
        OptionHeading(systemName: "flag", title: "開始")
        stepper("開始", selection: Binding(get: { viewModel.startTime }, set: { viewModel.startTime = $0; viewModel.startTimeDidChange() })) {
            viewModel.moveStart(by: $0)
        }
        OptionHeading(systemName: "stop", title: "終了")
        stepper("終了", selection: Binding(get: { viewModel.endTime }, set: { viewModel.endTime = $0; viewModel.validationErrors.removeValue(forKey: .endTime) })) {
            viewModel.moveEnd(by: $0)
        }
        if let error = viewModel.validationErrors[.endTime] { FormErrorText(message: error) }
        Text("時刻を押すと、1分ずつ選べます").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
    }

    private func stepper(_ label: String, selection: Binding<Date>, move: @escaping (Int) -> Void) -> some View {
        let value = ClockText.short(ScheduleFormViewModel.hhmm(from: selection.wrappedValue))
        return HStack {
            RoundIconButton(systemName: "minus", label: "\(label)を5分早く", value: value) { move(-5) }
            DatePicker(label, selection: selection, displayedComponents: .hourAndMinute)
                .labelsHidden().tint(Color.appLeafText).frame(maxWidth: .infinity)
            RoundIconButton(systemName: "plus", label: "\(label)を5分遅く", value: value) { move(5) }
        }
        .settingCard()
    }

    private var date: some View {
        DatePicker("日付", selection: $viewModel.onceDate, displayedComponents: .date)
            .datePickerStyle(.graphical).tint(Color.appLeaf).settingCard()
    }

    // MARK: - 通知

    @ViewBuilder
    private var notices: some View {
        OptionHeading(systemName: "flag", title: "開始前")
        minuteChips([5, 10, 30], suffix: "前", minutes: $viewModel.preNotifyMinutesList)

        OptionHeading(systemName: "bell", title: "開始するまでくり返す")
        ChipGrid(options: PromiseNag.intervals.map { ($0, "\($0)分おき") }, isSelected: { viewModel.nag?.everyMinutes == $0 }) { minutes in
            viewModel.nag = viewModel.nag?.everyMinutes == minutes ? nil
                : PromiseNag(everyMinutes: minutes, times: viewModel.nag?.times ?? PromiseNag.standard.times)
        }
        if let nag = viewModel.nag {
            OptionHeading(systemName: "repeat", title: "何回まで")
            ChipGrid(options: PromiseNag.counts.map { ($0, "\($0)回") }, isSelected: { nag.times == $0 }) { viewModel.nag?.times = $0 }
        }

        OptionHeading(systemName: "stop", title: "終了後")
        minuteChips([5, 15, 30], suffix: "後", minutes: $viewModel.followUpMinutesList)
    }

    /// よく使う時刻のボタンと、5〜60分から足すメニュー。同じ時刻が重なって入っている古い予定も、1回押せば消える
    private func minuteChips(_ usual: [Int], suffix: String, minutes: Binding<[Int]>) -> some View {
        let shown = Set(usual + minutes.wrappedValue).sorted()
        let others = stride(from: 5, through: 60, by: 5).filter { !shown.contains($0) }
        return VStack(alignment: .leading, spacing: 4) {
            ChipGrid(options: shown.map { ($0, "\($0)分\(suffix)") }, isSelected: minutes.wrappedValue.contains) { value in
                if minutes.wrappedValue.contains(value) { minutes.wrappedValue.removeAll { $0 == value } } else { minutes.wrappedValue.append(value) }
            }
            if !others.isEmpty {
                Menu {
                    ForEach(others, id: \.self) { value in Button("\(value)分\(suffix)") { minutes.wrappedValue.append(value) } }
                } label: {
                    HStack(spacing: 6) { Image(systemName: "plus").accessibilityHidden(true); Text("ほかの時刻") }
                        .font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
        }
    }
}
