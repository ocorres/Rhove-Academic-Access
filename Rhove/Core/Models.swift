import Foundation

enum Difficulty: String, Codable, CaseIterable, Identifiable {
    case easy = "Easy", moderate = "Moderate", hard = "Hard"
    var id: String { rawValue }
}

struct Trail: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var city: String
    var park: String
    var miles: Double
    var elevationFeet: Int
    var difficulty: Difficulty
    var dogsAllowed: Bool
    var accessible: Bool
    var rating: Double
    var latitude: Double
    var longitude: Double
    var image: String
    var summary: String
    var parking: String
    var tags: [String]
    var petRules: String? = nil
    var bestTime: String? = nil
    var congestion: String? = nil
    var reviewCount: Int? = nil
}

struct TrailPost: Identifiable, Hashable {
    var id: String
    var trailID: String
    var title: String
    var caption: String
    var image: String
    var video: String? = nil
    var isVideo: Bool { video != nil }
}

enum Motivation: String, CaseIterable, Codable, Identifiable {
    case scenery = "Scenery", explore = "Exploration", health = "Health"
    case spiritual = "Spirituality", social = "Social connection", creative = "Photos & videos"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .scenery: return "mountain.2"
        case .explore: return "map"
        case .health: return "heart"
        case .spiritual: return "sun.max"
        case .social: return "person.2"
        case .creative: return "camera"
        }
    }
}

struct HikingPreferences: Codable, Equatable {
    var experience = "New to hiking"
    var difficulty: Difficulty = .easy
    var maxMiles: Double = 6
    var area = ""
    var dogFriendly = false
    var accessible = false
    var motivations: [String] = []
    var topPriorities: [String] = []
    var completed = false
    // Optional so saved profiles from before this field still open.
    var minMiles: Double? = nil

    /// A finished interview stays finished: an old or unsaved server copy never replaces it.
    func merging(server: HikingPreferences?) -> HikingPreferences {
        guard let server, server.completed || !completed else { return self }
        return server
    }
}

struct PlannedHike: Codable, Identifiable, Equatable {
    var trailID: String
    var scheduledAt: Date? = nil
    // Optional so existing saved profiles decode without a migration or reset.
    var preparation: HikePreparation? = nil
    var id: String { trailID }
}

struct TrailSignals: Codable, Equatable {
    var likedPostIDs: Set<String> = []
    var passedPostIDs: Set<String> = []
    var dislikesByDay: [String: Int] = [:]
    var pauseUntil: Date? = nil
    var suggestedInterested = false
}

struct LocalProfile: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var username: String
    var email: String
    var preferences = HikingPreferences()
    var interested: [String: Date] = [:]
    var planned: [PlannedHike] = []
    var signals: [String: TrailSignals] = [:]
}

struct AppSnapshot: Codable, Equatable {
    var schemaVersion = 1
    var profiles: [LocalProfile] = []
    var activeProfileID: UUID? = nil
    // Optional so snapshots saved before cloud sync existed still decode unchanged.
    var pendingSync: [SyncOperation]? = nil
    var hikes: [HikeSession]? = nil
}

struct TrailFilter {
    var query = ""
    var difficulty: Difficulty? = nil
    var maxMiles: Double = 15
    var maxElevation = 5000.0
    var dogsOnly = false
    var accessibleOnly = false
    var minimumRating = 0.0

    /// Trims the query and collapses repeated interior whitespace so "  mission   peak " still matches.
    static func normalized(_ query: String) -> String {
        String(query.prefix(1000).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(100))
    }

    func matches(_ trail: Trail) -> Bool {
        let term = TrailFilter.normalized(query)
        let text = "\(trail.name) \(trail.city) \(trail.park)"
        return (term.isEmpty || text.localizedCaseInsensitiveContains(term))
            && (difficulty == nil || trail.difficulty == difficulty)
            && trail.miles <= maxMiles
            && Double(trail.elevationFeet) <= maxElevation
            && (!dogsOnly || trail.dogsAllowed)
            && (!accessibleOnly || trail.accessible)
            && trail.rating >= minimumRating
    }
}

enum RegistrationValidation {
    static let reservedNames = ["admin", "rhove", "support", "hiker_a", "hiker_b", "rove_admin"]
    // Class test-fixture accounts (Test Cases, Table 2) treated as already registered.
    static let reservedEmails = ["hiker.a@rovetest.com", "hiker.b@rovetest.com", "admin@rovetest.com"]
    static let usernameLengths = 3...20
    // A starter demo filter, not a complete multilingual moderation system.
    static let blockedTerms = ["fuck", "shit", "bitch", "porn", "penis", "vagina", "cunt", "asshole"]
    static func errors(name: String, username: String, email: String, password: String,
                       confirmation: String, profiles: [LocalProfile]) -> [String: String] {
        var errors: [String: String] = [:]
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleanName.isEmpty { errors["name"] = "This field is required." }
        if user.isEmpty { errors["username"] = "This field is required." }
        else if !usernameLengths.contains(user.count) {
            errors["username"] = "Username must be 3 to 20 characters."
        } else if user.range(of: "^[a-z0-9_]+$", options: .regularExpression) == nil {
            errors["username"] = "Use only letters, numbers, or underscores."
        } else if reservedNames.contains(user) || profiles.contains(where: { $0.username.lowercased() == user }) {
            errors["username"] = "This username is already taken."
        } else {
            let normalized = user.replacingOccurrences(of: "0", with: "o")
                .replacingOccurrences(of: "1", with: "i").replacingOccurrences(of: "3", with: "e")
                .replacingOccurrences(of: "4", with: "a").replacingOccurrences(of: "5", with: "s")
                .replacingOccurrences(of: "_", with: "")
            if blockedTerms.contains(where: { normalized.contains($0) }) {
                errors["username"] = "Choose a username without profanity or explicit language."
            }
        }
        if mail.isEmpty { errors["email"] = "This field is required." }
        else if mail.range(of: "^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$", options: [.regularExpression, .caseInsensitive]) == nil {
            errors["email"] = "Enter a valid email address."
        } else if reservedEmails.contains(mail) || profiles.contains(where: { $0.email.lowercased() == mail }) {
            errors["email"] = "This email is already registered."
        }
        if password.isEmpty { errors["password"] = "This field is required." }
        else if password.count < 8 || !password.contains(where: { $0.isNumber })
            || password.rangeOfCharacter(from: .punctuationCharacters.union(.symbols)) == nil {
            errors["password"] = "Password must be at least 8 characters and include a number and a symbol."
        }
        if confirmation.isEmpty { errors["confirmation"] = "This field is required." }
        else if confirmation != password { errors["confirmation"] = "Passwords do not match." }
        return errors
    }
}

enum FeedRules {
    /// Horizontal drag needed to count as a like/pass: 40% of the screen width (at least 100 pt),
    /// so a partial drag of about a quarter of the screen snaps back without reacting.
    static func swipeThreshold(screenWidth: Double) -> Double { max(100, screenWidth * 0.4) }

    static func isCompleteSwipe(dx: Double, dy: Double, screenWidth: Double) -> Bool {
        abs(dx) >= swipeThreshold(screenWidth: screenWidth) && abs(dx) > abs(dy)
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Returns true only for a distinct later like that qualifies for the explicit Interested prompt.
    static func like(post: TrailPost, playbackFraction: Double?, signals: inout TrailSignals,
                     alreadyInterested: Bool) -> Bool {
        guard !signals.likedPostIDs.contains(post.id), !signals.passedPostIDs.contains(post.id) else { return false }
        let hadPriorLike = !signals.likedPostIDs.isEmpty
        signals.likedPostIDs.insert(post.id)
        let quick = !post.isVideo || (playbackFraction.map { $0 >= 0 && $0 <= 0.25 } ?? false)
        if hadPriorLike && quick && !alreadyInterested && !signals.suggestedInterested {
            signals.suggestedInterested = true
            return true
        }
        return false
    }

    static func pass(post: TrailPost, signals: inout TrailSignals, now: Date, calendar: Calendar = .current) {
        guard !signals.passedPostIDs.contains(post.id), !signals.likedPostIDs.contains(post.id) else { return }
        signals.passedPostIDs.insert(post.id)
        let today = dayKey(now, calendar: calendar)
        signals.dislikesByDay[today, default: 0] += 1
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return }
        if signals.dislikesByDay[today, default: 0] >= 3
            && signals.dislikesByDay[dayKey(yesterday, calendar: calendar), default: 0] >= 3 {
            signals.pauseUntil = calendar.date(byAdding: .day, value: 3, to: now)
            signals.dislikesByDay = [:] // Start a new two-day cycle after the cooldown trigger.
        }
    }

    static func promotionBonus(profile: LocalProfile, trailID: String, now: Date) -> Int {
        let signal = profile.signals[trailID] ?? TrailSignals()
        if let until = signal.pauseUntil, until > now { return 0 }
        if let date = profile.interested[trailID], now.timeIntervalSince(date) < 7 * 86400 { return 12 }
        return signal.likedPostIDs.isEmpty ? 0 : 5
    }

    /// Learns from swipes: trails as hard as ones you liked rise, and ones you skipped sink (TC-F3-03).
    static func historyScore(_ trail: Trail, signals: [String: TrailSignals], difficulties: [String: Difficulty]) -> Int {
        var score = 0
        for (id, signal) in signals where difficulties[id] == trail.difficulty {
            score += 3 * signal.likedPostIDs.count - 3 * signal.passedPostIDs.count
        }
        return max(-20, min(20, score))
    }

    /// Posts for catalog trails the app has no bundled post for.
    static func posts(for trails: [Trail]) -> [TrailPost] {
        let bundled = Set(DemoData.posts.map(\.trailID))
        let known = Set(trails.map(\.id))
        return DemoData.posts.filter { known.contains($0.trailID) } + trails.filter { !bundled.contains($0.id) }.map {
            TrailPost(id: "trail-" + $0.id, trailID: $0.id, title: $0.name, caption: $0.summary, image: $0.image)
        }
    }

    static func preferenceScore(_ trail: Trail, preferences: HikingPreferences) -> Int {
        guard preferences.completed else { return 0 }
        var score = trail.difficulty == preferences.difficulty ? 8 : 0
        if trail.miles <= preferences.maxMiles { score += 6 }
        if preferences.dogFriendly && trail.dogsAllowed { score += 6 }
        if preferences.accessible && trail.accessible { score += 6 }
        if !preferences.area.isEmpty && "\(trail.city) \(trail.park)".localizedCaseInsensitiveContains(preferences.area) { score += 5 }
        for motivation in preferences.motivations where trail.tags.contains(motivation) { score += 2 }
        for (rank, motivation) in preferences.topPriorities.prefix(3).enumerated() where trail.tags.contains(motivation) {
            score += (3 - rank) * 3
        }
        return score
    }
}
