import SwiftUI
import XCTest
@testable import TimeManager

/// アプリの書体（詳細設計15-7）。書体の名前はファイル名と違うので、実際に読めることを確かめる
final class AppTypefaceTests: XCTestCase {
    func testAllThreeWeightsAreBundledAndLoad() {
        XCTAssertEqual(AppTypeface.available, [AppTypeface.regular, AppTypeface.medium, AppTypeface.semiBold])
        for name in AppTypeface.files.keys {
            XCTAssertEqual(UIFont(name: name, size: 17)?.familyName, "IBM Plex Sans JP", name)
        }
        XCTAssertNotNil(Bundle.main.url(forResource: "LICENSE", withExtension: "txt"), "使用条件の文書を一緒に入れる")
    }

    /// ウィジェットは別のプロセスが描くので、`UIAppFonts`とファイルの両方がそろっていないと読めない
    func testExtensionsDeclareAndContainTheirFonts() throws {
        let expected = ["TimeManagerWidget": ["IBMPlexSansJP-Regular.otf", "IBMPlexSansJP-SemiBold.otf"],
                        "TimeManagerActivityReport": ["IBMPlexSansJP-SemiBold.otf"]]
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        for (name, files) in expected {
            let bundle = try XCTUnwrap(Bundle(url: plugIns.appendingPathComponent(name + ".appex")), name)
            XCTAssertEqual((bundle.object(forInfoDictionaryKey: "UIAppFonts") as? [String])?.sorted(), files, name)
            for file in files { XCTAssertNotNil(bundle.url(forResource: file, withExtension: nil), "\(name) \(file)") }
        }
    }

    func testSizesMatchTheSystemTextStyles() {
        let standard = UITraitCollection(preferredContentSizeCategory: .large)
        let styles: [(Font.TextStyle, UIFont.TextStyle)] = [
            (.largeTitle, .largeTitle), (.title, .title1), (.title2, .title2), (.title3, .title3), (.headline, .headline), (.body, .body),
            (.callout, .callout), (.subheadline, .subheadline), (.footnote, .footnote), (.caption, .caption1), (.caption2, .caption2)
        ]
        for (style, system) in styles {
            XCTAssertEqual(AppTypeface.size(of: style), UIFont.preferredFont(forTextStyle: system, compatibleWith: standard).pointSize, "\(system.rawValue)")
        }
    }

    /// 名前を間違えた絵は、エラーにならず空のまま表示される
    func testSymbolsOnTheSettingScreensExist() {
        let names = ["plus", "minus", "xmark", "trash", "pencil", "flag", "stop", "repeat", "bell", "lock", "barcode", "barcode.viewfinder", "sun.max",
                     "clock", "calendar", "checkmark", "circle", "largecircle.fill.circle", "text.alignleft", "tray.and.arrow.down", "bookmark", "arrow.up.arrow.down",
                     "hourglass.bottomhalf.filled", "checkmark.circle.fill", "exclamationmark.circle.fill",
                     "chevron.right", "arrow.right", "arrow.down", "arrow.uturn.backward", "hourglass", "moon", "minus.circle", "exclamationmark",
                     "tag", "person", "clock.badge.exclamationmark", "1.circle", "gift", "note.text", "chevron.left", "square.stack"]
            + CategoryIcon.allCases.map(\.symbolName)
        for name in names { XCTAssertNotNil(UIImage(systemName: name), name) }
        XCTAssertEqual(CategoryIcon.allCases.count, 12)
    }

    func testWeightFallsBackToTheNearestBundledFile() {
        let all: Set = [AppTypeface.regular, AppTypeface.medium, AppTypeface.semiBold]
        XCTAssertEqual(AppTypeface.name(for: .regular, in: all), AppTypeface.regular)
        XCTAssertEqual(AppTypeface.name(for: .medium, in: all), AppTypeface.medium)
        XCTAssertEqual(AppTypeface.name(for: .semibold, in: all), AppTypeface.semiBold)
        XCTAssertEqual(AppTypeface.name(for: .bold, in: all), AppTypeface.semiBold)
        // ウィジェットには2つ、残り時間の拡張には1つだけを入れている
        XCTAssertEqual(AppTypeface.name(for: .medium, in: [AppTypeface.regular, AppTypeface.semiBold]), AppTypeface.semiBold)
        XCTAssertEqual(AppTypeface.name(for: .regular, in: [AppTypeface.semiBold]), AppTypeface.semiBold)
        XCTAssertNil(AppTypeface.name(for: .regular, in: []), "読めなければiOSの書体を使う")
    }

    /// 数字の幅がそろっていないと、残り時間が1秒ごとに揺れる
    func testDigitsHaveTheSameWidth() throws {
        for name in AppTypeface.files.keys {
            let font = try XCTUnwrap(UIFont(name: name, size: 100))
            let widths = (0...9).map { (String($0) as NSString).size(withAttributes: [.font: font]).width }
            XCTAssertEqual(try XCTUnwrap(widths.max()), try XCTUnwrap(widths.min()), accuracy: 0.2, name)
        }
    }
}
