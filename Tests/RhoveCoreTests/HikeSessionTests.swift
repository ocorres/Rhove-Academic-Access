import XCTest
@testable import RhoveCore

final class HikeSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private func session() -> HikeSession {
        HikeSession(ownerID: UUID(), trailID: "synthetic", startedAt: start)
    }
    private func time(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    private func fix(_ seconds: Double, latitude: Double = 0, longitude: Double = 0,
                     accuracy: Double = 5, altitude: Double? = nil, vertical: Double? = nil) -> GPSFix {
        GPSFix(latitude: latitude, longitude: longitude, observedAt: time(seconds),
               horizontalAccuracyMeters: accuracy, altitudeMeters: altitude, verticalAccuracyMeters: vertical)
    }

    func testHaversineDistanceAndPace() {
        var hike = session()
        XCTAssertEqual(hike.record(fix(0), receivedAt: time(0)), .recorded)
        XCTAssertEqual(hike.record(fix(60, longitude: 0.001), receivedAt: time(60)), .recorded)
        XCTAssertEqual(hike.distanceMeters, 111.195, accuracy: 0.1)
        XCTAssertEqual(hike.averagePaceSecondsPerKilometer(at: time(60)) ?? -1, 539.59, accuracy: 1)
        XCTAssertEqual(hike.points.map(\.sequence), [0, 1])
    }

    func testPauseResumeDoesNotJoinSegments() {
        var hike = session()
        hike.record(fix(0), receivedAt: time(0))
        XCTAssertTrue(hike.pause(at: time(30)))
        XCTAssertEqual(hike.record(fix(40, longitude: 0.001), receivedAt: time(40)), .notActive)
        XCTAssertTrue(hike.resume(at: time(90)))
        XCTAssertEqual(hike.record(fix(90, longitude: 0.01), receivedAt: time(90)), .recorded)
        XCTAssertEqual(hike.distanceMeters, 0)
        XCTAssertEqual(hike.points.map(\.segment), [0, 1])
        XCTAssertTrue(hike.finish(at: time(120)))
        XCTAssertEqual(hike.elapsedSeconds(at: time(500)), 120)
        XCTAssertEqual(hike.activeSeconds(at: time(500)), 60)
        XCTAssertEqual(hike.state, .completed)
    }

    func testRejectsInaccurateInvalidAndFutureFixes() {
        var hike = session()
        XCTAssertEqual(hike.record(fix(0, latitude: 91), receivedAt: time(0)), .invalidFix)
        XCTAssertEqual(hike.record(fix(0, longitude: .nan), receivedAt: time(0)), .invalidFix)
        XCTAssertEqual(hike.record(fix(0, accuracy: -1), receivedAt: time(0)), .inaccurateFix)
        XCTAssertEqual(hike.record(fix(0, accuracy: 31), receivedAt: time(0)), .inaccurateFix)
        XCTAssertEqual(hike.record(fix(2), receivedAt: time(1)), .futureFix)
        XCTAssertEqual(hike.record(fix(-1), receivedAt: time(0)), .outOfOrder)
        XCTAssertTrue(hike.points.isEmpty)
    }

    func testRejectsDuplicatesStationaryNoiseAndImpossibleSpeed() {
        var hike = session()
        hike.record(fix(0), receivedAt: time(0))
        XCTAssertEqual(hike.record(fix(0), receivedAt: time(1)), .outOfOrder)
        XCTAssertEqual(hike.record(fix(10, longitude: 0.00001), receivedAt: time(10)), .stationary)
        XCTAssertEqual(hike.record(fix(11, longitude: 1), receivedAt: time(11)), .implausibleSpeed)
        XCTAssertEqual(hike.points.count, 1)
        XCTAssertEqual(hike.distanceMeters, 0)
    }

    func testLongGapDoesNotInventDistance() {
        var hike = session()
        hike.record(fix(0), receivedAt: time(0))
        XCTAssertEqual(hike.record(fix(180, longitude: 0.1), receivedAt: time(180)), .recorded)
        XCTAssertEqual(hike.points.map(\.segment), [0, 1])
        XCTAssertEqual(hike.distanceMeters, 0)
        XCTAssertEqual(hike.record(fix(210, longitude: 0.1002), receivedAt: time(210)), .recorded)
        XCTAssertEqual(hike.distanceMeters, 22.239, accuracy: 0.1)
    }

    func testAscentUsesReliableAltitudeAndIgnoresDescent() {
        var hike = session()
        hike.record(fix(0, altitude: 20, vertical: 5), receivedAt: time(0))
        hike.record(fix(30, longitude: 0.0002, altitude: 25, vertical: 5), receivedAt: time(30))
        hike.record(fix(60, longitude: 0.0004, altitude: 40, vertical: 50), receivedAt: time(60))
        hike.record(fix(90, longitude: 0.0006, altitude: 30, vertical: 5), receivedAt: time(90))
        hike.record(fix(120, longitude: 0.0008, altitude: 26, vertical: 5), receivedAt: time(120))
        // 20→25 (+5); the 40 m reading is unreliable and skipped; 25→30 is a further reliable +5; 30→26 is descent.
        XCTAssertEqual(hike.ascentMeters, 10)
    }

    func testSteadyClimbAccumulatesSmallSteps() {
        // ~11 m horizontal and +1.5 m every 10 s (about a 13% grade): no single step reaches 3 m.
        var hike = session()
        for i in 0...60 {
            hike.record(fix(Double(i) * 10, longitude: Double(i) * 0.0001,
                            altitude: 100 + Double(i) * 1.5, vertical: 5), receivedAt: time(Double(i) * 10))
        }
        XCTAssertEqual(hike.ascentMeters, 90, accuracy: 0.001)
    }

    func testAscentIgnoresSmallOscillationsAndIsNotInferredAcrossPause() {
        var hike = session()
        // +2, -2, +2 never rises 3 m above the lowest reference.
        for (i, altitude) in [100.0, 102, 100, 102].enumerated() {
            hike.record(fix(Double(i) * 30, longitude: Double(i) * 0.0002, altitude: altitude, vertical: 5),
                        receivedAt: time(Double(i) * 30))
        }
        XCTAssertEqual(hike.ascentMeters, 0)
        hike.pause(at: time(100))
        hike.resume(at: time(400))
        // 50 m higher after the pause: the climb was not observed, so it is not credited.
        hike.record(fix(400, longitude: 0.001, altitude: 152, vertical: 5), receivedAt: time(400))
        hike.record(fix(430, longitude: 0.0012, altitude: 155, vertical: 5), receivedAt: time(430))
        XCTAssertEqual(hike.ascentMeters, 3)
    }

    func testBadFirstFixAfterResumeIsReplacedWithoutPhantomDistance() {
        var hike = session()
        hike.record(fix(0, accuracy: 10), receivedAt: time(0))
        hike.pause(at: time(5))
        hike.resume(at: time(60))
        // First fix after resume is ~550 m off but reports 10 m accuracy.
        XCTAssertEqual(hike.record(fix(60, longitude: 0.005, accuracy: 10), receivedAt: time(60)), .recorded)
        // The hiker walks ~11 m every 10 s from where they paused.
        XCTAssertEqual(hike.record(fix(70, longitude: 0.0001, accuracy: 10), receivedAt: time(70)), .implausibleSpeed)
        XCTAssertEqual(hike.record(fix(80, longitude: 0.0002, accuracy: 10), receivedAt: time(80)), .recorded)
        for step in 3...20 {
            XCTAssertEqual(hike.record(fix(60 + Double(step) * 10, longitude: Double(step) * 0.0001, accuracy: 10),
                                       receivedAt: time(60 + Double(step) * 10)), .recorded)
        }
        // Walked 0.0001°→0.0020° ≈ 211 m. Before the fix this recorded ~667 m.
        XCTAssertEqual(hike.distanceMeters, 19 * 11.1195, accuracy: 0.5)
        XCTAssertEqual(hike.points.map(\.segment).filter { $0 == 1 }.count, 1, "The outlier stays an isolated one-point segment")
        XCTAssertEqual(hike.points.map(\.sequence), Array(0..<hike.points.count), "Sequences stay append-only")
    }

    func testBadFirstFixOfHikeIsReplaced() {
        var hike = session()
        XCTAssertEqual(hike.record(fix(0, longitude: 0.01), receivedAt: time(0)), .recorded)  // ~1.1 km off
        XCTAssertEqual(hike.record(fix(10), receivedAt: time(10)), .implausibleSpeed)
        XCTAssertEqual(hike.record(fix(20, longitude: 0.0001), receivedAt: time(20)), .recorded)
        XCTAssertEqual(hike.distanceMeters, 11.1195, accuracy: 0.1)
    }

    func testEstablishedSegmentIsNotReanchoredByConsistentOutliers() {
        var hike = session()
        hike.record(fix(0), receivedAt: time(0))
        hike.record(fix(10, longitude: 0.0001), receivedAt: time(10))
        // Two far fixes that agree with each other do not replace a confirmed track.
        XCTAssertEqual(hike.record(fix(20, longitude: 0.01), receivedAt: time(20)), .implausibleSpeed)
        XCTAssertEqual(hike.record(fix(30, longitude: 0.0101), receivedAt: time(30)), .implausibleSpeed)
        XCTAssertEqual(hike.record(fix(40, longitude: 0.0002), receivedAt: time(40)), .recorded)
        XCTAssertEqual(hike.distanceMeters, 2 * 11.1195, accuracy: 0.1)
    }

    func testSingleOutlierAfterLoneStartIsStillRejected() {
        var hike = session()
        hike.record(fix(0), receivedAt: time(0))
        XCTAssertEqual(hike.record(fix(10, longitude: 0.01), receivedAt: time(10)), .implausibleSpeed)
        // The next fix agrees with the start, not the outlier, so the start is kept.
        XCTAssertEqual(hike.record(fix(20, longitude: 0.0001), receivedAt: time(20)), .recorded)
        XCTAssertEqual(hike.points.map(\.segment), [0, 0])
        XCTAssertEqual(hike.distanceMeters, 11.1195, accuracy: 0.1)
    }

    func testInvalidStateTransitionsAndFinishWhilePaused() {
        var hike = session()
        XCTAssertFalse(hike.resume(at: time(0)))
        XCTAssertFalse(hike.pause(at: time(-1)))
        XCTAssertTrue(hike.pause(at: time(15)))
        XCTAssertFalse(hike.pause(at: time(20)))
        XCTAssertTrue(hike.finish(at: time(40)))
        XCTAssertFalse(hike.resume(at: time(50)))
        XCTAssertFalse(hike.finish(at: time(50)))
        XCTAssertEqual(hike.record(fix(50), receivedAt: time(50)), .notActive)
        XCTAssertEqual(hike.activeSeconds(at: time(500)), 15)
        XCTAssertNil(hike.averagePaceSecondsPerKilometer(at: time(40)))
    }

    func testCodableRoundTripPreservesSessionAndSequence() throws {
        var hike = session()
        hike.record(fix(0), receivedAt: time(0))
        hike.pause(at: time(20))
        let data = try JSONEncoder().encode(hike)
        var restored = try JSONDecoder().decode(HikeSession.self, from: data)
        XCTAssertEqual(restored, hike)
        XCTAssertTrue(restored.resume(at: time(30)))
        XCTAssertEqual(restored.record(fix(31, longitude: 0.001), receivedAt: time(31)), .recorded)
        XCTAssertEqual(restored.points.map(\.sequence), [0, 1])
        XCTAssertEqual(restored.points.map(\.segment), [0, 1])
    }
}
