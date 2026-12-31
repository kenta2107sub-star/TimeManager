import FamilyControls
import SwiftUI

/// 予定の設定の「アプリ休み」（FR-31）で、終わりの時刻とアプリを選ぶ
struct PromiseLockOptions: View {
    @ObservedObject var viewModel: ScheduleFormViewModel
    @State private var isPicking = false

    private var start: String { ScheduleFormViewModel.hhmm(from: viewModel.startTime) }
    private var end: String { ScheduleFormViewModel.hhmm(from: viewModel.endTime) }
    private func timeText(_ time: String) -> String { (time <= start ? "翌" : "") + ClockText.short(time) }

    var body: some View {
        if let lock = viewModel.lock {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    ChoiceCard(systemName: "stop", title: "約束の終了\n\(timeText(end))まで", isSelected: lock.until == nil) { viewModel.lock?.until = nil }
                    ChoiceCard(systemName: "sun.max", title: "決めた時刻\n\(timeText(lock.until ?? PromiseLock.standardClock))まで", isSelected: lock.until != nil) {
                        viewModel.lock?.until = lock.until ?? PromiseLock.standardClock
                    }
                }
                if let until = lock.until { clockStepper(until) }
                // 開始を終わりの直後へ動かすと、丸1日近い休みになる。外せないので、長さを見せる
                Text("休みの長さ：\(ClockText.length(lock.minutes(start: start, end: end)))")
                    .font(.appFont(.subheadline)).foregroundStyle(Color.appInk).fixedSize(horizontal: false, vertical: true)
                Button { isPicking = true } label: {
                    HStack(spacing: 10) {
                        SelectedAppsIconRow(selection: viewModel.lockApps, limit: 4)
                        Spacer(minLength: 0)
                        Text("アプリを選ぶ").font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText)
                    }
                    .frame(minHeight: 44)
                    .settingCard()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                if let message = viewModel.validationErrors[.lock] { FormErrorText(message: message) }
                Text("始まった休みは、終わりの時刻まで外せません。電話など、必要なアプリは選ばないでください")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
            }
            .familyActivityPicker(isPresented: $isPicking, selection: $viewModel.lockApps)
        }
    }

    /// 4:00〜11:00を15分ずつ動かす
    private func clockStepper(_ until: String) -> some View {
        let clocks = PromiseLock.clocks, index = clocks.firstIndex(of: until) ?? 0
        func move(_ offset: Int) {
            guard clocks.indices.contains(index + offset) else { return }
            viewModel.lock?.until = clocks[index + offset]
        }
        return HStack {
            RoundIconButton(systemName: "minus", label: "15分早く", value: timeText(until)) { move(-1) }.disabled(index == 0)
            Text(timeText(until)).font(.appFont(.title, weight: .medium)).foregroundStyle(Color.appInk).frame(maxWidth: .infinity)
                .accessibilityLabel("休みの終わり、\(timeText(until))")
            RoundIconButton(systemName: "plus", label: "15分遅く", value: timeText(until)) { move(1) }.disabled(index == clocks.count - 1)
        }
        .settingCard()
    }
}
