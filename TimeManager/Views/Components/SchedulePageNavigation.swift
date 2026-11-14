import SwiftUI

struct ScheduleContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct ScheduleInteractionsSuppressedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var scheduleInteractionsSuppressed: Bool {
        get { self[ScheduleInteractionsSuppressedKey.self] }
        set { self[ScheduleInteractionsSuppressedKey.self] = newValue }
    }
}

@MainActor final class ScheduleInteractionGate: ObservableObject {
    @Published private(set) var isSuppressed = false
    private var release: DispatchWorkItem?

    func suppress() {
        release?.cancel()
        isSuppressed = true
        let work = DispatchWorkItem { [weak self] in self?.isSuppressed = false }
        release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func suppressForSwipe(x: Double, y: Double, verticalDrag: Bool) -> Int? {
        guard !verticalDrag, let offset = SchedulePageNavigation.swipeOffset(x: x, y: y) else { return nil }
        suppress()
        return offset
    }
}

struct SchedulePageSwipe: ViewModifier {
    @ObservedObject var gate: ScheduleInteractionGate
    let move: (Int) -> Void
    var onInteraction: () -> Void = {}
    var isTransitioning = false
    @GestureState private var verticalDrag = false

    func body(content: Content) -> some View {
        content
            .environment(\.scheduleInteractionsSuppressed, gate.isSuppressed || isTransitioning)
            .simultaneousGesture(DragGesture(minimumDistance: 10)
                .updating($verticalDrag) { value, state, _ in
                    if abs(value.translation.width) < 1.5 * abs(value.translation.height) { state = true }
                }
                .onChanged { value in
                    onInteraction()
                    _ = gate.suppressForSwipe(x: value.translation.width, y: value.translation.height, verticalDrag: verticalDrag)
                }
                .onEnded { value in
                    if let offset = gate.suppressForSwipe(x: value.translation.width, y: value.translation.height, verticalDrag: verticalDrag) { move(offset) }
                })
    }
}
