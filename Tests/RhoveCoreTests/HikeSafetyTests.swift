import XCTest
@testable import RhoveCore

final class HikeSafetyTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Los_Angeles")!
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c
    }
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 17, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    private var daylight: DaylightWindow { .init(sunrise: at(7), sunset: at(17)) }
    private func assess(_ start: Date, minutes: Int? = 120, closing: Date? = nil) -> TimingAssessment {
        HikeSafety.assess(start: start, durationMinutes: minutes, daylight: daylight, closing: closing, timeZone: zone)
    }

    func testFullOutingEstimateIncludesExtraViewingAndElevation() throws {
        let trail = DemoData.trails[0]
        let baseline = try XCTUnwrap(HikeDuration.minutes(for: trail))
        XCTAssertGreaterThan(baseline, Int(trail.miles / 2 * 60) + HikeDuration.reserveMinutes)
        XCTAssertEqual(HikeDuration.minutes(for: trail, extraMinutes: 45), baseline + 45)
        var steeper = trail; steeper.elevationFeet += 1000
        XCTAssertGreaterThan(try XCTUnwrap(HikeDuration.minutes(for: steeper)), baseline)
        var invalid = trail; invalid.miles = .nan
        XCTAssertNil(HikeDuration.minutes(for: invalid))
        XCTAssertNil(HikeDuration.minutes(for: trail, extraMinutes: -1))
    }

    func testSunsetWarningIncludesExactlySixtyMinutesButNotMore() {
        XCTAssertTrue(assess(at(14)).issues.contains(.nearSunset)) // Return 16:00.
        XCTAssertFalse(assess(at(14).addingTimeInterval(-1)).issues.contains(.nearSunset))
        XCTAssertTrue(assess(at(15)).issues.contains(.afterSunset)) // Return at sunset.
        XCTAssertFalse(assess(at(15)).issues.contains(.nearSunset))
    }

    func testClosingTimeCanBeMoreRestrictiveThanSunset() {
        let result = assess(at(13), closing: at(15))
        XCTAssertTrue(result.issues.contains(.afterClosing))
        XCTAssertFalse(result.issues.contains(.nearSunset))
        XCTAssertEqual(result.earliestLimit, at(15))
        XCTAssertEqual(result.suggestedStartBy, at(12))
        XCTAssertTrue(assess(at(12), closing: at(15)).issues.contains(.nearClosing))
        XCTAssertFalse(assess(at(12).addingTimeInterval(-1), closing: at(15)).issues.contains(.nearClosing))
    }

    func testNightAndPredawnStartsAreNeverRecommended() {
        XCTAssertTrue(assess(at(6), minutes: 30).issues.contains(.beforeSunrise))
        XCTAssertTrue(assess(at(17), minutes: 30).issues.contains(.afterSunset))
        XCTAssertTrue(assess(at(23), minutes: 120).issues.contains(.afterSunset))
        XCTAssertNil(assess(at(9), minutes: 12 * 60, closing: at(18)).suggestedStartBy)
    }

    func testMissingAndWrongDateInputsRemainUnknown() {
        let missing = HikeSafety.assess(start: at(10), durationMinutes: nil, daylight: nil, closing: nil, timeZone: zone)
        XCTAssertNil(missing.estimatedFinish); XCTAssertNil(missing.suggestedStartBy)
        XCTAssertEqual(Set(missing.issues), [.durationUnknown, .daylightUnknown, .closingUnknown])
        let wrongDate = assess(at(10), closing: at(18, day: 18))
        XCTAssertTrue(wrongDate.issues.contains(.closingDateMismatch))
        XCTAssertNil(wrongDate.suggestedStartBy)
        let nextDay = assess(at(10, day: 18), closing: at(18, day: 18))
        XCTAssertTrue(nextDay.issues.contains(.daylightUnknown))
    }

    func testStartReviewUsesActualDepartureInsteadOfScheduledTime() {
        let planned = assess(at(10), closing: at(18))
        let delayed = assess(at(16), closing: at(18))
        XCTAssertFalse(planned.needsTimingReview)
        XCTAssertTrue(delayed.issues.contains(.afterSunset))
        XCTAssertTrue(delayed.issues.contains(.afterClosing))
    }

    func testSolarEstimateStaysOnTrailDateAcrossUTCAndDST() throws {
        let winter = try XCTUnwrap(SolarEstimate.daylight(on: at(12), latitude: 37.396, longitude: -121.801, timeZone: zone))
        XCTAssertTrue(calendar.isDate(winter.sunset, inSameDayAs: at(12)))
        XCTAssertTrue((6...7).contains(calendar.component(.hour, from: winter.sunrise)))
        XCTAssertEqual(calendar.component(.hour, from: winter.sunset), 16)
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(utc.component(.day, from: winter.sunset), 18, "California sunset is on the next UTC date")
        let before = try XCTUnwrap(SolarEstimate.daylight(on: at(12, day: 31, month: 10), latitude: 37.396, longitude: -121.801, timeZone: zone))
        let after = try XCTUnwrap(SolarEstimate.daylight(on: at(12, day: 1, month: 11), latitude: 37.396, longitude: -121.801, timeZone: zone))
        XCTAssertEqual(zone.secondsFromGMT(for: before.sunset), -7 * 3600)
        XCTAssertEqual(zone.secondsFromGMT(for: after.sunset), -8 * 3600)
        XCTAssertEqual(after.sunset.timeIntervalSince(before.sunset), 86400, accuracy: 300)
    }

    func testUnsupportedSolarCoordinatesReturnUnknown() {
        XCTAssertNil(SolarEstimate.daylight(on: at(12), latitude: 89, longitude: 0, timeZone: zone))
        XCTAssertNil(SolarEstimate.daylight(on: at(12), latitude: .nan, longitude: 0, timeZone: zone))
        XCTAssertNil(SolarEstimate.daylight(on: at(12), latitude: 37, longitude: 181, timeZone: zone))
    }

    func testOldSavedPlansDecodeAndPreparationPersistsWithoutReordering() throws {
        let old = Data(#"{"trailID":"alum"}"#.utf8)
        let decoded = try JSONDecoder().decode(PlannedHike.self, from: old)
        XCTAssertNil(decoded.preparation)
        let prep = HikePreparation(extraMinutes: 45, closingTime: at(18))
        let plans = [PlannedHike(trailID: "mission", scheduledAt: at(9), preparation: prep), decoded]
        let restored = try JSONDecoder().decode([PlannedHike].self, from: JSONEncoder().encode(plans))
        XCTAssertEqual(restored, plans)
        XCTAssertEqual(restored.map(\.trailID), ["mission", "alum"])
    }

    private func notice(_ id: String = "waves") -> HikeWeatherNotice {
        .init(id: id, hazard: .sneakerWaves, title: "Example waves", instruction: "Avoid exposed shorelines.",
              source: "Test fixture", sourceURL: URL(string: "https://www.weather.gov/safety/sneaker-waves")!,
              areaIDs: ["coast-a"], startsAt: at(11), endsAt: at(15))
    }
    private func weather(_ notices: [HikeWeatherNotice], checked: Date? = nil) -> HikeWeatherSnapshot {
        .init(checkedAt: checked ?? at(10), forecastStart: at(9), forecastEnd: at(18),
              conditions: [.rain, .wind], notices: notices)
    }
    private func check(_ snapshot: HikeWeatherSnapshot?, areas: Set<String> = ["coast-a"], coastal: Bool? = true) -> HikeWeatherAssessment {
        HikeWeatherRules.assess(snapshot, areaIDs: areas, coastal: coastal,
            start: at(10), finish: at(12), now: at(10))
    }

    func testCoastalNoticesMatchAffectedAreaAndOutingWindow() {
        XCTAssertEqual(check(weather([notice()])).notices.count, 1, "An alert starting during the hike must be shown")
        XCTAssertTrue(check(weather([notice()]), areas: ["coast-b"]).notices.isEmpty)
        XCTAssertTrue(check(weather([notice()]), coastal: false).notices.isEmpty)
        XCTAssertEqual(check(weather([notice()]), coastal: nil).notices.count, 1, "Unknown coastal exposure must not suppress a matching notice")
        var wind = notice("wind"); wind.hazard = .wind
        XCTAssertEqual(check(weather([wind]), coastal: false).notices.count, 1)
    }

    func testExpiredCancelledAndOutOfWindowNoticesDoNotActAsCurrentAlerts() {
        var expired = notice("expired"); expired.endsAt = at(10); expired.startsAt = at(8)
        var cancelled = notice("cancelled"); cancelled.cancelled = true
        var later = notice("later"); later.startsAt = at(13)
        XCTAssertTrue(check(weather([expired, cancelled, later])).notices.isEmpty)
        XCTAssertEqual(check(weather([notice()])).notices.count, 1)
    }

    func testStaleUnavailableAndOutOfHorizonWeatherNeverProduceAnAllClear() {
        XCTAssertFalse(check(nil).forecastAvailable)
        let stale = check(weather([notice()], checked: at(9)))
        XCTAssertFalse(stale.forecastAvailable); XCTAssertTrue(stale.conditions.isEmpty)
        XCTAssertEqual(stale.notices.count, 1, "Keep relevant cached warnings while requesting fresh weather")
        var short = weather([]); short.forecastEnd = at(11)
        XCTAssertFalse(check(short).forecastAvailable)
        XCTAssertFalse(check(weather([]), areas: []).forecastAvailable)
        XCTAssertFalse(check(weather([], checked: at(11))).forecastAvailable)
        XCTAssertTrue(check(weather([])).forecastAvailable)
    }
}
