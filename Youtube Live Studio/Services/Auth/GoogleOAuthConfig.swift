import Foundation

enum GoogleOAuthConfig {
    // HOW TO CONFIGURE (local, do not commit secrets):
    // 1) In Google Cloud Console, create an OAuth 2.0 Client ID of type "Desktop app".
    // 2) Enable "YouTube Data API v3".
    // 3) Copy Secrets.example.plist to Secrets.plist and fill in your client ID (+ secret).
    //    Secrets.plist is gitignored.
    //
    // Notes for public use ("anyone can log in"):
    // - OAuth consent screen must be set to External (and published/verified as required).
    // - YouTube scopes are sensitive/restricted; Google verification may be required before
    //   non-test users can sign in.
    static let callbackScheme = "http"
    static let redirectHost = "127.0.0.1"
    static let redirectPath = "/oauth2redirect"

    static let scopes = [
        "https://www.googleapis.com/auth/youtube",
        "openid",
        "email",
        "profile"
    ]

    static var clientID: String { value("GOOGLE_CLIENT_ID") }
    static var clientSecret: String { value("GOOGLE_CLIENT_SECRET") } // Desktop clients may include one; keep local.

    static var isConfigured: Bool {
        !clientID.isEmpty && !clientID.contains("YOUR_GOOGLE_CLIENT_ID")
    }

    private static func value(_ key: String) -> String {
        // Prefer Secrets.plist in app bundle (added locally, not committed).
        if let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
           let data = try? Data(contentsOf: url),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let v = dict[key] as? String, !v.isEmpty {
            return v
        }
        // Fallback placeholders (safe to commit).
        let placeholders: [String: String] = [
            "GOOGLE_CLIENT_ID": "YOUR_GOOGLE_CLIENT_ID.apps.googleusercontent.com",
            "GOOGLE_CLIENT_SECRET": "YOUR_GOOGLE_CLIENT_SECRET"
        ]
        return placeholders[key] ?? ""
    }
}
