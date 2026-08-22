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
        completion(TodayScheduleEntry(date: Date(), schedules: Self.loadSchedules()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayScheduleEntry>) -> Void) {
        let entry = TodayScheduleEntry(date: Date(), schedules: Self.loadSchedules())
        // 更新はメインアプリからのWidgetCenter.reloadTimelines呼び出しにのみ依存する（detailed_design.md 6-3）
        completion(Timeline(entries: [entry], policy: .never))
    }

    private static func loadSchedules() -> [WidgetScheduleEntry] {
        guard let defaults = UserDefaults(suiteName: WidgetSharedStorage.appGroupID),
              let data = defaults.data(forKey: WidgetSharedStorage.todaySchedulesKey),
              let entries = try? JSONDecoder().decode([WidgetScheduleEntry].self, from: data) else {
            return []
        }
        return entries.map(applyPendingRecordIfNeeded)
    }

    /// 2026-08-11新設：ウィジェット内で記録した未同期分（`WidgetRecordStore`）があれば、
    /// メインアプリが最後に書き出した状態より優先して表示に反映する
    private static func applyPendingRecordIfNeeded(_ entry: WidgetScheduleEntry) -> WidgetScheduleEntry {
        guard let pending = WidgetRecordStore.pendingRecord(scheduleId: entry.scheduleId, dateKey: entry.dateKey) else {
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

    /// 表示件数が上限以内ならそのまま全件表示する。上限を超える場合は、終了時刻を過ぎた予定を
    /// 読み飛ばし、**まだ終了していない最初の予定を先頭**にして上から順に表示する
    /// （2026-07-24変更：「現在時刻に最も近い予定を中央に」という前の方式から変更。
    /// すべて終了済みの場合は末尾の分を表示する）
    private var visibleSchedules: [WidgetScheduleEntry] {
        guard entry.schedules.count > maxVisible else { return entry.schedules }
        let start = Self.startIndex(in: entry.schedules, now: entry.date, maxVisible: maxVisible)
        return Array(entry.schedules[start...].prefix(maxVisible))
    }

    /// 終了時刻（`endTime`）を過ぎていない最初の予定のインデックスを返す。
    /// すべて終了済みの場合は末尾`maxVisible`件の先頭インデックスを返す
    private static func startIndex(in schedules: [WidgetScheduleEntry], now: Date, maxVisible: Int) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)

        func minutes(from timeString: String) -> Int? {
            let parts = timeString.split(separator: ":")
            guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
            return hour * 60 + minute
        }

        let firstNotEndedIndex = schedules.firstIndex { schedule in
            guard let endMinutes = minutes(from: schedule.endTime) else { return true }
            return nowMinutes < endMinutes
        }
        return firstNotEndedIndex ?? max(0, schedules.count - maxVisible)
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
            } else {
                // 2026-08-08：装飾を削減しシンプルな表示にする要望に伴い、「一日の糸」
                // （時間帯色グラデーションの縦線）と「他N件」の省略表示テキストを削除した。
                // 表示件数の絞り込み（visibleSchedules）自体は引き続き行う
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(visibleSchedules.enumerated()), id: \.offset) { _, schedule in
                        WidgetScheduleRow(schedule: schedule)
                            .softCard(cornerRadius: DesignTokens.cornerRadiusChip)
                    }
                }
            }
            Spacer(minLength: 0)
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

    private var phase: DayPhase { DayPhase.from(timeString: schedule.startTime) }
    private var isRecording: Bool { schedule.recordStatus == .inProgress }

    var body: some View {
        HStack(spacing: 8) {
            Text(schedule.startTime)
                .font(.appFont(.subheadline).monospacedDigit())
                .foregroundStyle(phase.textColor)
                .lineLimit(1)
                .frame(width: 54, alignment: .center)

            Text(schedule.title)
                .font(.appFont(.subheadline, weight: isRecording ? .bold : .regular))
                .foregroundStyle(isRecording ? Color.appDuskText : Color.appInk)
                .lineLimit(1)

            Spacer(minLength: 0)

            if #available(iOS 17.0, *), schedule.isProtectedTime {
                recordingControl
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    }

    /// 「スタート」「ストップ＋経過時間のライブ表示」「開始–終了時刻」の3状態（2026-08-11新設）。
    /// 点滅はWidgetKitの仕組み上実現できないため、進行中はタイトルのハイライト（上記）＋
    /// `Text(timerInterval:)`（公式サポートのライブ更新テキスト）で代替する
    @available(iOS 17.0, *)
    @ViewBuilder
    private var recordingControl: some View {
        switch schedule.recordStatus {
        case .notStarted:
            Button(intent: StartWidgetRecordIntent(scheduleId: schedule.scheduleId, dateKey: schedule.dateKey)) {
                Text("スタート")
                    .font(.appFont(.caption, weight: .bold))
            }
            .tint(Color.appLeaf)
            .controlSize(.small)
        case .inProgress:
            HStack(spacing: 6) {
                if let start = schedule.actualStartAt {
                    Text(timerInterval: start...start.addingTimeInterval(24 * 60 * 60), countsDown: false)
                        .font(.appFont(.caption2, weight: .regular).monospacedDigit())
                        .foregroundStyle(Color.appDuskText)
                }
                Button(intent: StopWidgetRecordIntent(scheduleId: schedule.scheduleId, dateKey: schedule.dateKey)) {
                    Text("ストップ")
                        .font(.appFont(.caption, weight: .bold))
                }
                .tint(Color.appDuskText)
                .controlSize(.small)
            }
        case .done:
            if let start = schedule.actualStartAt, let end = schedule.actualEndAt {
                Text("\(start.formatted(.dateTime.hour().minute()))–\(end.formatted(.dateTime.hour().minute()))")
                    .font(.appFont(.caption2, weight: .regular).monospacedDigit())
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
        .description("当日のスケジュール一覧を表示します。")
        .supportedFamilies([.systemMedium, .systemLarge])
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
