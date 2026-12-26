import SwiftUI
import AuthenticationServices

/// SCR-01 ログイン画面（FR-01）。
/// デザイン：「絵日記帳」— 日記帳の表紙を開く前の一瞬。中央に一筆の円相を置く。
struct LoginView: View {
    @ObservedObject var viewModel: AuthViewModel
    @State private var ensoProgress: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: DesignTokens.spacingXL) {
            Spacer()

            VStack(spacing: DesignTokens.spacingM) {
                EnsoShape(progress: ensoProgress)
                    .fill(Color.appLeaf)
                    .frame(width: 84, height: 84)

                Text("TimeManager")
                    .font(.appFont(.largeTitle, weight: .bold))
                    .foregroundStyle(Color.appInk)

                InkRule()
                    .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(width: 88, height: 3)

                Text("決めたことを、守れる自分に")
                    .font(.appFont(.subheadline, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }

            Spacer()

            VStack(spacing: DesignTokens.spacingS) {
                SignInWithAppleButton(.signIn) { _ in
                } onCompletion: { _ in
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 50)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton, style: .continuous))
                .appShadow(.raised)
                .allowsHitTesting(false)
                .overlay {
                    Button {
                        Task { await viewModel.signInWithApple() }
                    } label: {
                        Color.clear
                    }
                }

                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                        .font(.appFont(.footnote, weight: .regular))
                        .foregroundStyle(Color.appDuskText)
                    Button("再試行") {
                        Task { await viewModel.signInWithApple() }
                    }
                    .font(.appFont(.footnote))
                    .foregroundStyle(Color.appLeafText)
                }
            }
            .padding(.horizontal, DesignTokens.spacingXL)
            .padding(.bottom, DesignTokens.spacingXL + 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appPaper.ignoresSafeArea())
        .overlay {
            if viewModel.isSigningIn {
                ProgressView()
                    .tint(Color.appLeafText)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusButton))
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 1.3).delay(0.2)) {
                ensoProgress = 0.86
            }
        }
    }
}

#Preview("通常") {
    LoginView(viewModel: AuthViewModel())
}

#Preview("ローディング") {
    let viewModel = AuthViewModel()
    viewModel.isSigningIn = true
    return LoginView(viewModel: viewModel)
}

#Preview("エラー") {
    let viewModel = AuthViewModel()
    viewModel.errorMessage = "ログインに失敗しました。もう一度お試しください。"
    return LoginView(viewModel: viewModel)
}

#Preview("ダークモード") {
    LoginView(viewModel: AuthViewModel())
        .preferredColorScheme(.dark)
}
