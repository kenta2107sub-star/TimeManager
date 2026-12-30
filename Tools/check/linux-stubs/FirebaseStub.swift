// Linuxの検査だけで使う、Firestoreの型の代役。通信はしない。保存は`isMemoryOnly`の経路でだけ確かめる。
import Foundation

let FirestoreErrorDomain = "FIRFirestoreErrorDomain"
enum FirestoreErrorCode: Int { case unknown = 2, notFound = 5, permissionDenied = 7, unavailable = 14 }
enum FirestoreSource { case `default`, server, cache }
enum ServerTimestampBehavior { case none, estimate, previous }
private func unsupported() -> Never { fatalError("Linuxの検査では、Firestoreへ接続しない") }

final class Firestore {
    static func firestore() -> Firestore { Firestore() }
    func collection(_ path: String) -> CollectionReference { CollectionReference() }
    func batch() -> WriteBatch { WriteBatch() }
    func runTransaction(_ update: @escaping (Transaction, NSErrorPointer) -> Any?) async throws -> Any? { unsupported() }
    struct Decoder { func decode<T: Decodable>(_ t: T.Type, from d: [String: Any]) throws -> T { unsupported() } }
    struct Encoder { func encode<T: Encodable>(_ value: T) throws -> [String: Any] { [:] } }
}
typealias NSErrorPointer = UnsafeMutablePointer<NSError?>?
class Query {
    func limit(to n: Int) -> Query { self }
    func start(afterDocument d: DocumentSnapshot) -> Query { self }
    func whereField(_ f: String, isEqualTo v: Any) -> Query { self }
    func whereField(_ f: String, isGreaterThanOrEqualTo v: Any) -> Query { self }
    func getDocuments(source: FirestoreSource = .default) async throws -> QuerySnapshot { unsupported() }
    func addSnapshotListener(includeMetadataChanges: Bool = false, listener: @escaping (QuerySnapshot?, Error?) -> Void) -> ListenerRegistration { Registration() }
}
final class CollectionReference: Query { func document(_ id: String) -> DocumentReference { DocumentReference(id) } }
final class DocumentReference {
    let documentID: String
    init(_ id: String) { documentID = id }
    func collection(_ path: String) -> CollectionReference { CollectionReference() }
    func getDocument(source: FirestoreSource = .default) async throws -> DocumentSnapshot { unsupported() }
    func setData(_ d: [String: Any], completion: ((Error?) -> Void)? = nil) { unsupported() }
    func setData(_ d: [String: Any], merge: Bool, completion: ((Error?) -> Void)? = nil) { unsupported() }
    func updateData(_ d: [AnyHashable: Any], completion: ((Error?) -> Void)? = nil) { unsupported() }
    func delete(completion: ((Error?) -> Void)? = nil) { unsupported() }
}
struct SnapshotMetadata { var isFromCache = false, hasPendingWrites = false }
class DocumentSnapshot {
    var documentID: String { unsupported() }
    var exists: Bool { unsupported() }
    var metadata: SnapshotMetadata { unsupported() }
    func data() -> [String: Any]? { unsupported() }
    func get(_ f: String) -> Any? { unsupported() }
    func data<T: Decodable>(as t: T.Type, with b: ServerTimestampBehavior = .none) throws -> T { unsupported() }
}
final class QueryDocumentSnapshot: DocumentSnapshot { override func data() -> [String: Any] { unsupported() } }
final class QuerySnapshot { var documents: [QueryDocumentSnapshot] { unsupported() }; var metadata: SnapshotMetadata { unsupported() } }
protocol ListenerRegistration { func remove() }
struct Registration: ListenerRegistration { func remove() {} }
final class WriteBatch {
    @discardableResult func setData(_ d: [String: Any], forDocument r: DocumentReference, merge: Bool = false) -> WriteBatch { self }
    @discardableResult func updateData(_ d: [AnyHashable: Any], forDocument r: DocumentReference) -> WriteBatch { self }
    @discardableResult func deleteDocument(_ r: DocumentReference) -> WriteBatch { self }
    func commit(completion: ((Error?) -> Void)? = nil) { unsupported() }
}
final class Transaction {
    func getDocument(_ r: DocumentReference) throws -> DocumentSnapshot { unsupported() }
    @discardableResult func setData(_ d: [String: Any], forDocument r: DocumentReference, merge: Bool = false) -> Transaction { self }
    @discardableResult func updateData(_ d: [AnyHashable: Any], forDocument r: DocumentReference) -> Transaction { self }
    @discardableResult func deleteDocument(_ r: DocumentReference) -> Transaction { self }
}
final class FieldValue {
    static func serverTimestamp() -> FieldValue { FieldValue() }
    static func delete() -> FieldValue { FieldValue() }
    static func increment(_ v: Int64) -> FieldValue { FieldValue() }
}
