import XCTest
#if canImport(TimeManager)
@testable import TimeManager
#endif

@MainActor
final class ScheduleInteractionGateTests: XCTestCase {
    func testVerticalAndUncommittedDragsKeepControlsEnabled() {
        for (x, y) in [(0.0, 18.0), (15, 0), (45, 60), (39.9, 0)] {
            let gate = ScheduleInteractionGate()
            XCTAssertNil(gate.suppressForSwipe(x: x, y: y, verticalDrag: false))
            XCTAssertFalse(gate.isSuppressed)
        }
    }

    func testVerticalPrioritySurvivesHorizontalTail() {
        let gate = ScheduleInteractionGate()
        XCTAssertNil(gate.suppressForSwipe(x: -80, y: 1, verticalDrag: true))
        XCTAssertFalse(gate.isSuppressed)
    }

    func testHorizontalSwipesKeepDirectionAndTapSuppression() {
        for (x, offset) in [(-60.0, 1), (60, -1)] {
            let gate = ScheduleInteractionGate()
            XCTAssertEqual(gate.suppressForSwipe(x: x, y: 5, verticalDrag: false), offset)
            XCTAssertTrue(gate.isSuppressed)
        }
    }
}
