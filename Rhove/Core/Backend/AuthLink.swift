import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// What a link from a Rhove account email asks the app to do.
enum AuthLink: Equatable {
    /// Show a result. Confirmation links never sign anyone in.
    case message(String)
    /// A password reset. The code only works with the secret this phone saved when it asked for the reset.
    case reset(code: String)

    static let callback = URL(string: "rhove://auth-callback")!
    static let emailChange = URL(string: "rhove://auth-callback/email-change")!
    /// Web page (web/email-return) for emails that only confirm an address, so those links work on any
    /// device. Password resets must open the app instead.
    static let confirmationPage = URL(string: "http://127.0.0.1:8080/")!
    static let emailChangePage = URL(string: "http://127.0.0.1:8080/?flow=email-change")!
    static let passwordReset = URL(string: "rhove://auth-callback/reset")!
    static let expiredReset = "This password reset link has expired, was already used, or was requested on another phone. Request a new one."

    /// `rhove://login` from the email return page only opens the Log In screen; it carries no credentials.
    static func isLogin(_ url: URL) -> Bool {
        ["rhove://login", "rhove://login/"].contains(url.absoluteString)
    }

    /// Reads one of our own links; returns nil for any other URL.
    static func parse(_ url: URL) -> AuthLink? {
        guard url.scheme?.lowercased() == callback.scheme, url.host?.lowercased() == callback.host else { return nil }
        // Supabase reports details in the query, the fragment, or both.
        let parts = [url.query, url.fragment].compactMap { $0 }.joined(separator: "&")
        let items = URLComponents(string: "x:?" + parts)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let failed = value("error") != nil || value("error_code") != nil

        if url.path == passwordReset.path {
            guard !failed, let code = value("code"), !code.isEmpty else { return .message(expiredReset) }
            return .reset(code: code)
        }
        if value("error_code") == "otp_expired" {
            return .message("This confirmation link has expired or was already used. Try logging in.")
        }
        if failed { return .message("We couldn't confirm your email. Please try again.") }
        if url.path == emailChange.path {
            return .message(value("message") == nil
                ? "Your email address was updated."
                : "One address is confirmed. Now open the link we sent to your other email address.")
        }
        return .message("Email confirmed. You can now log in.")
    }
}

/// The saved secret behind a password reset (PKCE): Supabase gets a scrambled copy, and only the phone
/// holding the original can use the emailed link.
struct PendingReset: Codable, Equatable {
    var verifier: String
    var requestedAt: Date

    init(verifier: String = PKCE.randomVerifier(), requestedAt: Date = Date()) {
        self.verifier = verifier
        self.requestedAt = requestedAt
    }

    /// Emailed links last one hour.
    func isUsable(now: Date = Date()) -> Bool { now.timeIntervalSince(requestedAt) < 3600 }
}

protocol PendingResetStoring {
    func loadReset() -> PendingReset?
    func saveReset(_ reset: PendingReset?)
}

enum PKCE {
    static func randomVerifier() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var random = SystemRandomNumberGenerator()
        return String((0..<64).map { _ in alphabet.randomElement(using: &random)! })
    }

    /// Scrambled with SHA-256 on iPhone. Linux, used only for tests, has no CryptoKit.
    static func challenge(for verifier: String) -> (value: String, method: String) {
        #if canImport(CryptoKit)
        let hash = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return (hash, "s256")
        #else
        return (verifier, "plain")
        #endif
    }

    /// For emails that should only confirm an address: the secret is thrown away, so the link holds a
    /// code nobody can turn into a login.
    static func unredeemable() -> [String: Any] {
        let c = challenge(for: randomVerifier())
        return ["code_challenge": c.value, "code_challenge_method": c.method]
    }
}

/// Form checks for account changes. They reuse the sign-up rules so the two can't drift apart.
enum AccountValidation {
    private static func check(_ field: String, username: String = "valid_name", email: String = "valid@example.com",
                              password: String = "Valid#Pass1", confirmation: String? = nil) -> String? {
        RegistrationValidation.errors(name: "Valid", username: username, email: email, password: password,
                                      confirmation: confirmation ?? password, profiles: [])[field]
    }

    /// An unchanged username is always fine, including test names that are reserved for new sign-ups.
    static func username(_ new: String, current: String) -> String? {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clean == current.lowercased() && !clean.isEmpty ? nil : check("username", username: new)
    }
    static func email(_ new: String) -> String? { check("email", email: new) }
    static func password(_ new: String) -> String? { check("password", password: new) }
    static func confirmation(_ again: String, password: String) -> String? { check("confirmation", password: password, confirmation: again) }
}
