import SwiftUI

struct ScheduleTimelineView: View {
    @Environment(\.scheduleInteractionsSuppressed) private var interactionsSuppressed
    let segments: [ScheduleDaySegment]
    let category: (Schedule) -> Category?
    var editDestination: ((ScheduleOccurrence) -> AnyView)? = nil
    var recordControls: ((ScheduleOccurrence) -> AnyView)? = nil
    @State private var overlapGroup: ScheduleTimelineLayout.OverlapGroup?
    @State private var didInitialScroll = false
    @State private var retainedContentHeight = 2204.0
    @ScaledMetric(relativeTo: .caption) private var minimumBandHeight = 44.0
    @ScaledMetric(relativeTo: .caption) private var minimumControlHeight = 56.0

    var body: some View {
        let placements = ScheduleTimelineLayout.placements(segments, hasRecordControls: recordControls != nil,
            minimumBandHeight: minimumBandHeight, minimumControlHeight: minimumControlHeight)
        let map = ScheduleTimelineLayout.VerticalMap(segments, hasRecordControls: recordControls != nil,
            minimumBandHeight: minimumBandHeight, minimumControlHeight: minimumControlHeight)
        let hourPositions = (0...24).map { map.y(at: Double($0 * 60)) }
        let markerTops = ScheduleTimelineLayout.axisMarkerTops(placements, hourPositions: hourPositions)
        Group {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        ZStack(alignment: .topLeading) {
                            ForEach(0..<25, id: \.self) { hour in
                                HStack(alignment: .top, spacing: 4) {
                                    Text(String(format: "%02d:00", hour)).font(.caption2).monospacedDigit().frame(width: 44, alignment: .leading)
                                    Rectangle().fill(Color.appInkFaint).frame(height: 0.5)
                                }
                                .frame(width: geometry.size.width)
                                .offset(y: hourPositions[hour]).id(hour)
                            }
                            ForEach(placements) { placement in
                                eventBand(placement, availableWidth: geometry.size.width)
                            }
                            ForEach(placements.filter { $0.groupIDs.count > 1 && $0.id == $0.groupIDs.first }) { placement in
                                Button {
                                    overlapGroup = ScheduleTimelineLayout.OverlapGroup(placements: placements.filter { placement.groupIDs.contains($0.id) })
                                } label: {
                                    HStack(spacing: 2) {
                                        Image(systemName: "square.on.square")
                                        Text("\(placement.groupIDs.count)").monospacedDigit()
                                    }
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 32, height: 24)
                                    .background(Color.appPaper, in: RoundedRectangle(cornerRadius: 5))
                                    .overlay { RoundedRectangle(cornerRadius: 5).stroke(Color.appInkFaint) }
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(interactionsSuppressed)
                                .accessibilityLabel("重なる予定\(placement.groupIDs.count)件をすべて表示")
                                .offset(y: markerTops[placement.id] ?? placement.top)
                            }
                        }
                        .frame(width: geometry.size.width,
                               height: max(retainedContentHeight, map.y(at: 1440) + 54, (markerTops.values.max() ?? 0) + 44), alignment: .topLeading)
                        .opacity(segments.isEmpty ? 0 : 1)
                    }
                    .overlay(alignment: .topLeading) {
                        if segments.isEmpty { Text("時間の予定はありません").foregroundStyle(Color.appInkMuted).padding(.vertical, 20) }
                    }
                    .onAppear {
                        retainedContentHeight = max(retainedContentHeight, map.y(at: 1440) + 54)
                        guard !didInitialScroll else { return }
                        didInitialScroll = true
                        proxy.scrollTo(max(0, Int((placements.first?.segment.top ?? 0) / 90) - 1), anchor: .top)
                    }
                    .onChange(of: map.y(at: 1440)) { height in retainedContentHeight = max(retainedContentHeight, height + 54) }
                }
            }
            .frame(height: 390)
        }
        .sheet(item: $overlapGroup) { group in
            let rows = group.placements(from: placements)
            NavigationStack {
                List(rows) { placement in
                    let occurrence = placement.segment.occurrence
                    HStack(spacing: 8) {
                        NavigationLink(value: occurrence) {
                            eventLabel(placement.segment, hex: category(occurrence.schedule)?.colorHex ?? "#CED4DA")
                        }
                        .buttonStyle(.plain)
                        .disabled(interactionsSuppressed)
                        .accessibilityLabel("\(occurrence.schedule.title)、\(occurrence.interval.start.formatted(date: .complete, time: .shortened))から\(occurrence.interval.end.formatted(date: .complete, time: .shortened))、\(occurrence.schedule.isProtectedTime ? "約束の時間" : "時間の予定")")
                        if occurrence.schedule.isProtectedTime, let recordControls { recordControls(occurrence) }
                    }
                    .listRowBackground(Color(hex: category(occurrence.schedule)?.colorHex ?? "#CED4DA"))
                }
                .navigationTitle("重なる予定 \(rows.count)件")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { overlapGroup = nil } } }
                .navigationDestination(for: ScheduleOccurrence.self) { occurrence in
                    if let editDestination { editDestination(occurrence) }
                }
            }
            .onChange(of: rows.isEmpty) { isEmpty in
                if isEmpty { overlapGroup = nil }
            }
        }
    }

    private func eventBand(_ placement: ScheduleTimelineLayout.Placement, availableWidth: CGFloat) -> some View {
        let segment = placement.segment
        let occurrence = segment.occurrence
        let schedule = occurrence.schedule
        let hex = category(schedule)?.colorHex ?? "#CED4DA"
        let startDescription = occurrence.interval.start.formatted(date: .complete, time: .shortened)
        let endDescription = occurrence.interval.end.formatted(date: .complete, time: .shortened)
        let protectionDescription = schedule.isProtectedTime ? "約束の時間" : "時間の予定"
        let accessibilityLabel: String = "\(schedule.title)、\(startDescription)から\(endDescription)、\(protectionDescription)"
        return HStack(alignment: .top, spacing: 4) {
            NavigationLink(value: occurrence) {
                eventLabel(segment, hex: hex)
            }
            .buttonStyle(.plain)
            .disabled(interactionsSuppressed)
            .accessibilityLabel(accessibilityLabel)
            if schedule.isProtectedTime, let recordControls {
                recordControls(occurrence).frame(width: 64).padding(.trailing, 4).padding(.top, 6).disabled(interactionsSuppressed)
            }
        }
        .frame(width: max(0, availableWidth - 48 - placement.horizontalOffset), height: placement.height, alignment: .topLeading)
        .background(Color(hex: hex), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(Color.appInk.opacity(0.25), lineWidth: 0.5).allowsHitTesting(false) }
        .offset(x: 48 + placement.horizontalOffset, y: placement.top)
    }

    private func eventLabel(_ segment: ScheduleDaySegment, hex: String) -> some View {
        let schedule = segment.occurrence.schedule
        return VStack(alignment: .leading, spacing: 2) {
            Text(schedule.title).font(.subheadline.weight(.bold)).lineLimit(1)
            HStack(spacing: 2) {
                Text(segment.visibleStart > segment.occurrence.interval.start
                     ? "前日から〜" + schedule.endTime
                     : schedule.startTime + "〜" + (schedule.endTime < schedule.startTime ? "翌" : "") + schedule.endTime)
                    .monospacedDigit().lineLimit(1)
                Image(systemName: schedule.isProtectedTime ? "lock.fill" : "lock.open")
            }
            .font(.caption2)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Color.readableTextColor(onHex: hex))
        .contentShape(Rectangle())
    }
}
