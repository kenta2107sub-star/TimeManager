import SwiftUI

/// SCR-13 約束の変更（FR-32・基本設計12-1）。約束を直して「保存」を押すと出る。
/// 「今日」と「明日から」を並べ、変わる所だけ赤くする
struct PromiseChangeView: View {
    @ObservedObject var viewModel: ScheduleFormViewModel
    let onSave: (EditScope) -> Void
    let onDelete: () -> Void

    @StateObject private var switches = PromiseSwitches()
    @State private var isConfirmingDelete = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if let summary = viewModel.changeSummary {
                        comparison(summary)
                        Text(summary.message)
                            .font(.appFont(.subheadline)).foregroundStyle(Color.appLeafText)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        if !summary.details.isEmpty { details(summary.details) }
                    }
                    buttons
                }
                .padding(16)
            }
            .disabled(viewModel.isSaving)
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle(viewModel.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .foregroundStyle(Color.appInkMuted).accessibilityLabel("入力に戻る").disabled(viewModel.isSaving)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    // 上に置くと、画面の外に出て気づけない。この画面で直せない欄の誤りも、理由はここに出す
                    ForEach(inputErrors, id: \.self) { FormErrorText(message: $0).padding(.horizontal, 16).padding(.top, 8) }
                    if viewModel.offersSingleOccurrenceInReview {
                        if viewModel.singleOccurrenceSkipsLock {
                            Text(ScheduleFormViewModel.skipsLockMessage).font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appDuskText)
                                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.top, 8)
                        }
                        Button(viewModel.singleScopeLabel) { onSave(.thisOnly) }.buttonStyle(TextButtonStyle(fillsWidth: true)).disabled(viewModel.isSaving)
                    }
                    SaveBar(isBusy: viewModel.isSaving, isDisabled: viewModel.businessDaysError != nil) { onSave(.all) }
                }
                .background(Color.appPaper)
            }
        }
        .tint(Color.appLeafText)
        .interactiveDismissDisabled(viewModel.isSaving)
        .onChange(of: inputErrors) { errors in
            if let first = errors.first { UIAccessibility.post(notification: .announcement, argument: first) }
        }
        .sheet(item: $switches.option) { PromiseOptionSheet(option: $0, viewModel: viewModel) }
        .confirmationDialog("明日から削除しますか？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("明日から削除", role: .destructive, action: onDelete)
            Button("やめる", role: .cancel) {}
        } message: {
            Text("今日の約束は残ります。過去の回と成績も残ります。")
        }
    }

    private var inputErrors: [String] {
        [ScheduleFormField.lock, .endTime, .weekdays, .title, .category].compactMap { viewModel.validationErrors[$0] }
    }

    // MARK: - 今日と明日から

    private func comparison(_ summary: PromiseChangeSummary) -> some View {
        // 文字を大きくしたときは縦に並べる
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            side("今日", symbol: "lock", summary.today, comparedTo: nil)
                .background(Color.appInkFaint.opacity(0.5), in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
            Image(systemName: isLarge ? "arrow.down" : "arrow.right").font(.system(size: 20, weight: .medium)).foregroundStyle(Color.appLeafText)
                .accessibilityHidden(true)
            side("明日から", symbol: nil, summary.tomorrow, comparedTo: summary.today)
                .softCard(cornerRadius: DesignTokens.cornerRadiusMedium)
                .overlay {
                    if summary.changesLater {
                        RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous).strokeBorder(Color.appLeaf, lineWidth: 3)
                    }
                }
        }
    }

    private func side(_ title: String, symbol: String?, _ value: PromiseChangeSummary.Side, comparedTo old: PromiseChangeSummary.Side?) -> some View {
        func color(_ isChanged: Bool, _ normal: Color) -> Color { isChanged ? .appDuskText : normal }
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15)).accessibilityHidden(true) }
                Text(title).font(.appFont(.callout))
            }
            .foregroundStyle(Color.appInk)
            Text(value.start).font(.appFont(.title, weight: .medium).monospacedDigit()).foregroundStyle(color(old.map { $0.start != value.start } ?? false, .appInk))
            Text("→ \(value.end)").font(.appFont(.subheadline).monospacedDigit()).foregroundStyle(color(old.map { $0.end != value.end } ?? false, .appInkMuted))
            Text(value.days).font(.appFont(.footnote)).foregroundStyle(color(old.map { $0.days != value.days } ?? false, .appInkMuted))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                help("bell", isOn: value.notifies, isChanged: old.map { $0.notifies != value.notifies } ?? false)
                help("barcode.viewfinder", isOn: value.needsCode, isChanged: old.map { $0.needsCode != value.needsCode } ?? false)
                help("lock", isOn: value.locksApps, isChanged: old.map { $0.locksApps != value.locksApps } ?? false)
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 12).padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)、\(value.start)から\(value.end)、\(value.days)。知らせる\(value.notifies ? "あり" : "なし")、"
            + "バーコード\(value.needsCode ? "あり" : "なし")、アプリ休み\(value.locksApps ? "あり" : "なし")")
    }

    private func help(_ symbol: String, isOn: Bool, isChanged: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(isOn ? Color.appLeafText : .appOutline)
            .frame(width: 36, height: 36)
            .background(isOn ? Color.appLeafFaint : .clear, in: shape)
            .overlay {
                if isChanged {
                    shape.strokeBorder(Color.appDuskText, lineWidth: 2.5)
                } else if !isOn {
                    shape.strokeBorder(Color.appOutline, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
    }

    private func details(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.appFont(.subheadline)).foregroundStyle(Color.appDuskText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard()
    }

    // MARK: - 直すボタン

    @ViewBuilder
    private var buttons: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        LazyVGrid(columns: columns, spacing: 10) {
            BigTile(systemName: "clock", title: "時間") { switches.option = .time }
            if viewModel.isProtectedTime {
                toggle("bell", "知らせる", isOn: viewModel.notifies) { viewModel.toggleNotifies() }
                toggle("barcode.viewfinder", "バーコード", isOn: viewModel.code != nil) { switches.toggleCode(viewModel) }
                toggle("lock", "アプリ休み", isOn: viewModel.lock != nil) { switches.toggleLock(viewModel) }
            } else {
                BigTile(systemName: "circle.circle", title: "約束に戻す") { viewModel.isProtectedTime = true }
            }
            BigTile(systemName: "arrow.uturn.backward", title: "元に戻す") { viewModel.revert() }
            BigTile(systemName: "trash", title: "削除", isDestructive: true) { isConfirmingDelete = true }
        }
        PromiseLockNotice(viewModel: viewModel, switches: switches, showsInputError: false).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ symbol: String, _ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        BigTile(systemName: symbol, title: title, mark: isOn ? .on : nil, action: action)
            .accessibilityValue(isOn ? "オン" : "オフ")
    }
}
