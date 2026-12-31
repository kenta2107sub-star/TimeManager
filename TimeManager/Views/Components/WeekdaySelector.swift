import SwiftUI

/// 平日だけを選んでいるときに出す「祝日は休み」の入り切り
struct HolidayRestButton: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark" : "calendar").font(.system(size: 17, weight: .medium)).accessibilityHidden(true)
                Text("祝日は休み").font(.appFont(.subheadline))
            }
            .foregroundStyle(isOn ? Color.appLeafText : Color.appInkMuted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isOn ? Color.appLeafFaint : Color.appPaper, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn ? "オン" : "オフ")
        .accessibilityHint(WeeklyDayCondition.businessDaysDescription)
    }
}

/// 7つの四角いボタンで曜日を複数選択するコンポーネント（2026-12-31に丸から変更。基本設計12-1）。もとはFR-03のスケジュール登録画面
/// （`ScheduleFormView.swift`）専用の`private struct`だったが、FR-22（アプリロックの対象曜日設定）
/// でも同じUIが必要になったため、`Views/Components/`へ共有コンポーネントとして切り出した
/// （2026-08-07）
struct WeekdaySelector: View {
    @Binding var selectedDays: Set<Weekday>
    var condition: WeeklyDayCondition = .includeHolidays
    /// いつもの日の上書きで外れている曜日。選ばれていない間は点線の枠で示す
    var excludedDays: Set<Weekday> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusChip, style: .continuous)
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
                        .font(.appFont(.body))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isSelected ? Color.appButton : Color.appPaper, in: shape)
                        .foregroundStyle(isSelected ? Color.appButtonText : Color.appInkMuted)
                        .overlay {
                            if !isSelected && excludedDays.contains(day) {
                                shape.strokeBorder(Color.appInkMuted, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.5]))
                            } else if !isSelected {
                                // 暗い表示では、枠がないとボタンの形が見えにくい
                                shape.strokeBorder(Color.appInkFaint)
                            }
                        }
                        .animation(reduceMotion ? nil : DesignTokens.completionAnimation, value: isSelected)
                        // すき間も押せるように、余白をボタンの内側に入れる
                        .padding(.horizontal, 2)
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
