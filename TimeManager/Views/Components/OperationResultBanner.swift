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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let message: String
    var isError = false
    var retry: (() -> Void)? = nil
    var retryTitle = "再試行"
    var dismiss: (() -> Void)? = nil
    /// 閉じる以外の意味があるときだけ、×の代わりに文字で出す（例：「あとで」）
    var dismissTitle: String? = nil
    /// 画面の中に置くときは影を付けず、出るときの動きを付ける
    var isFloating = false

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            // Labelは一覧（List）の中で記号と文字が離れるので使わない
            HStack(spacing: 10) {
                Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.title3).foregroundStyle(isError ? Color.appDuskText : Color.appLeafText)
                    .accessibilityHidden(true)
                Text(message).font(.appFont(.subheadline)).foregroundStyle(Color.appInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                if let retry {
                    Button(action: retry) {
                        Text(retryTitle).font(.appFont(.subheadline, weight: .bold)).foregroundStyle(Color.appLeafText)
                            .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                }
                if let dismiss {
                    Button(action: dismiss) {
                        Group {
                            if let dismissTitle {
                                Text(dismissTitle).font(.appFont(.subheadline, weight: .bold)).padding(.horizontal, 8)
                            } else {
                                Image(systemName: "xmark").font(.subheadline.weight(.bold))
                            }
                        }
                        .foregroundStyle(Color.appInkMuted)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(dismissTitle ?? "閉じる")
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(Color.appRaised, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(isError ? Color.appDuskText : Color.appOutline).allowsHitTesting(false) }
        .appShadow(isFloating ? .raised : .soft)
        .accessibilityElement(children: .contain)
        .modifier(OperationAppearance(enabled: !isFloating))
        .onAppear { announceFailure() }
        .onChange(of: message) { _ in announceFailure() }
    }

    private func announceFailure() {
        if isError { UIAccessibility.post(notification: .announcement, argument: message) }
    }
}

/// 操作の結果を、画面の上に重ねて知らせる。内容の大きさは変えない（詳細設計16-4）
struct OperationBannerHost: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct Notice: Identifiable {
        let id = UUID()
        let text: String
        var action: OperationBanner.Action?
    }
    @State private var notice: Notice?
    @State private var failures: [Notice] = []

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    if let failure = failures.first {
                        OperationResultBanner(message: failure.text, isError: true, dismiss: { failures.removeAll { $0.id == failure.id } }, isFloating: true)
                            .id(failure.id)
                            .transition(transition)
                    }
                    if let notice {
                        OperationResultBanner(message: notice.text, retry: notice.action.map { action in { self.notice = nil; action.run() } },
                                              retryTitle: notice.action?.title ?? "", isFloating: true)
                            .id(notice.id)
                            .transition(transition)
                            .gesture(DragGesture(minimumDistance: 10).onEnded { if $0.translation.height < -10 { self.notice = nil } })
                            .accessibilityAction(.escape) { self.notice = nil }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 4)
                .animation(.easeOut(duration: 0.25), value: notice?.id)
                .animation(.easeOut(duration: 0.25), value: failures.first?.id)
            }
            .onReceive(NotificationCenter.default.publisher(for: .timeManagerOperationSucceeded)
                .receive(on: RunLoop.main)) { notification in
                guard let text = notification.object as? String else { return }
                let action = notification.userInfo?[OperationBanner.actionKey] as? OperationBanner.Action
                notice = Notice(text: text, action: action)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIAccessibility.post(notification: .announcement, argument: text + (action.map { "。\($0.title)ことができます" } ?? ""))
            }
            .onReceive(NotificationCenter.default.publisher(for: .timeManagerOperationFailed)
                .receive(on: RunLoop.main)) { notification in
                guard let text = notification.object as? String, !failures.contains(where: { $0.text == text }) else { return }
                failures.append(Notice(text: text))
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            .task(id: notice?.id) {
                guard let notice else { return }
                let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? 8 : notice.action == nil ? 3 : 6
                do {
                    try await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                    self.notice = nil
                } catch { }
            }
    }

    private var transition: AnyTransition { reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity) }
}
