import SwiftUI
import UIKit

extension Notification.Name {
    static let timeManagerOperationSucceeded = Notification.Name("timeManager.operationSucceeded")
}

enum OperationBanner {
    static func success(_ message: String) {
        NotificationCenter.default.post(name: .timeManagerOperationSucceeded, object: message)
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
    var dismiss: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(message, systemImage: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.appFont(.subheadline, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if retry != nil || dismiss != nil {
                HStack {
                    if let retry { Button("再試行", action: retry).frame(minHeight: 44) }
                    if let dismiss { Button("閉じる", action: dismiss).frame(minHeight: 44) }
                }.buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(isError ? Color.appSeal : Color.appLeafText)
        .background(isError ? Color.appSeal.opacity(0.12) : Color.appLeafFaint, in: RoundedRectangle(cornerRadius: 10))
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
    }
    @State private var notice: Notice?

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if let notice {
                OperationResultBanner(message: notice.text)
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
            notice = Notice(text: text)
            UIAccessibility.post(notification: .announcement, argument: text)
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
