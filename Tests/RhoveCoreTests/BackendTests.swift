import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import RhoveCore

/// Records requests and replies with canned responses; no network is used.
final class MockTransport: HTTPTransport {
    var requests: [URLRequest] = []
    var responses: [(Int, String)] = []
    var failWithNetworkError = false

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if failWithNetworkError { throw URLError(.notConnectedToInternet) }
        let (status, body) = responses.isEmpty ? (200, "[]") : responses.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

final class BackendTests: XCTestCase {
    private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, publishableKey: "sb_publishable_academic_fixture")
    private let user = UUID(uuidString: "00000000-0000-4000-8000-00000000000a")!

    private func body(_ request: URLRequest) -> Any? {
        request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }

    private let tokenJSON = """
    {"access_token":"jwt-a","token_type":"bearer","expires_in":3600,"expires_at":1900000000,"refresh_token":"r-a",
     "user":{"id":"00000000-0000-4000-8000-00000000000a","email":"hiker.a@rovetest.com"}}
    """

    func testSignInSendsPasswordGrantWithPublishableKeyAndDecodesSession() async throws {
        let transport = MockTransport()
        transport.responses = [(200, tokenJSON)]
        let session = try await SupabaseClient(config: config, transport: transport).signIn(email: "hiker.a@rovetest.com", password: "LocalOnlyTrail#9")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://example.supabase.co/auth/v1/token?grant_type=password")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_academic_fixture")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"), "Signed-out calls send only the publishable key")
        XCTAssertEqual(body(request) as? [String: String], ["email": "hiker.a@rovetest.com", "password": "LocalOnlyTrail#9"])
        XCTAssertEqual(session, AuthSession(accessToken: "jwt-a", refreshToken: "r-a", expiresAt: Date(timeIntervalSince1970: 1_900_000_000),
                                            userID: user, email: "hiker.a@rovetest.com"))
    }

    func testSignUpPassesUsernameAndDisplayNameAsMetadata() async throws {
        let transport = MockTransport()
        transport.responses = [(200, tokenJSON)]
        _ = try await SupabaseClient(config: config, transport: transport)
            .signUp(email: "new.hiker@rovetest.com", password: "NewHike#2026", username: "new_hiker", displayName: "New Hiker")
        let sent = try XCTUnwrap(body(transport.requests[0]) as? [String: Any])
        XCTAssertEqual(sent["data"] as? [String: String], ["username": "new_hiker", "display_name": "New Hiker"])
    }

    func testSignUpWithoutSessionMeansEmailConfirmationIsRequired() async {
        let transport = MockTransport()
        transport.responses = [(200, #"{"id":"00000000-0000-4000-8000-00000000000e","email":"x@example.com"}"#)]
        do {
            _ = try await SupabaseClient(config: config, transport: transport).signUp(email: "x@example.com", password: "NewHike#2026", username: "x_user", displayName: "X")
            XCTFail("Expected confirmation to be required")
        } catch { XCTAssertEqual(error as? BackendError, .confirmationRequired) }
    }

    // The messages the class test cases expect (TC-F1-02/03/07, TC-F12-03/05).
    func testErrorsMapToTestCaseMessages() {
        func message(_ status: Int, _ json: String) -> String { BackendError.parse(status: status, data: Data(json.utf8)).userMessage }
        XCTAssertEqual(message(400, #"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#), "Incorrect email or password.")
        XCTAssertEqual(message(422, #"{"code":422,"error_code":"user_already_exists","msg":"User already registered"}"#), "This email is already registered.")
        XCTAssertEqual(message(422, #"{"code":422,"error_code":"weak_password","msg":"Password should be at least 8 characters."}"#),
                       "Password must be at least 8 characters and include a number and a symbol.")
        XCTAssertEqual(message(500, #"{"code":"23505","message":"duplicate key value violates unique constraint \"profiles_username_ci\""}"#),
                       "This username is already taken.")
        XCTAssertEqual(message(400, #"{"code":400,"error_code":"unexpected_failure","msg":"Too many attempts. Try again in 15 minutes."}"#),
                       "Too many attempts. Try again in 15 minutes.")
        XCTAssertEqual(BackendError.offline.userMessage, "Rove is having trouble connecting. Try again later.")
        XCTAssertTrue(BackendError.offline.isRetryable)
        XCTAssertFalse(BackendError.server(status: 409, code: "23505", message: "dup").isRetryable)
    }

    func testNetworkFailureIsReportedAsOffline() async {
        let transport = MockTransport()
        transport.failWithNetworkError = true
        do {
            _ = try await SupabaseClient(config: config, transport: transport).signIn(email: "a@b.co", password: "x")
            XCTFail("Expected offline")
        } catch { XCTAssertEqual(error as? BackendError, .offline) }
    }

    func testFetchTrailsMapsCatalogRowsToAppTrails() async throws {
        let transport = MockTransport()
        transport.responses = [(200, """
        [{"id":"alum","name":"Alum Rock Loop","city":"San Jose, CA","difficulty":"easy","distance_m":4988.97,"ascent_m":128,
          "dogs_allowed":true,"accessible":true,"rating":4.6,"average_rating":4.25,"latitude":37.396,"longitude":-121.801,
          "summary":"Easy loop","parking":"Large free lot","tags":["Scenery"],"park":{"name":"Alum Rock Park"}},
         {"id":"coyote-creek-trail-1","name":"Coyote Creek Trail","city":"Morgan Hill, CA","difficulty":null,"distance_m":null,
          "ascent_m":null,"dogs_allowed":null,"accessible":null,"rating":null,"average_rating":null,"latitude":null,"longitude":null,
          "summary":"","parking":null,"tags":[],"park":null}]
        """)]
        let trails = try await SupabaseClient(config: config, transport: transport).fetchTrails(token: "jwt")
        let request = transport.requests[0]
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt")
        XCTAssertTrue(request.url!.absoluteString.contains("published=eq.true"))
        XCTAssertEqual(trails[0].miles, 3.1)
        XCTAssertEqual(trails[0].elevationFeet, 420)
        XCTAssertEqual(trails[0].difficulty, .easy)
        XCTAssertEqual(trails[0].rating, 4.25, "Average review rating wins over the catalog rating")
        XCTAssertEqual(trails[0].park, "Alum Rock Park")
        XCTAssertEqual(trails[0].image, "forest", "Bundled photo for known trails")
        XCTAssertEqual(trails[1].parking, "Parking details unavailable", "Approved submissions without details still map")
    }

    func testPreferencesRoundTripUsesMetersAndLowercaseDifficulty() throws {
        var prefs = HikingPreferences()
        prefs.difficulty = .moderate; prefs.maxMiles = 8; prefs.motivations = ["Scenery"]; prefs.topPriorities = ["Scenery", "Health"]
        let row = PreferencesRow(prefs)
        XCTAssertEqual(row.difficulty, "moderate")
        XCTAssertEqual(row.maxDistanceM, 8 * 1609.344, accuracy: 0.001)
        XCTAssertEqual(row.topPriorities, ["Scenery"], "Top priorities must be motivations (database rule)")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: SupabaseJSON.encoder.encode(row)) as? [String: Any])
        XCTAssertNotNil(json["max_distance_m"]); XCTAssertNotNil(json["top_priorities"]); XCTAssertNotNil(json["dog_friendly"])
        XCTAssertEqual(row.preferences.maxMiles, 8)
        XCTAssertEqual(row.preferences.difficulty, .moderate)
    }

    func testPlansDecodeWithPreparationAndPostgresTimestamps() throws {
        let json = """
        [{"trail_id":"mission","scheduled_at":"2026-12-12T15:00:00+00:00","position":0,
          "preparation":{"extra_minutes":30,"closing_time":"2026-12-13T01:00:00.000Z"}},
         {"trail_id":"alum","scheduled_at":null,"position":1,"preparation":null}]
        """
        let plans = try SupabaseJSON.decoder.decode([PlanRow].self, from: Data(json.utf8)).map(\.plannedHike)
        XCTAssertEqual(plans.map(\.trailID), ["mission", "alum"])
        XCTAssertEqual(plans[0].preparation?.extraMinutes, 30)
        XCTAssertEqual(plans[0].scheduledAt, ISO8601DateFormatter().date(from: "2026-12-12T15:00:00Z"))
        XCTAssertNil(plans[1].scheduledAt)
    }

    func testReplacePlansDeletesThenInsertsInOrder() async throws {
        let transport = MockTransport()
        let plans = [PlannedHike(trailID: "rancho"), PlannedHike(trailID: "alum", scheduledAt: Date(timeIntervalSince1970: 0))]
        try await SupabaseClient(config: config, transport: transport).apply(.replacePlans(userID: user, plans: plans), token: "jwt")
        XCTAssertEqual(transport.requests.map(\.httpMethod), ["DELETE", "POST"])
        XCTAssertTrue(transport.requests[0].url!.absoluteString.contains("user_id=eq.\(user.uuidString)"))
        let rows = try XCTUnwrap(body(transport.requests[1]) as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["trail_id"] as? String }, ["rancho", "alum"])
        XCTAssertEqual(rows.map { $0["position"] as? Int }, [0, 1])
        XCTAssertEqual(rows[1]["scheduled_at"] as? String, "1970-01-01T00:00:00.000Z")
        // PostgREST rejects bulk inserts whose rows have different keys (PGRST102), so empty values are explicit nulls.
        XCTAssertEqual(Set(rows[0].keys), Set(rows[1].keys))
        XCTAssertTrue(rows[0]["scheduled_at"] is NSNull)
    }

    func testLikeUpsertsSwipeAndDismissNeverOverridesALike() async throws {
        let transport = MockTransport()
        let client = SupabaseClient(config: config, transport: transport)
        try await client.apply(.swipe(userID: user, trailID: "alum", like: true), token: "jwt")
        try await client.apply(.swipe(userID: user, trailID: "peaks", like: false), token: "jwt")
        XCTAssertEqual(transport.requests.map(\.httpMethod), ["POST", "PATCH", "POST"])
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "Prefer"), "resolution=ignore-duplicates,return=minimal")
        XCTAssertEqual(body(transport.requests[1]) as? [String: String], ["direction": "like"])
        XCTAssertEqual((body(transport.requests[2]) as? [[String: Any]])?.first?["direction"] as? String, "dismiss")
    }

    func testTrailIdsAreEscapedInFilters() {
        let request = SupabaseClient(config: config).makeRequest("rest/v1/interested_trails",
            query: [URLQueryItem(name: "trail_id", value: "eq.a&b=c")])
        XCTAssertFalse(request.url!.query!.contains("&b=c"), "Filter values cannot inject extra parameters")
    }

    // Sync queue.
    func testPlannerTurnsProfileChangesIntoOperations() {
        var old = LocalProfile(id: user, name: "A", username: "hiker_a", email: "a@x.co")
        old.interested = ["peaks": Date(timeIntervalSince1970: 1)]
        var new = old
        new.preferences.difficulty = .hard
        new.interested = ["alum": Date(timeIntervalSince1970: 2)]
        new.planned = [PlannedHike(trailID: "alum")]
        XCTAssertEqual(SyncPlanner.operations(from: old, to: new), [
            .savePreferences(userID: user, preferences: new.preferences),
            .addInterested(userID: user, trailID: "alum", addedAt: Date(timeIntervalSince1970: 2)),
            .removeInterested(userID: user, trailID: "peaks"),
            .replacePlans(userID: user, plans: new.planned)])
        var other = new; other.id = UUID()
        XCTAssertTrue(SyncPlanner.operations(from: old, to: other).isEmpty, "Switching accounts is not a change to sync")
    }

    func testQueueKeepsOnlyNewestWholeValueUpdates() {
        var prefs = HikingPreferences()
        var queue = SyncPlanner.enqueue([.savePreferences(userID: user, preferences: prefs), .swipe(userID: user, trailID: "alum", like: true)], into: [])
        prefs.maxMiles = 9
        queue = SyncPlanner.enqueue([.savePreferences(userID: user, preferences: prefs)], into: queue)
        XCTAssertEqual(queue, [.swipe(userID: user, trailID: "alum", like: true), .savePreferences(userID: user, preferences: prefs)])
    }

    func testSnapshotsWithoutPendingSyncStillDecode() throws {
        let legacy = #"{"schemaVersion":1,"profiles":[]}"#
        let snapshot = try JSONDecoder().decode(AppSnapshot.self, from: Data(legacy.utf8))
        XCTAssertNil(snapshot.pendingSync)
        var withQueue = snapshot
        withQueue.pendingSync = [.removeInterested(userID: user, trailID: "alum")]
        XCTAssertEqual(try JSONDecoder().decode(AppSnapshot.self, from: JSONEncoder().encode(withQueue)), withQueue)
    }
}
