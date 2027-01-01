import WidgetKit
import SwiftUI
import AppIntents

/// WG-01（FR-20）：iOSホーム画面に常時配置できるウィジェット。当日のスケジュール一覧を
/// SCR-03（ホーム画面）と同じ「絵日記帳」デザイン（空の挿絵・「誓」印・一日の糸）で表示する。
/// Widget ExtensionはFirebase非依存のため、App Group共有コンテナ（`WidgetDataBridge`参照）
/// 経由でメインアプリから渡されたデータのみを表示する。Medium・Largeサイズに対応。
struct TodayScheduleEntry: TimelineEntry {
    let date: Date
    let schedules: [WidgetScheduleEntry]
}

struct TodayScheduleProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayScheduleEntry {
        TodayScheduleEntry(date: Date(), schedules: [
            WidgetScheduleEntry(
                scheduleId: "placeholder",
                dateKey: Date().dateKey,
                startTime: "07:00",
                endTime: "07:30",
                title: "読書",
                isProtectedTime: false,
                recordStatus: .notStarted,
                actualStartAt: nil,
                actualEndAt: nil
            )
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayScheduleEntry) -> Void) {
        let now = Date()
        completion(TodayScheduleEntry(date: now, schedules: Self.loadSchedules().filter { $0.isShown(at: now) }))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayScheduleEntry>) -> Void) {
        // 0時と予定の終わりに表示を切り替える。中身の更新は、メインアプリと記録ボタンからの
        // WidgetCenter.reloadTimelines呼び出しに依存する（detailed_design.md 6-3・13-7）
        let schedules = Self.loadSchedules()
        let entries = WidgetScheduleEntry.timelineDates(for: schedules, now: Date()).map { date in
            TodayScheduleEntry(date: date, schedules: schedules.filter { $0.isShown(at: date) })
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    private static func loadSchedules() -> [WidgetScheduleEntry] {
        guard let ownerID = WidgetRecordStore.shared.activeOwnerID,
              let defaults = UserDefaults(suiteName: WidgetSharedStorage.appGroupID),
              let data = defaults.data(forKey: WidgetSharedStorage.todaySchedulesKey),
              let entries = try? JSONDecoder().decode([WidgetScheduleEntry].self, from: data) else {
            return []
        }
        return entries.filter { $0.ownerID == ownerID }.map(applyPendingRecordIfNeeded)
    }

    /// 2026-08-11新設：ウィジェット内で記録した未同期分（`WidgetRecordStore`）があれば、
    /// メインアプリが最後に書き出した状態より優先して表示に反映する
    private static func applyPendingRecordIfNeeded(_ entry: WidgetScheduleEntry) -> WidgetScheduleEntry {
        guard let pending = WidgetRecordStore.shared.pendingRecord(ownerID: entry.ownerID, scheduleId: entry.scheduleId, dateKey: entry.dateKey) else {
            return entry
        }
        var entry = entry
        entry.actualStartAt = pending.actualStartAt
        entry.actualEndAt = pending.actualEndAt
        entry.recordStatus = pending.actualEndAt == nil ? .inProgress : .done
        return entry
    }
}

struct TodayScheduleWidgetView: View {
    let entry: TodayScheduleEntry

    @Environment(\.widgetFamily) private var family

    /// LargeはSCR-03同様6件、Mediumは縦のスペースが少ないため3件までにする
    private var maxVisible: Int {
        family == .systemMedium ? 3 : WidgetSharedStorage.maxVisibleEntries
    }

    /// 高さに入る件数だけを出す。途中で切れた行を見せない
    @ViewBuilder
    private var fittingRows: some View {
        ViewThatFits(in: .vertical) {
            rows(limit: maxVisible)
            rows(limit: maxVisible - 1)
            if family != .systemMedium {
                rows(limit: maxVisible - 2)
                rows(limit: maxVisible - 3)
            }
            rows(limit: 1)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func rows(limit: Int) -> some View {
        let shown = WidgetScheduleEntry.visible(entry.schedules, now: entry.date, limit: limit)
        let rest = WidgetScheduleEntry.hiddenCount(entry.schedules, shown: shown, now: entry.date)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, schedule in
                WidgetScheduleRow(schedule: schedule)
                    .softCard(cornerRadius: DesignTokens.cornerRadiusChip)
            }
            // 中くらいの大きさでは、行を減らさずに済むように、件数は見出しだけにする
            if rest > 0, family != .systemMedium {
                Text("ほか\(rest)件").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).padding(.leading, 8)
            }
        }
    }

    private var currentPhase: DayPhase {
        DayPhase.from(hour: Calendar.current.component(.hour, from: entry.date))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemMedium ? 6 : 10) {
            Text("今日の予定 \(entry.schedules.count)件")
                .font(.appFont(family == .systemMedium ? .subheadline : .headline, weight: .bold))
                .foregroundStyle(Color.appInk)

            // Mediumは縦幅が足りないため空の挿絵は省略し、Largeのみホーム画面と同じ挿絵を貼る
            if family == .systemLarge {
                TapedPicture(tapeColor: currentPhase.shapeColor) {
                    SkyScene(phase: currentPhase)
                        .frame(height: 64)
                }
            }

            InkRule()
                .stroke(Color.appInkFaint, style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)

            if entry.schedules.isEmpty {
                Text("本日の予定はありません")
                    .font(.appFont(.footnote, weight: .regular))
                    .foregroundStyle(Color.appInkMuted)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
            } else {
                fittingRows
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetBackground(Color.appPaper)
    }
}

/// 2026-08-08：装飾を削減しシンプルな表示にする要望に伴い、時間帯アイコン・「誓」印を削除し
/// 時刻＋タイトルのみの構成にした。2026-08-11：iOS17以降・「約束の時間」の行に
/// スタート/ストップの実施記録操作を追加した（requirements.md FR-20「ウィジェット内での実施記録」）
private struct WidgetScheduleRow: View {
    let schedule: WidgetScheduleEntry

    private var isRecording: Bool { schedule.recordStatus == .inProgress }
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 88
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 「07:00」を「7:00」にする。狭いので、先頭の0を省く
    private static func short(_ time: String) -> String { time.hasPrefix("0") ? String(time.dropFirst()) : time }

    var body: some View {
        HStack(spacing: 8) {
            // 大きい文字では、名前の場所が残るように、始まりだけにする
            let isLarge = dynamicTypeSize >= .xxLarge
            Text(Self.short(schedule.startTime) + (isLarge ? "" : "〜\(Self.short(schedule.endTime))"))
                .font(.appFont(.footnote).monospacedDigit())
                .foregroundStyle(Color.appInkMuted)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: isLarge ? timeWidth / 2 : timeWidth, alignment: .leading)

            // 約束でない予定も、名前の始まりをそろえる
            Image(systemName: AppSymbol.promise).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.appLeafText)
                .opacity(schedule.isProtectedTime ? 1 : 0).accessibilityHidden(!schedule.isProtectedTime).accessibilityLabel("約束")

            Text(schedule.title)
                .font(.appFont(.subheadline, weight: isRecording ? .bold : .regular))
                .foregroundStyle(Color.appInk)
                .lineLimit(1)

            Spacer(minLength: 0)

            if #available(iOS 17.0, *), schedule.isProtectedTime {
                recordingControl
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    /// 「開始」「ストップ」「開始–終了時刻」の3状態。計測した時間は、狭いので出さない（詳細設計16-9）
    @available(iOS 17.0, *)
    @ViewBuilder
    private var recordingControl: some View {
        switch schedule.recordStatus {
        case .notStarted:
            if schedule.needsCode == true {
                StartLink(scheduleId: schedule.scheduleId, dateKey: schedule.dateKey, isCompact: true)
            } else {
                Button(intent: StartWidgetRecordIntent(scheduleId: schedule.scheduleId, dateKey: schedule.dateKey, ownerID: schedule.ownerID)) {
                    RecordButtonLabel(title: "開始", isCompact: true)
                }
                .buttonStyle(.plain)
            }
        case .inProgress:
            Button(intent: StopWidgetRecordIntent(scheduleId: schedule.scheduleId, dateKey: schedule.dateKey, ownerID: schedule.ownerID)) {
                RecordButtonLabel(title: "ストップ", isCompact: true)
            }
            .buttonStyle(.plain)
        case .done:
            if let start = schedule.actualStartAt, let end = schedule.actualEndAt {
                Text("\(start.formatted(.dateTime.hour().minute()))–\(end.formatted(.dateTime.hour().minute()))")
                    .font(.appFont(.caption, weight: .regular).monospacedDigit())
                    .foregroundStyle(Color.appInkMuted)
            }
        }
    }
}

struct TodayScheduleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSharedStorage.widgetKind, provider: TodayScheduleProvider()) { entry in
            TodayScheduleWidgetView(entry: entry)
        }
        .configurationDisplayName("今日の予定")
        .description("今日の時間の予定を表示します。")
        .supportedFamilies([.systemMedium, .systemLarge])
        // 余白は画面の側で付けている。標準の余白と二重にしない
        .contentMarginsDisabled()
    }
}

/// iOS 17の`containerBackground`はiOS 16では使えないため、バージョンで分岐する
/// （iOS 16デプロイターゲットのためのフォールバック）。
private extension View {
    func widgetBackground(_ color: Color) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            return containerBackground(color, for: .widget)
        } else {
            return background(color)
        }
    }
}

struct TodayScheduleWidget_Previews: PreviewProvider {
    private static let sampleSchedules = [
        WidgetScheduleEntry(
            scheduleId: "sample_1", dateKey: "2026-08-11", startTime: "07:00", endTime: "07:30",
            title: "読書", isProtectedTime: false, recordStatus: .notStarted, actualStartAt: nil, actualEndAt: nil
        ),
        WidgetScheduleEntry(
            scheduleId: "sample_2", dateKey: "2026-08-11", startTime: "19:00", endTime: "19:30",
            title: "筋トレ", isProtectedTime: false, recordStatus: .notStarted, actualStartAt: nil, actualEndAt: nil
        ),
        WidgetScheduleEntry(
            scheduleId: "sample_3", dateKey: "2026-08-11", startTime: "23:00", endTime: "23:10",
            title: "就寝", isProtectedTime: true, recordStatus: .notStarted, actualStartAt: nil, actualEndAt: nil
        )
    ]

    static var previews: some View {
        TodayScheduleWidgetView(entry: TodayScheduleEntry(date: Date(), schedules: sampleSchedules))
            .previewContext(WidgetPreviewContext(family: .systemLarge))
            .previewDisplayName("Large：今日の予定あり")

        TodayScheduleWidgetView(entry: TodayScheduleEntry(date: Date(), schedules: sampleSchedules))
            .previewContext(WidgetPreviewContext(family: .systemMedium))
            .previewDisplayName("Medium：今日の予定あり")

        TodayScheduleWidgetView(entry: TodayScheduleEntry(date: Date(), schedules: []))
            .previewContext(WidgetPreviewContext(family: .systemLarge))
            .previewDisplayName("Large：予定なし")
    }
}
