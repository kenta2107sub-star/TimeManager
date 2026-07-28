import WidgetKit
import SwiftUI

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
            WidgetScheduleEntry(startTime: "07:00", endTime: "07:30", title: "読書", isProtectedTime: false)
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
        return entries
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

    private var overflowCount: Int {
        max(0, entry.schedules.count - visibleSchedules.count)
    }

    private var currentPhase: DayPhase {
        DayPhase.from(hour: Calendar.current.component(.hour, from: entry.date))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemMedium ? 6 : 10) {
            Text("今日の予定 \(entry.schedules.count)件")
                .font(.appFont(family == .systemMedium ? .subheadline : .title3, weight: .bold))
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
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(visibleSchedules.enumerated()), id: \.offset) { _, schedule in
                        WidgetScheduleRow(schedule: schedule)
                            .softCard(cornerRadius: DesignTokens.cornerRadiusChip)
                    }
                    if overflowCount > 0 {
                        Text("他\(overflowCount)件")
                            .font(.appFont(.caption2, weight: .regular))
                            .foregroundStyle(Color.appInkMuted)
                            .padding(.leading, 6)
                    }
                }
                // ホーム画面と同じ「一日の糸」：カードの左脇を時間帯色のグラデーションが通る
                .padding(.leading, 10)
                .background(alignment: .leading) {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [.appDawn, .appDay, .appDusk, .appNight],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 3)
                        .padding(.vertical, 4)
                        .offset(x: 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetBackground(Color.appPaper)
    }
}

/// SCR-03の`JournalEntryRow`と同じ視覚言語（時刻・時間帯アイコン・「誓」印）で1件を表示する。
/// カテゴリタグ・`SealStampButton`（実施記録トグル）は置かない（ユーザー要望・承認済み）。
private struct WidgetScheduleRow: View {
    let schedule: WidgetScheduleEntry

    private var phase: DayPhase { DayPhase.from(timeString: schedule.startTime) }

    var body: some View {
        HStack(spacing: 8) {
            Text(schedule.startTime)
                .font(.appFont(.subheadline).monospacedDigit())
                .foregroundStyle(phase.textColor)
                .lineLimit(1)
                .frame(width: 54, alignment: .center)

            Image(systemName: phase.symbolName)
                .font(.system(size: 10))
                .foregroundStyle(phase.shapeColor)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.appPaper))

            // 「誓」印の有無に関わらずタイトルの開始位置を揃えるため、幅を固定した枠に入れる。
            // `if`でOathMark自体の描画有無を切り替えるとEmptyView化して.frame(width:)が
            // 効かないことがあるため、常に描画したうえでopacityのみ切り替える方式にする
            OathMark()
                .opacity(schedule.isProtectedTime ? 1 : 0)
                .frame(width: 22, alignment: .leading)

            Text(schedule.title)
                .font(.appFont(.subheadline))
                .foregroundStyle(Color.appInk)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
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
        WidgetScheduleEntry(startTime: "07:00", endTime: "07:30", title: "読書", isProtectedTime: false),
        WidgetScheduleEntry(startTime: "19:00", endTime: "19:30", title: "筋トレ", isProtectedTime: false),
        WidgetScheduleEntry(startTime: "23:00", endTime: "23:10", title: "就寝", isProtectedTime: true)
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
