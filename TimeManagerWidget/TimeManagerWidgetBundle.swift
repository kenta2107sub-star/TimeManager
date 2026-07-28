import WidgetKit
import SwiftUI

@main
struct TimeManagerWidgetBundle: WidgetBundle {
    var body: some Widget {
        TimeManagerLiveActivity()
        TodayScheduleWidget()
    }
}
