import SwiftUI

/// ホームの一番上の、約束の進み具合で動く絵（FR-33・詳細設計15-6）。日付と、前日・翌日のボタンを重ねる
struct HomeSceneView: View {
    let date: Date
    let promises: [PicturePromise]
    /// 計測中の約束を始めた時刻
    let startedAt: Date?
    /// 塔の階と、気球の旅の日数。数えるのに時間がかかるので、使う絵のときだけ呼ぶ
    let days: () -> Int
    let isTabSelected: Bool
    /// 下から出た画面に隠れているか
    let isCovered: Bool
    let now: () -> Date
    let moveDay: (Int) -> Void

    @AppStorage(HomePicture.storageKey) private var fixedPicture = HomePicture.changesDaily
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOnScreen = true
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var motion = PictureClock(openedAt: Date())
    @State private var food: CGPoint?
    @State private var isFound = false

    private var picture: HomePicture { HomePictureState.picture(on: date, fixed: HomePicture(rawValue: fixedPicture)) }
    /// 動きそのものを使わない。隠れて止めているだけのときと違い、止まった姿の絵を描く
    private var isStill: Bool { reduceMotion || isLowPower }
    private var isMoving: Bool {
        HomePictureState.isMoving(isVisible: isOnScreen && !isCovered && scenePhase == .active, isTabSelected: isTabSelected,
                                  reducesMotion: reduceMotion, isLowPower: isLowPower)
    }

    var body: some View {
        scene
            .overlay { touchArea }
            .overlay(alignment: .top) { controls }
            .background {
                GeometryReader { geometry in
                    // 上の64ptは、どのiPhoneでも画面の上のバーの裏になる
                    let frame = geometry.frame(in: .global), isInside = frame.maxY > 64 && frame.minY < UIScreen.main.bounds.height
                    Color.clear.onAppear { isOnScreen = isInside }.onChange(of: isInside) { isOnScreen = $0 }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
                isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            // アプリを離れている間に切り替わった分
            .onChange(of: scenePhase) { _ in isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
            .onChange(of: isMoving) { isMoving in
                if isMoving { motion.resume(at: Date()) } else { motion.pause(at: Date()) }
            }
            .onChange(of: date.dateKey + "\(picture.rawValue)") { _ in
                motion.forgetTap()
                food = nil
                isFound = false
            }
    }

    // MARK: - 絵

    @ViewBuilder
    private var scene: some View {
        let picture = picture, days = picture.countsDays ? days() : 1
        Group {
            if isStill {
                // 動かさなくても、約束の時刻は過ぎていく
                TimelineView(.everyMinute) { context in canvas(picture, days: days, clock: max(context.date, now())) }
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !isMoving)) { _ in canvas(picture, days: days, clock: now()) }
            }
        }
        .accessibilityHidden(true)
    }

    private func canvas(_ picture: HomePicture, days: Int, clock: Date) -> PictureCanvas {
        let t = HomePictureState.time(on: date, now: clock, promises: promises), moment = Date()
        let isToday = Calendar.current.isDate(date, inSameDayAs: clock)
        let started = isToday ? startedAt.map { $0.timeIntervalSince(Calendar.current.startOfDay(for: date)) / 60 } : nil
        let tapAge = isStill ? nil : motion.tapAge(at: moment)
        let input = PictureInput(
            t: HomePictureState.hurried(t, startedAt: started, promises: promises, isStill: isStill), wallTime: t, promises: promises, days: days,
            season: HomePictureState.season(of: date), isFound: isFound, seconds: motion.seconds(at: moment), isStill: isStill,
            isPast: !isToday && date < clock,
            tapAge: tapAge ?? 99, food: food.flatMap { food in tapAge.map { .init(x: food.x, y: food.y, age: $0) } })
        return PictureCanvas(nodes: PicturePainter(input).draw(picture))
    }

    private var touchArea: some View {
        GeometryReader { geometry in
            Color.clear.contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    tap(CGPoint(x: value.location.x / geometry.size.width * PictureCanvas.size.width,
                                y: value.location.y / geometry.size.height * PictureCanvas.size.height))
                })
        }
        // 読み上げでは、絵の名前と約束の様子を伝える
        .accessibilityRepresentation {
            TimelineView(.everyMinute) { _ in
                let text = "\(picture.name)の絵。" + HomePictureState.summary(promises, at: HomePictureState.time(on: date, now: now(), promises: promises))
                if picture == .season {
                    Text(text + (isFound ? "。動物を見つけました" : ""))
                        .accessibilityAction(named: isFound ? "動物を隠す" : "隠れている動物を探す", toggleAnimal)
                } else {
                    Text(text)
                }
            }
        }
    }

    private func toggleAnimal() {
        motion.tap(at: Date())
        isFound.toggle()
    }

    private func tap(_ point: CGPoint) {
        motion.tap(at: Date())
        // えさは、水の中に入れる
        food = CGPoint(x: min(320, max(30, point.x)), y: min(70, max(26, point.y)))
        if picture == .season, abs(point.x - PicturePainter.hidingPlace(season: HomePictureState.season(of: date))) <= 36, point.y >= 78 { isFound.toggle() }
    }

    // MARK: - 日付

    private var controls: some View {
        ZStack(alignment: .top) {
            HStack {
                dayStepButton("chevron.left", label: "前日") { moveDay(-1) }
                Spacer()
                dayStepButton("chevron.right", label: "翌日") { moveDay(1) }
            }
            Text(Self.dayText(date)).font(.appFont(.subheadline)).lineLimit(1)
                .foregroundStyle(dayColor)
                .padding(.horizontal, 14).padding(.vertical, 3)
                .background(Color.white.opacity(0.9), in: Capsule())
                .padding(.top, 7)
                // 左右のボタンに重ならない大きさで止める
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityLabel([relativeDay, Self.dayText(date)].compactMap { $0 }.joined(separator: "、"))
                .accessibilityAddTraits(.isHeader)
                .allowsHitTesting(false)
        }
    }

    /// 絵の上に直接置く。明るい空でも見えるように、影を付ける
    private func dayStepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 1.5, y: 1)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 白い札の上に置くので、暗い表示でも同じ色にする
    private var dayColor: Color {
        switch date.weekday {
        case .sat: return Color(hex: "#17608E")
        case .sun: return Color(hex: "#A6402F")
        default: return Color(hex: "#1F2A22")
        }
    }

    private static func dayText(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日（\(date.weekday.shortLabel)）"
    }

    /// 今日の前後だけ、読み上げに言葉を添える
    private var relativeDay: String? {
        let calendar = Calendar.current
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: now()), to: calendar.startOfDay(for: date)).day {
        case 0: return "今日"
        case 1: return "明日"
        case -1: return "昨日"
        default: return nil
        }
    }
}

/// 約束がいくつできたか。1件を1区切りにした棒と「2 / 4」だけを出す。約束がない日は出さない（基本設計14-2）
struct PromiseProgressCard: View {
    let marks: [HomeViewModel.PromiseMark]

    var body: some View {
        if !marks.isEmpty {
            let done = marks.filter { $0 == .done }.count
            HStack(spacing: 12) {
                Image(systemName: AppSymbol.promise).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.appLeafText)
                HStack(spacing: marks.count > 10 ? 2 : 5) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in segment(mark) }
                }
                (Text("\(done)").font(.appFont(.title2)).foregroundColor(.appInk)
                    + Text(" / \(marks.count)").font(.appFont(.subheadline)).foregroundColor(.appInkMuted))
                    .monospacedDigit().lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .softCard()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("約束\(marks.count)件のうち\(done)件できました" + (marks.contains(.doing) ? "。計測中があります" : "")
                + (marks.contains(.missed) ? "。できなかったのは\(marks.filter { $0 == .missed }.count)件です" : ""))
        }
    }

    private func segment(_ mark: HomeViewModel.PromiseMark) -> some View {
        Capsule().fill(mark == .done ? Color.appLeaf : mark == .missed ? .appDusk : .appInkFaint)
            .overlay(alignment: .leading) {
                if mark == .doing {
                    GeometryReader { geometry in Rectangle().fill(Color.appLeaf).frame(width: geometry.size.width / 2) }
                }
            }
            .clipShape(Capsule())
            .frame(height: 10)
    }
}

/// 設定で、ホームの絵を選ぶ欄。「日替わり」か、7つのうち1つ
struct HomePicturePicker: View {
    @AppStorage(HomePicture.storageKey) private var fixedPicture = HomePicture.changesDaily
    @ScaledMetric(relativeTo: .subheadline) private var width = 124.0

    /// 夕方の、2つ終えて2つ残っている姿。どの絵も、動かさずに見せる
    private static let samples: [(picture: HomePicture, nodes: [PictureNode])] = {
        let promises = [PicturePromise(start: 420, length: 30, mimic: .exercise, begun: 420, ended: 450),
                        PicturePromise(start: 750, length: 45, mimic: .study, begun: 750, ended: 795),
                        PicturePromise(start: 1260, length: 45, mimic: .reading), PicturePromise(start: 1350, length: 60, mimic: .brushing)]
        let input = PictureInput(t: 960, promises: promises, days: 12, season: HomePictureState.season(of: Date()), isFound: true, isStill: true)
        return HomePicture.allCases.map { ($0, PicturePainter(input).draw($0)) }
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            OptionHeading(systemName: "sun.max", title: "ホームの絵")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    choice(HomePicture.changesDaily, title: "日替わり") {
                        Image(systemName: "calendar").font(.system(size: 30)).foregroundStyle(Color.appLeafText)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.appLeafFaint)
                    }
                    ForEach(Self.samples, id: \.picture) { sample in
                        choice(sample.picture.rawValue, title: sample.picture.name) {
                            PictureCanvas(nodes: sample.nodes).frame(width: 167, height: 62)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
            }
            .padding(.horizontal, -12)
        }
        .settingCard()
    }

    private func choice<Figure: View>(_ value: Int, title: String, @ViewBuilder figure: () -> Figure) -> some View {
        let isSelected = fixedPicture == value, shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            Haptics.impact(.light)
            fixedPicture = value
        } label: {
            VStack(spacing: 7) {
                figure().frame(width: min(width, 167), height: 62).clipShape(shape)
                    .padding(5.5)
                    .overlay { if isSelected { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.appLeaf, lineWidth: 3) } }
                    .padding(-5.5)
                    .accessibilityHidden(true)
                Text(title).font(.appFont(.subheadline)).foregroundStyle(isSelected ? Color.appLeafText : Color.appInk)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
