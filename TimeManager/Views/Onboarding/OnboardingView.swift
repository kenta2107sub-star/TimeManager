import SwiftUI

/// SCR-02 オンボーディング画面（FR-02）。
/// デザイン：「絵日記帳」— 日記帳の最初のページを開くイメージ。
struct OnboardingView: View {
    let onFinish: () -> Void

    @State private var showScheduleForm = false

    var body: some View {
        VStack(spacing: DesignTokens.spacingL) {
            Spacer()

            InkRule()
                .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .frame(width: 60, height: 3)

            VStack(spacing: DesignTokens.spacingS) {
                Image(systemName: "sparkles")
                    .font(.system(size: 36))
                    .foregroundStyle(Color.appLeaf)
                Text("TimeManagerへようこそ")
                    .font(.appFont(.title2, weight: .bold))
                    .foregroundStyle(Color.appInk)
                Text("まずは1つ、毎日の習慣を\n登録してみましょう")
                    .font(.appFont(.body, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
                    .multilineTextAlignment(.center)
            }

            Button {
                Haptics.impact()
                showScheduleForm = true
            } label: {
                Text("スケジュールを登録する")
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, DesignTokens.spacingXL)
            .padding(.top, DesignTokens.spacingM)

            Button("あとで登録する") {
                onFinish()
            }
            .font(.appFont(.footnote, weight: .regular))
            .foregroundStyle(Color.appInkMuted)

            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appPaper.ignoresSafeArea())
        .sheet(isPresented: $showScheduleForm) {
            ScheduleNewDestination {
                showScheduleForm = false
                onFinish()
            }
        }
    }
}

#Preview {
    OnboardingView(onFinish: {})
}

#Preview("ダークモード") {
    OnboardingView(onFinish: {})
        .preferredColorScheme(.dark)
}
