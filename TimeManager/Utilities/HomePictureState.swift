import Foundation

/// 絵の動きに使う秒数。隠れていた間は進めず、戻ったら続きから動かす
struct PictureClock {
    private var openedAt: Date
    /// 止めた時刻。その間は、この時刻の姿のまま待つ
    private var pausedAt: Date?
    private var tappedAt: Date?

    init(openedAt: Date) { self.openedAt = openedAt }

    mutating func pause(at date: Date) { if pausedAt == nil { pausedAt = date } }

    mutating func resume(at date: Date) {
        guard let paused = pausedAt else { return }
        let hidden = date.timeIntervalSince(paused)
        openedAt += hidden
        // 止めている間に押した分は、動き出したときに反応を見せない
        tappedAt = tappedAt.flatMap { $0 > paused ? nil : $0 + hidden }
        pausedAt = nil
    }

    mutating func tap(at date: Date) { tappedAt = date }
    mutating func forgetTap() { tappedAt = nil }

    func seconds(at date: Date) -> Double { (pausedAt ?? date).timeIntervalSince(openedAt) }
    /// 絵を押してからの秒数。押していなければ`nil`
    func tapAge(at date: Date) -> Double? { tappedAt.map { max(0, (pausedAt ?? date).timeIntervalSince($0)) } }
}

/// 予定と記録から、ホームの絵（FR-33）に渡す値を作る。絵の形と色は`PicturePainter`が決める
enum HomePictureState {
    /// 日替わりの絵。月曜の列車から日曜の季節まで
    static func picture(on date: Date, fixed: HomePicture?) -> HomePicture {
        fixed ?? HomePicture.allCases[Weekday.allCases.firstIndex(of: date.weekday) ?? 0]
    }

    /// その日の約束を、始まりの早い順に並べる。始めた時刻と終えた時刻は分に切り捨てる。
    /// 数十秒の差で「遅れ」の旗にしないため
    static func promises(_ schedules: [Schedule], on date: Date, record: (Schedule) -> Record?, icon: (Schedule) -> CategoryIcon?) -> [PicturePromise] {
        let midnight = Calendar.current.startOfDay(for: date)
        func minute(_ date: Date) -> Double { (date.timeIntervalSince(midnight) / 60).rounded(.down) }
        return schedules.filter(\.isProtectedTime).compactMap { schedule -> PicturePromise? in
            guard let start = ScheduleTiming.minutes(schedule.startTime), let end = ScheduleTiming.minutes(schedule.endTime), start != end else { return nil }
            var promise = PicturePromise(start: Double(start), length: Double((end - start + 1440) % 1440), mimic: mimic(icon(schedule)))
            guard let record = record(schedule), record.status == .inProgress || record.status == .done else { return promise }
            // 2026-07-29より前の記録は、時刻を持たない
            promise.begun = record.actualStartAt.map(minute) ?? promise.start
            if record.status == .done { promise.ended = max(promise.begun, record.actualEndAt.map(minute) ?? promise.begun + promise.length) }
            return promise
        }
        .sorted { ($0.start, $0.length) < ($1.start, $1.length) }
    }

    /// 猫がまねをすること。カテゴリの絵で決める
    static func mimic(_ icon: CategoryIcon?) -> PicturePromise.Mimic {
        switch icon {
        case .run: return .exercise
        case .book: return .reading
        case .work: return .study
        case .moon: return .brushing
        default: return .none
        }
    }

    /// 絵の中の時刻。前の日は、すべてが終わった夜。先の日は、まだ何もしていない朝
    static func time(on date: Date, now: Date, promises: [PicturePromise]) -> Double {
        let calendar = Calendar.current, midnight = calendar.startOfDay(for: date)
        if calendar.isDate(date, inSameDayAs: now) { return now.timeIntervalSince(midnight) / 60 }
        // 早朝の約束を、待たせている絵にしない
        guard midnight < now else { return promises.first.map { min(400, $0.start - 1) } ?? 400 }
        // 終えてから20分たつと、列車も駅に着く。深夜の約束は、計測中と、しなかったことが分かる時刻まで進める
        return promises.map { $0.ended.isFinite ? $0.ended + 20 : ($0.begun.isFinite ? max($0.begun, $0.start) : $0.start) + 1 }.reduce(1434, max)
    }

    /// 始めた直後は、絵の中だけ時間を少し進めて、動きを見せる。追いつくまでその時刻で待つ
    /// - Parameter startedAt: 計測中の約束を始めた時刻（0:00からの分。秒を含む）
    /// - Parameter isStill: 動かさないとき。進んだ後の姿を、すぐに見せる
    static func hurried(_ t: Double, startedAt: Double?, promises: [PicturePromise], isStill: Bool = false) -> Double {
        // ほかに待たせている約束があれば進めない。待たせた分数まで増えるため
        guard let startedAt, startedAt <= t, !promises.contains(where: { $0.state(at: t) == .waiting }) else { return t }
        let ahead = startedAt + (isStill ? 14 : min(14, (t - startedAt) * 60 * 5))
        // 次の約束の開始より先へは進めない。まだ待たせていないのに、待っている絵になるため
        let limit = promises.filter { $0.state(at: t) == .yet }.map(\.start).min().map { $0 - 0.1 } ?? .infinity
        return max(t, min(ahead, limit))
    }

    /// 0から冬・春・夏・秋。3〜5月を春とする
    static func season(of date: Date) -> Int { Calendar.current.component(.month, from: date) % 12 / 3 }

    /// その日より前に、約束を全部やった日の合計（遅れてもよい）。約束がない日は数えない
    /// - Parameter doneDays: 終えた記録が1つでもある日（`yyyy-MM-dd`）
    static func keptDays(before date: Date, doneDays: Set<String>, isKept: (Date) -> Bool) -> Int {
        let day = date.dateKey
        return doneDays.filter { $0 < day }.compactMap(Date.mockDateFormatter.date(from:)).filter(isKept).count
    }

    /// 読み上げの文。絵で見せている約束の様子を伝える
    static func summary(_ promises: [PicturePromise], at t: Double) -> String {
        guard !promises.isEmpty else { return "この日の約束はありません" }
        let states = promises.map { $0.state(at: t) }
        func count(_ state: PicturePromise.State) -> Int { states.filter { $0 == state }.count }
        if count(.done) == promises.count { return "約束\(promises.count)件が、すべて終わりました" }
        let parts = [(count(.done), "終わり"), (count(.doing), "計測中"), (count(.waiting), "始めていません"),(count(.yet), "これから")]
        return "約束\(promises.count)件。" + parts.filter { $0.0 > 0 }.map { "\($0.0)件は\($0.1)" }.joined(separator: "、")
    }

    /// 動かしてよいか。見えていない間と、本人が動きを減らしたい間は止める（詳細設計15-6）
    static func isMoving(isVisible: Bool, isTabSelected: Bool, reducesMotion: Bool, isLowPower: Bool) -> Bool {
        isVisible && isTabSelected && !reducesMotion && !isLowPower
    }
}
