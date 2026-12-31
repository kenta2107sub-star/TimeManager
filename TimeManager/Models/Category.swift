import Foundation

struct Category: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var colorHex: String
    var isDefault: Bool
    /// `CategoryIcon`の名前。知らない名前が入っていても、カテゴリごと読めなくならないように文字列で持つ
    var icon: String? = nil
}

/// カテゴリに付ける12の絵（要件「2026-12-30 約束を時間どおりに始めるための仕様変更」）。並びは選ぶ画面の順
enum CategoryIcon: String, CaseIterable {
    case book, run, work, moon, food, home, game, bath, cart, music, heart, dots

    /// SF Symbolsの名前
    var symbolName: String {
        switch self {
        case .book: return "book"
        case .run: return "figure.run"
        case .work: return "briefcase"
        case .moon: return "moon"
        case .food: return "fork.knife"
        case .home: return "house"
        case .game: return "gamecontroller"
        case .bath: return "bathtub"
        case .cart: return "cart"
        case .music: return "music.note"
        case .heart: return "heart"
        case .dots: return "ellipsis"
        }
    }

    /// 読み上げに使う名前
    var label: String {
        switch self {
        case .book: return "本"
        case .run: return "走る人"
        case .work: return "かばん"
        case .moon: return "月"
        case .food: return "食事"
        case .home: return "家"
        case .game: return "ゲーム"
        case .bath: return "おふろ"
        case .cart: return "買い物"
        case .music: return "音楽"
        case .heart: return "ハート"
        case .dots: return "点"
        }
    }
}

extension Category {
    /// 選んだ絵。選んでいなければ、最初からあるカテゴリには決まった絵を出し、自分で作ったものは`nil`（頭文字）にする。
    /// IDを固定する前に作られた最初のカテゴリは、IDがばらばらなので名前でも見分ける
    var shownIcon: CategoryIcon? {
        if let icon, let chosen = CategoryIcon(rawValue: icon) { return chosen }
        guard isDefault else { return nil }
        let defaults: [(id: String, name: String, icon: CategoryIcon)] = [
            ("default_1", "読書", .book), ("default_2", "運動", .run), ("default_3", "仕事", .work), ("default_4", "睡眠", .moon), ("default_5", "その他", .dots)
        ]
        return (defaults.first { $0.id == id } ?? defaults.first { $0.name == name })?.icon
    }
}
