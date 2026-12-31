import SwiftUI
import UIKit

struct EventColorPicker: View {
    @Binding var colorHex: String
    @State private var isChoosingCustomColor = false
    /// 2026-12-31に、見本の8色へ替えた。前の色を選んである予定とカテゴリは、その色のまま残る
    static let presets = ["#E8590C", "#F08C00", "#2F9E44", "#0C8599", "#1C7ED6", "#7048E8", "#D6336C", "#5C6B73"]
    private static let presetNames = ["オレンジ", "黄色", "緑", "青緑", "青", "紫", "ピンク", "灰色"]
    private static func name(of hex: String) -> String {
        presets.firstIndex(of: hex.uppercased()).map { presetNames[$0] } ?? "この8色以外の色"
    }
    var body: some View {
        VStack(alignment: .leading) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                ForEach(Self.presets, id: \.self) { hex in
                    let isSelected = hex == colorHex.uppercased()
                    Button {
                        Haptics.impact(.light)
                        colorHex = hex
                    } label: {
                        Circle().fill(Color(hex: hex)).frame(width: 34, height: 34)
                            .overlay { if isSelected { Image(systemName: "checkmark").foregroundStyle(Color.readableTextColor(onHex: hex)) } }
                            .overlay { Circle().inset(by: -4).strokeBorder(isSelected ? Color.appLeafText : .clear, lineWidth: 2) }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(Self.name(of: hex)).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            Button { isChoosingCustomColor = true } label: {
                HStack {
                    Text("自由に色を選ぶ")
                    Spacer()
                    Circle().fill(Color(hex: colorHex)).frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(Color.appOutline, lineWidth: 1))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.appInk)
            .accessibilityValue(Self.name(of: colorHex))
        }
        .background {
            EventColorPickerPresenter(isPresented: $isChoosingCustomColor, colorHex: $colorHex)
                .frame(width: 0, height: 0)
        }
    }
}

final class EventColorSelectionTransaction {
    enum FinishAction { case cancel, confirm, outside }

    private(set) var draft: UIColor
    private(set) var isFinished = false

    init(draft: UIColor) { self.draft = draft }

    func select(_ color: UIColor) {
        guard !isFinished else { return }
        draft = color
    }

    func finish(_ action: FinishAction, latestColor: () -> UIColor) -> UIColor? {
        guard !isFinished else { return nil }
        // End editing can synchronously notify the delegate, so close the transaction first.
        isFinished = true
        guard action != .cancel else { return nil }
        draft = latestColor()
        return draft
    }
}

struct EventColorPickerPresenter: UIViewRepresentable {
    @Binding var isPresented: Bool
    @Binding var colorHex: String

    func makeUIView(context: Context) -> EventColorPickerAnchor {
        EventColorPickerAnchor()
    }

    func updateUIView(_ view: EventColorPickerAnchor, context: Context) {
        view.wantsPresentation = isPresented
        view.colorHex = colorHex
        view.onFinish = { color in
            if let color { colorHex = Color(uiColor: color).opaqueSRGBHex }
            isPresented = false
        }
        view.schedulePresentationUpdate()
    }

    static func dismantleUIView(_ view: EventColorPickerAnchor, coordinator: ()) {
        view.invalidate()
    }
}

final class EventColorPickerAnchor: UIView {
    var wantsPresentation = false
    var colorHex = ""
    var onFinish: ((UIColor?) -> Void)?
    private var popup: EventColorPopupViewController?
    private var isActive = true

    override func didMoveToWindow() {
        super.didMoveToWindow()
        schedulePresentationUpdate()
    }

    func schedulePresentationUpdate() {
        // SwiftUI may call update while reconciling its hierarchy.
        DispatchQueue.main.async { [weak self] in self?.updatePresentation() }
    }

    private func updatePresentation() {
        guard isActive else { return }
        guard wantsPresentation else {
            popup?.finish(.cancel)
            return
        }
        guard popup == nil, let presenter = presentationController() else { return }
        let popup = EventColorPopupViewController(color: UIColor(Color(hex: colorHex))) { [weak self] color in
            guard let self, self.isActive else { return }
            self.wantsPresentation = false
            self.onFinish?(color)
        } onDismiss: { [weak self] in
            self?.popup = nil
        }
        self.popup = popup
        presenter.present(popup, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func presentationController() -> UIViewController? {
        guard let window else { return nil }
        var responder = next
        while let current = responder {
            if let controller = current as? UIViewController {
                guard controller.viewIfLoaded?.window === window else { return nil }
                var ancestor: UIViewController? = controller
                while let current = ancestor {
                    guard !current.isBeingDismissed, current.presentedViewController == nil else { return nil }
                    ancestor = current.parent
                }
                return controller
            }
            responder = current.next
        }
        return nil
    }

    func invalidate() {
        isActive = false
        onFinish = nil
        popup?.finish(.cancel)
    }
}

private final class EventColorPopupViewController: UIViewController, UIColorPickerViewControllerDelegate {
    private let picker = UIColorPickerViewController()
    private let transaction: EventColorSelectionTransaction
    private let onFinish: (UIColor?) -> Void
    private let onDismiss: () -> Void

    init(color: UIColor, onFinish: @escaping (UIColor?) -> Void, onDismiss: @escaping () -> Void) {
        transaction = EventColorSelectionTransaction(draft: color)
        self.onFinish = onFinish
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        isModalInPresentation = true
        picker.selectedColor = color
        picker.supportsAlpha = false
        picker.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityViewIsModal = true
        let outside = UIControl()
        outside.translatesAutoresizingMaskIntoConstraints = false
        outside.backgroundColor = UIColor(Color.appShadowTint).withAlphaComponent(0.4)
        outside.accessibilityLabel = "選択色を反映して色フォームを閉じる"
        outside.accessibilityTraits = .button
        outside.addTarget(self, action: #selector(commitOutside), for: .touchUpInside)
        view.addSubview(outside)

        let panel = UIView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.backgroundColor = UIColor(Color.appCard)
        panel.layer.cornerRadius = DesignTokens.cornerRadiusCard
        panel.clipsToBounds = true
        view.addSubview(panel)

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 8
        panel.addSubview(stack)
        let title = UILabel()
        title.text = "自由に色を選ぶ"
        title.font = AppTypeface.name(for: .semibold).flatMap { UIFont(name: $0, size: 17) }
            .map { UIFontMetrics(forTextStyle: .headline).scaledFont(for: $0) } ?? .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = UIColor(Color.appInk)
        title.numberOfLines = 0
        let cancel = UIButton(type: .system)
        cancel.setImage(UIImage(systemName: "xmark"), for: .normal)
        cancel.tintColor = UIColor(Color.appInk)
        cancel.accessibilityLabel = "色の選択を取り消す"
        cancel.addTarget(self, action: #selector(cancelSelection), for: .touchUpInside)
        NSLayoutConstraint.activate([
            cancel.widthAnchor.constraint(equalToConstant: 44),
            cancel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        let header = UIStackView(arrangedSubviews: [title, cancel])
        header.alignment = .center
        header.spacing = 8
        stack.addArrangedSubview(header)

        addChild(picker)
        picker.view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(picker.view)
        let confirm = UIButton(type: .system)
        var configuration = UIButton.Configuration.filled()
        configuration.title = "確定"
        configuration.baseBackgroundColor = UIColor(Color.appButton)
        configuration.baseForegroundColor = UIColor(Color.appButtonText)
        confirm.configuration = configuration
        confirm.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        confirm.addTarget(self, action: #selector(confirmSelection), for: .touchUpInside)
        stack.addArrangedSubview(confirm)
        header.setContentCompressionResistancePriority(.required, for: .vertical)
        confirm.setContentCompressionResistancePriority(.required, for: .vertical)
        picker.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let available = UILayoutGuide()
        view.addLayoutGuide(available)
        let preferredHeight = panel.heightAnchor.constraint(equalToConstant: 620)
        preferredHeight.priority = .defaultHigh
        let preferredWidth = panel.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -32)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            outside.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            outside.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            outside.topAnchor.constraint(equalTo: view.topAnchor),
            outside.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            available.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            available.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            panel.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: available.centerYAnchor),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            panel.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 400), preferredWidth,
            panel.topAnchor.constraint(greaterThanOrEqualTo: available.topAnchor, constant: 12),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: available.bottomAnchor, constant: -12), preferredHeight,
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: DesignTokens.spacingS),
            stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -DesignTokens.spacingS),
            stack.topAnchor.constraint(equalTo: panel.topAnchor, constant: DesignTokens.spacingS),
            stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -DesignTokens.spacingS)
        ])
        picker.didMove(toParent: self)
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if transaction.isFinished {
            dismissPopup()
        } else {
            becomeFirstResponder()
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelSelection))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }

    override func accessibilityPerformEscape() -> Bool {
        finish(.cancel)
        return true
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
        transaction.select(color)
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) { finish(.cancel) }
    @objc private func cancelSelection() { finish(.cancel) }
    @objc private func confirmSelection() { finish(.confirm) }
    @objc private func commitOutside() { finish(.outside) }

    func finish(_ action: EventColorSelectionTransaction.FinishAction) {
        guard !transaction.isFinished else { return }
        let editingView = view
        let picker = picker
        let color = transaction.finish(action) {
            editingView?.endEditing(true)
            return picker.selectedColor
        }
        onFinish(color)
        if !isBeingPresented { dismissPopup() }
    }

    private func dismissPopup() {
        guard presentingViewController != nil, !isBeingDismissed else { return }
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled, completion: onDismiss)
    }
}
