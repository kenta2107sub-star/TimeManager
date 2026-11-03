import XCTest
import SwiftUI
import UIKit
#if canImport(TimeManager)
@testable import TimeManager
#endif

@MainActor
final class EventColorPickerTests: XCTestCase {
    private let original = UIColor(Color(hex: "#6C496F"))
    private let changed = UIColor(Color(hex: "#1A7974"))

    func testCancelDiscardsDraftWithoutReadingOrCommittingColor() {
        let transaction = EventColorSelectionTransaction(draft: original)
        transaction.select(changed)
        var reads = 0
        let result = transaction.finish(.cancel) { reads += 1; return self.changed }
        XCTAssertNil(result)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(transaction.isFinished)
    }

    func testConfirmReadsLatestColorOnceAfterDraftSelection() {
        let transaction = EventColorSelectionTransaction(draft: original)
        transaction.select(.red)
        var reads = 0
        let result = transaction.finish(.confirm) { reads += 1; return self.changed }
        XCTAssertEqual(result.map { Color(uiColor: $0).opaqueSRGBHex }, "#1A7974")
        XCTAssertEqual(Color(uiColor: transaction.draft).opaqueSRGBHex, "#1A7974")
        XCTAssertEqual(reads, 1)
        XCTAssertNil(transaction.finish(.confirm) { reads += 1; return .blue })
        XCTAssertNil(transaction.finish(.cancel) { reads += 1; return .blue })
        XCTAssertEqual(reads, 1)
    }

    func testOutsideCommitsOnceAndIgnoresLateSelectionAndFinish() {
        let transaction = EventColorSelectionTransaction(draft: original)
        var commits = 0
        if transaction.finish(.outside, latestColor: { self.changed }) != nil { commits += 1 }
        transaction.select(.red)
        if transaction.finish(.outside, latestColor: { .blue }) != nil { commits += 1 }
        if transaction.finish(.cancel, latestColor: { .blue }) != nil { commits += 1 }
        XCTAssertEqual(commits, 1)
        XCTAssertEqual(Color(uiColor: transaction.draft).opaqueSRGBHex, "#1A7974")
    }

    func testEndEditingReentrantFinishCannotCommitTwice() {
        let transaction = EventColorSelectionTransaction(draft: original)
        var nestedReads = 0
        let result = transaction.finish(.confirm) {
            XCTAssertNil(transaction.finish(.outside) { nestedReads += 1; return .red })
            transaction.select(.blue)
            return self.changed
        }
        XCTAssertEqual(result.map { Color(uiColor: $0).opaqueSRGBHex }, "#1A7974")
        XCTAssertEqual(nestedReads, 0)
    }

    func testReopenUsesCommittedColorAndOtherFormRemainsIndependent() throws {
        let first = EventColorSelectionTransaction(draft: original)
        let category = EventColorSelectionTransaction(draft: .red)
        let committed = try XCTUnwrap(first.finish(.confirm) { self.changed })
        let reopened = EventColorSelectionTransaction(draft: committed)
        XCTAssertFalse(reopened.isFinished)
        XCTAssertEqual(Color(uiColor: reopened.draft).opaqueSRGBHex, "#1A7974")
        reopened.select(.blue)
        XCTAssertNil(reopened.finish(.cancel) { .blue })
        XCTAssertEqual(Color(uiColor: committed).opaqueSRGBHex, "#1A7974")
        XCTAssertFalse(category.isFinished)
        XCTAssertEqual(Color(uiColor: category.draft).opaqueSRGBHex, "#FF0000")
    }

    func testSwiftUIAttachedPresenterRequestsOnceAndCancelDoesNotCommit() async throws {
        var finishCount = 0
        var committedColors = 0
        var isPresented = true
        let host = ColorHostingPresentationSpy(rootView: EventColorPickerPresenter(
            isPresented: Binding(get: { isPresented }, set: {
                isPresented = $0
                if !$0 { finishCount += 1 }
            }),
            colorHex: Binding(get: { "#6C496F" }, set: { _ in committedColors += 1 })
        ))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        defer {
            findAnchor(in: host.view)?.invalidate()
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.layoutIfNeeded()
        await waitUntil { self.findAnchor(in: host.view) != nil && host.requestedController != nil }
        let anchor = try XCTUnwrap(findAnchor(in: host.view))
        let popup = try XCTUnwrap(host.requestedController)
        XCTAssertTrue(anchor.window === window)
        anchor.schedulePresentationUpdate()
        anchor.schedulePresentationUpdate()
        await nextMainQueueTurn()
        XCTAssertEqual(host.requestCount, 1)
        XCTAssertTrue(popup.accessibilityPerformEscape())
        XCTAssertEqual(finishCount, 1)
        XCTAssertFalse(isPresented)
        XCTAssertEqual(committedColors, 0)
    }

    func testDisconnectedRequestWaitsForWindowAttachment() async throws {
        let anchor = EventColorPickerAnchor()
        anchor.wantsPresentation = true
        anchor.colorHex = "#6C496F"
        anchor.schedulePresentationUpdate()
        await nextMainQueueTurn()
        XCTAssertNil(anchor.presentationController())
        let host = ColorControllerPresentationSpy()
        host.view.addSubview(anchor)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        defer {
            anchor.invalidate()
            window.isHidden = true
            window.rootViewController = nil
        }
        window.isHidden = false
        await waitUntil { host.requestedController != nil }
        XCTAssertNotNil(host.requestedController)
        XCTAssertEqual(host.requestCount, 1)
    }

    func testResolverRejectsExistingModalAndDismissingAncestor() async {
        let parent = ColorControllerPresentationSpy()
        let child = ColorControllerPresentationSpy()
        parent.addChild(child)
        parent.view.addSubview(child.view)
        child.didMove(toParent: parent)
        let anchor = EventColorPickerAnchor()
        child.view.addSubview(anchor)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = parent
        window.isHidden = false
        defer {
            anchor.invalidate()
            window.isHidden = true
            window.rootViewController = nil
        }
        XCTAssertTrue(anchor.presentationController() === child)
        parent.dismissalInProgress = true
        XCTAssertNil(anchor.presentationController())
        parent.dismissalInProgress = false
        parent.existingModal = UIViewController()
        anchor.wantsPresentation = true
        anchor.schedulePresentationUpdate()
        await nextMainQueueTurn()
        XCTAssertNotNil(parent.presentedViewController)
        XCTAssertNil(anchor.presentationController())
        XCTAssertEqual(child.requestCount, 0)
    }

    func testResolverCannotUseControllerFromAnotherWindow() {
        let host = UIViewController()
        let firstWindow = UIWindow()
        firstWindow.rootViewController = host
        firstWindow.isHidden = false
        let otherWindow = UIWindow()
        let responderView = ForeignColorResponderView(presenter: host)
        let anchor = EventColorPickerAnchor()
        responderView.addSubview(anchor)
        otherWindow.addSubview(responderView)
        defer {
            anchor.invalidate()
            firstWindow.rootViewController = nil
            firstWindow.isHidden = true
            otherWindow.isHidden = true
        }
        XCTAssertTrue(host.view.window === firstWindow)
        XCTAssertTrue(anchor.window === otherWindow)
        XCTAssertNil(anchor.presentationController())
    }

    func testInvalidatedPendingRequestCannotPresentOrFinish() async {
        let host = ColorControllerPresentationSpy()
        let anchor = EventColorPickerAnchor()
        host.view.addSubview(anchor)
        var finishCount = 0
        anchor.onFinish = { _ in finishCount += 1 }
        anchor.wantsPresentation = true
        anchor.schedulePresentationUpdate()
        anchor.invalidate()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        await nextMainQueueTurn()
        XCTAssertEqual(host.requestCount, 0)
        XCTAssertEqual(finishCount, 0)
    }

    private func findAnchor(in view: UIView) -> EventColorPickerAnchor? {
        if let anchor = view as? EventColorPickerAnchor { return anchor }
        return view.subviews.lazy.compactMap { self.findAnchor(in: $0) }.first
    }

    private func nextMainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { continuation.resume() }
            }
        }
    }
}

private final class ColorControllerPresentationSpy: UIViewController {
    var dismissalInProgress = false
    var existingModal: UIViewController?
    private(set) var requestedController: UIViewController?
    private(set) var requestCount = 0
    override var isBeingDismissed: Bool { dismissalInProgress }
    override var presentedViewController: UIViewController? { existingModal }
    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        requestCount += 1
        requestedController = viewControllerToPresent
        completion?()
    }
}

private final class ColorHostingPresentationSpy: UIHostingController<EventColorPickerPresenter> {
    private(set) var requestedController: UIViewController?
    private(set) var requestCount = 0
    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        requestCount += 1
        requestedController = viewControllerToPresent
        completion?()
    }
}

private final class ForeignColorResponderView: UIView {
    private let presenter: UIViewController
    init(presenter: UIViewController) {
        self.presenter = presenter
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
    override var next: UIResponder? { presenter }
}
