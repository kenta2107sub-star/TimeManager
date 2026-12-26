import SwiftUI
import UIKit

/// スクリーンタイムの許可が外れていることの知らせと、戻した後の案内（詳細設計14-5）。ホームの一番上に出す。
/// 一度も許可していない場合は何も出さない
struct AppLockAccessNotice: View {
    @ObservedObject private var service: ScreenTimeService
    @State private var isShowingGuide = false
    /// 案内を閉じた日。戻した日の間だけ出す
    @AppStorage("appLockGuideDismissedOn") private var dismissedOn = ""

    @MainActor
    init(service: ScreenTimeService? = nil) { self.service = service ?? .shared }

    var body: some View {
        let log = service.revocationLog
        if log.isRevoked {
            VStack(alignment: .leading, spacing: 8) {
                Text("アプリロックが外れています").font(.appFont(.headline, weight: .bold)).foregroundStyle(Color.appDuskText)
                Text("スクリーンタイムの許可がオフです。戻すまで、すべてのロックが効きません。開いた画面で、スクリーンタイムの項目をオンにしてください。")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInk)
                Button("許可を戻す") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .padding(14)
            .background(Color.appDuskText.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.bottom, 16)
        } else if let restored = log.restoredOn, restored == Date().dateKey, dismissedOn != restored {
            VStack(alignment: .leading, spacing: 8) {
                Label("ロックを戻しました。「遅れた分を引く」枠は、明日の上限から未実施1回分を引きます", systemImage: "checkmark.circle.fill")
                    .font(.appFont(.footnote, weight: .bold)).foregroundStyle(Color.appLeafText)
                Text("iPhoneのスクリーンタイムに専用の暗証番号をかけ、信頼できる人に預けると、自分では外しにくくなります。")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInk)
                HStack {
                    Button("設定のしかたを見る") { isShowingGuide = true }
                        .foregroundStyle(Color.appLeafText)
                    Spacer()
                    Button("閉じる") { dismissedOn = restored }.foregroundStyle(Color.appInkMuted)
                }
                .font(.appFont(.footnote, weight: .bold))
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
            .padding(14)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.bottom, 16)
            .sheet(isPresented: $isShowingGuide) { AppLockPasscodeGuide() }
        }
    }
}

/// iPhoneの設定で、許可を外しにくくする方法の案内。項目名と効き方はiOSの版で変わるため、断定しない
private struct AppLockPasscodeGuide: View {
    @Environment(\.dismiss) private var dismiss

    private let steps = [
        "iPhoneの「設定」→「スクリーンタイム」を開き、スクリーンタイムの設定をロックする項目を選ぶ",
        "iPhoneのロック解除とは別の番号を、家族や友人に決めてもらう",
        "番号を紙に書いて、その人に預かってもらう",
        "TimeManagerの許可をオフにしようとして、番号を聞かれることを確かめる"
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)").font(.appFont(.body, weight: .bold)).foregroundStyle(Color.appLeafText)
                            Text(step).font(.appFont(.body, weight: .regular)).foregroundStyle(Color.appInk)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    Text("番号を忘れると、iPhoneの初期化が必要になることがあります。必ず控えを残してください。番号を聞かれるかどうかは、iOSの版によって変わります。")
                        .foregroundStyle(Color.appInkMuted)
                }
                .listRowBackground(Color.appCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("外しにくくする方法")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }.foregroundStyle(Color.appInkMuted)
                }
            }
        }
    }
}
