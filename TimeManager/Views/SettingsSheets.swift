import SwiftUI

// 設定の絵を押すと、下から出る画面（基本設計12-1「設定」）

/// 新しい予定に、最初から入れておく値
struct PromiseDefaultsSheet: View {
    @State private var values = PromiseDefaults.load()

    var body: some View {
        OptionSheet(title: "新しい予定の初めの値", detents: [.large]) {
            Text("新しく作る予定に、最初から入ります。今ある予定は変わりません")
                .font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted).fixedSize(horizontal: false, vertical: true)
            OptionHeading(systemName: "clock", title: "長さ")
            ChipGrid(options: PromiseDefaults.lengths.map { ($0, ClockText.length($0)) }, isSelected: { values.lengthMinutes == $0 }) { values.lengthMinutes = $0 }
            OptionHeading(systemName: "bell", title: "開始するまでくり返す")
            ChipGrid(options: PromiseNag.intervals.map { ($0, "\($0)分おき") }, isSelected: { values.nag.everyMinutes == $0 }) { values.nag.everyMinutes = $0 }
            OptionHeading(systemName: "repeat", title: "何回まで")
            ChipGrid(options: PromiseNag.counts.map { ($0, "\($0)回") }, isSelected: { values.nag.times == $0 }) { values.nag.times = $0 }
        }
        .onChange(of: values) { $0.save() }
    }
}

/// 遅れの数え方（FR-23）。図で選び、明日から変わる
struct DelayCalculationSheet: View {
    @State private var selected = DelayCalculationMode.draft

    var body: some View {
        OptionSheet(title: "遅れの数え方") {
            HStack(spacing: 8) {
                choice(.endTimeOnly, title: "終了のみ")
                choice(.startAndEnd, title: "開始と終了")
            }
            Text("オレンジが遅れの時間です。" + (selected == DelayCalculationMode.current ? "変えると、明日から変わります"
                : "今日は「\(DelayCalculationMode.current == .endTimeOnly ? "終了のみ" : "開始と終了")」のままで、明日から変わります"))
                .font(.appFont(.subheadline)).foregroundStyle(Color.appInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choice(_ mode: DelayCalculationMode, title: String) -> some View {
        ChoiceCard(systemName: "", figure: AnyView(DelayFigure(countsStart: mode == .startAndEnd)), title: title, isSelected: selected == mode) {
            DelayCalculationMode.draft = mode
            selected = mode
        }
        // 違いは図にしか出ていない
        .accessibilityLabel("\(title)。" + (mode == .startAndEnd ? "開始の遅れと終了の遅れを足して数えます" : "終了の遅れだけを数えます"))
    }
}

/// 上が予定、下が実際。予定からはみ出した分のうち、遅れに数える所をオレンジにする
private struct DelayFigure: View {
    let countsStart: Bool

    var body: some View {
        Canvas { context, _ in
            func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, radius: CGFloat, _ color: Color) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: 14), cornerRadius: radius), with: .color(color))
            }
            bar(14, 8, 70, radius: 7, .appOutline.opacity(0.55))
            bar(38, 34, 70, radius: 7, .appButton)
            for x: CGFloat in [14, 84] {
                var line = Path()
                line.move(to: CGPoint(x: x, y: 2))
                line.addLine(to: CGPoint(x: x, y: 56))
                context.stroke(line, with: .color(.appInkMuted), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
            if countsStart { bar(14, 34, 24, radius: 4, Color(hex: "#F08C00")) }
            bar(84, 34, 24, radius: 4, Color(hex: "#F08C00"))
        }
        .frame(width: 120, height: 58)
    }
}

/// アプリの版、書体の使用条件、サインアウト
struct AccountSheet: View {
    /// サインアウトを選んだことを伝える。実際に行うのは、この画面が閉じ終わってから
    let onSignOut: () -> Void
    @State private var isConfirming = false
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "")（\(info?["CFBundleVersion"] as? String ?? "")）"
    }

    var body: some View {
        OptionSheet(title: "アカウント") {
            HStack {
                Text("アプリの版")
                Spacer()
                Text(version).foregroundStyle(Color.appInkMuted)
            }
            .font(.appFont(.body, weight: .regular)).foregroundStyle(Color.appInk).frame(minHeight: 44).settingCard()
            .accessibilityElement(children: .combine)
            NavigationLink { TypefaceLicenseView() } label: {
                HStack {
                    Text("使用している書体").foregroundStyle(Color.appInk)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Color.appInkMuted).accessibilityHidden(true)
                }
                .font(.appFont(.body, weight: .regular)).frame(minHeight: 44).settingCard().contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button("サインアウト", role: .destructive) { isConfirming = true }.buttonStyle(TextButtonStyle(color: .appDestructive, fillsWidth: true))
        }
        .confirmationDialog("サインアウトしますか？", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("サインアウト", role: .destructive) {
                onSignOut()
                dismiss()
            }
            Button("やめる", role: .cancel) {}
        } message: {
            Text("予定と記録は残ります。")
        }
    }
}

/// 書体の名前と使用条件（SIL OFL 1.1）。使用条件の文書は、書体と一緒にアプリへ入れてある
private struct TypefaceLicenseView: View {
    private static let license = Bundle.main.url(forResource: "LICENSE", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("IBM Plex Sans JP").font(.appFont(.title3)).foregroundStyle(Color.appInk)
                Text(Self.license ?? "SIL Open Font License 1.1").font(.appFont(.footnote, weight: .regular)).foregroundStyle(Color.appInkMuted)
                    .textSelection(.enabled)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.appPaper.ignoresSafeArea())
        .navigationTitle("使用している書体")
        .navigationBarTitleDisplayMode(.inline)
    }
}
