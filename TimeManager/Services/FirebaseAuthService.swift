import Foundation
import UIKit
import Security
import CryptoKit
import AuthenticationServices
import FirebaseAuth
import FirebaseFirestore

enum AuthServiceError: Error {
    case cancelled                        // ユーザーがApple認証をキャンセル → UIはエラー表示しない（FR-01 Step5）
    case appleAuthorizationFailed(Error)  // ASAuthorizationError
    case firebaseSignInFailed(Error)      // ERR-01
    case timeout                          // NF-01：10秒
}

/// Sign in with Apple → Firebase Authサインインの連携を管理するシングルトン（FR-01）。
final class FirebaseAuthService: NSObject {
    static let shared = FirebaseAuthService()

    private override init() {
        super.init()
    }

    /// Auth.auth().currentUser?.uid（未サインイン時はnil）。RootViewの起動時ルーティング判定に使う
    var currentUserId: String? {
        Auth.auth().currentUser?.uid
    }

    private var currentNonce: String?
    private var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?

    /// FR-01 Step2〜4：ASAuthorizationAppleIDProvider → OAuthProvider.appleCredential
    /// → Auth.auth().signIn(with:) → users/{uid}の存在確認までを一貫して行う。
    /// - Returns: uid と、users/{uid}が存在しなかった（＝初回ログイン）かどうか
    func signInWithApple() async throws -> (uid: String, isNewUser: Bool) {
        // 10秒はFirebaseとの通信だけに使う。Appleの画面を操作している時間を含めると、成功しても
        // 「失敗」と表示され、初期カテゴリも作られなかった（2026-12-26）
        let appleCredential = try await requestAppleIDCredential()
        return try await withTimeout(seconds: 10) {
            guard let identityToken = appleCredential.identityToken,
                  let idTokenString = String(data: identityToken, encoding: .utf8),
                  let nonce = self.currentNonce else {
                throw AuthServiceError.appleAuthorizationFailed(
                    NSError(domain: "FirebaseAuthService", code: -1)
                )
            }

            let firebaseCredential = OAuthProvider.appleCredential(
                withIDToken: idTokenString,
                rawNonce: nonce,
                fullName: appleCredential.fullName
            )

            let authResult: AuthDataResult
            do {
                authResult = try await Auth.auth().signIn(with: firebaseCredential)
            } catch {
                throw AuthServiceError.firebaseSignInFailed(error)
            }

            let uid = authResult.user.uid
            let isNewUser = try await self.ensureUserDocumentExists(uid: uid)
            return (uid, isNewUser)
        }
    }

    func signOut() throws {
        try Auth.auth().signOut()
    }

    // MARK: - Apple authorization（delegateコールバック → async/awaitへのブリッジ）

    @MainActor
    private func requestAppleIDCredential() async throws -> ASAuthorizationAppleIDCredential {
        let nonce = randomNonceString()
        currentNonce = nonce

        let provider = ASAuthorizationAppleIDProvider()
        let request = provider.createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = sha256(nonce)

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    // MARK: - Firestore: users/{uid}（FR-01 Step4）

    private func ensureUserDocumentExists(uid: String) async throws -> Bool {
        let userRef = Firestore.firestore().collection("users").document(uid)
        do {
            let snapshot = try await userRef.getDocument()
            if snapshot.exists {
                return false
            }
            // 途中で終わっても片方だけが残らないよう、利用者と初期カテゴリを一緒に作る
            let batch = Firestore.firestore().batch()
            batch.setData(["id": uid, "createdAt": FieldValue.serverTimestamp()], forDocument: userRef)
            FirestoreService.addDefaultCategories(to: batch, user: userRef)
            try await batch.commit()
            return true
        } catch {
            throw AuthServiceError.firebaseSignInFailed(error)
        }
    }

    // MARK: - Nonce生成（Firebase公式手順：SHA256でハッシュ化した値をApple側に送る）

    private func randomNonceString(length: Int = 32) -> String {
        precondition(length > 0)
        var randomBytes = [UInt8](repeating: 0, count: length)
        let errorCode = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
        if errorCode != errSecSuccess {
            fatalError("Unable to generate nonce. SecRandomCopyBytes failed with OSStatus \(errorCode)")
        }
        let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String(randomBytes.map { charset[Int($0) % charset.count] })
    }

    private func sha256(_ input: String) -> String {
        let hashed = SHA256.hash(data: Data(input.utf8))
        return hashed.compactMap { String(format: "%02x", $0) }.joined()
    }
}

extension FirebaseAuthService: ASAuthorizationControllerDelegate {
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
            continuation?.resume(throwing: AuthServiceError.appleAuthorizationFailed(
                NSError(domain: "FirebaseAuthService", code: -2)
            ))
            continuation = nil
            return
        }
        continuation?.resume(returning: credential)
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if let authError = error as? ASAuthorizationError, authError.code == .canceled {
            continuation?.resume(throwing: AuthServiceError.cancelled)
        } else {
            continuation?.resume(throwing: AuthServiceError.appleAuthorizationFailed(error))
        }
        continuation = nil
    }
}

extension FirebaseAuthService: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

/// 指定秒数以内に完了しなければ`AuthServiceError.timeout`を投げる（NF-01：10秒）。
/// 中断できない通信でも時間どおりに戻る。時間切れの後に届いた結果は捨てる
private func withTimeout<T>(seconds: TimeInterval, operation: @escaping () async throws -> T) async throws -> T {
    let race = TimeoutRace<T>()
    return try await withCheckedThrowingContinuation { continuation in
        race.start(continuation)
        Task {
            do { race.finish(.success(try await operation())) } catch { race.finish(.failure(error)) }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            race.finish(.failure(AuthServiceError.timeout))
        }
    }
}

private final class TimeoutRace<T> {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    func start(_ continuation: CheckedContinuation<T, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func finish(_ result: Result<T, Error>) {
        let waiting = lock.withLock { () -> CheckedContinuation<T, Error>? in
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }
}
