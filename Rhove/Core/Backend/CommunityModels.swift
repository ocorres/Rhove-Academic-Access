import Foundation

// Rows for reviews, buddies, messages, events, submissions, reports and moderation.

struct Pet: Codable, Identifiable, Equatable { var id: UUID; var name: String; var type: String }

struct PublicProfile: Decodable, Identifiable, Equatable {
    var id: UUID
    var username: String
    var displayName: String
}

struct TrailReview: Decodable, Identifiable, Equatable {
    var id: UUID
    var trailId: String
    var userId: UUID
    var username: String
    var rating: Int
    var body: String
    var createdAt: Date
    var isEdited: Bool
}

struct BuddyPreferences: Codable, Equatable {
    var discoverable = true
    var preferredDifficulty: String? = "easy"
    var typicalDistanceM: Double? = 4 * 1609.344
    var pace: String? = "moderate"
    var petPreference = "no_preference"
    var availability: [String] = []
    var latitude: Double? = nil
    var longitude: Double? = nil
    var radiusM: Double = 16093.44

    static let availabilityChoices = ["weekday_morning", "weekday_afternoon", "weekday_evening",
                                      "weekend_morning", "weekend_afternoon", "weekend_evening"]

    private enum CodingKeys: String, CodingKey {
        case discoverable, preferredDifficulty, typicalDistanceM, pace, petPreference, availability, latitude, longitude, radiusM
    }
    /// Empty values are sent as nulls so clearing a choice really clears it.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(discoverable, forKey: .discoverable)
        try c.encode(preferredDifficulty, forKey: .preferredDifficulty)
        try c.encode(typicalDistanceM, forKey: .typicalDistanceM)
        try c.encode(pace, forKey: .pace)
        try c.encode(petPreference, forKey: .petPreference)
        try c.encode(availability, forKey: .availability)
        try c.encode(latitude, forKey: .latitude)
        try c.encode(longitude, forKey: .longitude)
        try c.encode(radiusM, forKey: .radiusM)
    }
}

struct BuddyMatch: Decodable, Identifiable, Equatable {
    var userId: UUID
    var username: String
    var displayName: String
    var matchScore: Int
    var sharedInterests: [String]
    var distanceBand: String?
    var pace: String?
    var preferredDifficulty: String?
    var relationship: String
    var id: UUID { userId }
}

struct BuddyRequest: Decodable, Identifiable, Equatable {
    var id: UUID
    var senderId: UUID
    var receiverId: UUID
    var status: String
}

/// How two hikers are connected, from the signed-in hiker's point of view (TC-F6-02, TC-F6-05).
enum BuddyRelationship: Equatable {
    case none, sent(UUID), received(UUID), buddies(UUID)

    static func between(me: UUID, other: UUID, requests: [BuddyRequest]) -> BuddyRelationship {
        let ours = requests.filter { Set([$0.senderId, $0.receiverId]) == Set([me, other]) }
        if let r = ours.first(where: { $0.status == "accepted" }) { return .buddies(r.id) }
        guard let r = ours.first(where: { $0.status == "pending" }) else { return .none }
        return r.senderId == me ? .sent(r.id) : .received(r.id)
    }
}

struct Conversation: Decodable, Identifiable, Equatable {
    var id: UUID
    var userLow: UUID
    var userHigh: UUID
    var lastMessageAt: Date?
    func other(than me: UUID) -> UUID { userLow == me ? userHigh : userLow }
}

struct ChatMessage: Decodable, Identifiable, Equatable {
    var id: UUID
    var conversationId: UUID
    var senderId: UUID
    var body: String
    var createdAt: Date
}

/// Written on this phone but not yet accepted by the server (TC-F7-06).
struct UnsentMessage: Identifiable, Equatable {
    var id = UUID()
    var conversationID: UUID
    var body: String
    var failed = false
    var problem: String? = nil
}

struct HikingEvent: Decodable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var trailId: String
    var trailName: String
    var city: String
    var startsAt: Date
    var difficulty: String?
    var maxParticipants: Int
    var attendingCount: Int
    var description: String
    var requirements: String
    var status: String
    var organizerId: UUID
    var organizerUsername: String?
    var isFull: Bool { attendingCount >= maxParticipants }
}

struct EventAttendee: Decodable, Equatable { var userId: UUID }
struct EventAnnouncement: Decodable, Identifiable, Equatable { var id: UUID; var body: String; var createdAt: Date }

struct EventDraft: Equatable {
    var name = ""
    var trailID = ""
    var startsAt = Date()
    var maxParticipants = "10"
    var description = ""
    var requirements = ""

    /// Field name to message (TC-F8-04/05/06).
    func errors(now: Date = Date(), dateUnchanged: Bool = false) -> [String: String] {
        var e: [String: String] = [:]
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { e["name"] = "Event name is required." }
        else if clean.count > 100 { e["name"] = "Max 100 characters." }
        if trailID.isEmpty { e["trail"] = "Choose a trail." }
        if !dateUnchanged && startsAt <= now { e["date"] = "Event date must be in the future." }
        if !(2...50).contains(Int(maxParticipants) ?? 0) { e["max"] = "Max attendees must be 2 to 50." }
        if description.count > 2000 { e["description"] = "Max 2,000 characters." }
        if requirements.count > 1000 { e["requirements"] = "Max 1,000 characters." }
        return e
    }
}

struct TrailSubmission: Decodable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var location: String
    var description: String
    var distanceM: Double
    var difficulty: String
    var dogsAllowed: Bool?
    var parking: String?
    var status: String
    var reviewNote: String?
    var createdAt: Date

    /// TC-F9-01, TC-F11-04, TC-F11-05.
    var statusText: String {
        switch status {
        case "pending": return "Pending"
        case "approved": return "Approved"
        case "rejected": return "Rejected" + (reviewNote.map { ": \($0)" } ?? "")
        case "changes_requested": return "Changes requested" + (reviewNote.map { ": \($0)" } ?? "")
        default: return "Withdrawn"
        }
    }
}

struct SubmissionDraft: Equatable {
    var name = ""
    var location = ""
    var miles = ""
    var difficulty: Difficulty = .easy
    var dogsAllowed = false
    var parking = ""
    var description = ""

    /// Accepts plain decimals only; rejects words, and "nan" or "inf", which Double would accept.
    var distanceMiles: Double? {
        guard let value = Double(miles.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              value.isFinite else { return nil }
        return value
    }

    /// TC-F9-02, TC-F9-04.
    var errors: [String: String] {
        func length(_ s: String) -> Int { s.trimmingCharacters(in: .whitespacesAndNewlines).count }
        var e: [String: String] = [:]
        if length(name) == 0 { e["name"] = "Trail name is required." }
        else if length(name) > 120 { e["name"] = "Max 120 characters." }
        if length(location) == 0 { e["location"] = "Location is required." }
        else if length(location) > 120 { e["location"] = "Max 120 characters." }
        if !(distanceMiles.map { (0.1...50).contains($0) } ?? false) { e["distance"] = "Distance must be between 0.1 and 50 miles." }
        if parking.count > 200 { e["parking"] = "Max 200 characters." }
        if description.count > 2000 { e["description"] = "Max 2,000 characters." }
        return e
    }

    /// The catalog trail this would duplicate (TC-F9-03).
    func existing(in trails: [Trail]) -> Trail? {
        func clean(_ s: String) -> String { TrailFilter.normalized(s).lowercased() }
        func city(_ s: String) -> String { clean(s.split(separator: ",").first.map(String.init) ?? "") }
        return trails.first { clean($0.name) == clean(name) && city($0.city) == city(location) }
    }
}

enum ReportReason: String, CaseIterable, Identifiable {
    case spam, harassment, falseInformation = "false_information", inappropriateContent = "inappropriate_content"
    case safetyConcern = "safety_concern", other
    var id: String { rawValue }
    var title: String { rawValue.replacingOccurrences(of: "_", with: " ").capitalizedFirst }
}

struct ReportTarget: Identifiable, Equatable {
    enum Kind: String { case user, review, message, event, trail }
    var kind: Kind
    var targetID: String
    var id: String { kind.rawValue + targetID }
    var duplicateMessage: String { "You already reported this \(kind.rawValue)." }
}

struct ContentReport: Decodable, Identifiable, Equatable {
    var id: UUID
    var targetType: String
    var targetKey: String
    var targetUserId: UUID?
    var reason: String
    var details: String
    var status: String
    var resolution: String?
    var createdAt: Date
}

struct AdminUser: Decodable, Identifiable, Equatable {
    var userId: UUID
    var username: String
    var displayName: String
    var email: String?
    var status: String
    var openReports: Int
    var id: UUID { userId }
}

struct AccountStatus: Decodable, Equatable {
    struct Warning: Decodable, Identifiable, Equatable { var id: UUID; var reason: String }
    var status: String
    var suspendedUntil: Date?
    var warnings: [Warning]

    /// Shown instead of signing in (TC-F11-06).
    var blockMessage: String? {
        switch status {
        case "banned": return "Your account has been banned."
        case "suspended":
            guard let suspendedUntil else { return "Your account is suspended." }
            return "Your account is suspended until \(suspendedUntil.formatted(date: .long, time: .omitted))."
        default: return nil
        }
    }
}

struct ServerHike: Decodable, Identifiable, Equatable {
    var id: UUID
    var trailId: String
    var startedAt: Date
    var activeSeconds: Double
    var distanceM: Double
    var ascentM: Double
}

struct ServerPoint: Decodable, Equatable { var segment: Int; var latitude: Double; var longitude: Double }

enum ReviewRules {
    static let maxLength = 500
    /// TC-F4-05, TC-F4-06.
    static func error(rating: Int, body: String) -> String? {
        if !(1...5).contains(rating) { return "Please select a rating." }
        return body.unicodeScalars.count > maxLength ? "Max 500 characters." : nil
    }
}

enum MessageRules {
    static let maxLength = 1000
    static func canSend(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.unicodeScalars.count <= maxLength
    }
}

/// FR035 / TC-F12-02.
enum IdleRules {
    static let limit: TimeInterval = 30 * 60
    static func expired(lastActivity: Date, now: Date, recordingHike: Bool) -> Bool {
        !recordingHike && now.timeIntervalSince(lastActivity) >= limit
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }

    /// The database counts Unicode characters, not the combined ones people see (an emoji can be several).
    func limited(to count: Int) -> String {
        guard unicodeScalars.count > count else { return self }
        var result = self
        while result.unicodeScalars.count > count { result.removeLast() }
        return result
    }
}
