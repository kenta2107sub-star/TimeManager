import FamilyControls
import SwiftUI

/// 予定の設定の「アプリ休み」（FR-31）。約束の開始時刻から、選んだアプリを使えなくする
struct PromiseLockPicker: View {
    @ObservedObject var viewModel: ScheduleFormViewModel
    @ObservedObject private var screenTime = ScreenTimeService.shared
    @State private var isPicking = false
    @State private var isAskingPermission = false
    @State private var needsPermission = false
    /// 切ったときの終わり。入れ直したら戻す
    @State private var last = PromiseLock()

    private var start: String { ScheduleFormViewModel.hhmm(from: viewModel.startTime) }
    private var end: String { ScheduleFormViewModel.hhmm(from: viewModel.endTime) }
    private func timeText(_ time: String) -> String { (time <= start ? "翌" : "") + time }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { viewModel.lock != nil }, set: { $0 ? turnOn() : turnOff() })) {
                HStack(spacing: 6) {
                    Image(systemName: "lock").font(.system(size: 13)).foregroundStyle(Color.appLeafText).accessibilityHidden(true)
                    Text("アプリ休み").font(.appFont(.footnote)).foregroundStyle(Color.appInkMuted)
                }
            }
            .tint(Color.appLeaf)
            .frame(minHeight: 44)
            .disabled(isAskingPermission)

            if needsPermission || (viewModel.lock != nil && screenTime.authorizationStatus == .denied) {
                FormErrorText(message: "スクリーンタイムの許可がオフのため、使えません。設定でオンにしてください")
                Button("設定を開く") { CameraSettings.open() }.buttonStyle(TextButtonStyle())
            }
            if let lock = viewModel.lock {
                choice("約束の終了（\(timeText(end))）まで", isSelected: lock.until == nil) { viewModel.lock?.until = nil }
                // 文字を大きくしたときは、時刻を下の行に送る
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { clockChoice(lock); clockMenu(lock) }
                    VStack(alignment: .leading, spacing: 0) { clockChoice(lock); clockMenu(lock) }
                }
                // 開始を終わりの直後へ動かすと、丸1日近い休みになる。外せないので、長さを見せる
                Text("休みの長さ：\(lengthText(lock))")
                    .font(.appFont(.footnote, weight: .bold)).foregroundStyle(Color.appInk).fixedSize(horizontal: false, vertical: true)
                Text("始まった休みは、終わりの時刻まで外せません。電話など、必要なアプリは選ばないでください")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SelectedAppsIconRow(selection: viewModel.lockApps)
                    Spacer(minLength: 0)
                    Button("アプリを選ぶ") { isPicking = true }.buttonStyle(TextButtonStyle())
                }
                if let message = viewModel.validationErrors[.lock] { FormErrorText(message: message) }
            }
        }
        .familyActivityPicker(isPresented: $isPicking, selection: $viewModel.lockApps)
    }

    private func clockChoice(_ lock: PromiseLock) -> some View {
        choice("決めた時刻まで", isSelected: lock.until != nil) { viewModel.lock?.until = lock.until ?? PromiseLock.standardClock }
    }

    @ViewBuilder
    private func clockMenu(_ lock: PromiseLock) -> some View {
        if let until = lock.until {
            Picker("休みの終わり", selection: Binding(get: { until }, set: { viewModel.lock?.until = $0 })) {
                ForEach(PromiseLock.clocks, id: \.self) { Text(timeText($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .tint(Color.appLeafText)
        }
    }

    private func lengthText(_ lock: PromiseLock) -> String {
        let minutes = lock.minutes(start: start, end: end)
        return [minutes >= 60 ? "\(minutes / 60)時間" : nil, minutes % 60 > 0 || minutes < 60 ? "\(minutes % 60)分" : nil].compactMap { $0 }.joined()
    }

    private func turnOff() {
        last = viewModel.lock ?? last
        viewModel.lock = nil
    }

    private func turnOn() {
        needsPermission = false
        guard screenTime.authorizationStatus != .approved else { return viewModel.lock = last }
        isAskingPermission = true
        Task {
            await screenTime.requestAuthorizationIfNeeded()
            isAskingPermission = false
            if screenTime.authorizationStatus == .approved { viewModel.lock = last } else { needsPermission = true }
        }
    }

    private func choice(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.appLeafText).accessibilityHidden(true)
                Text(title).font(.appFont(.subheadline, weight: isSelected ? .bold : .regular)).foregroundStyle(Color.appInk)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
