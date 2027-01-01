import SwiftUI
import UIKit

/// 約束で読む物の登録（FR-30）。読んでから名前を付ける
struct BarcodeRegisterView: View {
    /// 登録済みの物。同じ物を読んだら、名前を入れておく
    let items: [PromiseCode]
    let onSave: (PromiseCode) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var reader = BarcodeReader()
    @State private var scanned: PromiseCode?
    @State private var name = ""
    @State private var hasSeveral = false
    @FocusState private var isNameFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.spacingM) {
                    if let scanned {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.appLeafText).accessibilityHidden(true)
                            Text(items.contains(where: scanned.isSameItem) ? "登録済みの物です。名前を変えられます" : "読み取りました")
                                .font(.appFont(.body, weight: .bold)).foregroundStyle(Color.appInk)
                        }
                        TextField("名前（例：歯磨き粉）", text: $name)
                            .textFieldStyle(InkUnderlineTextFieldStyle())
                            .focused($isNameFocused)
                            .accessibilityLabel("物の名前")
                            .onChange(of: name) { value in
                                if value.count > PromiseCode.nameLimit { name = String(value.prefix(PromiseCode.nameLimit)) }
                            }
                        Button("読み直す") {
                            self.scanned = nil
                            reader.start()
                        }
                        .buttonStyle(TextButtonStyle())
                    } else if reader.state == .denied || reader.state == .unavailable {
                        FormErrorText(message: reader.state == .denied ? "カメラを使えません。設定で許可すると、登録できます" : "このiPhoneのカメラを使えません")
                        if reader.state == .denied {
                            Button("設定を開く") { CameraSettings.open() }.buttonStyle(TextButtonStyle())
                        }
                    } else {
                        Text("約束を始めるときに読む物の、バーコードを写してください")
                            .font(.appFont(.body, weight: .bold)).foregroundStyle(Color.appInk).fixedSize(horizontal: false, vertical: true)
                        BarcodeCameraView(reader: reader)
                        if hasSeveral { FormErrorText(message: "2つ以上写っています。1つだけ写してください") }
                        Text("洗面所の歯磨き粉など、そこまで行かないと読めない物が向いています")
                            .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(DesignTokens.spacingM)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if let scanned {
                    SaveBar(title: "登録", isDisabled: trimmedName.isEmpty) {
                        onSave(PromiseCode(name: trimmedName, kind: scanned.kind, value: scanned.value))
                        dismiss()
                    }
                }
            }
            .navigationTitle("物を登録")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }.foregroundStyle(Color.appInkMuted)
                }
            }
        }
        .tint(Color.appLeafText)
        .onAppear {
            reader.onRead = read
            reader.start()
        }
        .onDisappear { reader.stop() }
    }

    private func read(_ codes: [BarcodeReader.Code]) {
        guard scanned == nil else { return }
        // 箱に2種類のコードがあるときなど、どれを登録するか分からないまま決めない
        guard Set(codes).count == 1, let read = codes.first else { hasSeveral = true; return }
        hasSeveral = false
        let code = PromiseCode(name: "", kind: read.kind, value: read.value)
        scanned = code
        name = items.first(where: code.isSameItem)?.name ?? ""
        reader.stop()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: "読み取りました。名前を入れてください")
        isNameFocused = true
    }
}

/// 設定の「バーコード」。登録した物の一覧
struct BarcodeItemsView: View {
    @ObservedObject var service: FirestoreService
    @ObservedObject private var store = BarcodeStore.shared
    @State private var isRegistering = false
    @State private var deleting: PromiseCode?
    @State private var isBusy = false
    @State private var error: String?

    init(service: FirestoreService = .shared) { self.service = service }

    var body: some View {
        let ownerID = service.privateEventOwnerID ?? ""
        let items = store.items(ownerID: ownerID, schedules: service.schedules)
        List {
            Section {
                if let error { FormErrorText(message: error) }
                if items.isEmpty {
                    Text("まだ登録していません").font(.appFont(.body, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
                ForEach(items, id: \.self) { item in row(item) }
                Button { isRegistering = true } label: {
                    HStack(spacing: 6) { Image(systemName: "plus").accessibilityHidden(true); Text("物を登録") }
                }
                .buttonStyle(TextButtonStyle())
            } footer: {
                Text("登録した物は、予定の設定の「バーコード」で選べます。この一覧は、このiPhoneの中だけに保存します。")
                    .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
            }
            .listRowBackground(Color.appCard)
        }
        .disabled(isBusy)
        .scrollContentBackground(.hidden)
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("バーコード")
        .sheet(isPresented: $isRegistering) {
            BarcodeRegisterView(items: items) { store.add($0, ownerID: ownerID) }
        }
        .confirmationDialog("「\(deleting?.name ?? "")」を削除しますか？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { item in
            Button("削除", role: .destructive) { delete(item, ownerID: ownerID) }
            Button("やめる", role: .cancel) {}
        } message: { item in
            let note = deletionNote(item)
            if !note.isEmpty { Text(note) }
        }
    }

    private func deletionNote(_ item: PromiseCode) -> String {
        let isReadToday = service.schedules(on: Date()).contains { $0.promiseSupport.code?.isSameItem(as: item) == true }
        return (users(of: item).map { "\($0)で使っています。明日から、読まずに始められるようになります。" } ?? "")
            + (isReadToday ? "前からある約束は、今日はこれまでどおり読みます。" : "")
    }

    /// 明日から先の約束で使っていれば、その名前。なければ`nil`
    private func users(of item: PromiseCode) -> String? {
        let titles = service.schedules.filter { BarcodeStore.isUsed(item, by: [$0]) }.map(\.title)
        return titles.first.map { "「\($0)」" + (titles.count > 1 ? "ほか\(titles.count - 1)件" : "") }
    }

    /// 使っている約束から先に外す。外せなければ、一覧に残してもう一度押せるようにする
    private func delete(_ item: PromiseCode, ownerID: String) {
        guard !isBusy else { return }
        isBusy = true
        error = nil
        Task {
            defer { isBusy = false }
            do {
                if try await service.stopReading(item, ownerID: ownerID) { store.remove(item, ownerID: ownerID) }
            } catch {
                self.error = "削除できませんでした。もう一度お試しください"
            }
        }
    }

    private func row(_ item: PromiseCode) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.appFont(.body, weight: .regular)).foregroundStyle(Color.appInk)
                if let users = users(of: item) {
                    Text(users + "で使用中").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                }
            }
            Spacer(minLength: 0)
            Button("削除") { deleting = item }.buttonStyle(TextButtonStyle(color: .appDestructive))
                .accessibilityLabel("\(item.name)を削除")
        }
        .frame(minHeight: 44)
    }
}

/// 予定の設定の「バーコード」で、始めるときに読む物を選ぶ
struct StartCodeOptions: View {
    @Binding var code: PromiseCode?
    @ObservedObject var service: FirestoreService
    @ObservedObject private var store = BarcodeStore.shared
    @State private var isRegistering = false
    @ScaledMetric(relativeTo: .subheadline) private var minimumWidth: CGFloat = 100

    init(code: Binding<PromiseCode?>, service: FirestoreService) {
        _code = code
        self.service = service
    }

    var body: some View {
        let ownerID = service.privateEventOwnerID ?? ""
        // 保存していない選択も、一覧に出し続ける
        let saved = store.items(ownerID: ownerID, schedules: service.schedules)
        let items = saved + [code].compactMap { $0 }.filter { current in !saved.contains(where: current.isSameItem) }
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 8)], spacing: 8) {
                ForEach(items, id: \.self) { item in
                    ChoiceCard(systemName: "barcode", title: item.name, isSelected: code?.isSameItem(as: item) == true) { code = item }
                }
                ChoiceCard(systemName: "plus", title: "追加", isSelected: false) { isRegistering = true }
                    .accessibilityLabel("物を登録")
            }
            Text("始めるときに、選んだ物のバーコードを読みます。読めないときは、60秒待つと始められます。")
                .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $isRegistering) {
            BarcodeRegisterView(items: items) { item in
                store.add(item, ownerID: ownerID)
                code = item
            }
        }
    }
}
