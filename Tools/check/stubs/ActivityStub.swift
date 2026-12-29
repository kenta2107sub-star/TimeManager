/// Mac には ActivityKit が無いので、型の宣言に必要な分だけを代わりに置く
protocol ActivityAttributes: Codable {
    associatedtype ContentState: Codable & Hashable
}
