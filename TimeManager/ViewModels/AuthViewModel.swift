import Foundation

/// FR-01ログイン状態管理・初回ログイン判定。
@MainActor
final class AuthViewModel: ObservableObject {
    @Published var isSignedIn = false
    @Published var isSigningIn = false
    @Published var isNewUser = false
    @Published var didCompleteOnboarding = false
    @Published var errorMessage: String?

    /// FR-01 Step1：起動時に既存セッションがあるか確認する
    func checkExistingSession() {
        guard let uid = FirebaseAuthService.shared.currentUserId else {
            FirestoreService.shared.stopListening()
            return
        }
        FirestoreService.shared.startListening(uid: uid)
        isSignedIn = true
    }

    /// テスト用：初回ログイン状態に戻して動作確認できるようにする（設計書に定義されたFRではなく、
    /// SettingsViewから一時的に呼び出す。本実装完了後に残すか削除するかは別途判断する）
    func signOut() {
        FirestoreService.shared.stopListening()
        try? FirebaseAuthService.shared.signOut()
        isSignedIn = false
        isNewUser = false
        didCompleteOnboarding = false
    }

    func signInWithApple() async {
        isSigningIn = true
        errorMessage = nil
        do {
            let (uid, isNewUser) = try await FirebaseAuthService.shared.signInWithApple()
            if isNewUser {
                try? await FirestoreService.shared.seedDefaultCategories(uid: uid)
            }
            FirestoreService.shared.startListening(uid: uid)
            self.isNewUser = isNewUser
            isSignedIn = true
        } catch AuthServiceError.cancelled {
            // ユーザーがキャンセルした場合は何もしない（FR-01 Step5）
        } catch {
            errorMessage = "ログインに失敗しました。もう一度お試しください。"
        }
        isSigningIn = false
    }
}
