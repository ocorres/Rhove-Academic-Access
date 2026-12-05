import Foundation

// Rows exchanged with the Data API. Property names map to snake_case columns via SupabaseJSON.

struct ProfileRow: Codable, Equatable {
    var id: UUID
    var name: String
    var username: String
}

/// user_preferences columns the app edits (FR003). Distances are meters in the database, miles in the app.
struct PreferencesRow: Codable, Equatable {
    var experience: String
    var difficulty: String
    var minDistanceM: Double? = nil
    var maxDistanceM: Double
    var area: String
    var dogFriendly: Bool
    var accessible: Bool
    var motivations: [String]
    var topPriorities: [String]
    var completed: Bool

    static let metersPerMile = 1609.344

    init(_ p: HikingPreferences) {
        experience = p.experience
        difficulty = p.difficulty.rawValue.lowercased()
        // The database requires the minimum to be positive and no more than the maximum.
        minDistanceM = p.minMiles.flatMap { $0 > 0 ? min($0, p.maxMiles) * Self.metersPerMile : nil }
        maxDistanceM = p.maxMiles * Self.metersPerMile
        area = p.area
        dogFriendly = p.dogFriendly
        accessible = p.accessible
        motivations = p.motivations
        // The database requires top priorities to be a subset of motivations.
        topPriorities = p.topPriorities.filter { p.motivations.contains($0) }
        completed = p.completed
    }

    private enum CodingKeys: String, CodingKey {
        case experience, difficulty, minDistanceM, maxDistanceM, area, dogFriendly, accessible, motivations, topPriorities, completed
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(experience, forKey: .experience)
        try c.encode(difficulty, forKey: .difficulty)
        try c.encode(minDistanceM, forKey: .minDistanceM)  // An explicit null clears an old minimum.
        try c.encode(maxDistanceM, forKey: .maxDistanceM)
        try c.encode(area, forKey: .area)
        try c.encode(dogFriendly, forKey: .dogFriendly)
        try c.encode(accessible, forKey: .accessible)
        try c.encode(motivations, forKey: .motivations)
        try c.encode(topPriorities, forKey: .topPriorities)
        try c.encode(completed, forKey: .completed)
    }

    var preferences: HikingPreferences {
        var p = HikingPreferences()
        p.experience = experience
        p.difficulty = Difficulty(rawValue: difficulty.capitalized) ?? .easy
        p.maxMiles = ((maxDistanceM / Self.metersPerMile) * 2).rounded() / 2
        p.minMiles = minDistanceM.map { (($0 / Self.metersPerMile) * 2).rounded() / 2 }
        p.area = area
        p.dogFriendly = dogFriendly
        p.accessible = accessible
        p.motivations = motivations
        p.topPriorities = topPriorities
        p.completed = completed
        return p
    }
}

/// A published trail from the catalog, mapped to the app's Trail model.
struct TrailRecord: Decodable {
    struct Park: Decodable { var name: String }
    var id: String
    var name: String
    var city: String
    var difficulty: String?
    var distanceM: Double?
    var ascentM: Double?
    var dogsAllowed: Bool?
    var accessible: Bool?
    var rating: Double?
    var averageRating: Double?
    var reviewCount: Int?
    var petRules: String?
    var bestTimeToVisit: String?
    var congestionLevel: String?
    var latitude: Double?
    var longitude: Double?
    var summary: String
    var parking: String?
    var tags: [String]
    var park: Park?

    func trail() -> Trail {
        let bundled = DemoData.trail(id)
        let difficultyValue = difficulty.flatMap { Difficulty(rawValue: $0.capitalized) } ?? .moderate
        let fallbackImage: String = {
            switch difficultyValue { case .easy: return "forest"; case .moderate: return "woods"; case .hard: return "summit" }
        }()
        return Trail(id: id, name: name, city: city, park: park?.name ?? bundled?.park ?? city,
                     miles: ((distanceM ?? 0) / PreferencesRow.metersPerMile * 10).rounded() / 10,
                     elevationFeet: Int(((ascentM ?? 0) * 3.28084).rounded()),
                     difficulty: difficultyValue, dogsAllowed: dogsAllowed ?? false, accessible: accessible ?? false,
                     rating: averageRating ?? rating ?? 0,
                     latitude: latitude ?? bundled?.latitude ?? 0, longitude: longitude ?? bundled?.longitude ?? 0,
                     image: bundled?.image ?? fallbackImage, summary: summary, parking: parking ?? "Parking details unavailable",
                     tags: tags, petRules: petRules, bestTime: bestTimeToVisit, congestion: congestionLevel,
                     reviewCount: reviewCount)
    }
}

struct InterestedRow: Codable, Equatable {
    var trailId: String
    var addedAt: Date
}

struct PlanRow: Codable, Equatable {
    var trailId: String
    var scheduledAt: Date?
    var position: Int
    var preparation: HikePreparation?
    var plannedHike: PlannedHike { PlannedHike(trailID: trailId, scheduledAt: scheduledAt, preparation: preparation) }
}

struct InterestedInsert: Encodable { var userId: UUID; var trailId: String; var addedAt: Date }
/// PostgREST requires every row in a bulk insert to have the same keys, so empty values are sent as
/// explicit nulls instead of being left out (Swift's default for optionals).
struct PlanInsert: Encodable {
    var userId: UUID; var trailId: String; var scheduledAt: Date?; var position: Int; var preparation: HikePreparation?
    private enum CodingKeys: String, CodingKey { case userId, trailId, scheduledAt, position, preparation }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userId, forKey: .userId)
        try c.encode(trailId, forKey: .trailId)
        try c.encode(scheduledAt, forKey: .scheduledAt)
        try c.encode(position, forKey: .position)
        try c.encode(preparation, forKey: .preparation)
    }
}
struct SwipeInsert: Encodable { var userId: UUID; var trailId: String; var direction: String }
struct InteractionInsert: Encodable {
    var id: UUID; var userId: UUID; var trailId: String; var postId: String?; var action: String
    var playbackFraction: Double?; var occurredAt: Date
    private enum CodingKeys: String, CodingKey { case id, userId, trailId, postId, action, playbackFraction, occurredAt }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(userId, forKey: .userId)
        try c.encode(trailId, forKey: .trailId)
        try c.encode(postId, forKey: .postId)
        try c.encode(action, forKey: .action)
        try c.encode(playbackFraction, forKey: .playbackFraction)
        try c.encode(occurredAt, forKey: .occurredAt)
    }
}

/// A change made on the phone that still needs to reach Supabase. Stored with the local snapshot so it
/// survives restarts and offline periods (TC-F3-06), then sent in order.
enum SyncOperation: Codable, Equatable {
    case savePreferences(userID: UUID, preferences: HikingPreferences)
    case addInterested(userID: UUID, trailID: String, addedAt: Date)
    case removeInterested(userID: UUID, trailID: String)
    case replacePlans(userID: UUID, plans: [PlannedHike])
    case swipe(userID: UUID, trailID: String, like: Bool)
    case undoSwipe(userID: UUID, trailID: String)
    case saveHike(HikeSession)
    case interaction(id: UUID, userID: UUID, trailID: String, postID: String?, action: String,
                     playbackFraction: Double?, occurredAt: Date)

    var userID: UUID {
        switch self {
        case .savePreferences(let id, _), .addInterested(let id, _, _), .removeInterested(let id, _),
             .replacePlans(let id, _), .swipe(let id, _, _), .undoSwipe(let id, _):
            return id
        case .saveHike(let hike):
            return hike.ownerID
        case .interaction(_, let id, _, _, _, _, _):
            return id
        }
    }

    /// Operations that replace whole values; only the newest one per user needs sending.
    var replacesEarlier: String? {
        switch self {
        case .savePreferences: return "preferences"
        case .replacePlans: return "plans"
        default: return nil
        }
    }
}

enum SyncPlanner {
    /// What changed in the signed-in hiker's profile that Supabase needs to know.
    static func operations(from old: LocalProfile?, to new: LocalProfile?) -> [SyncOperation] {
        guard let old, let new, old.id == new.id else { return [] }
        var ops: [SyncOperation] = []
        if old.preferences != new.preferences { ops.append(.savePreferences(userID: new.id, preferences: new.preferences)) }
        for (trail, date) in new.interested.sorted(by: { $0.key < $1.key }) where old.interested[trail] == nil {
            ops.append(.addInterested(userID: new.id, trailID: trail, addedAt: date))
        }
        for trail in old.interested.keys.sorted() where new.interested[trail] == nil {
            ops.append(.removeInterested(userID: new.id, trailID: trail))
        }
        if old.planned != new.planned { ops.append(.replacePlans(userID: new.id, plans: new.planned)) }
        return ops
    }

    /// Appends operations, dropping older whole-value updates they supersede.
    static func enqueue(_ ops: [SyncOperation], into queue: [SyncOperation]) -> [SyncOperation] {
        var result = queue
        for op in ops {
            if let kind = op.replacesEarlier {
                result.removeAll { $0.replacesEarlier == kind && $0.userID == op.userID }
            }
            result.append(op)
        }
        return result
    }
}
