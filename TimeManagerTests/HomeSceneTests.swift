import CoreGraphics
import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

/// ホームの絵（FR-33・詳細設計15-6）に渡す値と、線の書き方の読み取り。
/// 図形が見本と同じことは、`Tools/check/scene-check.sh`で確かめる
final class HomeSceneTests: XCTestCase {
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0, month: Int = 12) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second)))
    }

    private func schedule(_ id: String, _ start: String, _ end: String, isPromise: Bool = true) -> Schedule {
        Schedule(id: id, title: id, startTime: start, endTime: end, repeatType: .daily, repeatDays: [], categoryId: id, isProtectedTime: isPromise,
                 preNotifyMinutesList: [], followUpMinutesList: [])
    }

    func testRecordsBecomeStatesOfPromises() throws {
        let schedules = [schedule("bed", "22:30", "00:30"), schedule("run", "07:00", "07:30"), schedule("lunch", "12:00", "13:00", isPromise: false),
                         schedule("book", "21:00", "21:45"), schedule("old", "08:00", "08:20")]
        let records = [
            "run": Record(scheduleId: "run", date: "2026-12-30", status: .done, actualStartAt: try date(30, 7, 0, 40), actualEndAt: try date(30, 7, 33, 10)),
            "book": Record(scheduleId: "book", date: "2026-12-30", status: .inProgress, actualStartAt: try date(30, 21, 8, 5)),
            "old": Record(scheduleId: "old", date: "2026-12-30", status: .done),
            "bed": Record(scheduleId: "bed", date: "2026-12-30", status: .notStarted, reason: .forgot)
        ]
        let icons: [String: CategoryIcon] = ["run": .run, "book": .book, "bed": .moon]
        let promises = HomePictureState.promises(schedules, on: try date(30, 15), record: { records[$0.id] }, icon: { icons[$0.id] })
        XCTAssertEqual(promises.map(\.start), [420, 480, 1260, 1350], "約束だけを、早い順に")
        XCTAssertEqual(promises.map(\.length), [30, 20, 45, 120], "日をまたぐ約束")
        XCTAssertEqual(promises.map(\.mimic), [.exercise, .none, .reading, .brushing])
        XCTAssertEqual(promises[0].late, 0, "40秒の差は遅れにしない")
        XCTAssertEqual(promises[0].ended, 453)
        XCTAssertEqual([promises[1].begun, promises[1].ended], [480, 500], "時刻のない古い記録は、予定どおりとみなす")
        XCTAssertEqual(promises[2].late, 8)
        XCTAssertEqual(promises.map { $0.state(at: 1275) }, [.done, .done, .doing, .yet])
        XCTAssertEqual(promises[3].state(at: 1351), .waiting)
    }

    func testTimeInsideThePictureFollowsTheShownDay() throws {
        let now = try date(30, 20, 50, 30)
        XCTAssertEqual(HomePictureState.time(on: try date(30), now: now, promises: []), 1250.5)
        XCTAssertEqual(HomePictureState.time(on: try date(31), now: now, promises: []), 400)
        XCTAssertEqual(HomePictureState.time(on: try date(29), now: now, promises: []), 1434)
        let overnight = PicturePromise(start: 1380, length: 420, begun: 1380, ended: 1800)
        let night = HomePictureState.time(on: try date(29), now: now, promises: [overnight])
        XCTAssertEqual(overnight.state(at: night), .done, "日をまたいで終えた約束を、途中の姿で止めない")
        XCTAssertGreaterThanOrEqual(night - overnight.ended, 19, "約束が1つの日も、列車が駅に着いている")
        let running = PicturePromise(start: 1430, length: 60, begun: 1450), missed = PicturePromise(start: 1438, length: 30)
        XCTAssertEqual(running.state(at: HomePictureState.time(on: try date(29), now: now, promises: [running])), .doing, "0時を過ぎて始め、まだ計測中")
        XCTAssertEqual(missed.state(at: HomePictureState.time(on: try date(29), now: now, promises: [missed])), .waiting, "深夜の約束をしなかった日")
        let early = PicturePromise(start: 360, length: 30), late = PicturePromise(start: 1260, length: 30)
        XCTAssertEqual(early.state(at: HomePictureState.time(on: try date(31), now: now, promises: [early, late])), .yet, "先の日の早朝の約束を、待たせている絵にしない")
        XCTAssertEqual(HomePictureState.time(on: try date(31), now: now, promises: [late]), 400)
    }

    func testSpokenSummaryTellsWhatThePictureShows() {
        let done = PicturePromise(start: 420, length: 30, begun: 420, ended: 450), missed = PicturePromise(start: 750, length: 45)
        let running = PicturePromise(start: 1260, length: 45, begun: 1262), later = PicturePromise(start: 1350, length: 60)
        XCTAssertEqual(HomePictureState.summary([done, missed, running, later], at: 1270), "約束4件。1件は終わり、1件は計測中、1件は始めていません、1件はこれから")
        XCTAssertEqual(HomePictureState.summary([done], at: 1270), "約束1件が、すべて終わりました")
        XCTAssertEqual(HomePictureState.summary([], at: 1270), "この日の約束はありません")
    }

    /// 約束の数や時刻がどうであっても、7つの絵が落ちず、画面に描ける値だけを出す
    func testEveryPictureCanBeDrawnForUnusualDays() {
        func promise(_ start: Double, _ begun: Double? = nil) -> PicturePromise {
            PicturePromise(start: start, length: 30, mimic: .reading, begun: begun ?? .infinity, ended: begun.map { $0 + 30 } ?? .infinity)
        }
        let days: [[PicturePromise]] = [
            [], [promise(0)], [promise(330)], [promise(1439, 1445)], [promise(600, 540)], [promise(480), promise(480, 480), promise(480)],
            (0..<10).map { promise(Double($0) * 130 + 5, $0 % 3 == 0 ? nil : Double($0) * 130 + 20) }
        ]
        for promises in days {
            for t in [-1, 0, 330, 400, 720.5, 1439.9, 1530] {
                for picture in HomePicture.allCases {
                    for isStill in [true, false] {
                        let input = PictureInput(t: t, wallTime: t, promises: promises, days: 400, season: picture.rawValue % 4, isFound: isStill, seconds: 98765.4,
                                                 isStill: isStill, tapAge: 0.3, food: .init(x: 30, y: 26, age: 0.3))
                        let nodes = PicturePainter(input).draw(picture)
                        XCTAssertFalse(nodes.isEmpty)
                        if let bad = firstUndrawable(nodes) { XCTFail("\(picture.name) t=\(t) 約束\(promises.count)件: \(bad)") }
                    }
                }
            }
        }
    }

    /// 見本を描いた後に、本人が決めた3つ（2026-12-31）
    func testCelebrationLabelsAndNightFollowTheChosenRules() {
        let done = PicturePromise(start: 1200, length: 30, begun: 1200, ended: 1230), skipped = PicturePromise(start: 420, length: 30)
        func painter(_ t: Double, _ promises: [PicturePromise], isPast: Bool = false) -> PicturePainter {
            PicturePainter(PictureInput(t: t, promises: promises, isStill: true, isPast: isPast))
        }
        func pieces(_ painter: PicturePainter) -> Int {
            var o = PictureLayer()
            painter.party(&o, 100, 60)
            return o.nodes.count
        }
        XCTAssertEqual(pieces(painter(1232, [done])), 26)
        XCTAssertEqual(pieces(painter(1232, [skipped, done])), 0, "飛ばした約束があれば、紙吹雪を出さない")
        let caughtUp = PicturePromise(start: 420, length: 30, begun: 1300, ended: 1330)
        XCTAssertEqual(pieces(painter(1332, [caughtUp, done])), 26, "飛ばした約束を後で終えたら、そのときに出す")
        XCTAssertFalse(painter(1232, [skipped, done]).isPerfect)

        let kept = PicturePromise(start: 420, length: 30, begun: 425, ended: 455)
        XCTAssertFalse(painter(1434, [skipped, done], isPast: true).isResting)
        // 塔だけは、待ちくたびれた人が「うとうと」して「z」を出す
        for picture in HomePicture.allCases where picture != .tower {
            XCTAssertFalse(texts(painter(1434, [skipped, done], isPast: true).draw(picture)).contains("z"), "\(picture.name)：飛ばした約束があれば、休まずに待つ")
        }
        for picture in HomePicture.allCases where picture != .tank {
            XCTAssertTrue(texts(painter(1434, [kept, done], isPast: true).draw(picture)).contains("z"), "\(picture.name)：全部終えた夜は休む")
        }
        let long = PicturePromise(start: 1200, length: 150, begun: 1200, ended: 1350), inside = PicturePromise(start: 1260, length: 30, begun: 1260, ended: 1290)
        XCTAssertFalse(painter(1300, [long, inside]).isResting, "重なる約束を計測中の間は休まない")
        XCTAssertEqual(painter(1355, [long, inside]).minutesSinceDone, 5, "最後に終えた時刻から数える")

        for picture in HomePicture.allCases where picture != .season {
            XCTAssertTrue(texts(painter(1434, [skipped]).draw(picture)).contains { $0.contains("1014分") }, picture.name)
            XCTAssertFalse(texts(painter(1434, [skipped], isPast: true).draw(picture)).contains { $0.contains("分") }, "\(picture.name)：前の日は札を出さない")
        }

        XCTAssertEqual(painter(10, []).night, 1, "0時を過ぎても夜空のまま")
        XCTAssertEqual(painter(10, []).skyTop, painter(1439, []).skyTop)
        XCTAssertEqual(painter(360, []).night, 0.12, accuracy: 0.001)
        let early = PicturePromise(start: 360, length: 30, mimic: .exercise)
        XCTAssertTrue(texts(painter(350, [early]).cat().nodes).contains("z"))
        XCTAssertEqual(texts(painter(370, [early]).cat().nodes), ["待ってるよ 10分"], "早朝の約束を待たせたら、猫が起きる")
    }

    private func texts(_ nodes: [PictureNode]) -> [String] {
        nodes.flatMap { node -> [String] in
            switch node.shape {
            case .text(let text, _, _, _, _): return [text]
            case .group(let inner), .window(_, _, _, _, _, _, _, let inner): return texts(inner)
            default: return []
            }
        }
    }

    private func firstUndrawable(_ nodes: [PictureNode]) -> String? {
        for node in nodes {
            var values = [node.opacity, node.lineWidth]
            for move in node.transform {
                switch move {
                case .move(let x, let y), .scale(let x, let y): values += [x, y]
                case .rotate(let angle, let x, let y): values += [angle, x, y]
                }
            }
            switch node.shape {
            case .circle(let x, let y, let r): values += [x, y, r]
            case .ellipse(let x, let y, let rx, let ry): values += [x, y, rx, ry]
            case .rect(let x, let y, let width, let height, let radius): values += [x, y, width, height, radius]
            case .text(_, let x, let y, let size, _): values += [x, y, size]
            case .path(let d): if !PicturePath.read(d).isComplete { return "読めない線 \(d)" }
            case .group(let inner): if let bad = firstUndrawable(inner) { return bad }
            case .window(let x, let y, let width, let height, let viewX, let viewWidth, let viewHeight, let inner):
                values += [x, y, width, height, viewX, viewWidth, viewHeight]
                if let bad = firstUndrawable(inner) { return bad }
            }
            if values.contains(where: { !$0.isFinite }) { return "\(node)" }
        }
        return nil
    }

    func testPictureHurriesOnlyRightAfterTheStart() {
        let running = PicturePromise(start: 1350, length: 60, begun: 1352)
        func t(_ now: Double, next: Double? = nil) -> Double {
            HomePictureState.hurried(now, startedAt: 1352.5, promises: [running] + (next.map { [PicturePromise(start: $0, length: 30)] } ?? []))
        }
        XCTAssertEqual(t(1352.5), 1352.5)
        XCTAssertEqual(t(1352.5 + 1.0 / 60), 1357.5, accuracy: 0.001, "1秒で5分進む")
        XCTAssertEqual(t(1353.5), 1366.5, "14分先で待つ")
        XCTAssertEqual(t(1370), 1370, "本物の時刻が追いついたら、そのまま進む")
        XCTAssertLessThan(t(1353.5, next: 1360), 1360, "まだ始まっていない次の約束を、待たせている絵にしない")
        XCTAssertEqual(HomePictureState.hurried(1353, startedAt: nil, promises: []), 1353)
        XCTAssertEqual(HomePictureState.hurried(1352.5, startedAt: 1352.5, promises: [running], isStill: true), 1366.5, "動かさないときは、進んだ後の姿をすぐに見せる")
        let waiting = PicturePromise(start: 1200, length: 30)
        XCTAssertEqual(HomePictureState.hurried(1353.5, startedAt: 1352.5, promises: [waiting, running]), 1353.5, "ほかの約束を待たせた分数を増やさない")
    }

    func testPictureOfTheDayAndSeason() throws {
        // 2026-12-28は月曜
        XCTAssertEqual(try (28...31).map { HomePictureState.picture(on: try date($0), fixed: nil) }, [.rail, .cat, .tank, .marble])
        XCTAssertEqual(HomePictureState.picture(on: try date(27), fixed: nil), .season)
        XCTAssertEqual(HomePictureState.picture(on: try date(28), fixed: .tower), .tower)
        XCTAssertEqual(try [12, 1, 2, 3, 5, 6, 8, 9, 11].map { HomePictureState.season(of: try date(1, month: $0)) }, [0, 0, 0, 1, 1, 2, 2, 3, 3])
    }

    func testKeptDaysNeverGoDown() throws {
        let kept: Set = ["2026-12-20", "2026-12-21", "2026-12-25", "2026-12-29", "2026-12-30"]
        func count(_ day: Int, _ doneDays: Set<String>? = nil) throws -> Int {
            HomePictureState.keptDays(before: try date(day, 9), doneDays: doneDays ?? kept.union(["2026-12-22", "こわれた日付"])) { kept.contains($0.dateKey) }
        }
        XCTAssertEqual(try count(30), 4, "今日は数えず、できない日があっても減らない")
        XCTAssertEqual(try count(31), 5)
        XCTAssertEqual(try count(30, []), 0)
    }

    func testFinishedScheduleIsOutlinedUnlessItIsStillRunning() throws {
        let bed = try XCTUnwrap(ScheduleOccurrence(schedule: schedule("bed", "22:30", "00:30"), startDate: try date(29)))
        XCTAssertFalse(bed.isOver(at: try date(30, 0, 29), status: .notStarted))
        for status in [RecordStatus.notStarted, .done] { XCTAssertTrue(bed.isOver(at: try date(30, 0, 30), status: status)) }
        XCTAssertFalse(bed.isOver(at: try date(30, 9), status: .inProgress), "計測中は、終わりの時刻を過ぎても塗ったまま")
        XCTAssertFalse(bed.isOver(at: try date(29, 23), status: .done), "早く終えても、終わりの時刻までは塗ったまま")
    }

    func testPictureStopsWhenItCannotBeSeenOrShouldNotMove() {
        func moves(_ visible: Bool = true, _ selected: Bool = true, reduce: Bool = false, low: Bool = false) -> Bool {
            HomePictureState.isMoving(isVisible: visible, isTabSelected: selected, reducesMotion: reduce, isLowPower: low)
        }
        XCTAssertTrue(moves())
        for stopped in [moves(false), moves(true, false), moves(reduce: true), moves(low: true)] { XCTAssertFalse(stopped) }
    }

    /// 隠れて戻ったとき、別の姿へ飛ばず、押した反応も残り続けない
    func testMotionContinuesFromWhereItStopped() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        var clock = PictureClock(openedAt: start)
        clock.resume(at: at(5))
        XCTAssertEqual(clock.seconds(at: at(10)), 10, "止めていないのに再開しても、何も変わらない")
        XCTAssertNil(clock.tapAge(at: at(10)))
        clock.tap(at: at(9))
        for hidden in [(from: 10.0, to: 40.0), (from: 50.0, to: 90.0)] {
            clock.pause(at: at(hidden.from))
            clock.pause(at: at(hidden.from + 3))
            let before = clock.seconds(at: at(hidden.from))
            XCTAssertEqual(clock.seconds(at: at(hidden.to)), before, "隠れている間は、その姿のまま")
            clock.resume(at: at(hidden.to))
            XCTAssertEqual(clock.seconds(at: at(hidden.to)), before)
        }
        XCTAssertEqual(clock.tapAge(at: at(90)), 11, "止める前に押した分は、続きから")
        clock.pause(at: at(100))
        clock.tap(at: at(1900))
        XCTAssertEqual(clock.tapAge(at: at(1901)), 0)
        clock.resume(at: at(2000))
        XCTAssertNil(clock.tapAge(at: at(2001)), "止めている間に押した反応は、動き出した後に残さない")
    }

    // MARK: - 線の書き方

    private func box(_ d: String) -> CGRect { PicturePath.path(d).boundingBoxOfPath }

    func testPathCommandsUsedByThePictures() {
        XCTAssertEqual(box("M10 20L40 60H50V5Z"), CGRect(x: 10, y: 5, width: 40, height: 55))
        XCTAssertEqual(box("M10 20l30 40h10v-55z"), CGRect(x: 10, y: 5, width: 40, height: 55), "小文字は、いまの点から数える")
        XCTAssertEqual(box("M0 0l5 5l5 -5M20 20l1 1"), CGRect(x: 0, y: 0, width: 21, height: 21))
        let short = box("M1 2.5l.4 -4.6l3 2z")
        XCTAssertEqual(short.minY, -2.1, accuracy: 0.001, "0を省いた書き方")
        XCTAssertEqual(short.maxX, 4.4, accuracy: 0.001)
        XCTAssertEqual(box("M0 0q1e-1 0 10 0").width, 10, accuracy: 0.001)
        XCTAssertEqual(PicturePath.path("M0 0Q5 10 10 0T20 0").currentPoint, CGPoint(x: 20, y: 0))
        XCTAssertEqual(box("M0 0Q5 10 10 0T20 0").minY, -5, accuracy: 0.01, "Tは、前の曲線を反対側へ続ける")
        XCTAssertEqual(PicturePath.path("M1 1h4z").currentPoint, CGPoint(x: 1, y: 1))
        XCTAssertTrue(PicturePath.read("M0 0q1e-1 0 10 0").isComplete)
        for broken in ["M0 0S1 1 2 2", "M0 0L+1 2", "M0 0L1", "M0 0z5"] { XCTAssertFalse(PicturePath.read(broken).isComplete, broken) }
    }

    /// 半円は、向きを間違えると反対側にふくらむ
    func testArcsBulgeToTheRightSide() {
        let lower = box("M-8 0A8 8 0 0 0 8 0Z"), upper = box("M-6 -13.6a6 6 0 0 1 12 0z")
        XCTAssertEqual(lower.minY, 0, accuracy: 0.01)
        XCTAssertEqual(lower.maxY, 8, accuracy: 0.05, "左から右へ、下を通る")
        XCTAssertEqual(upper.minY, -19.6, accuracy: 0.05, "左から右へ、上を通る")
        XCTAssertEqual(upper.maxY, -13.6, accuracy: 0.01)
    }

    func testColorsAreRoundedLikeThePreview() {
        XCTAssertEqual(PictureColor(stringLiteral: "#fff"), "#ffffff")
        XCTAssertEqual(("#ffffff" as PictureColor).mixed(with: "#6473c4", 0.5).hex, "#b2b9e2")
        XCTAssertEqual(("#a9c4d6" as PictureColor).lit(by: "#b2b9e2").hex, "#768ebe")
    }
}
