#if DEBUG
import Foundation

/// A pretend server for UI tests (`-RhoveStubBackend`), so they can open every signed-in screen without
/// touching the hosted project. Left out of release builds.
final class StubTransport: HTTPTransport {
    static let argument = "-RhoveStubBackend"
    static let me = "00000000-0000-4000-8000-00000000000a"
    private static let other = "00000000-0000-4000-8000-00000000000b"
    private static let thread = "00000000-0000-4000-8000-0000000000c1"
    private static let event = "00000000-0000-4000-8000-0000000000e1"
    private let lock = NSLock()
    private var sent: [String] = []
    private var review: String?

    static var session: AuthSession {
        AuthSession(accessToken: "stub", refreshToken: "stub", expiresAt: .distantFuture, userID: UUID(uuidString: me)!, email: "stub@example.com")
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply = lock.withLock { answer(request) }
        return (Data(reply.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    private func answer(_ request: URLRequest) -> String {
        let name = request.url!.lastPathComponent
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        let isFunction = request.url!.path.contains("/rpc/")
        let id = body["id"] as? String ?? "", text = body["body"] as? String ?? ""
        if request.httpMethod == "POST" && !isFunction {
            if name == "messages" {
                sent.append(#"{"id":"\#(id)","conversation_id":"\#(Self.thread)","sender_id":"\#(Self.me)","body":"\#(text)","created_at":"2026-12-01T10:00:00Z"}"#)
            }
            if name == "trail_reviews" {
                review = #"{"id":"\#(id)","trail_id":"alum","user_id":"\#(Self.me)","username":"hiker_a","rating":\#(body["rating"] as? Int ?? 1),"body":"\#(text)","created_at":"2026-12-01T10:00:00Z","is_edited":false}"#
            }
            return "[]"
        }
        if request.httpMethod != "GET" && !isFunction { return #"[{"id":"\#(Self.event)","user_id":"\#(Self.me)"}]"# }
        switch name {
        case "user": return #"{"email":"stub@example.com"}"#
        case "profiles": return #"[{"id":"\#(Self.me)","name":"Hiker A","username":"hiker_a"}]"#
        case "user_preferences":
            return #"[{"experience":"New to hiking","difficulty":"easy","min_distance_m":null,"max_distance_m":9656,"area":"","dog_friendly":false,"accessible":false,"motivations":[],"top_priorities":[],"completed":true}]"#
        case "my_account_status": return #"[{"status":"active","suspended_until":null,"warnings":[]}]"#
        case "is_admin": return "true"
        case "public_profiles": return #"[{"id":"\#(Self.other)","username":"hiker_b","display_name":"Hiker B"}]"#
        case "buddy_preferences":
            return #"[{"discoverable":true,"preferred_difficulty":"easy","typical_distance_m":6437,"pace":"moderate","pet_preference":"no_preference","availability":[],"latitude":null,"longitude":null,"radius_m":16093}]"#
        case "buddy_recommendations":
            return #"[{"user_id":"\#(Self.other)","username":"hiker_b","display_name":"Hiker B","match_score":92,"shared_interests":["Easy trails"],"distance_band":"Under 5 miles","pace":"moderate","preferred_difficulty":"easy","relationship":"none"}]"#
        case "buddy_requests":
            return #"[{"id":"00000000-0000-4000-8000-0000000000b1","sender_id":"\#(Self.me)","receiver_id":"\#(Self.other)","status":"accepted"}]"#
        case "conversations":
            return #"[{"id":"\#(Self.thread)","user_low":"\#(Self.me)","user_high":"\#(Self.other)","last_message_at":"2026-12-01T10:00:00Z"}]"#
        case "messages":
            return request.url!.query!.contains("read_at") ? "[]" : "[" + sent.reversed().joined(separator: ",") + "]"
        case "event_summaries":
            return #"[{"id":"\#(Self.event)","name":"Saturday Sunrise Hike","trail_id":"mission","trail_name":"Mission Peak Trail","city":"Fremont, CA","starts_at":"2036-12-12T15:00:00Z","difficulty":"hard","max_participants":10,"attending_count":1,"description":"","requirements":"","status":"scheduled","organizer_id":"\#(Self.other)","organizer_username":"hiker_b"}]"#
        case "event_participants": return #"[{"user_id":"\#(Self.other)","event_id":"\#(Self.event)"}]"#
        case "trail_review_feed": return "[" + (review ?? "") + "]"
        case "content_reports":
            return #"[{"id":"00000000-0000-4000-8000-0000000000d1","target_type":"user","target_key":"\#(Self.other)","target_user_id":"\#(Self.other)","reason":"harassment","details":"Sent rude messages.","status":"open","resolution":null,"created_at":"2026-12-01T10:00:00Z"}]"#
        case "admin_list_users":
            return #"[{"user_id":"\#(Self.other)","username":"hiker_b","display_name":"Hiker B","email":"b@example.com","status":"active","open_reports":1}]"#
        default: return "[]"
        }
    }
}

final class MemorySessionStore: SessionStoring, PendingResetStoring {
    private var session: AuthSession?
    private var reset: PendingReset?
    init(_ session: AuthSession?) { self.session = session }
    func load() -> AuthSession? { session }
    func save(_ session: AuthSession?) { self.session = session }
    func loadReset() -> PendingReset? { reset }
    func saveReset(_ reset: PendingReset?) { self.reset = reset }
}
#endif
