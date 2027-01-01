import ActivityKit
import Foundation

/// Live Activity（FR-13）の`ActivityAttributes`。`TimeManager`（メインアプリ。`LiveActivityService`が
/// `Activity<TimeManagerActivityAttributes>.request`で使用）と`TimeManagerWidget`
/// （`TimeManagerLiveActivity.swift`のUI定義）の両ターゲットで共有するため`Models/`に配置する
/// （2026-07-30：実機ビルドで「Cannot find type 'TimeManagerActivityAttributes' in scope」を検出し、
/// 元々`TimeManagerWidget/TimeManagerLiveActivity.swift`にのみ定義されていたものをここへ移動した）。
///
/// 2026-08-11：Live Activity内での実施記録（iOS17以降）に対応するため、記録操作の対象特定に
/// 必要な`scheduleId`/`dateKey`（Attributesは活動中不変のためこちらに置く）と、現在の記録状態
/// （FR-20のウィジェット内記録と同じ仕様。ContentStateは活動中に変化するためこちらに置く）を追加した。
///
/// 2026-08-11・2回目改訂：`remainingMinutes: Int`（静的なスナップショット）を、`scheduledStartAt`/
/// `scheduledEndAt`（絶対時刻）に置き換えた。旧方式はアプリのフォアグラウンド復帰時にしか
/// 更新されず、その間ロック画面の残り時間表示が古いまま固定されるという不具合があった
/// （ユーザー指摘により発覚）。`scheduledStartAt`/`scheduledEndAt`を持たせることで、表示側が
/// `Text(timerInterval:)`/`ProgressView(timerInterval:)`（公式サポートのライブ更新API）を使い、
/// アプリ側の介入なしに端末側だけで正確にカウントダウンできるようにした
struct TimeManagerActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var scheduledStartAt: Date
        var scheduledEndAt: Date
        var pledge: String?
        var recordStatus: RecordStatus
        var actualStartAt: Date?
        var actualEndAt: Date?
        /// 始めるときに物を読む約束か。前の版が出した表示では`nil`
        var needsCode: Bool? = nil

        /// 残り時間を数える範囲。予定より早く始めた分も減るように、始めた時刻と予定の開始の早いほうから数える
        var countdownRange: ClosedRange<Date> { min(actualStartAt ?? scheduledStartAt, scheduledStartAt)...scheduledEndAt }

        /// まだ始まる時刻になっていないか
        func isBeforeStart(at now: Date) -> Bool { recordStatus == .notStarted && now < scheduledStartAt }

        /// 表示を切り替える時刻。始まる前の表示は、アプリが動いていなくても、開始の時刻に「過ぎた」の表示へ変わる。
        /// iOSはこの時刻になると表示を「古い」とみなし、もう一度描く（詳細設計17-4）
        func staleDate(at now: Date) -> Date? { isBeforeStart(at: now) ? scheduledStartAt : nil }

        /// 2枚以上あるときの優先度。Dynamic Islandとロック画面の上に、計測中、過ぎたもの、始まる前の順で出す
        func relevance(at now: Date) -> Double { recordStatus == .inProgress ? 100 : isBeforeStart(at: now) ? 10 : 50 }
    }

    /// 開始の何秒前から、ロック画面に出すか。アプリを開いたときに、この間にある約束を出す
    static let leadTime: TimeInterval = 30 * 60

    var title: String
    var scheduleId: String
    /// `Record.date`と同じ形式（YYYY-MM-DD）
    var dateKey: String
    var ownerID: String?
}

/// iOSのWidgetKitは、Live Activityを表示するたびに属性を文字列にしてログへ書く。標準の文字列化では
/// 予定名・約束の文・利用者のIDがそのまま出るため、文字列にしたときだけ伏せる（NF-04。2026-12-29に実機のログで確認）
protocol LogRedacted: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {}

extension LogRedacted {
    var description: String { "\(type(of: self))(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension TimeManagerActivityAttributes: LogRedacted {}
extension TimeManagerActivityAttributes.ContentState: LogRedacted {}
