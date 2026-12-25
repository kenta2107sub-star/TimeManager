import Foundation

/// Presentation-only state. Completion never commits a date or scroll position.
struct HomeDaySlideFlow {
    private(set) var revision = 0
    private(set) var targetKey: String?
    private(set) var direction = 1
    private(set) var isAnimating = false

    mutating func begin(targetKey: String, direction: Int) {
        cancel()
        self.targetKey = targetKey
        self.direction = direction < 0 ? -1 : 1
    }

    mutating func start(key: String, width: CGFloat) -> Int? {
        guard targetKey == key, !isAnimating, width.isFinite, width > 0 else { return nil }
        isAnimating = true
        return revision
    }

    func offsets(width: CGFloat, progress: CGFloat) -> (old: CGFloat, new: CGFloat) {
        let distance = CGFloat(direction) * width
        return (-distance * progress, distance * (1 - progress))
    }

    mutating func finish(_ request: Int) -> Bool {
        guard request == revision, isAnimating else { return false }
        cancel()
        return true
    }

    mutating func cancel() {
        revision &+= 1
        targetKey = nil
        isAnimating = false
    }
}

enum HomeDayReturnAction: Equatable {
    case scrollToTop
    case showToday(direction: Int)
    case none

    init(atTop: Bool, displayedDate: Date, today: Date, calendar: Calendar = .current) {
        guard atTop else { self = .scrollToTop; return }
        switch calendar.compare(displayedDate, to: today, toGranularity: .day) {
        case .orderedAscending: self = .showToday(direction: 1)
        case .orderedDescending: self = .showToday(direction: -1)
        case .orderedSame: self = .none
        }
    }
}

struct NativeTabReturnGate {
    struct Ticket { let serial: Int; let programRevision: Int; let index: Int }
    private var serial = 0
    mutating func begin(programRevision: Int, index: Int) -> Ticket {
        serial &+= 1
        return Ticket(serial: serial, programRevision: programRevision, index: index)
    }
    mutating func cancel() { serial &+= 1 }
    mutating func consume(_ ticket: Ticket, programRevision: Int, selectedIndex: Int) -> Bool {
        guard ticket.serial == serial, ticket.programRevision == programRevision, ticket.index == selectedIndex else { return false }
        serial &+= 1
        return true
    }
}

struct CalendarReturnFlow {
    enum Phase: Equatable { case idle, revealingMonth, slidingMonth, focusingHeading }
    private(set) var revision = 0
    private(set) var phase = Phase.idle
    private(set) var direction = 0

    @discardableResult mutating func begin(direction: Int, monthVisible: Bool, reduceMotion: Bool) -> Int {
        revision &+= 1
        self.direction = direction
        phase = direction == 0 || reduceMotion ? .focusingHeading : monthVisible ? .slidingMonth : .revealingMonth
        return revision
    }

    @discardableResult mutating func advance(_ request: Int, from expected: Phase) -> Bool {
        guard revision == request, phase == expected else { return false }
        switch phase {
        case .revealingMonth: phase = .slidingMonth
        case .slidingMonth: phase = .focusingHeading
        case .focusingHeading: phase = .idle
        case .idle: return false
        }
        return true
    }

    mutating func cancel() { revision &+= 1; phase = .idle }

    static func direction(from old: Date, to today: Date, calendar: Calendar = .current) -> Int {
        calendar.isDate(old, equalTo: today, toGranularity: .month) ? 0 : old < today ? 1 : -1
    }
}

enum ScheduleReturnGeometry {
    static func hasReachedTop(currentOffset: CGFloat, destinationOffset: CGFloat) -> Bool {
        currentOffset <= destinationOffset + 1
    }

    static func offset(target: CGRect, boundsHeight: CGFloat, contentHeight: CGFloat,
                       topInset: CGFloat, bottomInset: CGFloat, centered: Bool) -> CGFloat {
        let visibleHeight = max(0, boundsHeight - topInset - bottomInset)
        let desired = (centered ? target.origin.y + target.size.height / 2 - visibleHeight / 2 : target.origin.y) - topInset
        return min(max(-topInset, desired), max(-topInset, contentHeight - boundsHeight + bottomInset))
    }

    static func isVisible(_ target: CGRect, in viewport: CGRect, tolerance: CGFloat = 1) -> Bool {
        viewport.size.height > 0 && viewport.size.width > 0 &&
            target.origin.y >= viewport.origin.y - tolerance &&
            target.origin.y + target.size.height <= viewport.origin.y + viewport.size.height + tolerance &&
            target.origin.x >= viewport.origin.x - tolerance &&
            target.origin.x + target.size.width <= viewport.origin.x + viewport.size.width + tolerance
    }

    static func monthIsVisible(_ month: CGRect, in viewport: CGRect) -> Bool {
        guard viewport.size.height > 0, viewport.size.width > 0, month.size.height > 0, month.size.width > 0 else { return false }
        let height = min(month.origin.y + month.size.height, viewport.origin.y + viewport.size.height) - max(month.origin.y, viewport.origin.y)
        let width = min(month.origin.x + month.size.width, viewport.origin.x + viewport.size.width) - max(month.origin.x, viewport.origin.x)
        return height > 0 && width > 0 && height >= min(100, month.size.height, viewport.size.height) - 1 &&
            width >= min(month.size.width, viewport.size.width) - 1
    }
}
