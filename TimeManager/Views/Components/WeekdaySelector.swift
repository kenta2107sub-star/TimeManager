import SwiftUI

/// 7つの丸トグルチップで曜日を複数選択するコンポーネント。もとはFR-03のスケジュール登録画面
/// （`ScheduleFormView.swift`）専用の`private struct`だったが、FR-22（アプリロックの対象曜日設定）
/// でも同じUIが必要になったため、`Views/Components/`へ共有コンポーネントとして切り出した
/// （2026-08-07。見た目・挙動は変更なし）
struct WeekdaySelector: View {
    @Binding var selectedDays: Set<Weekday>
    var condition: WeeklyDayCondition = .includeHolidays

    var body: some View {
        HStack(spacing: 6) {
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
                                        colors: [.appLeaf, .appLeafDeep],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            } else {
                                Circle().fill(Color.appPaper)
                            }
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.appInkMuted)
                        .overlay(
                            Circle().stroke(Color.appInkFaint, lineWidth: isSelected ? 0 : 1)
                        )
                        .clipShape(Circle())
                        .appShadow(.raised, isPressed: !isSelected)
                        .animation(DesignTokens.completionAnimation, value: isSelected)
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .opacity(isEnabled ? 1 : 0.45)
                .accessibilityLabel(isEnabled ? "\(day.shortLabel)曜日" : "\(day.shortLabel)曜日、平日のみでは選択できません")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
