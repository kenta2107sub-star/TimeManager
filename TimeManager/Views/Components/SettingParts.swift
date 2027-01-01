import SwiftUI

// 設定する画面で共通の部品（基本設計12-1）。絵と短い言葉を押して選ぶ形にそろえる

extension View {
    /// 設定する画面の白い枠
    func settingCard() -> some View {
        padding(12).frame(maxWidth: .infinity).softCard(cornerRadius: DesignTokens.cornerRadiusMedium)
    }
}

/// 「−」と「＋」の丸いボタン
struct RoundIconButton: View {
    let systemName: String
    let label: String
    /// 動かしている値。押した後に読み上げる
    var value = ""
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            Image(systemName: systemName).font(.system(size: 20, weight: .medium)).foregroundStyle(Color.appLeafText)
                .frame(width: 46, height: 46).background(Color.appLeafFaint, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// 値の左右に「−」と「＋」を置く欄
struct StepperCard<Center: View>: View {
    /// 読み上げに使う、動かす値の名前
    let label: String
    /// 1回で動く量。「5分」「1日」など
    let step: String
    /// 押した後に読み上げる、いまの値
    let value: String
    var canDecrease = true
    var canIncrease = true
    /// 時刻と日付なら「早く」「遅く」、長さなら「減らす」「増やす」と読み上げる
    var isClock = false
    /// -1か1を渡す
    let move: (Int) -> Void
    @ViewBuilder let center: () -> Center

    var body: some View {
        HStack {
            button("minus", "\(label)を\(step)\(isClock ? "早く" : "減らす")", isEnabled: canDecrease) { move(-1) }
            center().frame(maxWidth: .infinity)
            button("plus", "\(label)を\(step)\(isClock ? "遅く" : "増やす")", isEnabled: canIncrease) { move(1) }
        }
        .settingCard()
    }

    private func button(_ systemName: String, _ text: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        RoundIconButton(systemName: systemName, label: text, value: value, action: action).disabled(!isEnabled).opacity(isEnabled ? 1 : 0.4)
    }
}

extension StepperCard where Center == Text {
    /// 真ん中に、値を大きい文字で出す
    init(label: String, step: String, value: String, canDecrease: Bool = true, canIncrease: Bool = true, isClock: Bool = false, move: @escaping (Int) -> Void) {
        self.init(label: label, step: step, value: value, canDecrease: canDecrease, canIncrease: canIncrease, isClock: isClock, move: move) {
            Text(value).font(.appFont(.title, weight: .medium)).foregroundColor(Color.appInk)
        }
    }
}

/// 選んだものを緑で塗る、文字だけのボタンの並び。1つだけ選ぶ欄にも、いくつも選べる欄にも使う
struct ChipGrid<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    let isSelected: (Value) -> Bool
    let onTap: (Value) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var minimumWidth: CGFloat = 84

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 8)], spacing: 8) {
            ForEach(options, id: \.value) { option in
                let isOn = isSelected(option.value)
                Button {
                    Haptics.impact(.light)
                    onTap(option.value)
                } label: {
                    Text(option.title).font(.appFont(.subheadline)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(isOn ? Color.appButtonText : Color.appInk)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(isOn ? Color.appButton : Color.appCard, in: RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// 横に並ぶ2〜3個から1つを選ぶ。選んだものを白く浮かせる
struct SegmentTabs<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let isOn = selection == option.value
                Button {
                    guard !isOn else { return }
                    Haptics.impact(.light)
                    selection = option.value
                } label: {
                    Text(option.title).font(.appFont(.subheadline)).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(isOn ? Color.appLeafText : Color.appInk)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                        .background { if isOn { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.appCard).appShadow(.soft) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.appInkFaint.opacity(0.6), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

/// 絵と言葉の大きいボタン。右上に、動いている（緑）か止まっている（赤）かの印を付けられる
struct BigTile: View {
    enum Mark { case on, warning }

    let systemName: String
    let title: String
    var mark: Mark?
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        let tint: Color = isDestructive || mark == .warning ? .appDuskText : .appLeafText
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: systemName).font(.system(size: 24)).foregroundStyle(tint).frame(height: 28).accessibilityHidden(true)
                Text(title).font(.appFont(.subheadline)).foregroundStyle(isDestructive || mark == .warning ? tint : Color.appInk)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 10).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 88)
            .overlay(alignment: .topTrailing) {
                if let mark {
                    Image(systemName: mark == .on ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 20)).foregroundStyle(mark == .on ? Color.appLeaf : .appDuskText).padding(8).accessibilityHidden(true)
                }
            }
            .softCard(cornerRadius: DesignTokens.cornerRadiusMedium)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 絵と言葉のカードから1つを選ぶ
struct ChoiceCard: View {
    let systemName: String
    /// 記号の代わりに出す図
    var figure: AnyView?
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusMedium, style: .continuous)
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let figure { figure } else { Image(systemName: systemName).font(.system(size: 26)).frame(height: 32) }
                }
                .accessibilityHidden(true)
                Text(title).font(.appFont(.subheadline)).multilineTextAlignment(.center)
            }
            .foregroundStyle(isSelected ? Color.appLeafText : Color.appInk)
            .padding(.vertical, 12).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(isSelected ? Color.appLeafFaint : Color.appCard, in: shape)
            .overlay { if isSelected { shape.strokeBorder(Color.appLeaf, lineWidth: 3) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 下から出る選び直しの画面。押すたびにその場で変わり、「完了」で閉じる
struct OptionSheet<Content: View>: View {
    let title: String
    var detents: Set<PresentationDetent> = [.medium, .large]
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14, content: content)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.appPaper.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { SaveBar(title: "完了", identifier: "option-done") { dismiss() } }
        }
        .tint(Color.appLeafText)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }
}

/// 選び直しの画面の中の見出し
struct OptionHeading: View {
    let systemName: String
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemName).font(.system(size: 20)).foregroundStyle(Color.appLeafText).frame(width: 26).accessibilityHidden(true)
            Text(title).font(.appFont(.body)).foregroundStyle(Color.appInk)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// カテゴリの絵か頭文字。選んだものは色で塗る
struct CategoryFace: View {
    let category: Category
    var isSelected = false
    /// 選ぶ欄ではない所で、色をそのまま見せる
    var isFilled = false
    var size: CGFloat = 46

    var body: some View {
        let color = Color(hex: category.colorHex), shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        mark
            .foregroundStyle(isSelected || isFilled ? Color.readableTextColor(onHex: category.colorHex) : Color.appInk)
            .frame(width: size, height: size)
            .background(color.opacity(isSelected || isFilled ? 1 : 0.28), in: shape)
            // 薄い色のカテゴリでは、塗りの濃さだけだと選んだことが分かりにくい
            .overlay { if isSelected { shape.inset(by: -4).strokeBorder(Color.appLeafText, lineWidth: 2) } }
            .padding(4)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var mark: some View {
        if let icon = category.shownIcon {
            Image(systemName: icon.symbolName).font(.system(size: size * 0.46))
        } else {
            Text(String(category.name.first ?? "？")).font(.appFont(fixed: size * 0.44, weight: .semibold))
        }
    }
}
