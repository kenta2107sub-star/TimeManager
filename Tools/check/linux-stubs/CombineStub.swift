// Linuxの検査だけで使う、Combineの最小限の代役。製品には入らない。
import Foundation

final class AnyCancellable: Hashable {
    private var onCancel: (() -> Void)?
    init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    deinit { cancel() }
    func cancel() { onCancel?(); onCancel = nil }
    func store(in set: inout Set<AnyCancellable>) { set.insert(self) }
    static func == (l: AnyCancellable, r: AnyCancellable) -> Bool { l === r }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}

protocol Publisher<Output, Failure> {
    associatedtype Output
    associatedtype Failure: Error
    func attach(_ receive: @escaping (Output) -> Void) -> AnyCancellable
}

struct AnyPublisher<Output, Failure: Error>: Publisher {
    let run: (@escaping (Output) -> Void) -> AnyCancellable
    func attach(_ receive: @escaping (Output) -> Void) -> AnyCancellable { run(receive) }
}

final class Listeners<Output> {
    private var items: [Int: (Output) -> Void] = [:]
    private var next = 0
    func add(_ f: @escaping (Output) -> Void) -> AnyCancellable {
        next += 1
        let id = next
        items[id] = f
        return AnyCancellable { [weak self] in self?.items[id] = nil }
    }
    func send(_ value: Output) { items.sorted { $0.key < $1.key }.forEach { $0.value(value) } }
}

final class PassthroughSubject<Output, Failure: Error>: Publisher {
    private let listeners = Listeners<Output>()
    func attach(_ receive: @escaping (Output) -> Void) -> AnyCancellable { listeners.add(receive) }
    func send(_ value: Output) { listeners.send(value) }
}
extension PassthroughSubject where Output == Void { func send() { send(()) } }
typealias ObservableObjectPublisher = PassthroughSubject<Void, Never>

protocol ObservableObject: AnyObject { var objectWillChange: ObservableObjectPublisher { get } }
private var changePublishers: [ObjectIdentifier: (owner: () -> AnyObject?, publisher: ObservableObjectPublisher)] = [:]
private let changeLock = NSRecursiveLock()
extension ObservableObject {
    var objectWillChange: ObservableObjectPublisher {
        changeLock.lock(); defer { changeLock.unlock() }
        if let found = changePublishers[ObjectIdentifier(self)], found.owner() === self { return found.publisher }
        let publisher = ObservableObjectPublisher()
        changePublishers[ObjectIdentifier(self)] = ({ [weak self] in self }, publisher)
        return publisher
    }
}

@propertyWrapper
struct Published<Value> {
    final class Box { var value: Value; let listeners = Listeners<Value>(); init(_ v: Value) { value = v } }
    struct Publisher: Combine_Publisher {
        typealias Output = Value
        typealias Failure = Never
        let box: Box
        var set: ((Value) -> Void)?
        var retained = Retained()
        func attach(_ receive: @escaping (Value) -> Void) -> AnyCancellable { receive(box.value); return box.listeners.add(receive) }
    }
    final class Retained { var items: [AnyCancellable] = [] }
    private let box: Box
    private let retained = Retained()
    init(wrappedValue: Value) { box = Box(wrappedValue) }
    init(initialValue: Value) { box = Box(initialValue) }
    @available(*, unavailable) var wrappedValue: Value { get { fatalError() } set { fatalError() } }
    static subscript<Owner: ObservableObject>(_enclosingInstance owner: Owner, wrapped _: ReferenceWritableKeyPath<Owner, Value>,
                                              storage storage: ReferenceWritableKeyPath<Owner, Self>) -> Value {
        get { owner[keyPath: storage].box.value }
        set {
            let box = owner[keyPath: storage].box
            owner.objectWillChange.send()
            // Combineと同じく、購読者には値が入る前に新しい値を渡す
            box.listeners.send(newValue)
            box.value = newValue
        }
    }
    static subscript<Owner: ObservableObject>(_enclosingInstance owner: Owner, projected _: KeyPath<Owner, Publisher>,
                                              storage storage: ReferenceWritableKeyPath<Owner, Self>) -> Publisher {
        get {
            let published = owner[keyPath: storage]
            return Publisher(box: published.box, set: { [weak owner] value in
                guard let owner else { return }
                owner.objectWillChange.send()
                owner[keyPath: storage].box.listeners.send(value)
                owner[keyPath: storage].box.value = value
            }, retained: published.retained)
        }
        set {}
    }
    @available(*, unavailable) var projectedValue: Publisher { get { fatalError() } set { fatalError() } }
}
typealias Combine_Publisher = Publisher

extension Publisher {
    func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> { AnyPublisher(run: attach) }
    func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable { attach(receiveValue) }
    func map<T>(_ f: @escaping (Output) -> T) -> AnyPublisher<T, Failure> { AnyPublisher { r in attach { r(f($0)) } } }
    func compactMap<T>(_ f: @escaping (Output) -> T?) -> AnyPublisher<T, Failure> { AnyPublisher { r in attach { if let v = f($0) { r(v) } } } }
    func receive(on queue: DispatchQueue) -> AnyPublisher<Output, Failure> {
        AnyPublisher { r in
            let state = Flag()
            let inner = attach { value in queue.async { if !state.cancelled { r(value) } } }
            return AnyCancellable { state.cancelled = true; inner.cancel() }
        }
    }
    func dropFirst(_ count: Int = 1) -> AnyPublisher<Output, Failure> {
        AnyPublisher { r in var left = count; return attach { if left > 0 { left -= 1 } else { r($0) } } }
    }
    func first(where match: @escaping (Output) -> Bool = { _ in true }) -> AnyPublisher<Output, Failure> {
        AnyPublisher { r in var found = false; return attach { if !found, match($0) { found = true; r($0) } } }
    }
    func merge<P: Publisher>(with other: P) -> AnyPublisher<Output, Failure> where P.Output == Output {
        AnyPublisher { r in let a = attach(r), b = other.attach(r); return AnyCancellable { a.cancel(); b.cancel() } }
    }
    func combineLatest<P: Publisher>(_ p: P) -> AnyPublisher<(Output, P.Output), Failure> {
        AnyPublisher { r in
            var a: Output?, b: P.Output?
            func emit() { if let a, let b { r((a, b)) } }
            let x = attach { a = $0; emit() }, y = p.attach { b = $0; emit() }
            return AnyCancellable { x.cancel(); y.cancel() }
        }
    }
    func combineLatest<P: Publisher, Q: Publisher>(_ p: P, _ q: Q) -> AnyPublisher<(Output, P.Output, Q.Output), Failure> {
        combineLatest(p).combineLatest(q).map { ($0.0, $0.1, $1) }
    }
    func combineLatest<P: Publisher, Q: Publisher, S: Publisher>(_ p: P, _ q: Q, _ s: S) -> AnyPublisher<(Output, P.Output, Q.Output, S.Output), Failure> {
        combineLatest(p, q).combineLatest(s).map { ($0.0, $0.1, $0.2, $1) }
    }
    func assign(to target: inout Published<Output>.Publisher) {
        guard let set = target.set else { return }
        target.retained.items.append(attach(set))
    }
}
extension Publisher where Output: Equatable {
    func removeDuplicates() -> AnyPublisher<Output, Failure> {
        AnyPublisher { r in var last: Output?; return attach { if last != $0 { last = $0; r($0) } } }
    }
}
private final class Flag { var cancelled = false }

extension NotificationCenter {
    func publisher(for name: Notification.Name) -> AnyPublisher<Notification, Never> {
        AnyPublisher { r in
            let token = self.addObserver(forName: name, object: nil, queue: nil) { r($0) }
            return AnyCancellable { self.removeObserver(token) }
        }
    }
}
