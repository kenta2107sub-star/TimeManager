import SwiftUI

struct ScheduleTimelineView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scheduleInteractionsSuppressed) private var interactionsSuppressed
    private static let timeColumnWidth: CGFloat = 48
    private static let focusID = "focus"
    let displayDate: Date
    let segments: [ScheduleDaySegment]
    let category: (Schedule) -> Category?
    var status: (ScheduleOccurrence) -> RecordStatus = { _ in .notStarted }
    var editDestination: ((ScheduleOccurrence) -> AnyView)? = nil
    var recordControls: ((ScheduleOccurrence) -> AnyView)? = nil
    /// 値が変わったら、開いたときの位置へ合わせ直す
    var focusRequest = 0
    /// 重なる予定の一覧を開いた・閉じた
    var onOverlapList: (Bool) -> Void = { _ in }
    @State private var overlapGroup: ScheduleTimelineLayout.OverlapGroup?
    @State private var didInitialScroll = false
    @State private var retainedContentHeight = 2160.0
    @ScaledMetric(relativeTo: .caption) private var minimumBandHeight = 44.0
    @ScaledMetric(relativeTo: .caption) private var minimumControlHeight = 56.0

    var body: some View {
        let placements = ScheduleTimelineLayout.placements(segments, hasRecordControls: recordControls != nil,
            minimumBandHeight: minimumBandHeight, minimumControlHeight: minimumControlHeight)
        let bands = ScheduleTimelineLayout.bands(placements, status: status)
        let map = ScheduleTimelineLayout.VerticalMap(segments, hasRecordControls: recordControls != nil,
            minimumBandHeight: minimumBandHeight, minimumControlHeight: minimumControlHeight)
        let hourPositions = (0...24).map { map.y(at: Double($0 * 60)) }
        let markerTops = ScheduleTimelineLayout.axisMarkerTops(placements, hourPositions: hourPositions)
        TimelineView(.everyMinute) { context in
            let currentMinute = ScheduleTiming.currentMinute(on: displayDate, at: context.date)
            let focus = ScheduleTimelineLayout.FocusTarget(day: displayDate.dateKey, segmentsDay: segments.first?.displayDateKey, request: focusRequest)
            // 復帰した直後は`context.date`が古いことがあるので、動かす先だけは今の時刻から求める
            let focusMinute = ScheduleTiming.currentMinute(on: displayDate, at: Date())
            let focusTop = ScheduleTimelineLayout.focusTop(firstSegment: placements.first?.segment, currentMinute: focusMinute, map: map)
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        ZStack(alignment: .topLeading) {
                            // `offset`は位置の計算に入らないので、余白で押し下げた目印へ動かす
                            Color.clear.frame(width: 1, height: 1).id(Self.focusID).padding(.top, focusTop)
                                .allowsHitTesting(false).accessibilityHidden(true)
                            VStack(spacing: 0) {
                                ForEach(0..<25, id: \.self) { hour in
                                    HStack(alignment: .top, spacing: 4) {
                                        Text(String(format: "%02d:00", hour)).font(.appFont(.caption, weight: .regular)).monospacedDigit()
                                            .foregroundStyle(Color.appInkMuted)
                                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                                            .frame(width: Self.timeColumnWidth - 4, alignment: .leading)
                                        Rectangle().fill(Color.appInkFaint).frame(height: 0.5)
                                    }
                                    .frame(width: geometry.size.width)
                                    .frame(height: hour < 24 ? hourPositions[hour + 1] - hourPositions[hour] : 44, alignment: .top)
                                }
                            }
                            ForEach(bands) { band in
                                eventBand(band, placements: placements, availableWidth: geometry.size.width,
                                          now: max(context.date, Date()))
                                    .zIndex(band.zIndex)
                                    .transition(reduceMotion ? .identity : .asymmetric(
                                        insertion: .opacity.combined(with: .offset(y: 8)), removal: .identity))
                            }
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18),
                                       value: placements.map(\.id))
                            ForEach(placements.filter { $0.groupIDs.count > 1 && $0.id == $0.groupIDs.first }) { placement in
                                Button { openOverlaps(of: placement, in: placements) } label: {
                                    Text("重なり\n\(placement.groupIDs.count)件")
                                        .font(.appFont(fixed: 12, weight: .bold)).monospacedDigit()
                                        .multilineTextAlignment(.center)
                                        .foregroundStyle(Color.appLeafText)
                                        .frame(width: 44, height: 40)
                                        .background(Color.appRaised, in: RoundedRectangle(cornerRadius: 10))
                                        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.appOutline) }
                                        .frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(interactionsSuppressed)
                                .accessibilityLabel("重なる予定\(placement.groupIDs.count)件をすべて表示")
                                .offset(y: markerTops[placement.id] ?? placement.top)
                                .zIndex(1001)
                            }
                            // 「重なりN件」のボタンを隠さないように、予定より手前、ボタンより奥に置く
                            if let currentMinute {
                                currentTimeMarker(minute: currentMinute, y: map.y(at: Double(currentMinute))).zIndex(1000)
                            }
                        }
                        .frame(width: geometry.size.width,
                               height: max(retainedContentHeight, map.y(at: 1440), (markerTops.values.max() ?? 0) + 44)
                                + ScheduleTimelineLayout.bottomSpace(isToday: focusMinute != nil), alignment: .topLeading)
                        .opacity(segments.isEmpty && currentMinute == nil ? 0 : 1)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if segments.isEmpty {
                            Text("時間の予定はありません").foregroundStyle(Color.appInkMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.bottom, 8)
                        }
                    }
                    .onAppear {
                        retainedContentHeight = max(retainedContentHeight, map.y(at: 1440))
                        guard !didInitialScroll else { return }
                        didInitialScroll = true
                        proxy.scrollTo(Self.focusID, anchor: .top)
                    }
                    // 目印は、日付や予定と同じ更新で動く。並べ終わってから動かさないと、前の日の位置へ動く
                    .onChange(of: focus) { _ in
                        DispatchQueue.main.async { proxy.scrollTo(Self.focusID, anchor: .top) }
                    }
                    .onChange(of: map.y(at: 1440)) { height in retainedContentHeight = max(retainedContentHeight, height) }
                }
            }
            .frame(height: ScheduleTimelineLayout.viewportHeight)
        }
        .onChange(of: overlapGroup != nil, perform: onOverlapList)
        .sheet(item: $overlapGroup) { group in
            OverlapListSheet(occurrences: group.placements(from: placements).map(\.segment.occurrence), category: category, status: status,
                             editDestination: editDestination, recordControls: recordControls) { overlapGroup = nil }
        }
    }

    private func openOverlaps(of placement: ScheduleTimelineLayout.Placement, in placements: [ScheduleTimelineLayout.Placement]) {
        overlapGroup = ScheduleTimelineLayout.OverlapGroup(placements: placements.filter { placement.groupIDs.contains($0.id) })
    }

    private func currentTimeMarker(minute: Int, y: CGFloat) -> some View {
        let time = String(format: "%d:%02d", minute / 60, minute % 60)
        return ZStack(alignment: .leading) {
            Rectangle().fill(Color.appSeal).frame(height: 2)
                // 予定の帯の上でも線が埋もれないように、上下をカードの色で縁取る
                .padding(.vertical, 2).background(Color.appCard)
                .padding(.leading, Self.timeColumnWidth - 4)
            Text(time).font(.appFont(fixed: 12, weight: .bold)).monospacedDigit()
                .foregroundStyle(Color.appSealText)
                .frame(width: Self.timeColumnWidth - 2, height: 20)
                .background(Color.appSeal, in: RoundedRectangle(cornerRadius: 6))
        }
        .frame(height: 20)
        .offset(y: y - 10)
        .allowsHitTesting(false)
        .accessibilityRepresentation {
            Text("現在時刻 \(time)")
        }
    }

    private func eventBand(_ band: ScheduleTimelineLayout.Band, placements: [ScheduleTimelineLayout.Placement], availableWidth: CGFloat, now: Date) -> some View {
        let placement = band.placement
        let occurrence = placement.segment.occurrence
        let schedule = occurrence.schedule
        let hex = category(schedule)?.colorHex ?? Self.fallbackHex
        let isOver = occurrence.isOver(at: now, status: status(occurrence))
        let shape = RoundedRectangle(cornerRadius: 10)
        return Group {
            if band.showsLabel {
                HStack(alignment: .top, spacing: 6) {
                    NavigationLink(value: occurrence) {
                        eventLabel(placement.segment)
                    }
                    .buttonStyle(.plain)
                    .disabled(interactionsSuppressed)
                    .accessibilityLabel(occurrence.spokenSummary(category: category(schedule)))
                    if schedule.isProtectedTime, let recordControls {
                        recordControls(occurrence).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .padding(.trailing, 6).padding(.top, 6).disabled(interactionsSuppressed)
                    }
                }
            } else {
                Button { openOverlaps(of: placement, in: placements) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(interactionsSuppressed)
                .accessibilityLabel(occurrence.spokenSummary(category: category(schedule)))
                .accessibilityHint("重なる予定の一覧を開きます")
            }
        }
        .frame(width: max(0, availableWidth - Self.timeColumnWidth - band.horizontalOffset), height: placement.height, alignment: .topLeading)
        .background {
            // 終わった予定は、色の枠線だけにする。重なった予定が透けないように、カードの色を敷く
            if isOver { Color.appCard } else { CategoryBandBackground(hex: hex) }
        }
        .clipShape(shape)
        .overlay {
            Group {
                if isOver { shape.strokeBorder(Color(hex: hex), lineWidth: 2) } else { shape.stroke(Color.appInkFaint, lineWidth: 1) }
            }
            .allowsHitTesting(false)
        }
        .offset(x: Self.timeColumnWidth + band.horizontalOffset, y: placement.top)
    }

    /// カテゴリが見つからない予定の色
    static let fallbackHex = "#CED4DA"

    private func eventLabel(_ segment: ScheduleDaySegment) -> some View {
        let schedule = segment.occurrence.schedule
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                if schedule.isProtectedTime { Image(systemName: AppSymbol.promise).font(.system(size: 12, weight: .semibold)).accessibilityHidden(true) }
                Text(schedule.title).font(.appFont(.subheadline, weight: .bold)).lineLimit(1)
            }
            Text(segment.visibleStart > segment.occurrence.interval.start ? "前日から〜" + schedule.endTime : segment.occurrence.timeText)
                .monospacedDigit().lineLimit(1)
                .font(.appFont(.footnote, weight: .regular))
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Color.appInk)
        .contentShape(Rectangle())
    }
}

/// カテゴリの色は左の線だけ濃くし、中はカードの色に薄く重ねる。どの色でも文字（appInk）が読める（詳細設計16-2）
struct CategoryBandBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    let hex: String
    var isTinted = true

    var body: some View {
        ZStack(alignment: .leading) {
            Color.appCard
            if isTinted { Color(hex: hex).opacity(colorScheme == .dark ? 0.14 : 0.20) }
            Rectangle().fill(Color(hex: hex)).frame(width: 6)
        }
    }
}

extension ScheduleOccurrence {
    var timeText: String { schedule.startTime + "〜" + (schedule.endTime < schedule.startTime ? "翌" : "") + schedule.endTime }

    func spokenSummary(category: Category?) -> String {
        let kind = schedule.isProtectedTime ? "約束の時間" : "時間の予定"
        return "\(schedule.title)、\(interval.start.formatted(date: .complete, time: .shortened))から\(interval.end.formatted(date: .complete, time: .shortened))、\(kind)"
            + (category.map { "、\($0.name)" } ?? "")
    }
}

/// 重なる予定の一覧。行を押すと編集へ進み、開始すると閉じて下部のパネルを見せる
private struct OverlapListSheet: View {
    let occurrences: [ScheduleOccurrence]
    let category: (Schedule) -> Category?
    let status: (ScheduleOccurrence) -> RecordStatus
    let editDestination: ((ScheduleOccurrence) -> AnyView)?
    let recordControls: ((ScheduleOccurrence) -> AnyView)?
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var path: [ScheduleOccurrence] = []
    @State private var detent = PresentationDetent.medium

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(occurrences) { row($0) }
                }
                .padding(16)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle("重なる予定 \(occurrences.count)件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる", action: close) } }
            .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
                if let editDestination { editDestination(occurrence) }
            }
        }
        .tint(Color.appLeafText)
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: path) { if !$0.isEmpty { detent = .large } }
        .onChange(of: occurrences.isEmpty) { if $0 { close() } }
        // 知らせはこの一覧の裏に出るので、出るときは閉じて見えるようにする
        .onReceive(NotificationCenter.default.publisher(for: .timeManagerOperationSucceeded).receive(on: RunLoop.main)) { _ in close() }
        .onChange(of: occurrences.filter { status($0) == .inProgress }.map(\.id)) { [running = occurrences.filter { status($0) == .inProgress }.map(\.id)] latest in
            if path.isEmpty && !Set(latest).isSubset(of: running) { close() }
        }
    }

    private func row(_ occurrence: ScheduleOccurrence) -> some View {
        let schedule = occurrence.schedule
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            // NavigationLinkは一覧の中で矢印が自動で付くため、押したら自分で移る
            Button { path.append(occurrence) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if schedule.isProtectedTime { Image(systemName: AppSymbol.promise).font(.system(size: 14, weight: .semibold)) }
                        Text(schedule.title).font(.appFont(.body, weight: .bold)).lineLimit(2)
                    }
                    .foregroundStyle(Color.appInk)
                    Text(occurrence.timeText).font(.appFont(.subheadline, weight: .regular)).monospacedDigit().foregroundStyle(Color.appInkMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(occurrence.spokenSummary(category: category(schedule)))
            .accessibilityHint("編集します")
            if schedule.isProtectedTime, let recordControls { recordControls(occurrence).fixedSize() }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 8)
        .frame(minHeight: 64)
        .background { CategoryBandBackground(hex: category(schedule)?.colorHex ?? ScheduleTimelineView.fallbackHex, isTinted: false) }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
