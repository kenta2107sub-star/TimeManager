import SwiftUI

/// SCR-11 設定画面（FR-11導線・FR-23遅れ時間の計算方法設定）。
/// 2026-07-29：アプリ利用制限（FR-22）はSCR-12「アプリロック」画面へ移動したため、この画面は
/// カテゴリ管理への導線のみを持つ元の姿のまま（本コードは元々FR-22実装前だったため変更不要）。
/// 2026-08-01：FR-23（遅れ時間の計算方法設定）を追加。同日中に、①変更前の確認モーダル、
/// ②「今日ぶんは変更不可・編集は翌日0:00から反映」（FR-22の`ScreenTimeSettings`と同じ
/// active/draftパターン）、③常時表示の説明文、の3点を追加。あわせて`List`+`Section`＋
/// `.listRowBackground(Color.appCard)`という、SCR-12（アプリロック画面）と同じ構成・書式に
/// 統一した（「UIに統一感がない」との指摘のため）。
struct SettingsView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @ObservedObject private var service: FirestoreService

    /// Pickerが表示する値（確定前の一時状態を含む）。確定後は`DelayCalculationMode.draft`と一致する
    @State private var selectedMode: DelayCalculationMode
    /// 確認モーダルの表示トリガー。非nilの間、選択しようとしている値を保持する
    @State private var pendingMode: DelayCalculationMode?
    @State private var savedScheduleApply: SavedScheduleApplyViewModel?

    init(service: FirestoreService = .shared) {
        self.service = service
        _selectedMode = State(initialValue: service.isMemoryOnly ? .endTimeOnly : DelayCalculationMode.draft)
    }

    var body: some View {
        List {
            Section(titled: "時間の予定") {
                Button {
                    guard let ownerID = service.privateEventOwnerID else { return }
                    savedScheduleApply = SavedScheduleApplyViewModel(service: service, ownerID: ownerID)
                } label: {
                    Label("いつもの日を適用", systemImage: "bookmark")
                        .foregroundStyle(Color.appInk)
                }
                .disabled(service.privateEventOwnerID == nil)
            }
            .listRowBackground(Color.appCard)

            if !service.isMemoryOnly { accountSettings }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("設定")
        .sheet(item: $savedScheduleApply) { model in
            ApplySavedScheduleSheet(service: service, model: model, onSuccess: OperationBanner.success)
        }
        .alert(
            "計算方法を変更しますか？",
            isPresented: Binding(
                get: { pendingMode != nil },
                set: { if !$0 { pendingMode = nil } }
            )
        ) {
            Button("やめる", role: .cancel) {
                selectedMode = DelayCalculationMode.draft
                pendingMode = nil
            }
            Button("変更する") {
                if let pendingMode {
                    Haptics.impact()
                    DelayCalculationMode.draft = pendingMode
                }
                pendingMode = nil
            }
        } message: {
            Text("「\(pendingMode?.label ?? "")」に変更します。変更は本日には反映されず、明日0:00から適用されます")
        }
    }

    @ViewBuilder
    private var accountSettings: some View {
            Section(titled: "約束") {
                NavigationLink {
                    BarcodeItemsView(service: service)
                } label: {
                    Label {
                        Text("バーコード")
                            .font(.appFont(.body, weight: .regular))
                            .foregroundStyle(Color.appInk)
                    } icon: {
                        Image(systemName: "barcode.viewfinder")
                            .foregroundStyle(Color.appLeafText)
                    }
                }
            }
            .listRowBackground(Color.appCard)

            Section(titled: "カテゴリ") {
                NavigationLink {
                    CategoryManagementView()
                } label: {
                    Label {
                        Text("絵と色")
                            .font(.appFont(.body, weight: .regular))
                            .foregroundStyle(Color.appInk)
                    } icon: {
                        Image(systemName: "tag")
                            .foregroundStyle(Color.appLeafText)
                    }
                }
            }
            .listRowBackground(Color.appCard)

            Section {
                Picker("遅れ時間の計算方法", selection: $selectedMode) {
                    ForEach(DelayCalculationMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: selectedMode) { newValue in
                    guard newValue != DelayCalculationMode.draft else { return }
                    pendingMode = newValue
                }
            } header: {
                Text("実施記録").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
            } footer: {
                Text(delayModeFooterText)
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
            }
            .listRowBackground(Color.appCard)

            // テスト用（設計書に定義されたFRではない）：初回ログイン状態に戻して動作確認するための一時的な導線
            Section(titled: "テスト用") {
                Button("サインアウト", role: .destructive) {
                    authViewModel.signOut()
                }
                .foregroundStyle(Color.appDestructive)
            }
            .listRowBackground(Color.appCard)
    }

    /// 実施記録セクションのfooterに常時表示する説明文（2026-08-01追加）。
    /// active（今日実際に使われている値）とdraft（選択中の値）が異なる場合は
    /// 「本日はX、明日からY」という昇格待ちの状態を明示する
    private var delayModeFooterText: String {
        let active = DelayCalculationMode.current
        let draft = DelayCalculationMode.draft
        if active == draft {
            return "変更すると翌日0:00から適用されます"
        } else {
            return "本日は「\(active.label)」で計算しています。明日0:00から「\(draft.label)」に切り替わります"
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environmentObject(AuthViewModel())
}
