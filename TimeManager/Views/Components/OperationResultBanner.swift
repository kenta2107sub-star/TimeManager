import SwiftUI
import UIKit

extension Notification.Name {
    static let timeManagerOperationSucceeded = Notification.Name("timeManager.operationSucceeded")
    static let timeManagerOperationFailed = Notification.Name("timeManager.operationFailed")
}

enum OperationBanner {
    static let actionKey = "action"

    /// 成功の知らせに付けるボタン
    struct Action {
        let title: String
        let run: () -> Void
    }

    static func success(_ message: String) {
        NotificationCenter.default.post(name: .timeManagerOperationSucceeded, object: message)
    }

    static func success(_ message: String, action: Action) {
        NotificationCenter.default.post(name: .timeManagerOperationSucceeded, object: message, userInfo: [actionKey: action])
    }

    /// 画面を閉じた後にサーバーから断られた保存を知らせる。「閉じる」を押すまで残す（詳細設計13-3）
    static func failure(_ message: String) {
        NotificationCenter.default.post(name: .timeManagerOperationFailed, object: message)
    }
}

struct OperationAppearance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false
    var enabled = true

    func body(content: Content) -> some View {
        let isVisible = hasAppeared || reduceMotion || !enabled
        return content
            .opacity(isVisible ? 1 : 0.45)
            .offset(y: isVisible ? 0 : 8)
            .onAppear {
                guard !hasAppeared else { return }
                withAnimation(isVisible ? nil : .easeOut(duration: DesignTokens.motionDuration)) {
                    hasAppeared = true
                }
            }
    }
}

struct OperationResultBanner: View {
    let message: String
    var isError = false
    var retry: (() -> Void)? = nil
    var retryTitle = "再試行"
    var dismiss: (() -> Void)? = nil
    var dismissTitle = "閉じる"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(message, systemImage: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.appFont(.subheadline, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if retry != nil || dismiss != nil {
                HStack {
                    if let retry { Button(retryTitle, action: retry).frame(minHeight: 44) }
                    if let dismiss { Button(dismissTitle, action: dismiss).frame(minHeight: 44) }
                }.buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(isError ? Color.appDuskText : Color.appLeafText)
        .background(isError ? Color.appDuskText.opacity(0.12) : Color.appLeafFaint, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .modifier(OperationAppearance())
        .onAppear { announceFailure() }
        .onChange(of: message) { _ in announceFailure() }
    }

    private func announceFailure() {
        if isError { UIAccessibility.post(notification: .announcement, argument: message) }
    }
}

struct OperationBannerHost: ViewModifier {
    private struct Notice: Identifiable {
        let id = UUID()
        let text: String
        var action: OperationBanner.Action?
    }
    @State private var notice: Notice?
    @State private var failures: [Notice] = []

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if let failure = failures.first {
                OperationResultBanner(message: failure.text, isError: true, dismiss: { failures.removeFirst() })
                    .id(failure.id)
                    .padding(.horizontal).padding(.vertical, 4)
                    .background(Color.appPaper)
                    .layoutPriority(1)
            }
            if let notice {
                OperationResultBanner(message: notice.text, retry: notice.action.map { action in { self.notice = nil; action.run() } },
                                      retryTitle: notice.action?.title ?? "")
                    .id(notice.id)
                    .padding(.horizontal).padding(.vertical, 4)
                    .background(Color.appPaper)
                    .clipped()
                    .layoutPriority(1)
            }
            // Keep the tab container mounted while its available height changes.
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onReceive(NotificationCenter.default.publisher(for: .timeManagerOperationSucceeded)
            .receive(on: RunLoop.main)) { notification in
            guard let text = notification.object as? String else { return }
            notice = Notice(text: text, action: notification.userInfo?[OperationBanner.actionKey] as? OperationBanner.Action)
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        .onReceive(NotificationCenter.default.publisher(for: .timeManagerOperationFailed)
            .receive(on: RunLoop.main)) { notification in
            guard let text = notification.object as? String, !failures.contains(where: { $0.text == text }) else { return }
            failures.append(Notice(text: text))
        }
        .task(id: notice?.id) {
            guard notice != nil else { return }
            do {
                try await Task.sleep(nanoseconds: UIAccessibility.isVoiceOverRunning ? 8_000_000_000 : 5_000_000_000)
                notice = nil
            } catch { }
        }
    }
}
