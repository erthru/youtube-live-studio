import Foundation
import Combine

@MainActor
final class AuthService: ObservableObject {
    @Published private(set) var isSignedIn: Bool = false
    @Published private(set) var accountEmail: String?
    @Published private(set) var isBusy: Bool = false
    @Published var lastError: String?

    // TODO: Implement Google OAuth 2.0 (PKCE) + YouTube Data API scopes.
    // Tokens should be stored in macOS Keychain (never committed to git).
    func signIn() async {
        isBusy = true
        defer { isBusy = false }
        // Placeholder so the UI flow can be exercised before OAuth is wired.
        accountEmail = "not-connected@example.com"
        isSignedIn = true
    }

    func signOut() {
        accountEmail = nil
        isSignedIn = false
        lastError = nil
    }
}
