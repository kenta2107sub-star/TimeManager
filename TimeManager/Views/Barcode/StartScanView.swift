import SwiftUI
import UIKit

/// SCR-14 約束を始めるときの読み取り（FR-30）。登録した物を読むか、60秒待つと始められる
struct StartScanView: View {
    let title: String
    /// 始め方と時刻。閉じただけなら`nil`
    let finish: ((method: StartMethod, time: Date)?) -> Void

    @StateObject private var reader = BarcodeReader()
    @State private var check: StartCheck
    @State private var isDifferent = false
    @State private var isAskingToWait = false
    @State private var isFinished = false

    init(title: String, code: PromiseCode, finish: @escaping ((method: StartMethod, time: Date)?) -> Void) {
        self.title = title
        self.finish = finish
        _check = State(initialValue: StartCheck(code: code))
    }

    private var hasCamera: Bool { reader.state == .preparing || reader.state == .running }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DesignTokens.spacingM) {
                    if hasCamera {
                        Text("\(check.code.name)のバーコードを写してください")
                            .font(.appFont(.headline, weight: .bold)).foregroundStyle(Color.appInk)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        BarcodeCameraView(reader: reader)
                        if isDifferent { FormErrorText(message: "登録した物と違います。\(check.code.name)を写してください") }
                    } else {
                        FormErrorText(message: reader.state == .denied
                            ? "カメラを使えません。設定で許可するか、60秒待つと始められます"
                            : "このiPhoneのカメラを使えません。60秒待つと始められます")
                        if reader.state == .denied {
                            Button("設定を開く") { CameraSettings.open() }.buttonStyle(TextButtonStyle())
                        }
                    }
                    if check.waitingSince != nil {
                        waiting
                    } else if hasCamera {
                        Button("読めないとき") { isAskingToWait = true }.buttonStyle(TextButtonStyle())
                    } else {
                        Button("60秒待って始める") { beginWaiting() }.buttonStyle(PrimaryButtonStyle())
                    }
                }
                .padding(DesignTokens.spacingM)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("「\(title)」を始める")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { end(nil) }.foregroundStyle(Color.appInkMuted)
                }
            }
            .confirmationDialog("バーコードなしで始めますか？", isPresented: $isAskingToWait, titleVisibility: .visible) {
                Button("60秒待って始める") { beginWaiting() }
                Button("カメラに戻る", role: .cancel) {}
            } message: {
                Text("60秒待つと始められます。「バーコードなし」で始めたことが、記録に残ります。")
            }
        }
        .tint(Color.appLeafText)
        .onAppear {
            reader.onRead = read
            reader.start()
        }
        .onDisappear { reader.stop() }
        // UIKitから出す画面には`scenePhase`が届かないので、通知で受け取る
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in check.reset() }
        // 触らずに待つ間に画面が消えると、アプリを離れた扱いで数え直しになる。寝てしまったときのために、3分で元に戻す
        .task(id: check.waitingSince) {
            guard check.waitingSince != nil else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            try? await Task.sleep(nanoseconds: UInt64(StartCheck.waitSeconds * 1_000_000_000))
            guard !Task.isCancelled, !isFinished else { return }
            UIAccessibility.post(notification: .announcement, argument: "始められます")
            try? await Task.sleep(nanoseconds: 120_000_000_000)
        }
    }

    private var waiting: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let left = check.secondsLeft(at: context.date) ?? 0
            VStack(spacing: 8) {
                Text(left > 0 ? "あと\(left)秒で始められます" : "始められます")
                    .font(.appFont(.title3, weight: .bold).monospacedDigit()).foregroundStyle(Color.appInk)
                Text("この画面を閉じるか、ほかのアプリに移ると、数え直します")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("バーコードなしで始める") {
                    let now = Date()
                    guard check.canStartWithoutCode(at: now) else { return }
                    end((.withoutCode, now))
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(left > 0)
            }
        }
    }

    private func beginWaiting() {
        check.beginWaiting(at: Date())
        UIAccessibility.post(notification: .announcement, argument: "60秒待つと始められます")
    }

    private func read(_ codes: [BarcodeReader.Code]) {
        guard !isFinished else { return }
        guard codes.contains(where: { check.matches(kind: $0.kind, value: $0.value) }) else {
            // 同じ物を写し続けている間は、一度だけ知らせる
            guard !isDifferent else { return }
            isDifferent = true
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            UIAccessibility.post(notification: .announcement, argument: "登録した物と違います。\(check.code.name)を写してください")
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        end((.code, Date()))
    }

    private func end(_ result: (method: StartMethod, time: Date)?) {
        guard !isFinished else { return }
        isFinished = true
        reader.stop()
        finish(result)
    }
}

/// 読み取りの画面を、いま出ている画面の一番手前に出す。
/// 重なる予定の一覧や入力の画面が開いていても出せるように、SwiftUIの`sheet`を使わない（同時に2つは出せないため）
@MainActor
enum StartScanPresenter {
    private struct Request {
        let occurrence: ScheduleOccurrence
        let code: PromiseCode
        let deadline: Date
        let onStart: (StartMethod, Date) -> Void
        let onClose: () -> Void
    }

    private final class Host: UIHostingController<AnyView> {
        var occurrenceID = ""
        var onDisappear: () -> Void = {}

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            onDisappear()
            onDisappear = {}
        }
    }

    private static weak var shown: Host?
    /// まだ出せていない頼み
    private static var waiting: Request?

    /// - Parameter onClose: 読み取りの画面がなくなり、次に出すものもないとき。下の画面と一緒に閉じたときも呼ぶ
    static func present(_ occurrence: ScheduleOccurrence, code: PromiseCode, onStart: @escaping (StartMethod, Date) -> Void,
                        onClose: @escaping () -> Void) {
        guard shown?.occurrenceID != occurrence.id else { return }
        // 期限を過ぎて残っている頼みは、動いていないとみなす
        let isRunning = waiting.map { Date() < $0.deadline } ?? false
        // 通知の許可などの確認が出ている間は出せない。頼みの期限と同じ2分まで待つ
        waiting = Request(occurrence: occurrence, code: code, deadline: Date().addingTimeInterval(120), onStart: onStart, onClose: onClose)
        guard !isRunning else { return }
        // 別の約束の画面が残っていたら、閉じてから出し直す
        if let shown { close(shown) { showWaiting() } } else { showWaiting() }
    }

    private static func showWaiting() {
        guard let request = waiting else { return }
        guard Date() < request.deadline else {
            waiting = nil
            request.onClose()
            return
        }
        guard let top = topViewController() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showWaiting() }
            return
        }
        waiting = nil
        weak var opened: Host?
        let view = StartScanView(title: request.occurrence.schedule.title, code: request.code) { result in
            // 閉じ終わってから記録する。先に記録すると、下の一覧が一緒に閉じようとして動きが重なる
            close(opened) { if let result { request.onStart(result.method, result.time) } }
        }
        let host = Host(rootView: AnyView(view.appTextDefaults().environment(\.locale, Locale(identifier: "ja_JP"))))
        host.occurrenceID = request.occurrence.id
        host.onDisappear = { [weak host] in
            if shown === host { shown = nil }
            DispatchQueue.main.async { if shown == nil, waiting == nil { request.onClose() } }
        }
        // `.fullScreen`は下の画面を外すので、閉じたときに`RootView`の`onAppear`がもう一度動き、予定を読み直してしまう
        host.modalPresentationStyle = .overFullScreen
        host.view.accessibilityViewIsModal = true
        opened = host
        shown = host
        top.present(host, animated: true)
        // 出せなかったときに、理由の画面を止めたままにしない
        if host.presentingViewController == nil { host.onDisappear() }
    }

    /// 出した側から閉じる。この画面から閉じると、確認が開いているときに確認だけが閉じて、出られなくなる。
    /// 画面が動いている間の`dismiss`は無視されることがあるので、動き終わるまで待つ
    private static func close(_ host: Host?, then completion: @escaping () -> Void) {
        guard let host, let presenter = host.presentingViewController else { return completion() }
        let child = host.presentedViewController
        guard !host.isBeingPresented, !host.isBeingDismissed, child?.isBeingPresented != true, child?.isBeingDismissed != true else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { close(host, then: completion) }
            return
        }
        presenter.dismiss(animated: true, completion: completion)
    }

    /// 一番手前の画面。起動の途中、画面が動いている間、確認が出ている間は`nil`
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top, !top.isBeingPresented, !top.isBeingDismissed, !(top is UIAlertController) else { return nil }
        return top
    }
}
