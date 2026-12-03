import Foundation

struct HikePreparation: Codable, Equatable {
    var extraMinutes = 0
    // User-entered earliest park/trail/gate closing time for this specific hike date.
    // Nil means unknown, never open all night. Authoritative hours are not connected yet.
    var closingTime: Date? = nil
}

struct DaylightWindow: Equatable {
    var sunrise: Date
    var sunset: Date
}

enum SolarEstimate {
    /// Approximate astronomical horizon; does not model terrain, tree cover or weather.
    /// NOAA fractional-year equations: https://gml.noaa.gov/grad/solcalc/solareqns.PDF
    /// This bounded demo supports mid-latitudes only; unsupported inputs return unknown.
    static func daylight(on date: Date, latitude: Double, longitude: Double,
                         timeZone: TimeZone) -> DaylightWindow? {
        guard date.timeIntervalSince1970.isFinite, latitude.isFinite, longitude.isFinite,
              abs(latitude) <= 66, abs(longitude) <= 180 else { return nil }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        let parts = local.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, (1901...2099).contains(year),
              let day = local.ordinality(of: .day, in: .year, for: date),
              let days = local.range(of: .day, in: .year, for: date)?.count else { return nil }
        // Anchor the local calendar date in UTC. Adding solar UTC minutes naturally
        // handles sunsets that fall on the following UTC date and daylight-saving changes.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let anchor = utc.date(from: parts) else { return nil }
        let gamma = 2 * Double.pi / Double(days) * Double(day - 1)
        let equation = 229.18 * (0.000075 + 0.001868 * cos(gamma) - 0.032077 * sin(gamma)
            - 0.014615 * cos(2 * gamma) - 0.040849 * sin(2 * gamma))
        let declination = 0.006918 - 0.399912 * cos(gamma) + 0.070257 * sin(gamma)
            - 0.006758 * cos(2 * gamma) + 0.000907 * sin(2 * gamma)
            - 0.002697 * cos(3 * gamma) + 0.00148 * sin(3 * gamma)
        let radians = latitude * Double.pi / 180
        let cosHour = cos(90.833 * Double.pi / 180) / (cos(radians) * cos(declination))
            - tan(radians) * tan(declination)
        guard cosHour.isFinite, (-1...1).contains(cosHour) else { return nil }
        let hourAngle = acos(cosHour) * 180 / Double.pi
        let noon = 720 - 4 * longitude - equation
        func localEvent(_ minutes: Double) -> Date? {
            let event = anchor.addingTimeInterval(minutes * 60)
            // Also handles time zones on the opposite side of the international date line.
            return [-1, 0, 1].map { event.addingTimeInterval(Double($0) * 86400) }
                .first { local.isDate($0, inSameDayAs: date) }
        }
        guard let sunrise = localEvent(noon - 4 * hourAngle),
              let sunset = localEvent(noon + 4 * hourAngle), sunrise < sunset else { return nil }
        return DaylightWindow(sunrise: sunrise, sunset: sunset)
    }
}

enum HikeDuration {
    static let reserveMinutes = 30
    /// Prototype planning allowance, not a validated travel-time prediction.
    /// Mileage must cover the WHOLE outing including the return; elevation is ascent.
    static func minutes(for trail: Trail, extraMinutes: Int = 0) -> Int? {
        guard trail.miles.isFinite, trail.miles > 0, trail.miles <= 1000,
              (0...100_000).contains(trail.elevationFeet), (0...1440).contains(extraMinutes) else { return nil }
        let pace: Double
        switch trail.difficulty {
        case .easy: pace = 2
        case .moderate: pace = 1.75
        case .hard: pace = 1.5
        }
        let travel = trail.miles / pace * 60 + Double(trail.elevationFeet) / 1000 * 60
        return Int(ceil((travel + Double(reserveMinutes + extraMinutes)) / 15)) * 15
    }
}

enum TimingIssue: String, Identifiable {
    case durationUnknown, daylightUnknown, beforeSunrise, afterSunset, nearSunset
    case closingUnknown, closingDateMismatch, afterClosing, nearClosing
    var id: String { rawValue }
    var needsTimingReview: Bool {
        switch self {
        case .beforeSunrise, .afterSunset, .nearSunset, .afterClosing, .nearClosing: return true
        default: return false
        }
    }
    var message: String {
        switch self {
        case .durationUnknown: return "Outing duration is unavailable. A daylight finish cannot be assessed."
        case .daylightUnknown: return "Daylight times are unavailable. Check sunrise and sunset before choosing a start time."
        case .beforeSunrise: return "This start is before sunrise. Rhove does not recommend night hikes. Choose a daylight start."
        case .afterSunset: return "The estimated return is at or after sunset. Rhove does not recommend this timing. Start earlier or choose a shorter route."
        case .nearSunset: return "Cutting it close to sunset: the estimated return leaves at most 60 minutes of daylight. Start earlier and allow time to get back."
        case .closingUnknown: return "Closing time is unknown. Check park, trail and parking-gate hours; use the earliest limit."
        case .closingDateMismatch: return "The closing time is for a different date. Check the hours again for this hike."
        case .afterClosing: return "The estimated return is at or after closing. Change your plan to leave before the earliest park, trail or gate closure."
        case .nearClosing: return "Cutting it close to closing: the estimated return leaves at most 60 minutes. Allow more time to exit the park."
        }
    }
}

struct TimingAssessment {
    var estimatedFinish: Date?
    var earliestLimit: Date?
    var suggestedStartBy: Date?
    var issues: [TimingIssue]
    var needsTimingReview: Bool { issues.contains { $0.needsTimingReview } }
    var exceedsLimit: Bool { issues.contains(.afterSunset) || issues.contains(.afterClosing) || issues.contains(.beforeSunrise) }
}

enum HikeSafety {
    // Initial product default, not an official safety threshold or a guarantee.
    static let warningMinutes = 60
    static let trailTimeZone = TimeZone(identifier: "America/Los_Angeles")! // All four current fixtures are in California.
    static let noNightHikes = "Rhove does not recommend night hikes. Plan to return before sunset and all posted closing times."
    static let equipment = [
        "At least one working flashlight or headlamp per person; test it, fully charge it and pack spare batteries or power.",
        "A jacket or coat and extra layers for falling temperatures and wind.",
        "A raincoat or rain shell; check the forecast for rain, cold, heat and wind.",
        "Water, extra food, navigation with an offline backup, and first-aid supplies."
    ]

    static func assess(start: Date, durationMinutes: Int?, daylight: DaylightWindow?,
                       closing: Date?, timeZone: TimeZone) -> TimingAssessment {
        var issues: [TimingIssue] = []
        let finish = durationMinutes.flatMap { minutes -> Date? in
            guard minutes > 0, minutes <= 7 * 24 * 60 else { return nil }
            return start.addingTimeInterval(Double(minutes) * 60)
        }
        if finish == nil { issues.append(.durationUnknown) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let validSun = daylight.flatMap { window -> DaylightWindow? in
            guard window.sunrise < window.sunset, calendar.isDate(window.sunset, inSameDayAs: start),
                  calendar.isDate(window.sunrise, inSameDayAs: start) else { return nil }
            return window
        }
        if let sun = validSun {
            if start < sun.sunrise { issues.append(.beforeSunrise) }
            if start >= sun.sunset || (finish.map { $0 >= sun.sunset } ?? false) { issues.append(.afterSunset) }
            else if let finish, sun.sunset.timeIntervalSince(finish) <= Double(warningMinutes * 60) { issues.append(.nearSunset) }
        } else { issues.append(.daylightUnknown) }
        var validClosing: Date?
        if let closing {
            if calendar.isDate(closing, inSameDayAs: start) {
                validClosing = closing
                if start >= closing || (finish.map { $0 >= closing } ?? false) { issues.append(.afterClosing) }
                else if let finish, closing.timeIntervalSince(finish) <= Double(warningMinutes * 60) { issues.append(.nearClosing) }
            } else { issues.append(.closingDateMismatch) }
        } else { issues.append(.closingUnknown) }
        let limit = [validSun?.sunset, validClosing].compactMap { $0 }.min()
        let candidate = limit.flatMap { limit in durationMinutes.flatMap { minutes -> Date? in
            guard finish != nil else { return nil }
            return limit.addingTimeInterval(-Double(minutes + warningMinutes) * 60)
        } }
        // Never suggest a pre-dawn start as the fix for a long route.
        let startBy = candidate.flatMap { candidate -> Date? in
            guard let sun = validSun, validClosing != nil, candidate >= sun.sunrise else { return nil }
            return candidate
        }
        return TimingAssessment(estimatedFinish: finish, earliestLimit: limit, suggestedStartBy: startBy, issues: issues)
    }
}

enum WeatherHazard: String, Hashable { case sneakerWaves, highSurf, rain, cold, wind, heat, thunderstorm, flood }

struct HikeWeatherNotice: Identifiable {
    var id: String
    var hazard: WeatherHazard
    var title: String
    var instruction: String
    var source: String
    var sourceURL: URL
    var areaIDs: Set<String>
    var startsAt: Date
    var endsAt: Date
    var cancelled = false
    var coastalOnly: Bool { hazard == .sneakerWaves || hazard == .highSurf }
}

struct HikeWeatherSnapshot {
    var checkedAt: Date
    var forecastStart: Date
    var forecastEnd: Date
    var conditions: Set<WeatherHazard>
    var notices: [HikeWeatherNotice]
}

struct HikeWeatherAssessment {
    var forecastAvailable: Bool
    var notices: [HikeWeatherNotice]
    var conditions: Set<WeatherHazard>
}

enum HikeWeatherRules {
    static let freshness: TimeInterval = 30 * 60 // Provisional; provider expiry also matters.
    /// A future provider must resolve route geometry/official zones before passing areaIDs.
    /// An overlapping notice is relevant even if it starts after departure.
    static func assess(_ snapshot: HikeWeatherSnapshot?, areaIDs: Set<String>, coastal: Bool?,
                       start: Date, finish: Date, now: Date) -> HikeWeatherAssessment {
        guard let snapshot else { return .init(forecastAvailable: false, notices: [], conditions: []) }
        let age = now.timeIntervalSince(snapshot.checkedAt)
        let current = age >= 0 && age <= freshness && snapshot.forecastStart <= start
            && snapshot.forecastEnd >= finish && finish >= start && !areaIDs.isEmpty
        let relevant = snapshot.notices.filter {
            !$0.cancelled && $0.startsAt < $0.endsAt && $0.endsAt > now
                && $0.startsAt <= finish && $0.endsAt > start
                && !$0.areaIDs.isDisjoint(with: areaIDs)
                && (!$0.coastalOnly || coastal != false)
        }
        // Retain still-relevant cached warnings even if weather needs refreshing.
        return .init(forecastAvailable: current, notices: relevant,
                     conditions: current ? snapshot.conditions : [])
    }
}
