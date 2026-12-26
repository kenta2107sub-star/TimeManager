import SwiftUI

/// 7つの丸トグルチップで曜日を複数選択するコンポーネント。もとはFR-03のスケジュール登録画面
/// （`ScheduleFormView.swift`）専用の`private struct`だったが、FR-22（アプリロックの対象曜日設定）
/// でも同じUIが必要になったため、`Views/Components/`へ共有コンポーネントとして切り出した
/// （2026-08-07。見た目・挙動は変更なし）
struct WeekdaySelector: View {
    @Binding var selectedDays: Set<Weekday>
    var condition: WeeklyDayCondition = .includeHolidays
    /// 保存スケジュールの上書きで外れている曜日。選ばれていない間は点線の丸で示す
    var excludedDays: Set<Weekday> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Weekday.allCases) { day in
                let isSelected = selectedDays.contains(day)
                let isEnabled = condition.allowsSelection(of: day)
                Button {
                    Haptics.impact()
                    if isSelected { selectedDays.remove(day) }
                    else { selectedDays.insert(day) }
                } label: {
                    Text(day.shortLabel)
                        .font(.appFont(.caption, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background {
                            if isSelected {
                                Circle().fill(
                                    LinearGradient(
                                        colors: [.appButton, .appButtonDeep],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            } else {
                                Circle().fill(Color.appPaper)
                            }
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.appInkMuted)
                        .overlay {
                            if !isSelected && excludedDays.contains(day) {
                                Circle().strokeBorder(Color.appInkMuted, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.5]))
                            } else {
                                Circle().stroke(Color.appInkFaint, lineWidth: isSelected ? 0 : 1)
                            }
                        }
                        .clipShape(Circle())
                        .appShadow(.raised, isPressed: !isSelected)
                        .animation(reduceMotion ? nil : DesignTokens.completionAnimation, value: isSelected)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.45)
                .accessibilityLabel(accessibilityLabel(for: day, isSelected: isSelected, isEnabled: isEnabled))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func accessibilityLabel(for day: Weekday, isSelected: Bool, isEnabled: Bool) -> String {
        if !isEnabled { return "\(day.shortLabel)曜日、平日のみでは選択できません" }
        return !isSelected && excludedDays.contains(day) ? "\(day.shortLabel)曜日、上書きで外れています" : "\(day.shortLabel)曜日"
    }
}
