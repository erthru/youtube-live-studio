import Foundation
import Combine
import AppKit
import Network


struct GoogleTokenResponse: Decodable {
    let accessToken: String
    let expiresIn: Int?
    let refreshToken: String?
    let scope: String?
    let tokenType: String?
    let idToken: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
        case tokenType = "token_type"
        case idToken = "id_token"
    }
}

struct GoogleUserInfo: Decodable {
    let email: String?
    let name: String?
    let picture: String?
}

@MainActor
final class AuthService: NSObject, ObservableObject {
    @Published private(set) var isSignedIn: Bool = false
    @Published private(set) var accountEmail: String?
    @Published private(set) var accountName: String?
    @Published private(set) var isBusy: Bool = false
    @Published var lastError: String?

    private let keychainService = "com.erthru.YoutubeLiveStudio.oauth"
    private let refreshTokenAccount = "google-refresh-token"
    private let emailAccount = "google-email"

    private var accessToken: String?
    private var accessTokenExpiry: Date?

    override init() {
        super.init()
        // Restore session if we have a refresh token.
        if let refresh = KeychainStore.load(service: keychainService, account: refreshTokenAccount), !refresh.isEmpty {
            isSignedIn = true
            accountEmail = KeychainStore.load(service: keychainService, account: emailAccount) ?? "Signed in"
        }
    }

    var hasRefreshToken: Bool {
        guard let refresh = KeychainStore.load(service: keychainService, account: refreshTokenAccount) else { return false }
        return !refresh.isEmpty
    }

    func signIn() async {
        lastError = nil

        guard GoogleOAuthConfig.isConfigured else {
            lastError = "Google OAuth is not configured. Copy Secrets.example.plist to Secrets.plist and set GOOGLE_CLIENT_ID (see README notes in code)."
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let token = try await runInteractiveOAuth()
            try persist(token: token)
            accessToken = token.accessToken
            if let expiresIn = token.expiresIn {
                accessTokenExpiry = Date().addingTimeInterval(TimeInterval(expiresIn - 30))
            }
            isSignedIn = true
            await fetchUserInfo()
        } catch {
            if (error as NSError).code == NSUserCancelledError {
                lastError = "Sign-in cancelled."
            } else {
                lastError = error.localizedDescription
            }
            isSignedIn = hasRefreshToken
        }
    }

    func signOut() {
        KeychainStore.delete(service: keychainService, account: refreshTokenAccount)
        KeychainStore.delete(service: keychainService, account: emailAccount)
        accessToken = nil
        accessTokenExpiry = nil
        accountEmail = nil
        accountName = nil
        isSignedIn = false
        lastError = nil
    }

    /// Returns a valid access token, refreshing if needed.
    func validAccessToken() async throws -> String {
        if let token = accessToken, let expiry = accessTokenExpiry, expiry > Date() {
            return token
        }
        guard let refresh = KeychainStore.load(service: keychainService, account: refreshTokenAccount), !refresh.isEmpty else {
            throw NSError(domain: "AuthService", code: 401, userInfo: [NSLocalizedDescriptionKey: "Not signed in. Please sign in again."])
        }
        let token = try await refreshAccessToken(refreshToken: refresh)
        accessToken = token.accessToken
        if let expiresIn = token.expiresIn {
            accessTokenExpiry = Date().addingTimeInterval(TimeInterval(expiresIn - 30))
        }
        // Google may or may not return a new refresh token; keep existing if not.
        if let newRefresh = token.refreshToken, !newRefresh.isEmpty {
            try KeychainStore.save(newRefresh, service: keychainService, account: refreshTokenAccount)
        }
        isSignedIn = true
        return token.accessToken
    }

    // MARK: - OAuth

    private func runInteractiveOAuth() async throws -> GoogleTokenResponse {
        let verifier = PKCE.makeVerifier()
        let challenge = PKCE.challenge(from: verifier)
        let state = PKCE.makeState()

        // Use a loopback redirect (Google desktop OAuth recommended).
        let handle = try await LoopbackServer.start(expectedPath: GoogleOAuthConfig.redirectPath)
        let redirectURI = handle.redirectURI

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: GoogleOAuthConfig.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleOAuthConfig.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "include_granted_scopes", value: "true"),
            URLQueryItem(name: "state", value: state)
        ]
        guard let authURL = components.url else {
            throw NSError(domain: "AuthService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to build auth URL."])
        }

        let callbackURL = try await LoopbackServer.waitForCallback(handle: handle, expectedPath: GoogleOAuthConfig.redirectPath, openURL: authURL)

        guard let cb = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw NSError(domain: "AuthService", code: -2, userInfo: [NSLocalizedDescriptionKey: "Invalid OAuth callback."])
        }
        let params = Dictionary(uniqueKeysWithValues: (cb.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        if let err = params["error"] {
            throw NSError(domain: "AuthService", code: -3, userInfo: [NSLocalizedDescriptionKey: "Google OAuth error: \(err)"])
        }
        guard params["state"] == state else {
            throw NSError(domain: "AuthService", code: -4, userInfo: [NSLocalizedDescriptionKey: "OAuth state mismatch."])
        }
        guard let code = params["code"], !code.isEmpty else {
            throw NSError(domain: "AuthService", code: -5, userInfo: [NSLocalizedDescriptionKey: "Missing authorization code."])
        }

        return try await exchangeCode(code: code, verifier: verifier, redirectURI: redirectURI)
    }

    private func exchangeCode(code: String, verifier: String, redirectURI: String) async throws -> GoogleTokenResponse {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body: [String: String] = [
            "client_id": GoogleOAuthConfig.clientID,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI
        ]
        if !GoogleOAuthConfig.clientSecret.isEmpty && !GoogleOAuthConfig.clientSecret.contains("YOUR_GOOGLE_CLIENT_SECRET") {
            body["client_secret"] = GoogleOAuthConfig.clientSecret
        }
        req.httpBody = formEncoded(body).data(using: .utf8)
        return try await decodeTokenResponse(req)
    }

    private func refreshAccessToken(refreshToken: String) async throws -> GoogleTokenResponse {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body: [String: String] = [
            "client_id": GoogleOAuthConfig.clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        if !GoogleOAuthConfig.clientSecret.isEmpty && !GoogleOAuthConfig.clientSecret.contains("YOUR_GOOGLE_CLIENT_SECRET") {
            body["client_secret"] = GoogleOAuthConfig.clientSecret
        }
        req.httpBody = formEncoded(body).data(using: .utf8)
        return try await decodeTokenResponse(req)
    }

    private func decodeTokenResponse(_ req: URLRequest) async throws -> GoogleTokenResponse {
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw NSError(domain: "AuthService", code: -10, userInfo: [NSLocalizedDescriptionKey: "No HTTP response from token endpoint."])
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "AuthService", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Token request failed (\(http.statusCode)): \(body)"])
        }
        return try JSONDecoder().decode(GoogleTokenResponse.self, from: data)
    }

    private func fetchUserInfo() async {
        guard let token = try? await validAccessToken() else { return }
        var req = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let info = try? JSONDecoder().decode(GoogleUserInfo.self, from: data) else { return }
        accountEmail = info.email ?? accountEmail
        accountName = info.name
        if let email = accountEmail {
            try? KeychainStore.save(email, service: keychainService, account: emailAccount)
        }
    }

    private func persist(token: GoogleTokenResponse) throws {
        if let refresh = token.refreshToken, !refresh.isEmpty {
            try KeychainStore.save(refresh, service: keychainService, account: refreshTokenAccount)
        }
    }

    private func formEncoded(_ params: [String: String]) -> String {
        params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(k)=\(v)"
        }.sorted().joined(separator: "&")
    }
}
