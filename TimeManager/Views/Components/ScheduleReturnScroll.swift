import SwiftUI
import UIKit

@MainActor final class ScheduleReturnScroll: ObservableObject {
    enum Target: Hashable { case home, month }
    private final class Entry {
        weak var view: ScheduleReturnAnchorView?
        init(_ view: ScheduleReturnAnchorView) { self.view = view }
    }
    private var targets: [Target: Entry] = [:]
    private weak var scrollView: UIScrollView?
    private var animator: UIViewPropertyAnimator?
    private var animationRevision = 0
    private(set) var isAnimating = false
    var onManualScroll: (() -> Void)?
    @Published private(set) var isHomeDaySliding = false
    private var homeSlide = HomeDaySlideFlow()
    private var homeSlideOverlay: UIView?
    private var homeSlideOld: UIView?
    private var homeSlideAnimator: UIViewPropertyAnimator?

    /// Capture the rendered old day before the shared VM changes. The real scroll view stays in place.
    func prepareHomeDaySlide(targetKey: String, direction: Int) {
        cancelHomeDaySlide()
        guard let scroll = scrollView, let parent = scroll.superview, scroll.window != nil,
              scroll.bounds.width > 0, scroll.bounds.height > 0,
              let snapshot = scroll.snapshotView(afterScreenUpdates: false) else { return }
        let overlay = UIView(frame: parent.convert(scroll.bounds, from: scroll))
        overlay.clipsToBounds = true
        overlay.isUserInteractionEnabled = false
        overlay.accessibilityElementsHidden = true
        let old = homeSlidePage(snapshot, bounds: overlay.bounds)
        overlay.addSubview(old)
        parent.insertSubview(overlay, aboveSubview: scroll)
        homeSlide.begin(targetKey: targetKey, direction: direction)
        homeSlideOverlay = overlay
        homeSlideOld = old
        isHomeDaySliding = true
    }

    /// Called by the actual new-day anchor layout, rather than a fixed delay.
    func layoutHomeDaySlide(key: String) {
        guard let overlay = homeSlideOverlay, let old = homeSlideOld, let scroll = scrollView else { return }
        guard overlay.bounds.size == scroll.bounds.size else { cancelHomeDaySlide(); return }
        guard frame(.home, key: key) != nil,
              let request = homeSlide.start(key: key, width: scroll.bounds.width) else { return }
        guard let snapshot = scroll.snapshotView(afterScreenUpdates: true) else { cancelHomeDaySlide(); return }
        let next = homeSlidePage(snapshot, bounds: overlay.bounds)
        let width = overlay.bounds.width
        next.transform = CGAffineTransform(translationX: homeSlide.offsets(width: width, progress: 0).new, y: 0)
        overlay.addSubview(next)
        let end = homeSlide.offsets(width: width, progress: 1)
        let animation = UIViewPropertyAnimator(duration: 0.32, curve: .easeInOut) {
            old.transform = CGAffineTransform(translationX: end.old, y: 0)
            next.transform = .identity
        }
        animation.addCompletion { [weak self] position in
            guard let self, position == .end, self.homeSlide.finish(request) else { return }
            self.homeSlideAnimator = nil
            self.removeHomeDayOverlay()
        }
        homeSlideAnimator = animation
        animation.startAnimation()
    }

    func cancelHomeDaySlide(unlessKey key: String? = nil) {
        if let key, homeSlide.targetKey == key { return }
        homeSlide.cancel()
        if let animation = homeSlideAnimator, animation.state == .active {
            animation.stopAnimation(false)
            animation.finishAnimation(at: .current)
        }
        homeSlideAnimator = nil
        removeHomeDayOverlay()
    }

    private func homeSlidePage(_ snapshot: UIView, bounds: CGRect) -> UIView {
        let page = UIView(frame: bounds)
        page.backgroundColor = UIColor(Color.appPaper)
        snapshot.frame = page.bounds
        page.addSubview(snapshot)
        return page
    }

    private func removeHomeDayOverlay() {
        homeSlideOverlay?.removeFromSuperview()
        homeSlideOverlay = nil
        homeSlideOld = nil
        if isHomeDaySliding { isHomeDaySliding = false }
    }

    func register(_ view: ScheduleReturnAnchorView) {
        targets[view.target] = Entry(view)
        var ancestor = view.superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                if scrollView !== scroll {
                    scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(manualScroll))
                    scrollView = scroll
                    scroll.panGestureRecognizer.addTarget(self, action: #selector(manualScroll))
                }
                break
            }
            ancestor = current.superview
        }
    }

    func remove(_ view: ScheduleReturnAnchorView) {
        if targets[view.target]?.view === view { targets.removeValue(forKey: view.target) }
    }

    func frame(_ target: Target, key: String) -> CGRect? {
        guard let view = targets[target]?.view, view.target == target, view.layoutReady, view.key == key,
              let scroll = scrollView, view.window != nil, scroll.window === view.window else { return nil }
        scroll.layoutIfNeeded()
        return scroll.convert(view.bounds, from: view)
    }

    var viewport: CGRect? {
        guard let scroll = scrollView else { return nil }
        return scroll.bounds.inset(by: scroll.adjustedContentInset)
    }

    func isHomeAtTop(key: String) -> Bool? {
        guard let rect = frame(.home, key: key), let scroll = scrollView else { return nil }
        return ScheduleReturnGeometry.hasReachedTop(currentOffset: scroll.contentOffset.y,
            destinationOffset: destinationOffset(for: rect, in: scroll, centered: false))
    }

    private func destinationOffset(for rect: CGRect, in scroll: UIScrollView, centered: Bool) -> CGFloat {
        let insets = scroll.adjustedContentInset
        return ScheduleReturnGeometry.offset(target: rect, boundsHeight: scroll.bounds.height,
            contentHeight: scroll.contentSize.height, topInset: insets.top, bottomInset: insets.bottom, centered: centered)
    }

    func move(to target: Target, key: String, centered: Bool, duration: TimeInterval,
              completion: @escaping (Bool) -> Void) {
        guard !isAnimating, let rect = frame(target, key: key), let scroll = scrollView else { return }
        let y = destinationOffset(for: rect, in: scroll, centered: centered)
        animationRevision &+= 1
        let request = animationRevision
        isAnimating = true
        let finish: () -> Void = { [weak self, weak scroll] in
            guard let self, let scroll, self.animationRevision == request else { return }
            self.animator = nil
            self.isAnimating = false
            scroll.layoutIfNeeded()
            guard let latest = self.frame(target, key: key), let visible = self.viewport else { completion(false); return }
            let reached = abs(scroll.contentOffset.y - y) <= 1
            let visibleTarget = target == .month
                ? ScheduleReturnGeometry.monthIsVisible(latest, in: visible)
                : reached
            completion(reached && visibleTarget)
        }
        guard duration > 0, abs(scroll.contentOffset.y - y) > 1 else {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
            DispatchQueue.main.async(execute: finish)
            return
        }
        let animation = UIViewPropertyAnimator(duration: duration, curve: .easeInOut) {
            scroll.contentOffset = CGPoint(x: scroll.contentOffset.x, y: y)
        }
        animation.addCompletion { [weak self] position in
            guard self?.animationRevision == request, position == .end else { return }
            finish()
        }
        animator = animation
        animation.startAnimation()
    }

    func finishImmediately() {
        guard let animator, animator.state == .active else { return }
        animator.stopAnimation(false)
        animator.finishAnimation(at: .end)
    }

    func cancel() {
        animationRevision &+= 1
        isAnimating = false
        let current = scrollView?.layer.presentation()?.bounds.origin
        if let animator, animator.state == .active {
            animator.stopAnimation(false)
            animator.finishAnimation(at: .current)
        }
        self.animator = nil
        if let current, let scroll = scrollView { scroll.setContentOffset(current, animated: false) }
    }

    @objc private func manualScroll(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state == .began { onManualScroll?() }
    }
}

struct ScheduleReturnAnchor: UIViewRepresentable {
    let target: ScheduleReturnScroll.Target
    let key: String
    let owner: ScheduleReturnScroll
    let onLayout: () -> Void
    func makeUIView(context: Context) -> ScheduleReturnAnchorView { ScheduleReturnAnchorView() }
    func updateUIView(_ view: ScheduleReturnAnchorView, context: Context) {
        if view.owner !== owner || view.target != target { view.owner?.remove(view) }
        view.owner = owner
        view.target = target
        view.key = key
        view.onLayout = onLayout
        view.layoutReady = false
        view.isUserInteractionEnabled = false
        owner.register(view)
        view.setNeedsLayout()
    }
    static func dismantleUIView(_ view: ScheduleReturnAnchorView, coordinator: ()) { view.owner?.remove(view) }
}

final class ScheduleReturnAnchorView: UIView {
    weak var owner: ScheduleReturnScroll?
    var target = ScheduleReturnScroll.Target.home
    var key = ""
    var onLayout: (() -> Void)?
    var layoutReady = false
    private var pending = false
    override func didMoveToWindow() { super.didMoveToWindow(); setNeedsLayout() }
    override func layoutSubviews() {
        super.layoutSubviews()
        owner?.register(self)
        layoutReady = window != nil && bounds.width > 0 && bounds.height > 0
        guard layoutReady, !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            if self.layoutReady {
                self.onLayout?()
            }
        }
    }
}

struct ScheduleMonthSlideCompletion: AnimatableModifier {
    var progress: Double
    let completion: () -> Void
    var animatableData: Double {
        get { progress }
        set {
            progress = newValue
            if newValue == 1 { DispatchQueue.main.async(execute: completion) }
        }
    }
    func body(content: Content) -> some View { content }
}
