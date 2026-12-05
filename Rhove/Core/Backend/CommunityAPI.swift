import Foundation

/// Reviews, buddies, messages, events, submissions, reports, hikes and moderation. The database decides
/// who may do what; these calls only ask.
extension SupabaseClient {
    private func rows<T: Decodable>(_ path: String, _ query: [URLQueryItem], token: String) async throws -> [T] {
        try SupabaseJSON.decoder.decode([T].self, from: try await send("rest/v1/" + path, query: query, token: token))
    }
    private func insert(_ table: String, _ json: [String: Any], token: String) async throws {
        _ = try await send("rest/v1/" + table, method: "POST", json: json, token: token, prefer: "return=minimal")
    }
    /// A change that matches no rows succeeds silently, so treat that as a refusal.
    private func change(_ table: String, _ query: [URLQueryItem], method: String = "PATCH", _ json: [String: Any]? = nil,
                        token: String) async throws {
        let data = try await send("rest/v1/" + table, method: method, query: query, json: json, token: token,
                                  prefer: "return=representation")
        if let list = try? JSONSerialization.jsonObject(with: data) as? [Any], list.isEmpty {
            throw BackendError.server(status: 409, code: nil, message: "That has already changed. Refresh and try again.")
        }
    }
    @discardableResult
    private func rpc(_ name: String, _ json: [String: Any] = [:], token: String) async throws -> Data {
        try await send("rest/v1/rpc/" + name, method: "POST", json: json, token: token)
    }
    private func order(_ value: String) -> URLQueryItem { URLQueryItem(name: "order", value: value) }
    private func limit(_ count: Int) -> URLQueryItem { URLQueryItem(name: "limit", value: String(count)) }
    private func any(_ column: String, _ ids: [UUID]) -> URLQueryItem {
        URLQueryItem(name: column, value: "in.(" + ids.map(\.uuidString).joined(separator: ",") + ")")
    }
    private func time(_ date: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    // MARK: Account status (FR033)

    func accountStatus(token: String) async throws -> AccountStatus? {
        try SupabaseJSON.decoder.decode([AccountStatus].self, from: try await rpc("my_account_status", token: token)).first
    }
    func acknowledgeWarning(_ id: UUID, token: String) async throws {
        try await rpc("acknowledge_warning", ["p_sanction": id.uuidString], token: token)
    }
    func usernameAvailable(_ name: String) async throws -> Bool {
        let data = try await send("rest/v1/rpc/username_available", method: "POST", json: ["p_username": name])
        return String(decoding: data, as: UTF8.self).contains("true")
    }

    // MARK: Pets (FR004)

    func pets(token: String) async throws -> [Pet] { try await rows("pets", [select("id,name,type"), order("created_at")], token: token) }
    func addPet(name: String, type: String, owner: UUID, token: String) async throws {
        try await insert("pets", ["owner_id": owner.uuidString, "name": name, "type": type], token: token)
    }
    func deletePet(_ id: UUID, token: String) async throws { try await change("pets", [eq("id", id.uuidString)], method: "DELETE", token: token) }
    func setHikesWithPets(_ value: Bool, userID: UUID, token: String) async throws {
        try await change("user_preferences", [eq("user_id", userID.uuidString), select("user_id")], ["hikes_with_pets": value], token: token)
    }

    // MARK: Liked trails (FR010)

    private struct Swipe: Decodable { let trailId: String }
    func likedTrailIDs(token: String) async throws -> [String] {
        let swipes: [Swipe] = try await rows("trail_swipes", [select("trail_id"), eq("direction", "like"), order("swiped_at.desc")], token: token)
        return swipes.map(\.trailId)
    }

    // MARK: Reviews (FR012/FR013)

    func reviews(trailID: String? = nil, token: String) async throws -> [TrailReview] {
        var query = [select("id,trail_id,user_id,username,rating,body,created_at,is_edited"), order("created_at.desc"), limit(100)]
        if let trailID { query.append(eq("trail_id", trailID)) }
        return try await rows("trail_review_feed", query, token: token)
    }
    func postReview(id: UUID, trailID: String, rating: Int, body: String, userID: UUID, token: String) async throws {
        do {
            try await insert("trail_reviews", ["id": id.uuidString, "user_id": userID.uuidString, "trail_id": trailID,
                                               "rating": rating, "body": body], token: token)
        } catch BackendError.server(let status, "23505", _) {
            throw BackendError.server(status: status, code: nil, message: "Only one review per trail.")
        }
    }
    func editReview(_ id: UUID, rating: Int, body: String, token: String) async throws {
        try await change("trail_reviews", [eq("id", id.uuidString), select("id")], ["rating": rating, "body": body], token: token)
    }
    func deleteReview(_ id: UUID, token: String) async throws {
        try await change("trail_reviews", [eq("id", id.uuidString), select("id")], method: "DELETE", token: token)
    }

    // MARK: Buddies (FR017-FR020)

    func publicProfiles(_ ids: [UUID], token: String) async throws -> [PublicProfile] {
        guard !ids.isEmpty else { return [] }
        return try await rows("public_profiles", [select("id,username,display_name"), any("id", ids)], token: token)
    }
    func buddyPreferences(userID: UUID, token: String) async throws -> BuddyPreferences? {
        let list: [BuddyPreferences] = try await rows("buddy_preferences", [eq("user_id", userID.uuidString),
            select("discoverable,preferred_difficulty,typical_distance_m,pace,pet_preference,availability,latitude,longitude,radius_m")], token: token)
        return list.first
    }
    /// PATCH then POST: an upsert would need permission to change `user_id`, which hikers don't have.
    func saveBuddyPreferences(_ preferences: BuddyPreferences, userID: UUID, token: String) async throws {
        var json = try JSONSerialization.jsonObject(with: SupabaseJSON.encoder.encode(preferences)) as? [String: Any] ?? [:]
        let data = try await send("rest/v1/buddy_preferences", method: "PATCH", query: [eq("user_id", userID.uuidString), select("user_id")],
                                  json: json, token: token, prefer: "return=representation")
        guard (try JSONSerialization.jsonObject(with: data) as? [Any])?.isEmpty ?? true else { return }
        json["user_id"] = userID.uuidString
        try await insert("buddy_preferences", json, token: token)
    }
    func buddyMatches(token: String) async throws -> [BuddyMatch] {
        try SupabaseJSON.decoder.decode([BuddyMatch].self, from: try await rpc("buddy_recommendations", ["p_limit": 50], token: token))
    }
    func buddyRequests(token: String) async throws -> [BuddyRequest] {
        try await rows("buddy_requests", [select("id,sender_id,receiver_id,status"),
            URLQueryItem(name: "status", value: "in.(pending,accepted)"), order("created_at.desc")], token: token)
    }
    /// Asking someone who already asked you connects you both. An existing request is not an error (TC-F6-06).
    func sendBuddyRequest(to other: UUID, from me: UUID, token: String) async throws {
        do { try await insert("buddy_requests", ["sender_id": me.uuidString, "receiver_id": other.uuidString], token: token) }
        catch BackendError.server(_, "23505", _) { }
    }
    func setBuddyRequest(_ id: UUID, status: String, token: String) async throws {
        try await change("buddy_requests", [eq("id", id.uuidString), select("id")], ["status": status], token: token)
    }

    // MARK: Messages (FR021/FR022)

    func conversations(me: UUID, token: String) async throws -> [Conversation] {
        try await rows("conversations", [select("id,user_low,user_high,last_message_at"), order("last_message_at.desc.nullslast")], token: token)
    }
    func messages(in conversation: UUID, token: String) async throws -> [ChatMessage] {
        let newest: [ChatMessage] = try await rows("messages", [eq("conversation_id", conversation.uuidString),
            select("id,conversation_id,sender_id,body,created_at"), order("created_at.desc"), limit(200)], token: token)
        return newest.reversed()
    }
    /// Joined to my conversations, because admins can also read reported messages between other people.
    func unreadMessages(me: UUID, token: String) async throws -> [ChatMessage] {
        try await rows("messages", [select("id,conversation_id,sender_id,body,created_at,conversations!inner(id)"),
            URLQueryItem(name: "read_at", value: "is.null"), URLQueryItem(name: "sender_id", value: "neq.\(me.uuidString)"),
            order("created_at"), limit(100)], token: token)
    }
    func markRead(_ conversation: UUID, me: UUID, token: String) async throws {
        _ = try await send("rest/v1/messages", method: "PATCH", query: [eq("conversation_id", conversation.uuidString),
            URLQueryItem(name: "sender_id", value: "neq.\(me.uuidString)"), URLQueryItem(name: "read_at", value: "is.null")],
            json: ["read_at": time(Date())], token: token, prefer: "return=minimal")
    }
    /// The message keeps one id across retries, so a retry after a lost reply can't send it twice.
    func sendMessage(_ message: UnsentMessage, from me: UUID, token: String) async throws {
        do {
            try await insert("messages", ["id": message.id.uuidString, "client_message_id": message.id.uuidString,
                "conversation_id": message.conversationID.uuidString, "sender_id": me.uuidString, "body": message.body], token: token)
        } catch BackendError.server(_, "23505", _) { }
    }

    // MARK: Events (FR023-FR026)

    private var eventColumns: URLQueryItem {
        select("id,name,trail_id,trail_name,city,starts_at,difficulty,max_participants,attending_count,description,requirements,status,organizer_id,organizer_username")
    }
    func upcomingEvents(trailID: String? = nil, now: Date = Date(), token: String) async throws -> [HikingEvent] {
        var query = [eventColumns, eq("status", "scheduled"), URLQueryItem(name: "starts_at", value: "gt." + time(now)), order("starts_at"), limit(100)]
        if let trailID { query.append(eq("trail_id", trailID)) }
        return try await rows("event_summaries", query, token: token)
    }
    func event(_ id: UUID, token: String) async throws -> HikingEvent? {
        let list: [HikingEvent] = try await rows("event_summaries", [eventColumns, eq("id", id.uuidString)], token: token)
        return list.first
    }
    private struct EventID: Decodable { let eventId: UUID }
    func myEvents(me: UUID, token: String) async throws -> [HikingEvent] {
        let joined: [EventID] = try await rows("event_participants", [select("event_id"), eq("user_id", me.uuidString), eq("status", "attending")], token: token)
        guard !joined.isEmpty else { return [] }
        return try await rows("event_summaries", [eventColumns, any("id", joined.map(\.eventId)), order("starts_at.desc")], token: token)
    }
    func attendees(_ event: UUID, token: String) async throws -> [UUID] {
        let list: [EventAttendee] = try await rows("event_participants", [select("user_id"), eq("event_id", event.uuidString),
            eq("status", "attending"), order("joined_at")], token: token)
        return list.map(\.userId)
    }
    private func fields(_ d: EventDraft) -> [String: Any] {
        ["name": d.name.trimmingCharacters(in: .whitespacesAndNewlines), "starts_at": time(d.startsAt),
         "max_participants": Int(d.maxParticipants) ?? 0, "description": d.description, "requirements": d.requirements]
    }
    func createEvent(_ draft: EventDraft, id: UUID, organizer: UUID, token: String) async throws {
        var json = fields(draft)
        json["id"] = id.uuidString; json["organizer_id"] = organizer.uuidString; json["trail_id"] = draft.trailID
        do { try await insert("hiking_events", json, token: token) }
        catch BackendError.server(_, "23505", _) { }  // A retry whose first attempt worked.
    }
    func editEvent(_ id: UUID, _ draft: EventDraft, dateChanged: Bool, token: String) async throws {
        var json = fields(draft)
        if !dateChanged { json["starts_at"] = nil }
        try await change("hiking_events", [eq("id", id.uuidString), select("id")], json, token: token)
    }
    func cancelEvent(_ id: UUID, token: String) async throws {
        try await change("hiking_events", [eq("id", id.uuidString), select("id")], ["status": "cancelled"], token: token)
    }
    func joinEvent(_ id: UUID, me: UUID, token: String) async throws {
        do { try await insert("event_participants", ["event_id": id.uuidString, "user_id": me.uuidString], token: token) }
        catch BackendError.server(let status, "23505", _) {
            throw BackendError.server(status: status, code: nil, message: "You're already registered.")
        }
    }
    func removeAttendee(_ user: UUID, event: UUID, token: String) async throws {
        try await change("event_participants", [eq("event_id", event.uuidString), eq("user_id", user.uuidString), select("user_id")], method: "DELETE", token: token)
    }
    func announcements(_ event: UUID, token: String) async throws -> [EventAnnouncement] {
        try await rows("event_announcements", [select("id,body,created_at"), eq("event_id", event.uuidString), order("created_at.desc")], token: token)
    }
    func announce(_ body: String, event: UUID, author: UUID, token: String) async throws {
        try await insert("event_announcements", ["event_id": event.uuidString, "author_id": author.uuidString, "body": body], token: token)
    }

    // MARK: Trail submissions (FR027)

    private var submissionColumns: URLQueryItem {
        select("id,name,location,description,distance_m,difficulty,dogs_allowed,parking,status,review_note,created_at")
    }
    func mySubmissions(me: UUID, token: String) async throws -> [TrailSubmission] {
        try await rows("trail_submissions", [submissionColumns, eq("submitted_by", me.uuidString), order("created_at.desc")], token: token)
    }
    private func fields(_ d: SubmissionDraft) -> [String: Any] {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return ["name": clean(d.name), "location": clean(d.location), "distance_m": (d.distanceMiles ?? 0) * PreferencesRow.metersPerMile,
                "difficulty": d.difficulty.rawValue.lowercased(), "dogs_allowed": d.dogsAllowed, "description": clean(d.description),
                "parking": clean(d.parking).isEmpty ? NSNull() : clean(d.parking)]
    }
    func submitTrail(_ draft: SubmissionDraft, id: UUID, me: UUID, token: String) async throws {
        var json = fields(draft)
        json["id"] = id.uuidString; json["submitted_by"] = me.uuidString
        try await insert("trail_submissions", json, token: token)
    }
    func resubmitTrail(_ id: UUID, _ draft: SubmissionDraft, token: String) async throws {
        var json = fields(draft); json["status"] = "pending"
        try await change("trail_submissions", [eq("id", id.uuidString), select("id")], json, token: token)
    }
    func withdrawSubmission(_ id: UUID, token: String) async throws {
        try await change("trail_submissions", [eq("id", id.uuidString), select("id")], ["status": "withdrawn"], token: token)
    }

    // MARK: Reports (FR028/FR030)

    func report(_ target: ReportTarget, reason: ReportReason, details: String, reporter: UUID, token: String) async throws {
        do {
            try await insert("content_reports", ["reporter_id": reporter.uuidString, "target_type": target.kind.rawValue,
                "target_\(target.kind.rawValue)_id": target.targetID, "reason": reason.rawValue, "details": details], token: token)
        } catch BackendError.server(let status, "23505", _) {
            throw BackendError.server(status: status, code: nil, message: target.duplicateMessage)
        }
    }

    // MARK: Recorded hikes (FR014-FR016)

    func saveHike(_ hike: HikeSession, token: String) async throws {
        guard let ended = hike.endedAt else { return }
        let active = Int(hike.activeSeconds(at: ended)), elapsed = Int(hike.elapsedSeconds(at: ended))
        let ignore = "resolution=ignore-duplicates,return=minimal"
        _ = try await send("rest/v1/hike_sessions", method: "POST", json: ["id": hike.id.uuidString, "user_id": hike.ownerID.uuidString,
            "trail_id": hike.trailID, "started_at": time(hike.startedAt), "ended_at": time(ended), "status": "completed",
            "elapsed_seconds": elapsed, "active_seconds": min(active, elapsed),
            "distance_m": hike.distanceMeters, "ascent_m": hike.ascentMeters], token: token, prefer: ignore)
        for start in stride(from: 0, to: hike.points.count, by: 500) {
            let batch: [[String: Any]] = hike.points[start..<min(start + 500, hike.points.count)].map { p in
                ["session_id": hike.id.uuidString, "sequence": p.sequence, "segment": p.segment, "observed_at": time(p.fix.observedAt),
                 "latitude": p.fix.latitude, "longitude": p.fix.longitude, "horizontal_accuracy_m": p.fix.horizontalAccuracyMeters,
                 "altitude_m": p.fix.altitudeMeters ?? NSNull(), "vertical_accuracy_m": p.fix.verticalAccuracyMeters ?? NSNull()] as [String: Any]
            }
            _ = try await send("rest/v1/gps_points", method: "POST", body: try JSONSerialization.data(withJSONObject: batch), token: token, prefer: ignore)
        }
    }
    func hikes(token: String) async throws -> [ServerHike] {
        try await rows("hike_sessions", [select("id,trail_id,started_at,active_seconds,distance_m,ascent_m"), eq("status", "completed"),
                                         order("started_at.desc"), limit(200)], token: token)
    }
    func hikePoints(_ id: UUID, token: String) async throws -> [ServerPoint] {
        var all: [ServerPoint] = []
        while true {  // The server returns at most 1,000 rows at a time.
            let page: [ServerPoint] = try await rows("gps_points", [select("segment,latitude,longitude"), eq("session_id", id.uuidString),
                order("sequence"), limit(1000), URLQueryItem(name: "offset", value: String(all.count))], token: token)
            all += page
            if page.count < 1000 { return all }
        }
    }

    // MARK: Moderation (FR031-FR034). The database refuses all of these to non-admins.

    func isAdmin(token: String) async throws -> Bool {
        String(decoding: try await rpc("is_admin", token: token), as: UTF8.self).contains("true")
    }
    func reports(open: Bool, token: String) async throws -> [ContentReport] {
        try await rows("content_reports", [select("id,target_type,target_key,target_user_id,reason,details,status,resolution,created_at"),
            URLQueryItem(name: "status", value: open ? "eq.open" : "neq.open"), order("created_at.desc"), limit(100)], token: token)
    }
    private struct Body: Decodable { let body: String? ; let name: String? }
    /// The reported words, for admins deciding what to do.
    func reportedText(_ report: ContentReport, token: String) async throws -> String? {
        let source: (String, String)
        switch report.targetType {
        case "review": source = ("trail_reviews", "body")
        case "message": source = ("messages", "body")
        case "event": source = ("hiking_events", "name")
        case "trail": source = ("trails", "name")
        default: return nil
        }
        let list: [Body] = try await rows(source.0, [select(source.1), eq("id", report.targetKey)], token: token)
        return list.first.flatMap { $0.body ?? $0.name }
    }
    func resolveReport(_ id: UUID, action: String, note: String?, days: Int?, token: String) async throws {
        try await rpc("admin_resolve_report", ["p_report": id.uuidString, "p_action": action,
            "p_note": note ?? NSNull(), "p_days": days ?? NSNull()], token: token)
    }
    func adminUsers(search: String, token: String) async throws -> [AdminUser] {
        let data = try await rpc("admin_list_users", ["p_search": search.isEmpty ? NSNull() : search, "p_limit": 100], token: token)
        return try SupabaseJSON.decoder.decode([AdminUser].self, from: data)
    }
    func moderate(_ user: UUID, action: String, reason: String, days: Int?, token: String) async throws {
        try await rpc("admin_moderate_user", ["p_user": user.uuidString, "p_action": action, "p_reason": reason, "p_days": days ?? NSNull()], token: token)
    }
    func removeContent(_ type: String, id: String, reason: String, token: String) async throws {
        try await rpc("admin_remove_content", ["p_type": type, "p_id": id, "p_reason": reason], token: token)
    }
    func submissions(status: String, token: String) async throws -> [TrailSubmission] {
        try await rows("trail_submissions", [submissionColumns, eq("status", status), order("created_at.desc"), limit(100)], token: token)
    }
    func reviewSubmission(_ id: UUID, decision: String, note: String?, token: String) async throws {
        try await rpc("admin_review_trail_submission", ["p_submission": id.uuidString, "p_decision": decision, "p_note": note ?? NSNull()], token: token)
    }
}
