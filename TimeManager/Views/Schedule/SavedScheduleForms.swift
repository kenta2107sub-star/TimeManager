import SwiftUI

struct SavedScheduleSnapshot: Identifiable {
    let id = UUID()
    let ownerID: String
    let rows: [SavedScheduleRow]
    let date: Date

    init(ownerID: String, rows: [SavedScheduleRow], date: Date = Date()) {
        self.ownerID = ownerID
        self.rows = rows
        self.date = date
    }
}

/// カレンダーの日の予定に名前を付けて、「いつもの日」にする
@MainActor
struct SaveScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var service: FirestoreService
    let snapshot: SavedScheduleSnapshot
    var onSuccess: (String) -> Void = { _ in }

    @State private var name = ""
    @State private var request: SavedSchedule?
    @State private var nameError = false
    @State private var saveError: String?
    @State private var isSaving = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("名前　例：仕事の日", text: $name).font(.appFont(.body))
                        .accessibilityLabel("いつもの日の名前")
                        .accessibilityIdentifier("savedScheduleName")
                        .focused($nameFocused)
                        .onChange(of: name) { _ in nameError = false }
                        .frame(minHeight: 44).settingCard()
                    if nameError { FormErrorText(message: "名前を入れてください。例：仕事の日") }
                    Text("\(SavedScheduleApplyViewModel.dateLabel(snapshot.date, includeWeekday: true))の予定 \(snapshot.rows.count)件")
                        .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).padding(.top, 6)
                    if snapshot.rows.isEmpty {
                        Text("この日に始まる時間の予定がありません").font(.appFont(.subheadline, weight: .regular)).foregroundStyle(Color.appInkMuted)
                            .frame(maxWidth: .infinity, minHeight: 66).settingCard()
                    } else {
                        DayTable(rows: DayTableRow.sorted(snapshot.rows.map { DayTableRow($0) }), colorHex: service.colorHex).settingCard()
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                SaveBar(isBusy: isSaving, isDisabled: snapshot.rows.isEmpty) { Task { await save() } }
            }
            .navigationTitle("いつもの日にする")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let saveError {
                    OperationResultBanner(message: saveError, isError: true, retry: {
                        Task { await save() }
                    }, dismiss: { self.saveError = nil })
                    .padding(.horizontal).padding(.vertical, 8)
                }
            }
            .disabled(isSaving)
        }
        .tint(Color.appLeafText)
        .modifier(OperationAppearance())
        .interactiveDismissDisabled(isSaving)
    }

    private func save() async {
        guard !isSaving, !snapshot.rows.isEmpty, service.privateEventOwnerID == snapshot.ownerID else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            nameError = true
            nameFocused = true
            return
        }
        let command = request.flatMap { $0.name == trimmed ? $0 : nil }
            ?? SavedSchedule(id: UUID().uuidString, name: trimmed, rows: snapshot.rows)
        request = command
        saveError = nil
        isSaving = true
        defer { isSaving = false }
        do {
            try await service.saveSavedSchedule(command, ownerID: snapshot.ownerID)
            guard service.privateEventOwnerID == snapshot.ownerID else { return }
            dismiss()
            onSuccess("「\(command.name)」を保存しました")
        } catch {
            guard service.privateEventOwnerID == snapshot.ownerID else { return }
            saveError = "いつもの日を保存できませんでした。もう一度お試しください"
        }
    }
}

/// カレンダーから「いつもの日」を選んで、その日に入れる画面
struct ApplySavedDaySheet: View {
    @ObservedObject var service: FirestoreService
    let ownerID: String
    let date: Date
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SavedDaysView(service: service, ownerID: ownerID, fixedDate: date) { dismiss() }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.foregroundStyle(Color.appInkMuted).accessibilityLabel("やめる")
                    }
                }
        }
        .tint(Color.appLeafText)
    }
}
