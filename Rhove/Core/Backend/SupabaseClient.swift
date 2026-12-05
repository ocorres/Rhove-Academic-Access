import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Hosted project address and the client-safe publishable key. Row level security protects the data;
/// the publishable key only identifies the project. Never put a secret/service key in the app.
struct SupabaseConfig: Equatable {
    var url: URL
    var publishableKey: String
}

/// Minimal HTTP seam so requests can be verified in unit tests without a network.
protocol HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: HTTPTransport {
    var session: URLSession = .shared
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let error { continuation.resume(throwing: error); return }
                guard let http = response as? HTTPURLResponse else {
                    continuation.resume(throwing: URLError(.badServerResponse)); return
                }
                continuation.resume(returning: (data ?? Data(), http))
            }.resume()
        }
    }
}

/// Where the signed-in session is kept between launches (the Keychain in the app, memory in tests).
protocol SessionStoring {
    func load() -> AuthSession?
    func save(_ session: AuthSession?)
}

/// A signed-in Supabase Auth session.
struct AuthSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: UUID
    var email: String

    func needsRefresh(now: Date = Date()) -> Bool { expiresAt.timeIntervalSince(now) < 60 }
}

/// Failures from Supabase Auth or the Data API, with the messages the class test cases expect.
enum BackendError: Error, Equatable {
    case offline
    case server(status: Int, code: String?, message: String)
    case confirmationRequired
    case notSignedIn

    /// Network problems and temporary server errors are retried; rejected data is not.
    var isRetryable: Bool {
        switch self {
        case .offline: return true
        case .server(let status, _, _): return status == 429 || status == 502 || status == 503 || status == 504
        default: return false
        }
    }

    var userMessage: String {
        switch self {
        case .offline: return "Rove is having trouble connecting. Try again later."
        case .confirmationRequired: return "Check your email to confirm your account, then log in."
        case .notSignedIn: return "Session expired. Please log in again."
        case .server(let status, let code, let message):
            let lower = message.lowercased()
            switch code ?? "" {
            case "invalid_credentials", "invalid_grant": return "Incorrect email or password."
            case "user_already_exists", "email_exists": return "This email is already registered."
            case "weak_password": return "Password must be at least 8 characters and include a number and a symbol."
            case "same_password": return "Choose a password that's different from your current one."
            case "email_address_invalid": return "Enter a valid email address."
            case "email_address_not_authorized": return "Rhove can't send email to that address yet. Ask the Rhove team for help."
            case "bad_code_verifier", "flow_state_not_found", "flow_state_expired": return AuthLink.expiredReset
            case "42501" where !message.isEmpty && !lower.contains("row-level security") && !lower.contains("permission denied"): return message
            case "user_banned": return "Your account has been banned."
            case "42501": return "Your account can't make changes right now."
            case "email_not_confirmed": return "Confirm your email address, then log in."
            case "over_request_rate_limit", "over_email_send_rate_limit": return "Too many attempts. Try again later."
            case "session_expired", "session_not_found", "refresh_token_not_found", "refresh_token_already_used", "bad_jwt":
                return "Session expired. Please log in again."
            case "23505" where lower.contains("username"): return "This username is already taken."
            case "23514" where lower.contains("username"): return "Username must be 3 to 20 characters."
            // Rules the app should have caught. The database's own wording is not meant for hikers.
            case "23502" where lower.contains("null value"), "23514" where lower.contains("violates check constraint"):
                return "Please check what you entered and try again."
            case "23503" where lower.contains("foreign key"): return "That is no longer available."
            case "23505" where lower.contains("duplicate key"): return "That was already saved."
            default:
                if lower.contains("too many attempts") { return message }
                if status == 401 { return "Session expired. Please log in again." }
                if status >= 500 { return "Rove is having trouble connecting. Try again later." }
                return message.isEmpty ? "Something went wrong. Please try again." : message
            }
        }
    }

    static func parse(status: Int, data: Data) -> BackendError {
        let json = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        let code = (json["error_code"] as? String) ?? (json["code"] as? String) ?? (json["error"] as? String)
        let message = (json["msg"] as? String) ?? (json["message"] as? String)
            ?? (json["error_description"] as? String) ?? ""
        return .server(status: status, code: code, message: message)
    }
}

/// JSON conventions shared with PostgREST: snake_case keys and ISO-8601 timestamps.
enum SupabaseJSON {
    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f
    }
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(formatter(fractional: true).string(from: date))
        }
        return e
    }()
    /// PostgreSQL sends microseconds; keep milliseconds so every platform's parser agrees.
    private static func trimmed(_ text: String) -> String {
        guard let range = text.range(of: "\\.\\d+", options: .regularExpression) else { return text }
        let digits = String(text[range].dropFirst().prefix(3))
        return text.replacingCharacters(in: range, with: "." + digits + String(repeating: "0", count: 3 - digits.count))
    }
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            let text = trimmed(raw)
            if let date = formatter(fractional: true).date(from: text) ?? formatter(fractional: false).date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unrecognized date \(text)"))
        }
        return d
    }()
}

/// Talks to Supabase Auth (/auth/v1) and the Data API (/rest/v1) with plain HTTP.
final class SupabaseClient {
    let config: SupabaseConfig
    private let transport: HTTPTransport

    init(config: SupabaseConfig, transport: HTTPTransport = URLSessionTransport()) {
        self.config = config
        self.transport = transport
    }

    // MARK: Auth

    /// Returns the new session when the project signs users in immediately; throws `.confirmationRequired`
    /// when Supabase requires email confirmation first.
    func signUp(email: String, password: String, username: String, displayName: String) async throws -> AuthSession {
        var body: [String: Any] = ["email": email, "password": password,
                                   "data": ["username": username, "display_name": displayName]]
        body.merge(PKCE.unredeemable()) { _, new in new }
        let data = try await send("auth/v1/signup", method: "POST",
                                  query: [URLQueryItem(name: "redirect_to", value: AuthLink.confirmationPage.absoluteString)], json: body)
        if let session = try? Self.decodeSession(data) { return session }
        throw BackendError.confirmationRequired
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        let data = try await send("auth/v1/token", method: "POST", query: [URLQueryItem(name: "grant_type", value: "password")],
                                  json: ["email": email, "password": password])
        return try Self.decodeSession(data)
    }

    func refresh(_ session: AuthSession) async throws -> AuthSession {
        let data = try await send("auth/v1/token", method: "POST",
                                  query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                  json: ["refresh_token": session.refreshToken])
        return try Self.decodeSession(data)
    }

    func signOut(_ session: AuthSession, everywhere: Bool = true) async {
        let query = everywhere ? [] : [URLQueryItem(name: "scope", value: "local")]
        _ = try? await send("auth/v1/logout", method: "POST", query: query, token: session.accessToken)
    }

    // MARK: Account changes

    /// Ends this account's sessions on every other device.
    func signOutOtherDevices(token: String) async throws {
        _ = try await send("auth/v1/logout", method: "POST", query: [URLQueryItem(name: "scope", value: "others")], token: token)
    }

    private struct UserResponse: Decodable { let email: String? }

    func fetchEmail(token: String) async throws -> String? {
        try SupabaseJSON.decoder.decode(UserResponse.self, from: try await send("auth/v1/user", token: token)).email
    }

    /// Emails a link to the old and new addresses; the change happens after both are opened.
    func changeEmail(to email: String, token: String) async throws {
        var body: [String: Any] = ["email": email]
        body.merge(PKCE.unredeemable()) { _, new in new }
        _ = try await send("auth/v1/user", method: "PUT",
                           query: [URLQueryItem(name: "redirect_to", value: AuthLink.emailChangePage.absoluteString)],
                           json: body, token: token)
    }

    func changePassword(to password: String, token: String) async throws {
        _ = try await send("auth/v1/user", method: "PUT", json: ["password": password], token: token)
    }

    /// Supabase answers the same way whether or not the account exists, so this can't be used to look up emails.
    func requestPasswordReset(email: String, reset: PendingReset) async throws {
        let c = PKCE.challenge(for: reset.verifier)
        _ = try await send("auth/v1/recover", method: "POST",
                           query: [URLQueryItem(name: "redirect_to", value: AuthLink.passwordReset.absoluteString)],
                           json: ["email": email, "code_challenge": c.value, "code_challenge_method": c.method])
    }

    func redeemReset(code: String, reset: PendingReset) async throws -> AuthSession {
        let data = try await send("auth/v1/token", method: "POST", query: [URLQueryItem(name: "grant_type", value: "pkce")],
                                  json: ["auth_code": code, "code_verifier": reset.verifier])
        return try Self.decodeSession(data)
    }

    /// Saves the name and username. Creates the profile if the account has none (for example, one added
    /// in the Supabase dashboard).
    func saveProfile(userID: UUID, name: String, username: String, token: String) async throws -> ProfileRow {
        let columns = select("id,name,username")
        let updated = try await send("rest/v1/profiles", method: "PATCH", query: [eq("id", userID.uuidString), columns],
                                     json: ["name": name, "username": username], token: token, prefer: "return=representation")
        if let row = try SupabaseJSON.decoder.decode([ProfileRow].self, from: updated).first { return row }
        let created = try await send("rest/v1/profiles", method: "POST", query: [columns],
                                     json: ["id": userID.uuidString, "name": name, "username": username],
                                     token: token, prefer: "return=representation")
        guard let row = try SupabaseJSON.decoder.decode([ProfileRow].self, from: created).first else { throw BackendError.notSignedIn }
        return row
    }

    private struct TokenResponse: Decodable {
        struct User: Decodable { let id: UUID; let email: String? }
        let accessToken: String
        let refreshToken: String
        let expiresIn: Double?
        let expiresAt: Double?
        let user: User
    }

    static func decodeSession(_ data: Data, now: Date = Date()) throws -> AuthSession {
        let r = try SupabaseJSON.decoder.decode(TokenResponse.self, from: data)
        let expiry = r.expiresAt.map { Date(timeIntervalSince1970: $0) } ?? now.addingTimeInterval(r.expiresIn ?? 3600)
        return AuthSession(accessToken: r.accessToken, refreshToken: r.refreshToken, expiresAt: expiry,
                           userID: r.user.id, email: r.user.email ?? "")
    }

    // MARK: Reads

    func fetchProfile(userID: UUID, token: String) async throws -> ProfileRow? {
        let data = try await send("rest/v1/profiles", query: [eq("id", userID.uuidString), select("id,name,username")], token: token)
        return try SupabaseJSON.decoder.decode([ProfileRow].self, from: data).first
    }

    func fetchPreferences(userID: UUID, token: String) async throws -> PreferencesRow? {
        let data = try await send("rest/v1/user_preferences", query: [eq("user_id", userID.uuidString),
            select("experience,difficulty,min_distance_m,max_distance_m,area,dog_friendly,accessible,motivations,top_priorities,completed")],
            token: token)
        return try SupabaseJSON.decoder.decode([PreferencesRow].self, from: data).first
    }

    func fetchTrails(token: String) async throws -> [Trail] {
        let data = try await send("rest/v1/trails", query: [
            select("id,name,city,difficulty,distance_m,ascent_m,dogs_allowed,accessible,rating,average_rating,review_count,pet_rules,best_time_to_visit,congestion_level," +
                   "latitude,longitude,summary,parking,tags,park:parks(name)"),
            eq("published", "true"), URLQueryItem(name: "order", value: "name")], token: token)
        return try SupabaseJSON.decoder.decode([TrailRecord].self, from: data).map { $0.trail() }
    }

    func fetchInterested(token: String) async throws -> [InterestedRow] {
        let data = try await send("rest/v1/interested_trails", query: [select("trail_id,added_at")], token: token)
        return try SupabaseJSON.decoder.decode([InterestedRow].self, from: data)
    }

    func fetchPlans(token: String) async throws -> [PlannedHike] {
        let data = try await send("rest/v1/planned_hikes", query: [select("trail_id,scheduled_at,position,preparation"),
                                                                   URLQueryItem(name: "order", value: "position")], token: token)
        return try SupabaseJSON.decoder.decode([PlanRow].self, from: data).map(\.plannedHike)
    }

    // MARK: Writes (the sync queue)

    func apply(_ operation: SyncOperation, token: String) async throws {
        switch operation {
        case .savePreferences(let userID, let preferences):
            try await savePreferences(preferences, userID: userID, token: token)
        case .addInterested(let userID, let trailID, let addedAt):
            _ = try await send("rest/v1/interested_trails", method: "POST",
                               body: try SupabaseJSON.encoder.encode([InterestedInsert(userId: userID, trailId: trailID, addedAt: addedAt)]),
                               token: token, prefer: "resolution=ignore-duplicates,return=minimal")
        case .removeInterested(let userID, let trailID):
            _ = try await send("rest/v1/interested_trails", method: "DELETE",
                               query: [eq("user_id", userID.uuidString), eq("trail_id", trailID)], token: token)
        case .replacePlans(let userID, let plans):
            // Delete then insert keeps column grants simple; a failed insert stays queued and is retried.
            _ = try await send("rest/v1/planned_hikes", method: "DELETE", query: [eq("user_id", userID.uuidString)], token: token)
            if !plans.isEmpty {
                let rows = plans.enumerated().map { PlanInsert(userId: userID, trailId: $1.trailID, scheduledAt: $1.scheduledAt,
                                                               position: $0, preparation: $1.preparation) }
                _ = try await send("rest/v1/planned_hikes", method: "POST", body: try SupabaseJSON.encoder.encode(rows),
                                   token: token, prefer: "return=minimal")
            }
        case .swipe(let userID, let trailID, let like):
            let row = SwipeInsert(userId: userID, trailId: trailID, direction: like ? "like" : "dismiss")
            _ = try await send("rest/v1/trail_swipes", method: "POST", body: try SupabaseJSON.encoder.encode([row]),
                               token: token, prefer: "resolution=ignore-duplicates,return=minimal")
            if like {  // A like replaces an earlier dismissal of the same trail.
                _ = try await send("rest/v1/trail_swipes", method: "PATCH",
                                   query: [eq("user_id", userID.uuidString), eq("trail_id", trailID)],
                                   json: ["direction": "like"], token: token)
            }
        case .undoSwipe(let userID, let trailID):
            _ = try await send("rest/v1/trail_swipes", method: "DELETE",
                               query: [eq("user_id", userID.uuidString), eq("trail_id", trailID)], token: token)
        case .saveHike(let hike):
            try await saveHike(hike, token: token)
        case .interaction(let id, let userID, let trailID, let postID, let action, let fraction, let occurredAt):
            let row = InteractionInsert(id: id, userId: userID, trailId: trailID, postId: postID, action: action,
                                        playbackFraction: fraction, occurredAt: occurredAt)
            _ = try await send("rest/v1/user_interactions", method: "POST", body: try SupabaseJSON.encoder.encode([row]),
                               token: token, prefer: "resolution=ignore-duplicates,return=minimal")
        }
    }

    private struct UserIDRow: Decodable { let userId: UUID }

    /// Updating a missing row succeeds without saving anything, so check that a row changed and add it if not.
    private func savePreferences(_ preferences: HikingPreferences, userID: UUID, token: String) async throws {
        let row = try SupabaseJSON.encoder.encode(PreferencesRow(preferences))
        let updated = try await send("rest/v1/user_preferences", method: "PATCH",
                                     query: [eq("user_id", userID.uuidString), select("user_id")],
                                     body: row, token: token, prefer: "return=representation")
        guard try SupabaseJSON.decoder.decode([UserIDRow].self, from: updated).isEmpty else { return }
        var json = (try JSONSerialization.jsonObject(with: row) as? [String: Any]) ?? [:]
        json["user_id"] = userID.uuidString
        do {
            _ = try await send("rest/v1/user_preferences", method: "POST", json: json, token: token, prefer: "return=minimal")
        } catch BackendError.server(let status, "23503", _) {
            throw BackendError.server(status: status, code: nil, message: "Finish your profile in Profile, then save your preferences again.")
        }
    }

    // MARK: HTTP

    func eq(_ column: String, _ value: String) -> URLQueryItem { URLQueryItem(name: column, value: "eq.\(value)") }
    func select(_ columns: String) -> URLQueryItem { URLQueryItem(name: "select", value: columns) }

    func makeRequest(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil,
                     token: String? = nil, prefer: String? = nil) -> URLRequest {
        var components = URLComponents(url: config.url.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 10  // TC-F12-06
        request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        return request
    }

    @discardableResult
    func send(_ path: String, method: String = "GET", query: [URLQueryItem] = [], json: [String: Any]? = nil,
                      body: Data? = nil, token: String? = nil, prefer: String? = nil) async throws -> Data {
        let payload = try body ?? json.map { try JSONSerialization.data(withJSONObject: $0) }
        let request = makeRequest(path, method: method, query: query, body: payload, token: token, prefer: prefer)
        let data: Data, response: HTTPURLResponse
        do { (data, response) = try await transport.send(request) } catch { throw BackendError.offline }
        guard (200..<300).contains(response.statusCode) else {
            throw BackendError.parse(status: response.statusCode, data: data)
        }
        return data
    }
}
