import XCTest
@testable import RhoveCore

final class RhoveCoreTests: XCTestCase {
    func testRegistrationValidationAndDuplicateNames() {
        let profiles = [LocalProfile(name: "O", username: "trail_o", email: "o@example.com")]
        let good = RegistrationValidation.errors(name: "New Hiker", username: "new_hiker", email: "new@example.com",
            password: "NewHike#2026", confirmation: "NewHike#2026", profiles: profiles)
        XCTAssertTrue(good.isEmpty)
        let bad = RegistrationValidation.errors(name: " ", username: "TRAIL_O", email: "bad.email",
            password: "weak", confirmation: "different", profiles: profiles)
        XCTAssertNotNil(bad["name"]); XCTAssertNotNil(bad["username"])
        XCTAssertNotNil(bad["email"]); XCTAssertNotNil(bad["password"]); XCTAssertNotNil(bad["confirmation"])
        let profane = RegistrationValidation.errors(name: "New", username: "p0rn_account", email: "new@example.com",
            password: "NewHike#2026", confirmation: "NewHike#2026", profiles: [])
        XCTAssertNotNil(profane["username"])
    }

    // Data and expected messages from the class Test Cases document (TC-F1-02/03/10, F2-07, F3-08).
    func testRegistrationMatchesClassTestCaseMessages() {
        func errors(username: String = "new_hiker", email: String = "new.hiker@rovetest.com",
                    password: String = "NewHike#2026") -> [String: String] {
            RegistrationValidation.errors(name: "New Hiker", username: username, email: email,
                password: password, confirmation: password, profiles: [])
        }
        XCTAssertTrue(errors().isEmpty, "TC-F1-01 data must be accepted")
        XCTAssertEqual(errors(username: "copy_hiker", email: "Hiker.A@rovetest.com")["email"],
                       "This email is already registered.")
        XCTAssertEqual(errors(username: "weak_pw", email: "weak.pw@rovetest.com", password: "hike")["password"],
                       "Password must be at least 8 characters and include a number and a symbol.")
        XCTAssertEqual(errors(username: "abcdefghijklmnopqrstu")["username"], "Username must be 3 to 20 characters.")
        XCTAssertNil(errors(username: "abcdefghijklmnopqrst")["username"], "20 characters is the maximum allowed")
        XCTAssertEqual(errors(username: "ab")["username"], "Username must be 3 to 20 characters.")
        XCTAssertEqual(errors(username: "bad-name")["username"], "Use only letters, numbers, or underscores.")
        XCTAssertEqual(errors(email: "hiker.rovetest.com")["email"], "Enter a valid email address.")
    }

    func testSearchCollapsesInteriorSpacesAndIgnoresCase() {
        var filter = TrailFilter()
        filter.query = "  mIsSiOn   pEaK  "
        XCTAssertEqual(DemoData.trails.filter { filter.matches($0) }.map(\.id), ["mission"])
        filter.query = "%$#@!&*()"
        XCTAssertTrue(DemoData.trails.filter { filter.matches($0) }.isEmpty)
    }

    func testQuarterScreenDragSnapsBackButLongSwipeReacts() {
        let width = 393.0 // iPhone 16 / 15 point width
        XCTAssertFalse(FeedRules.isCompleteSwipe(dx: width / 4, dy: 0, screenWidth: width))
        XCTAssertFalse(FeedRules.isCompleteSwipe(dx: -width / 4, dy: 0, screenWidth: width))
        XCTAssertTrue(FeedRules.isCompleteSwipe(dx: width / 2, dy: 10, screenWidth: width))
        XCTAssertTrue(FeedRules.isCompleteSwipe(dx: -width / 2, dy: 10, screenWidth: width))
        XCTAssertFalse(FeedRules.isCompleteSwipe(dx: width / 2, dy: width, screenWidth: width), "Mostly vertical drags never react")
    }

    func testFirstLikeIsOnlyTentativeAndPhotoFollowupCanSuggest() {
        var signal = TrailSignals()
        let first = TrailPost(id: "1", trailID: "alum", title: "", caption: "", image: "forest")
        let second = TrailPost(id: "2", trailID: "alum", title: "", caption: "", image: "forest")
        XCTAssertFalse(FeedRules.like(post: first, playbackFraction: nil, signals: &signal, alreadyInterested: false))
        XCTAssertEqual(signal.likedPostIDs, ["1"])
        XCTAssertFalse(FeedRules.like(post: first, playbackFraction: nil, signals: &signal, alreadyInterested: false))
        XCTAssertTrue(FeedRules.like(post: second, playbackFraction: nil, signals: &signal, alreadyInterested: false))
        XCTAssertTrue(signal.suggestedInterested)
    }

    func testVideoQuarterBoundaryAndUnknownDuration() {
        let video = TrailPost(id: "v", trailID: "alum", title: "", caption: "", image: "forest", video: "clip")
        for (fraction, expected) in [(0.0, true), (0.25, true), (0.251, false), (0.75, false)] {
            var signal = TrailSignals(likedPostIDs: ["prior"])
            XCTAssertEqual(FeedRules.like(post: video, playbackFraction: fraction, signals: &signal,
                alreadyInterested: false), expected)
        }
        var unknown = TrailSignals(likedPostIDs: ["prior"])
        XCTAssertFalse(FeedRules.like(post: video, playbackFraction: nil, signals: &unknown, alreadyInterested: false))
        var already = TrailSignals(likedPostIDs: ["prior"])
        XCTAssertFalse(FeedRules.like(post: video, playbackFraction: 0.1, signals: &already, alreadyInterested: true))
    }

    func testCooldownNeedsThreeDistinctPassesOnEachOfTwoConsecutiveDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dayOne = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 10))!
        let dayTwo = calendar.date(byAdding: .day, value: 1, to: dayOne)!
        var signal = TrailSignals()
        func post(_ id: String) -> TrailPost { TrailPost(id: id, trailID: "alum", title: "", caption: "", image: "forest") }
        for i in 0..<3 { FeedRules.pass(post: post("a\(i)"), signals: &signal, now: dayOne, calendar: calendar) }
        XCTAssertNil(signal.pauseUntil)
        for i in 0..<2 { FeedRules.pass(post: post("b\(i)"), signals: &signal, now: dayTwo, calendar: calendar) }
        FeedRules.pass(post: post("b0"), signals: &signal, now: dayTwo, calendar: calendar)
        XCTAssertNil(signal.pauseUntil, "A duplicate post must not count twice")
        FeedRules.pass(post: post("b2"), signals: &signal, now: dayTwo, calendar: calendar)
        XCTAssertEqual(signal.pauseUntil, calendar.date(byAdding: .day, value: 3, to: dayTwo))
        var profile = LocalProfile(name: "O", username: "o", email: "o@example.com")
        profile.interested["alum"] = dayOne; profile.signals["alum"] = signal
        XCTAssertEqual(FeedRules.promotionBonus(profile: profile, trailID: "alum", now: dayTwo), 0)
        XCTAssertNotNil(profile.interested["alum"])
        XCTAssertEqual(FeedRules.promotionBonus(profile: profile, trailID: "alum", now: signal.pauseUntil!), 12)
    }

    func testNonConsecutiveDaysDoNotTriggerCooldown() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var signal = TrailSignals()
        for offset in [0, 2] {
            for n in 0..<3 {
                let post = TrailPost(id: "\(offset)-\(n)", trailID: "a", title: "", caption: "", image: "")
                FeedRules.pass(post: post, signals: &signal, now: cal.date(byAdding: .day, value: offset, to: start)!, calendar: cal)
            }
        }
        XCTAssertNil(signal.pauseUntil)
    }

    func testSearchByNameCityParkAndCombinedFilters() {
        var filter = TrailFilter()
        filter.query = "  CUPERTINO  "
        XCTAssertEqual(DemoData.trails.filter { filter.matches($0) }.map(\.id), ["rancho"])
        filter.query = "Pinnacles"
        XCTAssertEqual(DemoData.trails.filter { filter.matches($0) }.map(\.id), ["peaks"])
        filter.query = ""; filter.dogsOnly = true; filter.difficulty = .easy; filter.maxMiles = 4
        XCTAssertEqual(DemoData.trails.filter { filter.matches($0) }.map(\.id), ["alum"])
        filter.minimumRating = 4.9
        XCTAssertTrue(DemoData.trails.filter { filter.matches($0) }.isEmpty)
    }

    func testSnapshotRoundtripRetainsOrderingPreferencesAndOptionalDates() throws {
        var profile = LocalProfile(name: "O", username: "trail_o", email: "o@example.com")
        profile.planned = [PlannedHike(trailID: "rancho"), PlannedHike(trailID: "alum", scheduledAt: Date(timeIntervalSince1970: 12345))]
        profile.preferences.topPriorities = ["Scenery", "Health", "Exploration"]
        profile.interested["peaks"] = Date(timeIntervalSince1970: 12345)
        var snapshot = AppSnapshot(); snapshot.profiles = [profile]; snapshot.activeProfileID = profile.id
        let data = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(try JSONDecoder().decode(AppSnapshot.self, from: data), snapshot)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).lowercased().contains("password"))
    }

    func testTopPriorityWeightsInfluenceRecommendation() {
        var prefs = HikingPreferences(); prefs.completed = true
        prefs.motivations = ["Scenery", "Health"]; prefs.topPriorities = ["Scenery", "Health"]
        let first = FeedRules.preferenceScore(DemoData.trails[0], preferences: prefs)
        prefs.topPriorities = ["Health", "Scenery"]
        XCTAssertGreaterThan(first, FeedRules.preferenceScore(DemoData.trails[0], preferences: prefs))
    }
}
