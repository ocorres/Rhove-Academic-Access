import Foundation

/// Portable GPS domain models. No CoreLocation or network dependency.
struct GPSFix: Codable, Equatable {
    let latitude: Double
    let longitude: Double
    let observedAt: Date
    let horizontalAccuracyMeters: Double
    let altitudeMeters: Double?
    let verticalAccuracyMeters: Double?

    init(latitude: Double, longitude: Double, observedAt: Date,
         horizontalAccuracyMeters: Double, altitudeMeters: Double? = nil,
         verticalAccuracyMeters: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.observedAt = observedAt
        self.horizontalAccuracyMeters = horizontalAccuracyMeters
        self.altitudeMeters = altitudeMeters.flatMap { $0.isFinite ? $0 : nil }
        self.verticalAccuracyMeters = verticalAccuracyMeters.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    var hasValidCoordinates: Bool {
        latitude.isFinite && longitude.isFinite &&
        (-90...90).contains(latitude) && (-180...180).contains(longitude) &&
        observedAt.timeIntervalSinceReferenceDate.isFinite
    }

    var reliableAltitude: Double? {
        guard let altitude = altitudeMeters, altitude.isFinite,
              let accuracy = verticalAccuracyMeters, accuracy.isFinite,
              (0...15).contains(accuracy) else { return nil }
        return altitude
    }

    /// Haversine distance; sufficient for classroom hiking metrics.
    func distance(to other: GPSFix) -> Double {
        let radians = Double.pi / 180
        let lat1 = latitude * radians
        let lat2 = other.latitude * radians
        let deltaLat = lat2 - lat1
        let deltaLon = (other.longitude - longitude) * radians
        let h = pow(sin(deltaLat / 2), 2) + cos(lat1) * cos(lat2) * pow(sin(deltaLon / 2), 2)
        return 6_371_000 * 2 * asin(sqrt(min(1, max(0, h))))
    }
}

enum HikeSessionState: String, Codable {
    case active, paused, completed
}

enum GPSRecordingResult: Equatable {
    case recorded, notActive, invalidFix, inaccurateFix, outOfOrder, futureFix, stationary, implausibleSpeed
}

struct RecordedGPSPoint: Codable, Equatable, Identifiable {
    let sequence: Int
    let segment: Int
    let fix: GPSFix
    var id: Int { sequence }
}

struct HikeSession: Codable, Equatable, Identifiable {
    let id: UUID
    let ownerID: UUID
    let trailID: String
    let startedAt: Date
    private(set) var endedAt: Date?
    private(set) var state: HikeSessionState = .active
    private(set) var points: [RecordedGPSPoint] = []
    private(set) var distanceMeters: Double = 0
    private(set) var ascentMeters: Double = 0
    private(set) var segment = 0
    private(set) var lastTransitionAt: Date
    private var completedActiveSeconds: TimeInterval = 0
    // Optional so sessions encoded before these fields existed still decode.
    /// Lowest reliable altitude since ascent was last credited in the current segment.
    private var ascentReferenceMeters: Double? = nil
    /// A fix rejected as too fast from an unconfirmed segment start, kept to see whether the next fix agrees with it.
    private var rejectedCandidate: GPSFix? = nil

    // Initial conservative filters; calibrate with field tests.
    static let maximumHorizontalAccuracyMeters = 30.0
    static let minimumMovementMeters = 5.0
    static let maximumGapSeconds: TimeInterval = 120
    static let maximumSpeedMetersPerSecond = 12.0
    static let minimumAscentStepMeters = 3.0

    init(id: UUID = UUID(), ownerID: UUID, trailID: String, startedAt: Date) {
        self.id = id
        self.ownerID = ownerID
        self.trailID = trailID
        self.startedAt = startedAt
        self.lastTransitionAt = startedAt
    }

    func elapsedSeconds(at now: Date) -> TimeInterval {
        max(0, (endedAt ?? now).timeIntervalSince(startedAt))
    }

    /// Time spent recording (excluding explicit pauses), not detected moving time.
    func activeSeconds(at now: Date) -> TimeInterval {
        completedActiveSeconds + (state == .active ? max(0, now.timeIntervalSince(lastTransitionAt)) : 0)
    }

    /// Seconds per kilometer, including stops while active. Nil until movement exists.
    func averagePaceSecondsPerKilometer(at now: Date) -> Double? {
        guard distanceMeters > 0 else { return nil }
        return activeSeconds(at: now) / (distanceMeters / 1000)
    }

    private func validTransition(at date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite &&
        date >= lastTransitionAt && date >= (points.last?.fix.observedAt ?? startedAt)
    }

    @discardableResult
    mutating func pause(at date: Date) -> Bool {
        guard state == .active, validTransition(at: date) else { return false }
        completedActiveSeconds += date.timeIntervalSince(lastTransitionAt)
        lastTransitionAt = date
        state = .paused
        rejectedCandidate = nil
        return true
    }

    @discardableResult
    mutating func resume(at date: Date) -> Bool {
        guard state == .paused, validTransition(at: date) else { return false }
        segment += 1
        lastTransitionAt = date
        state = .active
        rejectedCandidate = nil
        return true
    }

    @discardableResult
    mutating func finish(at date: Date) -> Bool {
        guard state != .completed, validTransition(at: date) else { return false }
        if state == .active {
            completedActiveSeconds += date.timeIntervalSince(lastTransitionAt)
        }
        endedAt = date
        lastTransitionAt = date
        state = .completed
        rejectedCandidate = nil
        return true
    }

    /// Accepts ordered GPS fixes captured in the active segment, including delayed batches.
    /// Does not join a route across pauses or long gaps in recording.
    @discardableResult
    mutating func record(_ fix: GPSFix, receivedAt: Date) -> GPSRecordingResult {
        guard state == .active else { return .notActive }
        guard fix.hasValidCoordinates, receivedAt.timeIntervalSinceReferenceDate.isFinite else {
            return .invalidFix
        }
        guard fix.horizontalAccuracyMeters.isFinite,
              (0...Self.maximumHorizontalAccuracyMeters).contains(fix.horizontalAccuracyMeters) else {
            return .inaccurateFix
        }
        guard fix.observedAt <= receivedAt else { return .futureFix }
        guard fix.observedAt >= lastTransitionAt else { return .outOfOrder }
        guard let last = points.last else { return append(fix, startsSegment: true) }
        let dt = fix.observedAt.timeIntervalSince(last.fix.observedAt)
        guard dt > 0 else { return .outOfOrder }
        // First fix after resume: start the new segment without joining it to the old one.
        guard last.segment == segment else { return append(fix, startsSegment: true) }
        if dt > Self.maximumGapSeconds {
            // Never count an unobserved jump as walked distance.
            segment += 1
            return append(fix, startsSegment: true)
        }
        let distance = last.fix.distance(to: fix)
        guard distance / dt <= Self.maximumSpeedMetersPerSecond else {
            return rejectOrReanchor(fix, after: last, receivedAt: receivedAt)
        }
        rejectedCandidate = nil
        // Accuracy-aware deadband limits stationary GPS jitter.
        let threshold = max(Self.minimumMovementMeters,
                            max(last.fix.horizontalAccuracyMeters, fix.horizontalAccuracyMeters) / 2)
        guard distance >= threshold else { return .stationary }
        distanceMeters += distance
        return append(fix, startsSegment: false)
    }

    /// The first fix of a segment (start, resume, or after a long gap) is accepted without a speed check,
    /// so it may be an outlier. If two consecutive fixes agree with each other but are both too far from
    /// that lone start, the start is treated as the outlier: a new segment begins at the first of the two.
    /// No distance is credited for the jump. An established segment (two or more points) is never re-anchored.
    private mutating func rejectOrReanchor(_ fix: GPSFix, after last: RecordedGPSPoint,
                                           receivedAt: Date) -> GPSRecordingResult {
        let lastIsLoneSegmentStart = points.count < 2 || points[points.count - 2].segment != last.segment
        guard lastIsLoneSegmentStart else { return .implausibleSpeed }
        if let candidate = rejectedCandidate {
            let dt = fix.observedAt.timeIntervalSince(candidate.observedAt)
            if dt > 0, dt <= Self.maximumGapSeconds,
               candidate.distance(to: fix) / dt <= Self.maximumSpeedMetersPerSecond {
                rejectedCandidate = nil
                segment += 1
                _ = append(candidate, startsSegment: true)
                return record(fix, receivedAt: receivedAt)
            }
        }
        rejectedCandidate = fix
        return .implausibleSpeed
    }

    private mutating func append(_ fix: GPSFix, startsSegment: Bool) -> GPSRecordingResult {
        if startsSegment {
            // Like distance, ascent is never inferred across a pause or an unobserved gap.
            ascentReferenceMeters = nil
            rejectedCandidate = nil
        }
        updateAscent(with: fix)
        points.append(RecordedGPSPoint(sequence: points.count, segment: segment, fix: fix))
        return .recorded
    }

    /// Accumulates climb against a reference altitude rather than per step, so a steady climb of about 1 m
    /// per fix still counts once it totals 3 m. The reference follows descents down, so descent is ignored
    /// and only a renewed 3 m rise is credited. Fixes without a reliable altitude are skipped.
    private mutating func updateAscent(with fix: GPSFix) {
        guard let altitude = fix.reliableAltitude else { return }
        guard let reference = ascentReferenceMeters else { ascentReferenceMeters = altitude; return }
        if altitude - reference >= Self.minimumAscentStepMeters {
            ascentMeters += altitude - reference
            ascentReferenceMeters = altitude
        } else if altitude < reference {
            ascentReferenceMeters = altitude
        }
    }
}
