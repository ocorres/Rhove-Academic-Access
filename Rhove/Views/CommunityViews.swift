import SwiftUI

/// A list that loads from the server, with a spinner, a "Try again" button and pull to refresh (TC-F12-06).
struct LoadedList<Value, Rows: View>: View {
    @EnvironmentObject var store: AppStore
    var reloadID = ""
    let load: (SupabaseClient, UUID, String) async throws -> Value
    @ViewBuilder let rows: (Value, @escaping () -> Void) -> Rows
    @State private var value: Value?
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        List {
            if let value { rows(value) { attempt += 1 } }
            if let problem {
                Section {
                    Text(problem).foregroundStyle(.red)
                    Button("Try again") { attempt += 1 }
                }
            } else if value == nil {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden).background(RhoveTheme.cream)
        .task(id: "\(reloadID)#\(attempt)") { await run() }
        .refreshable { await run() }
    }

    private func run() async {
        do {
            let result = try await store.call(load)
            guard !Task.isCancelled else { return }
            value = result
            problem = nil
        } catch {
            guard !Task.isCancelled else { return }
            problem = store.message(for: error)
        }
    }
}

struct FieldError: View {
    let message: String?
    var body: some View {
        if let message { Text(message).font(.caption).foregroundStyle(.red) }
    }
}

/// Shows a refused action's message.
struct ProblemAlert: ViewModifier {
    @Binding var problem: String?
    func body(content: Content) -> some View {
        content.alert("Something to check", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }
}
extension View {
    func problemAlert(_ problem: Binding<String?>) -> some View { modifier(ProblemAlert(problem: problem)) }
}

struct CommunityView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            Section {
                NavigationLink { BuddiesView() } label: { Label("Buddies", systemImage: "person.2") }
                NavigationLink { MessagesView() } label: {
                    Label("Messages", systemImage: "bubble.left.and.bubble.right").badge(store.unread.count)
                }
                NavigationLink { EventsView() } label: { Label("Events", systemImage: "calendar") }
            }
            Section("Trails") {
                NavigationLink { SubmitTrailView() } label: { Label("Submit Trail", systemImage: "plus.circle") }
                NavigationLink { MySubmissionsView() } label: { Label("My Submissions", systemImage: "tray") }
            }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream).navigationTitle("Community")
    }
}

// MARK: Reports (TC-F10)

struct ReportView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let target: ReportTarget
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var done = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Reason") {
                    ForEach(ReportReason.allCases) { item in
                        Button { reason = item; problem = nil } label: {
                            HStack { Text(item.title); Spacer(); if reason == item { Image(systemName: "checkmark") } }
                        }.accessibilityAddTraits(reason == item ? .isSelected : [])
                    }
                }
                Section("Details (optional)") {
                    TextField("What happened?", text: $details, axis: .vertical).lineLimit(3...8)
                        .onChange(of: details) { _, text in details = text.limited(to: 1000) }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                PrimaryButton(title: busy ? "Sending…" : "Submit Report", symbol: "flag") { send() }.disabled(busy)
            }.navigationTitle("Report \(target.kind.rawValue)").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
                .alert("Report sent. Thank you.", isPresented: $done) { Button("OK") { dismiss() } }
        }
    }
    private func send() {
        guard let reason else { problem = "Please choose a reason."; return }
        busy = true
        Task {
            problem = await store.perform { client, me, token in
                try await client.report(target, reason: reason, details: details, reporter: me, token: token)
            }
            busy = false
            done = problem == nil
        }
    }
}

// MARK: Public profile (TC-F6-02, TC-F6-05, TC-F10-05, TC-F12-07)

struct HikerProfileView: View {
    @EnvironmentObject var store: AppStore
    let userID: UUID
    var match: BuddyMatch?
    @State private var reporting: ReportTarget?
    @State private var problem: String?
    @State private var busy = false

    private struct Page { var profile: PublicProfile?; var relationship: BuddyRelationship }

    var body: some View {
        LoadedList(load: { client, me, token in
            let profile = try await client.publicProfiles([userID], token: token).first
            let requests = try await client.buddyRequests(token: token)
            return Page(profile: profile, relationship: .between(me: me, other: userID, requests: requests))
        }) { page, reload in
            if let profile = page.profile {
                Section {
                    Text(profile.displayName).font(.title2.bold())
                    Text("@" + profile.username).foregroundStyle(.secondary)
                }
                if let match {
                    Section("Match") {
                        LabeledContent("Match score", value: "\(match.matchScore)%")
                        if let band = match.distanceBand { LabeledContent("Distance", value: band) }
                        ForEach(match.sharedInterests, id: \.self) { Label($0, systemImage: "checkmark.circle") }
                    }
                }
                if userID != store.session?.userID {
                    Section { relationship(page.relationship, reload: reload) }
                }
            } else { Text("This profile is no longer available.") }
        }
        .navigationTitle("Hiker").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if userID != store.session?.userID {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Report User", systemImage: "flag") { reporting = ReportTarget(kind: .user, targetID: userID.uuidString) }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("More")
                }
            }
        }
        .sheet(item: $reporting) { ReportView(target: $0) }
        .problemAlert($problem)
    }

    @ViewBuilder private func relationship(_ value: BuddyRelationship, reload: @escaping () -> Void) -> some View {
        switch value {
        case .none:
            Button("Send Request") {
                act(reload) { client, me, token in try await client.sendBuddyRequest(to: userID, from: me, token: token) }
            }.disabled(busy)
        case .sent(let id):
            Text("Request Sent").foregroundStyle(.secondary)
            Button("Cancel Request", role: .destructive) {
                act(reload) { client, _, token in try await client.setBuddyRequest(id, status: "cancelled", token: token) }
            }.disabled(busy)
        case .received(let id):
            Button("Accept Request") {
                act(reload) { client, _, token in try await client.setBuddyRequest(id, status: "accepted", token: token) }
            }.disabled(busy)
        case .buddies(let id):
            Label("Buddies", systemImage: "person.2.fill")
            Button("Remove Buddy", role: .destructive) {
                act(reload) { client, _, token in try await client.setBuddyRequest(id, status: "removed", token: token) }
            }.disabled(busy)
        }
    }

    private func act(_ reload: @escaping () -> Void, _ work: @escaping (SupabaseClient, UUID, String) async throws -> Void) {
        busy = true
        Task {
            problem = await store.perform(work)
            busy = false
            reload()
        }
    }
}

// MARK: Buddies (TC-F6)

struct BuddiesView: View {
    @State private var tab = 0
    @State private var editing = false
    @State private var saves = 0
    var body: some View {
        VStack(spacing: 0) {
            Picker("Buddies", selection: $tab) {
                Text("Find").tag(0); Text("Requests").tag(1); Text("My Buddies").tag(2)
            }.pickerStyle(.segmented).padding()
            switch tab {
            case 0: BuddyMatchesView(saves: saves) { editing = true }
            case 1: BuddyRequestsView()
            default: MyBuddiesView()
            }
        }.background(RhoveTheme.cream).navigationTitle("Buddies").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Preferences") { editing = true } } }
            .sheet(isPresented: $editing) { BuddyPreferencesView { saves += 1 } }
    }
}

private struct BuddyMatchesView: View {
    let saves: Int
    let setUp: () -> Void
    var body: some View {
        LoadedList(reloadID: "\(saves)", load: { client, me, token -> [BuddyMatch]? in
            guard try await client.buddyPreferences(userID: me, token: token) != nil else { return nil }
            return try await client.buddyMatches(token: token)
        }) { matches, _ in
            if let matches {
                if matches.isEmpty { Text("No matches yet. Check back later.").foregroundStyle(.secondary) }
                ForEach(matches) { match in
                    NavigationLink { HikerProfileView(userID: match.userId, match: match) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(match.displayName).font(.headline)
                                Spacer()
                                Text("\(match.matchScore)%").bold()
                            }
                            Text("@" + match.username).font(.caption).foregroundStyle(.secondary)
                            if match.relationship == "request_sent" { Text("Request Sent").font(.caption) }
                            if match.relationship == "request_received" { Text("Wants to be buddies").font(.caption) }
                            Text(match.sharedInterests.joined(separator: " · ")).font(.caption)
                        }
                    }.accessibilityIdentifier("buddy." + match.username)
                }
            } else {
                Section {
                    Text("Tell us how you like to hike, and we'll find people to hike with.")
                    Button("Set Up Buddy Preferences", action: setUp)
                }
            }
        }
    }
}

private struct BuddyRequestsView: View {
    @EnvironmentObject var store: AppStore
    @State private var problem: String?
    @State private var busy = false
    private struct Item: Identifiable { var id: UUID; var profile: PublicProfile }
    var body: some View {
        LoadedList(load: { client, me, token in
            let waiting = try await client.buddyRequests(token: token).filter { $0.status == "pending" && $0.receiverId == me }
            let people = try await client.publicProfiles(waiting.map(\.senderId), token: token)
            return waiting.compactMap { r in people.first { $0.id == r.senderId }.map { Item(id: r.id, profile: $0) } }
        }) { items, reload in
            if items.isEmpty { Text("No requests right now.").foregroundStyle(.secondary) }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.profile.displayName).font(.headline)
                    Text("@" + item.profile.username).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Accept") { answer(item.id, "accepted", reload) }.buttonStyle(.borderedProminent)
                        Button("Decline") { answer(item.id, "declined", reload) }.buttonStyle(.bordered)
                    }.disabled(busy)
                }
            }
        }.problemAlert($problem)
    }
    private func answer(_ id: UUID, _ status: String, _ reload: @escaping () -> Void) {
        busy = true
        Task {
            problem = await store.perform { client, _, token in try await client.setBuddyRequest(id, status: status, token: token) }
            busy = false
            reload()
        }
    }
}

private struct MyBuddiesView: View {
    var body: some View {
        LoadedList(load: { client, me, token in try await client.buddies(me: me, token: token) }) { people, _ in
            if people.isEmpty { Text("No buddies yet.").foregroundStyle(.secondary) }
            ForEach(people) { person in
                NavigationLink { HikerProfileView(userID: person.id) } label: {
                    VStack(alignment: .leading) { Text(person.displayName).font(.headline); Text("@" + person.username).font(.caption) }
                }
            }
        }
    }
}

extension SupabaseClient {
    func buddies(me: UUID, token: String) async throws -> [PublicProfile] {
        let accepted = try await buddyRequests(token: token).filter { $0.status == "accepted" }
        return try await publicProfiles(accepted.map { $0.senderId == me ? $0.receiverId : $0.senderId }, token: token)
    }
}

private struct BuddyPreferencesView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let saved: () -> Void
    @State private var preferences = BuddyPreferences()
    @State private var loaded = false
    @State private var busy = false
    @State private var problem: String?
    @State private var locating = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Let other hikers find me", isOn: $preferences.discoverable)
                } footer: { Text("Others see your name, username and how well you match. They never see your exact location or email.") }
                Section {
                    Picker("Difficulty", selection: $preferences.preferredDifficulty) {
                        Text("Any").tag(String?.none)
                        ForEach(["easy", "moderate", "hard"], id: \.self) { Text($0.capitalizedFirst).tag(Optional($0)) }
                    }
                    Picker("Pace", selection: $preferences.pace) {
                        Text("Any").tag(String?.none)
                        ForEach(["relaxed", "moderate", "fast"], id: \.self) { Text($0.capitalizedFirst).tag(Optional($0)) }
                    }
                    Picker("Pets", selection: $preferences.petPreference) {
                        Text("No preference").tag("no_preference"); Text("With pets").tag("with_pets"); Text("No pets").tag("no_pets")
                    }
                    Stepper("Usual distance: \(miles.formatted()) mi", value: Binding(get: { miles }, set: { preferences.typicalDistanceM = $0 * PreferencesRow.metersPerMile }), in: 1...30)
                }
                Section("When you hike") {
                    ForEach(BuddyPreferences.availabilityChoices, id: \.self) { choice in
                        Toggle(choice.replacingOccurrences(of: "_", with: " ").capitalizedFirst, isOn: Binding(
                            get: { preferences.availability.contains(choice) },
                            set: { on in
                                preferences.availability.removeAll { $0 == choice }
                                if on { preferences.availability.append(choice) }
                            }))
                    }
                }
                Section {
                    Stepper("Within \(radius.formatted()) mi", value: Binding(get: { radius }, set: { preferences.radiusM = $0 * PreferencesRow.metersPerMile }), in: 5...100, step: 5)
                    Button(locating ? "Finding you…" : preferences.latitude == nil ? "Use My Approximate Location" : "Update My Location") { locate() }.disabled(locating)
                    if preferences.latitude != nil {
                        Button("Remove Location", role: .destructive) { preferences.latitude = nil; preferences.longitude = nil }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                PrimaryButton(title: busy ? "Saving…" : "Save", symbol: "checkmark") { save() }.disabled(busy || !loaded)
            }.navigationTitle("Buddy preferences").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
                .task {
                    guard !loaded else { return }
                    do {
                        let found = try await store.call { client, me, token in try await client.buddyPreferences(userID: me, token: token) }
                        if let found { preferences = found }
                        loaded = true
                    } catch { problem = store.message(for: error) }
                }
        }
    }
    private var miles: Double { ((preferences.typicalDistanceM ?? 6437) / PreferencesRow.metersPerMile).rounded() }
    private var radius: Double { (preferences.radiusM / PreferencesRow.metersPerMile).rounded() }
    private func locate() {
        locating = true
        Task {
            if let place = await ApproximateLocation.current() {
                preferences.latitude = place.latitude
                preferences.longitude = place.longitude
                problem = nil
            } else { problem = "Rhove couldn't find your location. Check location access in Settings." }
            locating = false
        }
    }
    private func save() {
        busy = true
        Task {
            problem = await store.perform { client, me, token in try await client.saveBuddyPreferences(preferences, userID: me, token: token) }
            busy = false
            if problem == nil { saved(); dismiss() }
        }
    }
}

// MARK: Reviews (TC-F4)

struct TrailReviewsView: View {
    @EnvironmentObject var store: AppStore
    let trail: Trail
    @State private var editing: ReviewEditor.Mode?
    @State private var reporting: ReportTarget?
    @State private var reviews: [TrailReview]?
    @State private var problem: String?
    private var mine: TrailReview? { reviews?.first { $0.userId == store.session?.userID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let reviews {
                if mine == nil { Button("Write a Review") { editing = .new }.accessibilityIdentifier("review.write") }
                if reviews.isEmpty { Text("No reviews yet.").foregroundStyle(.secondary) }
                ForEach(reviews) { review in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            if review.userId == store.session?.userID { Text(review.username).bold() }
                            else { NavigationLink(review.username) { HikerProfileView(userID: review.userId) }.bold() }
                            Spacer()
                            if review.userId == store.session?.userID {
                                Button("Edit") { editing = .edit(review) }
                            } else {
                                Menu {
                                    Button("Report Review", systemImage: "flag") { reporting = ReportTarget(kind: .review, targetID: review.id.uuidString) }
                                } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Review options")
                            }
                        }
                        Text(String(repeating: "★", count: review.rating) + String(repeating: "☆", count: 5 - review.rating))
                            .foregroundStyle(RhoveTheme.copper).accessibilityLabel("\(review.rating) stars")
                        if !review.body.isEmpty { Text(verbatim: review.body) }
                        Text(review.createdAt.formatted(date: .abbreviated, time: .omitted) + (review.isEdited ? " · Edited" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                }
            } else if problem == nil { ProgressView() }
            if let problem {
                Text(problem).foregroundStyle(.red)
                Button("Try again") { Task { await load() } }
            }
        }
        .task { await load() }
        .sheet(item: $editing) { mode in ReviewEditor(trail: trail, mode: mode) { Task { await load(); await store.refreshFromServer() } } }
        .sheet(item: $reporting) { ReportView(target: $0) }
    }
    private func load() async {
        do {
            var found = try await store.call { client, _, token in try await client.reviews(trailID: trail.id, token: token) }
            // Your own review stays at the top.
            if let i = found.firstIndex(where: { $0.userId == store.session?.userID }) { found.insert(found.remove(at: i), at: 0) }
            reviews = found
            problem = nil
        } catch { problem = store.message(for: error) }
    }
}

struct ReviewEditor: View {
    enum Mode: Identifiable {
        case new, edit(TrailReview)
        var id: String { if case .edit(let r) = self { return r.id.uuidString }; return "new" }
    }
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let trail: Trail
    let mode: Mode
    let saved: () -> Void
    @State private var id = UUID()
    @State private var rating = 0
    @State private var text = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var confirmDelete = false
    private var editing: Bool { if case .edit = mode { return true }; return false }
    var body: some View {
        NavigationStack {
            Form {
                Section("Rating") {
                    HStack {
                        ForEach(1...5, id: \.self) { star in
                            Button { rating = star; problem = nil } label: {
                                Image(systemName: star <= rating ? "star.fill" : "star").font(.title2).foregroundStyle(RhoveTheme.copper)
                            }.buttonStyle(.plain).accessibilityLabel("\(star) stars").accessibilityIdentifier("review.star.\(star)")
                        }
                    }
                }
                Section {
                    TextField("Your review (optional)", text: $text, axis: .vertical).lineLimit(4...10)
                        .accessibilityIdentifier("review.text")
                        .onChange(of: text) { _, new in text = new.limited(to: ReviewRules.maxLength) }
                } footer: { Text("\(text.unicodeScalars.count) of 500 characters") }
                if let problem { Text(problem).foregroundStyle(.red) }
                PrimaryButton(title: busy ? "Saving…" : editing ? "Save" : "Post", symbol: "checkmark") { save() }
                    .disabled(busy).accessibilityIdentifier("review.post")
                if editing { Button("Delete Review", role: .destructive) { confirmDelete = true }.disabled(busy) }
            }.navigationTitle(trail.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
                .confirmationDialog("Delete your review?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { delete() }
                }
                .onAppear { if case .edit(let r) = mode, rating == 0 { rating = r.rating; text = r.body } }
        }
    }
    private func save() {
        guard !busy else { return }  // TC-F4-08
        problem = ReviewRules.error(rating: rating, body: text)
        guard problem == nil else { return }
        run { client, me, token in
            if case .edit(let r) = mode { try await client.editReview(r.id, rating: rating, body: text, token: token) }
            else { try await client.postReview(id: id, trailID: trail.id, rating: rating, body: text, userID: me, token: token) }
        }
    }
    private func delete() {
        guard case .edit(let r) = mode else { return }
        run { client, _, token in try await client.deleteReview(r.id, token: token) }
    }
    private func run(_ work: @escaping (SupabaseClient, UUID, String) async throws -> Void) {
        busy = true
        Task {
            problem = await store.perform(work)
            busy = false
            if problem == nil { saved(); dismiss() }
        }
    }
}
