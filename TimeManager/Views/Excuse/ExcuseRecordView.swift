import SwiftUI

/// SCR-09 言い訳記録画面（FR-15）。
/// デザイン：「絵日記帳」— 朱書きで問いかける形式。選択中の理由は朱で塗りつぶす。
/// 2026-08-12：マスコット「朱筆先生」（`SenseiFace`）とその名乗りキャッチは廃止した（下記参照）。
struct ExcuseRecordView: View {
    @ObservedObject var viewModel: ExcuseViewModel

    var body: some View {
        if let target = viewModel.currentTarget {
            ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.spacingL) {
                if viewModel.pendingTargets.count > 1 || viewModel.previousTarget != nil {
                    HStack {
                        if viewModel.pendingTargets.count > 1 {
                            Text("あと\(viewModel.pendingTargets.count)件").foregroundStyle(Color.appInkMuted)
                        }
                        Spacer()
                        if viewModel.previousTarget != nil {
                            Button("1つ前を選び直す") { viewModel.redoPrevious() }.buttonStyle(TextButtonStyle())
                        }
                    }
                    .font(.appFont(.subheadline, weight: .bold))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.scheduleTitle(for: target)).font(.appFont(.title2, weight: .bold)).foregroundStyle(Color.appInk)
                        .accessibilityAddTraits(.isHeader)
                    Text(viewModel.displayDate(for: target)).font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    Text("できなかった理由を教えてください").font(.appFont(.body, weight: .regular)).foregroundStyle(Color.appInk)
                        .padding(.top, 8)
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: DesignTokens.spacingS) {
                    ForEach(ExcuseReason.allCases, id: \.self) { reason in
                        let isSelected = viewModel.selectedReason == reason
                        Button {
                            Haptics.impact()
                            viewModel.choose(reason)
                        } label: {
                            HStack(spacing: 8) {
                                if isSelected { Image(systemName: "checkmark").accessibilityHidden(true) }
                                Text(reason.label)
                            }
                                .font(.appFont(.body, weight: isSelected ? .bold : .regular))
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(isSelected ? Color.appButton : Color.appCard)
                                .foregroundStyle(isSelected ? Color.appButtonText : Color.appInk)
                                .overlay {
                                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous)
                                        .strokeBorder(isSelected ? Color.clear : Color.appOutline, lineWidth: 1)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous))
                                .appShadow(isSelected ? .raised : .soft)
                        }
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .animation(DesignTokens.completionAnimation, value: viewModel.selectedReason)
                    }
                }

                if viewModel.selectedReason == .other {
                    // エラーは入力欄の上に置く。下に置くとキーボードと「記録する」に隠れる
                    VStack(alignment: .leading, spacing: 4) {
                        if let errorMessage = viewModel.validationErrorMessage {
                            FormErrorText(message: errorMessage)
                        }
                        TextField("理由を入力してください", text: $viewModel.reasonNote, axis: .vertical)
                            .lineLimit(3...6)
                            .textFieldStyle(InkUnderlineTextFieldStyle(isMultiline: true))
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.appPaper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                // ほかの理由は、押した時点で記録する
                if viewModel.selectedReason == .other {
                    SaveBar(title: "記録する", isBusy: viewModel.isSaving) { viewModel.recordCurrent() }
                }
            }
            .navigationTitle("できなかった理由")
            .disabled(viewModel.isSaving)
            .safeAreaInset(edge: .top) {
                if viewModel.saveFailed {
                    OperationResultBanner(message: "理由を記録できませんでした", isError: true, retry: { viewModel.recordCurrent() },
                                          dismiss: { viewModel.postpone() }, dismissTitle: "あとで")
                        .padding(.horizontal)
                } else if viewModel.savedPrevious {
                    OperationResultBanner(message: "前の予定の理由を記録しました")
                        .padding(.horizontal)
                        .onAppear { UIAccessibility.post(notification: .announcement, argument: "前の予定の理由を記録しました") }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

#Preview("1件目") {
    NavigationStack {
        ExcuseRecordView(viewModel: ExcuseViewModel())
    }
}

#Preview("その他選択・バリデーションエラー") {
    let viewModel = ExcuseViewModel()
    viewModel.selectReason(.other)
    viewModel.recordCurrent()
    return NavigationStack {
        ExcuseRecordView(viewModel: viewModel)
    }
}

#Preview("ダークモード") {
    NavigationStack {
        ExcuseRecordView(viewModel: ExcuseViewModel())
    }
    .preferredColorScheme(.dark)
}
