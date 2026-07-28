import SwiftUI
import FirebaseCore

@main
struct TimeManagerApp: App {
    init() {
        FirebaseApp.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // アプリ全体が日本語UI前提のため、端末の言語設定に関わらず`DatePicker`等の
                // システム標準コンポーネントも日本語（カレンダーの曜日・月名等）で表示する
                // （2026-07-24追加。単発予定の日付ピッカーが英語表示になっていた不具合の修正）
                .environment(\.locale, Locale(identifier: "ja_JP"))
        }
    }
}
