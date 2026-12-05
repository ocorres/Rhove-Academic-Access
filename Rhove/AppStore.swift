import SwiftUI

/// Cloud mode uses the hosted Supabase project; local demo keeps the original on-device profiles
/// (UI tests launch with `-RhoveLocalDemo` so CI never creates hosted accounts).
enum BackendMode: Equatable { case cloud, localDemo }

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var snapshot = AppSnapshot()
    @Published var showInterview = false
    private var checkInterviewAfterLogin = false
    @Published var storageError: String?
    @Published private(set) var session: AuthSession?
    /// Published trails from Supabase; the bundled fixtures until the first successful load (and offline).
    @Published private(set) var catalog: [Trail] = DemoData.trails
    @Published private(set) var isSyncing = false
    /// Shown on the welcome screen after an expired session (TC-F12-02).
    @Published var authNotice: String?
    /// Result of tapping the email confirmation link.
    @Published var authLinkMessage: String?
    /// Set after a valid password reset link, until a new password is chosen or the screen is closed.
    @Published var resetSession: AuthSession?

    /// Admin warnings to show until acknowledged (TC-F11-02).
    @Published private(set) var warnings: [AccountStatus.Warning] = []
    /// Messages still waiting to be sent (TC-F7-06).
    @Published private(set) var unsent: [UnsentMessage] = []
    @Published private(set) var unread: [ChatMessage] = []
    /// Loading trails failed, so Search offers "Try again" (TC-F12-06).
    @Published private(set) var catalogFailed = false
    @Published private(set) var lastSwipe: (postID: String, trailID: String, before: TrailSignals?)?
    /// The chat on screen, so it doesn't raise alerts.
    var openConversation: UUID?
    private var seenMessages: Set<UUID>?
    private var lastActivity = Date()
    private var refreshTask: Task<AuthSession, Error>?
    private var sending: Set<UUID> = []

    let mode: BackendMode
    private let fileURL: URL
    private var canWrite = true
    private let client: SupabaseClient?
    private let sessionStore: (SessionStoring & PendingResetStoring)?
    private var flushing = false

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        #if DEBUG
        if arguments.contains(StubTransport.argument) {
            mode = .cloud
            client = SupabaseClient(config: SupabaseConfig(url: URL(string: "https://stub.example.invalid")!, publishableKey: "sb_publishable_test"), transport: StubTransport())
            sessionStore = MemorySessionStore(StubTransport.session)
            fileURL = URL.temporaryDirectory.appendingPathComponent("rhove-stub-\(UUID().uuidString).json")
            session = StubTransport.session
            activateProfile(for: StubTransport.session, name: "Hiker A", username: "hiker_a")
            Task { await refreshFromServer() }
            return
        }
        #endif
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
            // Supabase hides why the database refused a sign-up, so check the username first.
            guard try await client.usernameAvailable(cleanUser) else { return "This username is already taken." }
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
            if let blocked = await blockMessage(for: new) { return blocked }
            checkInterviewAfterLogin = true
            await start(new, name: nil, username: nil)
            return nil
        } catch let error as BackendError {
            return error.userMessage
        } catch {
            return BackendError.offline.userMessage
        }
    }

    func openLink(_ url: URL) {
        guard let client, let link = AuthLink.parse(url) else { return }
        switch link {
        case .message(let text):
            authLinkMessage = text
            Task { await refreshFromServer() }
        case .reset(let code):
            guard let reset = sessionStore?.loadReset(), reset.isUsable() else {
                authLinkMessage = AuthLink.expiredReset
                return
            }
            Task {
                do {
                    resetSession = try await client.redeemReset(code: code, reset: reset)
                    sessionStore?.saveReset(nil)
                } catch {
                    authLinkMessage = Self.text(for: error)
                }
            }
        }
    }

    // MARK: Account changes. Each returns a message to show, or nil on success.

    private static func text(for error: Error) -> String {
        (error as? BackendError ?? .offline).userMessage
    }

    func saveName(_ name: String, username: String) async -> String? {
        guard let client, let userID = session?.userID else { return BackendError.notSignedIn.userMessage }
        do {
            let row = try await client.saveProfile(userID: userID, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                username: username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), token: try await validToken())
            var next = snapshot
            if let index = next.profiles.firstIndex(where: { $0.id == userID }) {
                next.profiles[index].name = row.name
                next.profiles[index].username = row.username
                commit(next, sync: false)
            }
            return nil
        } catch { return Self.text(for: error) }
    }

    /// Checks the current password first, so someone holding an unlocked phone can't take over the account.
    private func verifiedToken(password: String) async throws -> String {
        guard let client, let current = session else { throw BackendError.notSignedIn }
        let email = try await client.fetchEmail(token: try await validToken()) ?? current.email
        do {
            let verified = try await client.signIn(email: email, password: password)
            guard session?.userID == verified.userID else { throw BackendError.notSignedIn }
            session = verified
            sessionStore?.save(verified)
            return verified.accessToken
        } catch let error as BackendError {
            if case .server(_, let code, _) = error, code == "invalid_credentials" || code == "invalid_grant" {
                throw BackendError.server(status: 400, code: nil, message: "Your current password is incorrect.")
            }
            throw error
        }
    }

    func changeEmail(to email: String, currentPassword: String) async -> String? {
        guard let client else { return BackendError.notSignedIn.userMessage }
        do {
            let token = try await verifiedToken(password: currentPassword)
            try await client.changeEmail(to: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), token: token)
            return nil
        } catch { return Self.text(for: error) }
    }

    func changePassword(from current: String, to new: String) async -> String? {
        guard let client else { return BackendError.notSignedIn.userMessage }
        do {
            let token = try await verifiedToken(password: current)
            try await client.changePassword(to: new, token: token)
            try? await client.signOutOtherDevices(token: token)
            return nil
        } catch { return Self.text(for: error) }
    }

    func requestPasswordReset(email: String) async -> String? {
        guard let client else { return "Accounts are not available in the local demo." }
        let reset = PendingReset()
        do {
            try await client.requestPasswordReset(email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), reset: reset)
            sessionStore?.saveReset(reset)
            return nil
        } catch { return Self.text(for: error) }
    }

    func finishPasswordReset(newPassword: String) async -> String? {
        guard let client, let reset = resetSession else { return AuthLink.expiredReset }
        do {
            try await client.changePassword(to: newPassword, token: reset.accessToken)
            try? await client.signOutOtherDevices(token: reset.accessToken)
            resetSession = nil
            if let blocked = await blockMessage(for: reset) { authNotice = blocked; return blocked }
            await start(reset, name: nil, username: nil)
            return nil
        } catch { return Self.text(for: error) }
    }

    /// Closing the reset screen without a new password must not leave a usable login behind.
    func cancelPasswordReset() {
        guard let reset = resetSession else { return }
        resetSession = nil
        Task { await client?.signOut(reset, everywhere: false) }
    }

    /// TC-F1-09: ends the session on this phone. Unsent changes stay queued for this account's next sign-in.
    func signOut() {
        guard let current = session else { useProfile(nil); return }
        endSession(notice: nil)
        Task { await client?.signOut(current) }
    }

    /// Suspended and banned hikers are told why instead of being let in (TC-F11-06).
    private func blockMessage(for new: AuthSession) async -> String? {
        guard let client, let status = try? await client.accountStatus(token: new.accessToken),
              let message = status.blockMessage else { return nil }
        await client.signOut(new, everywhere: false)
        return message
    }

    func acknowledgeWarning(_ warning: AccountStatus.Warning) {
        warnings.removeAll { $0.id == warning.id }
        Task { _ = await perform { client, _, token in try await client.acknowledgeWarning(warning.id, token: token) } }
    }

    // MARK: Idle logout (TC-F12-02)

    func noteActivity() { lastActivity = Date() }

    func logOutIfIdle(recordingHike: Bool) {
        guard let current = session else { return }
        if recordingHike { noteActivity(); return }
        guard IdleRules.expired(lastActivity: lastActivity, now: Date(), recordingHike: false) else { return }
        endSession(notice: BackendError.notSignedIn.userMessage)
        Task { await client?.signOut(current, everywhere: false) }
    }

    // MARK: Screens that talk to the server directly

    func call<Value>(_ work: (SupabaseClient, UUID, String) async throws -> Value) async throws -> Value {
        guard let client, let userID = session?.userID else { throw BackendError.notSignedIn }
        return try await work(client, userID, try await validToken())
    }

    /// Returns a message to show, or nil on success.
    func perform(_ work: (SupabaseClient, UUID, String) async throws -> Void) async -> String? {
        do { try await call(work); return nil } catch { return Self.text(for: error) }
    }

    func message(for error: Error) -> String { Self.text(for: error) }

    // MARK: Messages

    func queueMessage(_ text: String, in conversation: UUID) {
        let message = UnsentMessage(conversationID: conversation, body: text)
        unsent.append(message)
        Task { await trySending(message.id) }
    }

    func trySending(_ id: UUID) async {
        guard let index = unsent.firstIndex(where: { $0.id == id }), sending.insert(id).inserted else { return }
        defer { sending.remove(id) }
        unsent[index].failed = false
        unsent[index].problem = nil
        let message = unsent[index]
        do {
            try await call { client, me, token in try await client.sendMessage(message, from: me, token: token) }
            unsent.removeAll { $0.id == id }
        } catch {
            guard let index = unsent.firstIndex(where: { $0.id == id }) else { return }
            unsent[index].failed = true
            // Connection problems retry by themselves; anything the server refused needs explaining.
            if (error as? BackendError)?.isRetryable == false { unsent[index].problem = Self.text(for: error) }
        }
    }

    func discardUnsent(_ id: UUID) { unsent.removeAll { $0.id == id } }

    /// Called every few seconds while the app is open.
    func pollMessages() async {
        guard let userID = session?.userID, let found = try? await call({ client, me, token in
            try await client.unreadMessages(me: me, token: token)
        }), session?.userID == userID else { return }
        if let seen = seenMessages {
            for message in found where !seen.contains(message.id) && message.conversationId != openConversation {
                MessageAlerts.shared.show(message)
            }
        }
        seenMessages = (seenMessages ?? []).union(found.map(\.id))
        if unread != found { unread = found }
        for waiting in unsent where waiting.failed && waiting.problem == nil { await trySending(waiting.id) }
    }

    // MARK: Recorded hikes

    var hikes: [HikeSession] { (snapshot.hikes ?? []).filter { $0.ownerID == profile?.id } }

    @discardableResult
    func saveHike(_ hike: HikeSession) -> Bool {
        var next = snapshot
        if !(next.hikes ?? []).contains(where: { $0.id == hike.id }) { next.hikes = [hike] + (next.hikes ?? []) }
        guard commit(next) else { return false }
        enqueue([.saveHike(hike)])
        return true
    }

    private func start(_ new: AuthSession, name: String?, username: String?) async {
        session = new
        sessionStore?.save(new)
        authNotice = nil
        noteActivity()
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
        checkInterviewAfterLogin = false
        showInterview = false
        warnings = []
        unsent = []
        unread = []
        seenMessages = nil
        openConversation = nil
        lastSwipe = nil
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
                // Several screens may ask at once, but a refresh token works only once.
                let old = current
                let task = refreshTask ?? Task { try await client.refresh(old) }
                refreshTask = task
                defer { refreshTask = nil }
                current = try await task.value
            } catch let error as BackendError where !error.isRetryable {
                if session?.userID == current.userID { endSession(notice: "Session expired. Please log in again.") }
                throw BackendError.notSignedIn
            }
            // Someone may have logged out, or in as someone else, while waiting.
            guard session?.userID == current.userID else { throw BackendError.notSignedIn }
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
            if let status = try await client.accountStatus(token: token), session?.userID == userID {
                if let blocked = status.blockMessage, let current = session {
                    endSession(notice: blocked)
                    await client.signOut(current, everywhere: false)
                    return
                }
                warnings = status.warnings
            }
            let trails = try await client.fetchTrails(token: token)
            catalogFailed = false
            if !trails.isEmpty { catalog = trails }
            let email = try await client.fetchEmail(token: token)
            let profileRow = try await client.fetchProfile(userID: userID, token: token)
            let preferences = try await client.fetchPreferences(userID: userID, token: token)
            let interested = try await client.fetchInterested(token: token)
            let plans = try await client.fetchPlans(token: token)
            if let email, session?.userID == userID, session?.email != email {
                session?.email = email
                sessionStore?.save(session)
            }
            // Changes still waiting to upload win over the server copy until they are sent.
            guard !(snapshot.pendingSync ?? []).contains(where: { $0.userID == userID }),
                  let index = snapshot.profiles.firstIndex(where: { $0.id == userID }) else { return }
            var next = snapshot
            if let profileRow {
                next.profiles[index].name = profileRow.name
                next.profiles[index].username = profileRow.username
            }
            if let email { next.profiles[index].email = email }
            let merged = next.profiles[index].preferences.merging(server: preferences?.preferences)
            next.profiles[index].preferences = merged
            next.profiles[index].interested = Dictionary(interested.map { ($0.trailId, $0.addedAt) }, uniquingKeysWith: { first, _ in first })
            next.profiles[index].planned = plans
            if next != snapshot && !commit(next, sync: false) { return }
            if checkInterviewAfterLogin, session?.userID == userID, profile?.id == userID {
                checkInterviewAfterLogin = false
                showInterview = !merged.completed
                // The server missed a finished interview, so send it again.
                if merged.completed, preferences?.completed != true {
                    enqueue([.savePreferences(userID: userID, preferences: merged)])
                }
            }
        } catch {
            // Offline or temporarily unavailable: keep using the saved copy and try again later.
            if session?.userID == userID { catalogFailed = true }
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
        if saved, firstReaction { lastSwipe = (post.id, post.trailID, previous) }
        if saved, firstReaction, let userID = session?.userID {
            // FR008/FR010: the trail-level swipe and the post-level activity record.
            enqueue([.swipe(userID: userID, trailID: post.trailID, like: like),
                     .interaction(id: UUID(), userID: userID, trailID: post.trailID,
                                  postID: post.id.hasPrefix("trail-") ? nil : post.id,
                                  action: like ? "like" : "pass", playbackFraction: fraction, occurredAt: Date())])
        }
        return saved && suggest
    }

    /// Takes back the last swipe and returns its post (TC-F3-04).
    func undoSwipe() -> String? {
        guard let last = lastSwipe, editProfile({ $0.signals[last.trailID] = last.before }) else { return nil }
        lastSwipe = nil
        // A trail liked earlier through another post stays liked.
        if let userID = session?.userID, last.before?.likedPostIDs.isEmpty ?? true {
            enqueue([.undoSwipe(userID: userID, trailID: last.trailID)])
            if last.before?.passedPostIDs.isEmpty == false {
                enqueue([.swipe(userID: userID, trailID: last.trailID, like: false)])
            }
        }
        return last.postID
    }

    var posts: [TrailPost] { FeedRules.posts(for: trails) }

    func rankedPosts() -> [TrailPost] {
        let posts = self.posts
        guard let profile else { return posts }
        let now = Date()
        // Resolve trails up front so the sort closure uses only local values.
        let trailsByID = Dictionary(posts.compactMap { post in trail(post.trailID).map { (post.trailID, $0) } },
                                    uniquingKeysWith: { first, _ in first })
        let difficulties = trailsByID.mapValues(\.difficulty)
        return posts.enumerated().sorted { a, b in
            func score(_ post: TrailPost) -> Int {
                guard let trail = trailsByID[post.trailID] else { return 0 }
                return FeedRules.preferenceScore(trail, preferences: profile.preferences)
                    + FeedRules.historyScore(trail, signals: profile.signals, difficulties: difficulties)
                    + FeedRules.promotionBonus(profile: profile, trailID: trail.id, now: now)
            }
            let x = score(a.element), y = score(b.element)
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }
}
