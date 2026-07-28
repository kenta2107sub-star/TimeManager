import SwiftUI

/// 画面遷移図「設定 → カテゴリ管理」の起点となる画面。basic_design.mdにSCR-IDの割り当てはないが、
/// SCR-03のタブバー構成上、カテゴリ管理への導線として必要なため最小構成で用意する。
struct SettingsView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel

    var body: some View {
        List {
            NavigationLink {
                CategoryManagementView()
            } label: {
                Label {
                    Text("カテゴリ管理")
                        .font(.appFont(.body, weight: .regular))
                        .foregroundStyle(Color.appInk)
                } icon: {
                    Image(systemName: "tag")
                        .foregroundStyle(Color.appLeafText)
                }
            }
            .listRowBackground(Color.appCard)

            // テスト用（設計書に定義されたFRではない）：初回ログイン状態に戻して動作確認するための一時的な導線
            Section("テスト用") {
                Button("サインアウト", role: .destructive) {
                    authViewModel.signOut()
                }
                .listRowBackground(Color.appCard)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("設定")
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environmentObject(AuthViewModel())
}
