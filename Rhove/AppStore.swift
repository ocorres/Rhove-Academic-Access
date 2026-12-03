import SwiftUI

/// Cloud mode uses the hosted Supabase project; local demo keeps the original on-device profiles
/// (UI tests launch with `-RhoveLocalDemo` so CI never creates hosted accounts).
enum BackendMode: Equatable { case cloud, localDemo }

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var snapshot = AppSnapshot()
    @Published var storageError: String?
    @Published private(set) var session: AuthSession?
    /// Published trails from Supabase; the bundled fixtures until the first successful load (and offline).
    @Published private(set) var catalog: [Trail] = DemoData.trails
    @Published private(set) var isSyncing = false
    /// Shown on the welcome screen after an expired session (TC-F12-02).
    @Published var authNotice: String?

    let mode: BackendMode
    private let fileURL: URL
    private var canWrite = true
    private let client: SupabaseClient?
    private let sessionStore: SessionStoring?
    private var flushing = false

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        let config = arguments.contains(BackendConfig.localDemoArgument) ? nil : BackendConfig.hosted
        mode = config == nil ? .localDemo : .cloud
        client = config.map { SupabaseClient(config: $0) }
        sessionStore = config == nil ? nil : KeychainSessionStore()
        // Separate files so local demo profiles never mix with real accounts.
        fileURL = URL.documentsDirectory.appendingPathComponent(config == nil ? "rhove-demo-v1.json" : "rhove-cloud-v1.json")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                snapshot = try JSONDecoder().decode(AppSnapshot.self, from: Data(contentsOf: fileURL))
                if snapshot.schemaVersion != 1 { throw CocoaError(.coderReadCorrupt) }
            } catch {
                canWrite = false
                storageError = "Your saved data couldn't be opened. It has not been overwritten. Please capture this error before resetting the demo: \(error.localizedDescription)"
            }
        }
        if mode == .cloud, let saved = sessionStore?.load() {
            session = saved
            activateProfile(for: saved, name: nil, username: nil)
            Task { await refreshFromServer() }
        }
    }

    var isCloud: Bool { mode == .cloud }
    var profile: LocalProfile? {
        if mode == .cloud && session == nil { return nil }
        return snapshot.profiles.first { $0.id == snapshot.activeProfileID }
    }
    var profiles: [LocalProfile] { snapshot.profiles }
    var trails: [Trail] { catalog }
    func trail(_ id: String) -> Trail? { catalog.first { $0.id == id } ?? DemoData.trail(id) }

    @discardableResult
    private func commit(_ next: AppSnapshot, sync: Bool = true) -> Bool {
        guard canWrite else { return false }
        var next = next
        if sync, mode == .cloud, let userID = session?.userID {
            let ops = SyncPlanner.operations(from: snapshot.profiles.first { $0.id == userID },
                                             to: next.profiles.first { $0.id == userID })
            if !ops.isEmpty { next.pendingSync = SyncPlanner.enqueue(ops, into: next.pendingSync ?? []) }
        }
        do {
            let data = try JSONEncoder().encode(next)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
            snapshot = next
        } catch {
            storageError = "Your change wasn't saved. Please try again. \(error.localizedDescription)"
            return false
        }
        if sync, mode == .cloud, !(next.pendingSync ?? []).isEmpty { Task { await flushPendingSync() } }
        return true
    }

    @discardableResult
    func editProfile(_ edit: (inout LocalProfile) -> Void) -> Bool {
        var next = snapshot
        guard let index = next.profiles.firstIndex(where: { $0.id == next.activeProfileID }) else { return false }
        edit(&next.profiles[index])
        return commit(next)
    }

    // MARK: Local demo profiles

    @discardableResult
    func register(name: String, username: String, email: String) -> Bool {
        let profile = LocalProfile(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        var next = snapshot
        next.profiles.append(profile)
        next.activeProfileID = profile.id
        return commit(next)
    }

    func useProfile(_ id: UUID?) {
        guard id == nil || snapshot.profiles.contains(where: { $0.id == id }) else { return }
        var next = snapshot
        next.activeProfileID = id
        commit(next)
    }

    // MARK: Supabase accounts (FR001/FR002)

    /// Returns a message to show, or nil on success.
    func signUp(name: String, username: String, email: String, password: String) async -> String? {
        guard let client else { return "Accounts are not available in the local demo." }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        do {
            let new = try await client.signUp(email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                                              password: password, username: cleanUser, displayName: cleanName)
            await start(new, name: cleanName, username: cleanUser)
            return nil
        } catch let error as BackendError {
            return error.userMessage
        } catch {
            return BackendError.offline.userMessage
        }
    }

    func signIn(email: String, password: String) async -> String? {
        guard let client else { return "Accounts are not available in the local demo." }
        do {
            let new = try await client.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                                              password: password)
            await start(new, name: nil, username: nil)
            return nil
        } catch let error as BackendError {
            return error.userMessage
        } catch {
            return BackendError.offline.userMessage
        }
    }

    /// TC-F1-09: ends the session on this phone. Unsent changes stay queued for this account's next sign-in.
    func signOut() {
        guard let current = session else { useProfile(nil); return }
        endSession(notice: nil)
        Task { await client?.signOut(current) }
    }

    private func start(_ new: AuthSession, name: String?, username: String?) async {
        session = new
        sessionStore?.save(new)
        authNotice = nil
        activateProfile(for: new, name: name, username: username)
        await refreshFromServer()
    }

    private func activateProfile(for session: AuthSession, name: String?, username: String?) {
        var next = snapshot
        if let index = next.profiles.firstIndex(where: { $0.id == session.userID }) {
            if let name { next.profiles[index].name = name }
            if let username { next.profiles[index].username = username }
        } else {
            next.profiles.append(LocalProfile(id: session.userID, name: name ?? "", username: username ?? "", email: session.email))
        }
        next.activeProfileID = session.userID
        commit(next, sync: false)
    }

    private func endSession(notice: String?) {
        session = nil
        sessionStore?.save(nil)
        authNotice = notice
        var next = snapshot
        next.activeProfileID = nil
        commit(next, sync: false)
    }

    private func validToken() async throws -> String {
        guard let client, var current = session else { throw BackendError.notSignedIn }
        if current.needsRefresh() {
            do {
                current = try await client.refresh(current)
            } catch let error as BackendError where !error.isRetryable {
                endSession(notice: "Session expired. Please log in again.")
                throw BackendError.notSignedIn
            }
            session = current
            sessionStore?.save(current)
        }
        return current.accessToken
    }

    // MARK: Sync with Supabase

    /// Sends queued changes, then reloads the catalog and this hiker's data. Safe to call often.
    func refreshFromServer() async {
        guard let client, let userID = session?.userID else { return }
        await flushPendingSync()
        do {
            let token = try await validToken()
            let trails = try await client.fetchTrails(token: token)
            if !trails.isEmpty { catalog = trails }
            let profileRow = try await client.fetchProfile(userID: userID, token: token)
            let preferences = try await client.fetchPreferences(userID: userID, token: token)
            let interested = try await client.fetchInterested(token: token)
            let plans = try await client.fetchPlans(token: token)
            // Changes still waiting to upload win over the server copy until they are sent.
            guard !(snapshot.pendingSync ?? []).contains(where: { $0.userID == userID }),
                  let index = snapshot.profiles.firstIndex(where: { $0.id == userID }) else { return }
            var next = snapshot
            if let profileRow {
                next.profiles[index].name = profileRow.name
                next.profiles[index].username = profileRow.username
            }
            if let preferences { next.profiles[index].preferences = preferences.preferences }
            next.profiles[index].interested = Dictionary(interested.map { ($0.trailId, $0.addedAt) }, uniquingKeysWith: { first, _ in first })
            next.profiles[index].planned = plans
            if next != snapshot { commit(next, sync: false) }
        } catch {
            // Offline or temporarily unavailable: keep using the saved copy and try again later.
        }
    }

    func flushPendingSync() async {
        guard let client, let userID = session?.userID, !flushing else { return }
        flushing = true
        isSyncing = true
        defer { flushing = false; isSyncing = false }
        while let operation = (snapshot.pendingSync ?? []).first(where: { $0.userID == userID }) {
            do {
                let token = try await validToken()
                try await client.apply(operation, token: token)
                removePending(operation)
            } catch let error as BackendError {
                if error.isRetryable || error == .notSignedIn { return }
                removePending(operation)
                storageError = "A change couldn't be saved to your account: \(error.userMessage)"
            } catch {
                return
            }
        }
    }

    private func enqueue(_ operations: [SyncOperation]) {
        guard mode == .cloud, session != nil, !operations.isEmpty else { return }
        var next = snapshot
        next.pendingSync = SyncPlanner.enqueue(operations, into: next.pendingSync ?? [])
        if commit(next, sync: false) { Task { await flushPendingSync() } }
    }

    private func removePending(_ operation: SyncOperation) {
        var next = snapshot
        guard var queue = next.pendingSync, let index = queue.firstIndex(of: operation) else { return }
        queue.remove(at: index)
        next.pendingSync = queue.isEmpty ? nil : queue
        commit(next, sync: false)
    }

    // MARK: Trails, plans and the feed

    func isInterested(_ id: String) -> Bool { profile?.interested[id] != nil }
    func isPlanned(_ id: String) -> Bool { profile?.planned.contains { $0.trailID == id } ?? false }
    func addInterested(_ id: String) { editProfile { if $0.interested[id] == nil { $0.interested[id] = Date() } } }
    func removeInterested(_ id: String) { editProfile { $0.interested.removeValue(forKey: id) } }
    func plan(_ id: String, date: Date? = nil, preparation: HikePreparation? = nil) {
        editProfile { profile in
            if let index = profile.planned.firstIndex(where: { $0.trailID == id }) {
                profile.planned[index].scheduledAt = date
                profile.planned[index].preparation = preparation
            } else { profile.planned.append(PlannedHike(trailID: id, scheduledAt: date, preparation: preparation)) }
        }
    }
    func removePlan(_ id: String) { editProfile { $0.planned.removeAll { $0.trailID == id } } }

    func react(post: TrailPost, like: Bool, fraction: Double?) -> Bool {
        var suggest = false
        let previous = profile?.signals[post.trailID]
        let firstReaction = !(previous?.likedPostIDs.contains(post.id) ?? false) && !(previous?.passedPostIDs.contains(post.id) ?? false)
        let saved = editProfile { profile in
            var signal = profile.signals[post.trailID] ?? TrailSignals()
            if like {
                suggest = FeedRules.like(post: post, playbackFraction: fraction, signals: &signal,
                                         alreadyInterested: profile.interested[post.trailID] != nil)
            } else { FeedRules.pass(post: post, signals: &signal, now: Date()) }
            profile.signals[post.trailID] = signal
        }
        if saved, firstReaction, let userID = session?.userID {
            // FR008/FR010: the trail-level swipe and the post-level activity record.
            enqueue([.swipe(userID: userID, trailID: post.trailID, like: like),
                     .interaction(id: UUID(), userID: userID, trailID: post.trailID, postID: post.id,
                                  action: like ? "like" : "pass", playbackFraction: fraction, occurredAt: Date())])
        }
        return saved && suggest
    }

    func rankedPosts() -> [TrailPost] {
        guard let profile else { return DemoData.posts }
        let now = Date()
        // Resolve trails up front so the sort closure uses only local values.
        let trailsByID = Dictionary(DemoData.posts.compactMap { post in trail(post.trailID).map { (post.trailID, $0) } },
                                    uniquingKeysWith: { first, _ in first })
        return DemoData.posts.enumerated().sorted { a, b in
            func score(_ post: TrailPost) -> Int {
                guard let trail = trailsByID[post.trailID] else { return 0 }
                return FeedRules.preferenceScore(trail, preferences: profile.preferences)
                    + FeedRules.promotionBonus(profile: profile, trailID: trail.id, now: now)
            }
            let x = score(a.element), y = score(b.element)
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }
}
