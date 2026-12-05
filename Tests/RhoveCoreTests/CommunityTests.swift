import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import RhoveCore

final class CommunityTests: XCTestCase {
    private let me = UUID(uuidString: "00000000-0000-4000-8000-00000000000a")!
    private let other = UUID(uuidString: "00000000-0000-4000-8000-00000000000b")!
    private func make() -> (SupabaseClient, MockTransport) {
        let t = MockTransport()
        return (SupabaseClient(config: SupabaseConfig(url: URL(string: "https://example.supabase.co")!, publishableKey: "k"), transport: t), t)
    }
    private func body(_ r: URLRequest) -> [String: Any] {
        r.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    }
    private func message(_ work: () async throws -> Void) async -> String? {
        do { try await work(); return nil } catch { return (error as? BackendError)?.userMessage ?? "\(error)" }
    }

    // TC-F4
    func testReviewRules() {
        XCTAssertEqual(ReviewRules.error(rating: 0, body: "Nice shade."), "Please select a rating.")
        XCTAssertNil(ReviewRules.error(rating: 3, body: String(repeating: "a", count: 500)))
        XCTAssertEqual(ReviewRules.error(rating: 3, body: String(repeating: "a", count: 501)), "Max 500 characters.")
        XCTAssertEqual(String(repeating: "a", count: 501).limited(to: 500).count, 500)
        XCTAssertLessThanOrEqual(String(repeating: "👨‍👩‍👧‍👦", count: 200).limited(to: 500).unicodeScalars.count, 500)
    }

    func testReviewScriptIsSentUnchangedAndDuplicatesAreExplained() async throws {
        let (client, t) = make()
        try await client.postReview(id: UUID(), trailID: "alum", rating: 2, body: "<script>alert('hi')</script>", userID: me, token: "t")
        XCTAssertEqual(body(t.requests[0])["body"] as? String, "<script>alert('hi')</script>")
        t.responses = [(409, #"{"code":"23505","message":"duplicate key value violates unique constraint"}"#)]
        let text = await message { try await client.postReview(id: UUID(), trailID: "alum", rating: 2, body: "", userID: me, token: "t") }
        XCTAssertEqual(text, "Only one review per trail.")
    }

    // TC-F6
    func testBuddyRelationships() {
        func request(_ from: UUID, _ to: UUID, _ status: String) -> BuddyRequest { BuddyRequest(id: from, senderId: from, receiverId: to, status: status) }
        XCTAssertEqual(BuddyRelationship.between(me: me, other: other, requests: []), .none)
        XCTAssertEqual(BuddyRelationship.between(me: me, other: other, requests: [request(me, other, "pending")]), .sent(me))
        XCTAssertEqual(BuddyRelationship.between(me: me, other: other, requests: [request(other, me, "pending")]), .received(other))
        XCTAssertEqual(BuddyRelationship.between(me: me, other: other, requests: [request(other, me, "accepted")]), .buddies(other))
        XCTAssertEqual(BuddyRelationship.between(me: me, other: other, requests: [request(other, UUID(), "accepted")]), .none)
    }

    func testDuplicateBuddyRequestIsNotAnError() async {
        let (client, t) = make()
        t.responses = [(409, #"{"code":"23505","message":"duplicate key value"}"#)]
        let text = await message { try await client.sendBuddyRequest(to: other, from: me, token: "t") }
        XCTAssertNil(text)
    }

    func testAChangeThatMatchesNothingIsReported() async {
        let (client, _) = make()
        let text = await message { try await client.setBuddyRequest(UUID(), status: "accepted", token: "t") }
        XCTAssertEqual(text, "That has already changed. Refresh and try again.")
    }

    // TC-F7
    func testMessageRules() {
        XCTAssertFalse(MessageRules.canSend(""))
        XCTAssertFalse(MessageRules.canSend("     "))
        XCTAssertTrue(MessageRules.canSend("¡Vamos! 🥾 行こう"))
        XCTAssertTrue(MessageRules.canSend(String(repeating: "b", count: 1000)))
        XCTAssertFalse(MessageRules.canSend(String(repeating: "b", count: 1001)))
        XCTAssertEqual(String(repeating: "b", count: 1001).limited(to: 1000).count, 1000)
    }

    func testRetriedMessageKeepsItsIdAndIsSentOnce() async throws {
        let (client, t) = make()
        let note = UnsentMessage(conversationID: UUID(), body: "See you there!")
        t.failWithNetworkError = true
        let first = await message { try await client.sendMessage(note, from: me, token: "t") }
        XCTAssertNotNil(first)
        t.failWithNetworkError = false
        t.responses = [(409, #"{"code":"23505","message":"duplicate key value"}"#)]
        try await client.sendMessage(note, from: me, token: "t")
        XCTAssertEqual(body(t.requests[0])["id"] as? String, body(t.requests[1])["id"] as? String)
    }

    // TC-F8
    func testEventRules() {
        let now = Date()
        var d = EventDraft(name: "Sunrise", trailID: "alum", startsAt: now.addingTimeInterval(3600), maxParticipants: "10")
        XCTAssertTrue(d.errors(now: now).isEmpty)
        for bad in ["0", "1", "51", "-5", "abc", ""] {
            d.maxParticipants = bad
            XCTAssertEqual(d.errors(now: now)["max"], "Max attendees must be 2 to 50.", bad)
        }
        for good in ["2", "50"] { d.maxParticipants = good; XCTAssertTrue(d.errors(now: now).isEmpty, good) }
        d.name = "  "
        XCTAssertEqual(d.errors(now: now)["name"], "Event name is required.")
        d.startsAt = now.addingTimeInterval(-1)
        XCTAssertEqual(d.errors(now: now)["date"], "Event date must be in the future.")
    }

    // TC-F9
    func testSubmissionRules() {
        var d = SubmissionDraft(name: "Coyote Creek Trail", location: "Morgan Hill, CA", miles: "4.0")
        XCTAssertTrue(d.errors.isEmpty)
        for bad in ["0", "-2", "500", "four", "nan", "inf", "", "0.09", "50.1"] {
            d.miles = bad
            XCTAssertEqual(d.errors["distance"], "Distance must be between 0.1 and 50 miles.", bad)
        }
        for good in ["0.1", "50"] { d.miles = good; XCTAssertTrue(d.errors.isEmpty, good) }
        d.name = " "
        XCTAssertEqual(d.errors["name"], "Trail name is required.")
        XCTAssertEqual(SubmissionDraft(name: " alum  ROCK loop", location: "San Jose, CA").existing(in: DemoData.trails)?.id, "alum")
        XCTAssertNil(SubmissionDraft(name: "Alum Rock Loop", location: "Gilroy, CA").existing(in: DemoData.trails))
    }

    func testSubmissionStatusText() throws {
        let json = #"[{"id":"00000000-0000-4000-8000-0000000000f1","name":"T","location":"G","description":"","distance_m":1,"difficulty":"easy","status":"rejected","review_note":"Not enough detail.","created_at":"2026-12-01T10:00:00.123456+00:00"}]"#
        let rows = try SupabaseJSON.decoder.decode([TrailSubmission].self, from: Data(json.utf8))
        XCTAssertEqual(rows[0].statusText, "Rejected: Not enough detail.")
    }

    // TC-F10
    func testReportsNameTheTargetAndExplainDuplicates() async throws {
        let (client, t) = make()
        let target = ReportTarget(kind: .user, targetID: other.uuidString)
        try await client.report(target, reason: .harassment, details: "Sent rude messages.", reporter: me, token: "t")
        XCTAssertEqual(body(t.requests[0])["target_user_id"] as? String, other.uuidString)
        XCTAssertEqual(body(t.requests[0])["reason"] as? String, "harassment")
        t.responses = [(409, #"{"code":"23505","message":"You already reported this user."}"#)]
        let text = await message { try await client.report(target, reason: .harassment, details: "", reporter: me, token: "t") }
        XCTAssertEqual(text, "You already reported this user.")
    }

    // TC-F11
    func testSuspensionNoticeAndWarningsDecode() throws {
        let json = #"[{"status":"suspended","suspended_until":"2026-12-12T20:00:00.12+00:00","warnings":[{"id":"00000000-0000-4000-8000-0000000000f2","reason":"Be kind.","issued_at":"2026-12-01T10:00:00+00:00"}]}]"#
        let status = try XCTUnwrap(try SupabaseJSON.decoder.decode([AccountStatus].self, from: Data(json.utf8)).first)
        XCTAssertTrue(try XCTUnwrap(status.blockMessage).hasPrefix("Your account is suspended until "))
        XCTAssertEqual(status.warnings.first?.reason, "Be kind.")
        XCTAssertNil(AccountStatus(status: "active", suspendedUntil: nil, warnings: []).blockMessage)
    }

    func testServerMessagesForAdmins() {
        XCTAssertEqual(BackendError.parse(status: 403, data: Data(#"{"code":"42501","message":"Access denied."}"#.utf8)).userMessage, "Access denied.")
        XCTAssertEqual(BackendError.parse(status: 400, data: Data(#"{"code":"23514","message":"This report was already resolved."}"#.utf8)).userMessage, "This report was already resolved.")
        XCTAssertEqual(BackendError.parse(status: 403, data: Data(#"{"code":"42501","message":"new row violates row-level security policy"}"#.utf8)).userMessage, "Your account can't make changes right now.")
        XCTAssertEqual(BackendError.parse(status: 400, data: Data(#"{"code":"23514","message":"new row for relation \"x\" violates check constraint \"y\""}"#.utf8)).userMessage, "Please check what you entered and try again.")
    }

    // TC-F12-02
    func testIdleLogoutWaitsThirtyMinutesAndNeverInterruptsAHike() {
        let now = Date()
        XCTAssertFalse(IdleRules.expired(lastActivity: now.addingTimeInterval(-29 * 60), now: now, recordingHike: false))
        XCTAssertTrue(IdleRules.expired(lastActivity: now.addingTimeInterval(-31 * 60), now: now, recordingHike: false))
        XCTAssertFalse(IdleRules.expired(lastActivity: now.addingTimeInterval(-300 * 60), now: now, recordingHike: true))
    }

    // TC-F3
    func testFeedLearnsFromSwipesAndCoversEveryTrail() {
        var liked = TrailSignals(); liked.likedPostIDs = ["a"]
        var passed = TrailSignals(); passed.passedPostIDs = ["b"]
        let difficulties: [String: Difficulty] = ["alum": .easy, "peaks": .hard]
        let signals = ["alum": liked, "peaks": passed]
        let easy = FeedRules.historyScore(DemoData.trail("alum")!, signals: signals, difficulties: difficulties)
        let hard = FeedRules.historyScore(DemoData.trail("mission")!, signals: signals, difficulties: difficulties)
        XCTAssertGreaterThan(easy, hard)
        var extra = DemoData.trails[0]; extra.id = "coyote"; extra.name = "Coyote Creek Trail"
        let posts = FeedRules.posts(for: DemoData.trails + [extra])
        XCTAssertEqual(posts.last?.id, "trail-coyote")
        XCTAssertEqual(Set(posts.map(\.id)).count, posts.count)
    }

    func testUndoDeletesTheSwipe() async throws {
        let (client, t) = make()
        try await client.apply(.undoSwipe(userID: me, trailID: "alum"), token: "t")
        XCTAssertEqual(t.requests[0].httpMethod, "DELETE")
        XCTAssertTrue(t.requests[0].url!.absoluteString.contains("trail_id=eq.alum"))
    }

    // TC-F2
    func testSearchIsLimitedTo100Characters() {
        XCTAssertEqual(TrailFilter.normalized(String(repeating: "a", count: 300)).count, 100)
        XCTAssertEqual(TrailFilter.normalized("  mIsSiOn   pEaK "), "mIsSiOn pEaK")
    }

    // TC-F5
    func testFinishedHikeUploadsTimesAndPointsInsideItsWindow() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var hike = HikeSession(ownerID: me, trailID: "alum", startedAt: start)
        for i in 0..<3 {
            let at = start.addingTimeInterval(Double(i) * 20)
            hike.record(GPSFix(latitude: 37 + Double(i) * 0.0003, longitude: -121, observedAt: at, horizontalAccuracyMeters: 5), receivedAt: at)
        }
        hike.pause(at: start.addingTimeInterval(60))
        hike.resume(at: start.addingTimeInterval(180))
        hike.finish(at: start.addingTimeInterval(240))
        let (client, t) = make()
        try await client.apply(.saveHike(hike), token: "t")
        XCTAssertEqual(body(t.requests[0])["active_seconds"] as? Int, 120, "TC-F5-02: paused time isn't counted")
        XCTAssertEqual(body(t.requests[0])["elapsed_seconds"] as? Int, 240)
        let points = try XCTUnwrap(try JSONSerialization.jsonObject(with: t.requests[1].httpBody!) as? [[String: Any]])
        XCTAssertEqual(points.count, 3)
        XCTAssertTrue(points[0]["altitude_m"] is NSNull)
        XCTAssertEqual(try JSONDecoder().decode(SyncOperation.self, from: JSONEncoder().encode(SyncOperation.saveHike(hike))), .saveHike(hike))
    }

    // TC-F1-08
    func testDistanceRangeRoundTripsAndNeverExceedsTheMaximum() throws {
        var p = HikingPreferences(); p.minMiles = 3; p.maxMiles = 8
        XCTAssertEqual(PreferencesRow(p).preferences.minMiles, 3)
        p.minMiles = 10
        XCTAssertEqual(PreferencesRow(p).minDistanceM, PreferencesRow(p).maxDistanceM)
        p.minMiles = nil
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: SupabaseJSON.encoder.encode(PreferencesRow(p))) as? [String: Any])
        XCTAssertTrue(json["min_distance_m"] is NSNull)
        let old = #"{"experience":"x","difficulty":"Easy","maxMiles":6,"area":"","dogFriendly":false,"accessible":false,"motivations":[],"topPriorities":[],"completed":true}"#
        XCTAssertNil(try JSONDecoder().decode(HikingPreferences.self, from: Data(old.utf8)).minMiles)
    }

    // TC-F12-07
    func testPublicProfilesNeverAskForEmail() async throws {
        let (client, t) = make()
        _ = try await client.publicProfiles([other], token: "t")
        XCTAssertFalse(t.requests[0].url!.absoluteString.contains("email"))
    }
}
