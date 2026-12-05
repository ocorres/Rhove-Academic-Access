import SwiftUI

/// TC-F8.
struct EventsView: View {
    @State private var tab = 0
    @State private var creating = false
    @State private var changes = 0
    var body: some View {
        VStack(spacing: 0) {
            Picker("Events", selection: $tab) { Text("Upcoming").tag(0); Text("My Events").tag(1) }
                .pickerStyle(.segmented).padding()
            LoadedList(reloadID: "\(tab)-\(changes)", load: { client, me, token in
                tab == 0 ? try await client.upcomingEvents(token: token) : try await client.myEvents(me: me, token: token)
            }) { events, _ in
                if events.isEmpty { Text("No events yet.").foregroundStyle(.secondary) }
                ForEach(events) { event in
                    NavigationLink { EventDetailView(id: event.id) { changes += 1 } } label: { EventRow(event: event) }
                }
            }
        }.background(RhoveTheme.cream).navigationTitle("Events").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Create Event") { creating = true } } }
            .sheet(isPresented: $creating) { EventEditor(event: nil) { changes += 1 } }
    }
}

struct EventRow: View {
    let event: HikingEvent
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(event.name).font(.headline)
            Text(event.trailName).font(.subheadline)
            Text(event.startsAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
            Text(event.status == "scheduled" ? "\(event.attendingCount)/\(event.maxParticipants) going" : event.status.capitalizedFirst)
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct EventDetailView: View {
    @EnvironmentObject var store: AppStore
    let id: UUID
    var changed: () -> Void = { }
    @State private var problem: String?
    @State private var busy = false
    @State private var editing: HikingEvent?
    @State private var reporting: ReportTarget?
    @State private var confirmCancel = false
    @State private var announcement = ""
    private struct Page { var event: HikingEvent?; var people: [PublicProfile]; var going: Bool; var news: [EventAnnouncement] }

    var body: some View {
        LoadedList(load: { client, me, token in
            let event = try await client.event(id, token: token)
            let ids = try await client.attendees(id, token: token)
            let people = try await client.publicProfiles(ids, token: token)
            return Page(event: event, people: people, going: ids.contains(me), news: try await client.announcements(id, token: token))
        }) { page, reload in
            if let event = page.event { details(event, page, reload) } else { Text("This event is no longer available.") }
        }
        .navigationTitle("Event").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $reporting) { ReportView(target: $0) }
        .problemAlert($problem)
    }

    @ViewBuilder private func details(_ event: HikingEvent, _ page: Page, _ reload: @escaping () -> Void) -> some View {
        let host = event.organizerId == store.session?.userID
        let open = event.status == "scheduled" && event.startsAt > Date()
        Section {
            Text(event.name).font(.title2.bold())
            if event.status != "scheduled" { Text(event.status.capitalizedFirst).foregroundStyle(.red) }
            LabeledContent("Trail", value: event.trailName)
            LabeledContent("When", value: event.startsAt.formatted(date: .abbreviated, time: .shortened))
            if let difficulty = event.difficulty { LabeledContent("Difficulty", value: difficulty.capitalizedFirst) }
            LabeledContent("Host", value: event.organizerUsername ?? "Unavailable")
            LabeledContent("Going", value: "\(event.attendingCount)/\(event.maxParticipants)")
            if !event.description.isEmpty { Text(verbatim: event.description) }
            if !event.requirements.isEmpty { LabeledContent("Bring") { Text(verbatim: event.requirements) } }
            if let trail = store.trail(event.trailId) { NavigationLink("View Trail") { TrailDetailView(trail: trail) } }
        }
        if open && !host {
            Section {
                if page.going {
                    Button("Leave Event", role: .destructive) {
                        act(reload) { client, me, token in try await client.removeAttendee(me, event: id, token: token) }
                    }.disabled(busy)
                } else {
                    if event.isFull { Text("This event is full.").foregroundStyle(.red) }
                    Button("Join") { act(reload) { client, me, token in try await client.joinEvent(id, me: me, token: token) } }
                        .disabled(busy || event.isFull).accessibilityIdentifier("event.join")
                }
            }
        }
        Section("Going") {
            ForEach(page.people) { person in
                HStack {
                    Text(person.username)
                    if person.id == event.organizerId { Text("Host").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    if host && open && person.id != event.organizerId {
                        Button("Remove", role: .destructive) {
                            act(reload) { client, _, token in try await client.removeAttendee(person.id, event: id, token: token) }
                        }.disabled(busy).buttonStyle(.borderless)
                    }
                }
            }
        }
        if host || page.going {
            Section("Announcements") {
                if page.news.isEmpty { Text("None yet.").foregroundStyle(.secondary) }
                ForEach(page.news) { item in
                    VStack(alignment: .leading) {
                        Text(verbatim: item.body)
                        Text(item.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if host {
                    TextField("New announcement", text: $announcement, axis: .vertical)
                        .onChange(of: announcement) { _, text in announcement = text.limited(to: 1000) }
                    Button("Post Announcement") {
                        let text = announcement
                        act(reload, then: { announcement = "" }) { client, me, token in
                            try await client.announce(text, event: id, author: me, token: token)
                        }
                    }.disabled(busy || !MessageRules.canSend(announcement))
                }
            }
        }
        if host && open {
            Section {
                Button("Edit Event") { editing = event }
                    .sheet(item: $editing) { EventEditor(event: $0) { reload(); changed() } }
                Button("Cancel Event", role: .destructive) { confirmCancel = true }
                    .confirmationDialog("Cancel this event? This can't be undone.", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Cancel Event", role: .destructive) {
                            act(reload) { client, _, token in try await client.cancelEvent(id, token: token) }
                        }
                        Button("Keep Event", role: .cancel) { }
                    }
            }
        } else if !host {
            Button("Report Event", systemImage: "flag") { reporting = ReportTarget(kind: .event, targetID: id.uuidString) }
        }
    }

    private func act(_ reload: @escaping () -> Void, then: @escaping () -> Void = { },
                     _ work: @escaping (SupabaseClient, UUID, String) async throws -> Void) {
        busy = true
        Task {
            problem = await store.perform(work)
            busy = false
            if problem == nil { then(); changed() }
            reload()
        }
    }
}

struct EventEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let event: HikingEvent?
    let saved: () -> Void
    @State private var id = UUID()
    @State private var draft = EventDraft()
    @State private var errors: [String: String] = [:]
    @State private var problem: String?
    @State private var busy = false
    @State private var loaded = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Event name", text: $draft.name).accessibilityIdentifier("event.name")
                    FieldError(message: errors["name"])
                    if event == nil {
                        Picker("Trail", selection: $draft.trailID) {
                            Text("Choose").tag("")
                            ForEach(store.trails) { Text($0.name).tag($0.id) }
                        }
                        FieldError(message: errors["trail"])
                    }
                    // Past dates can be picked so the message can explain why they don't work (TC-F8-04).
                    DatePicker("Date and time", selection: $draft.startsAt)
                    FieldError(message: errors["date"])
                    LabeledContent("Max attendees") {
                        TextField("2 to 50", text: $draft.maxParticipants).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("event.max")
                            .onChange(of: draft.maxParticipants) { _, text in
                                // Keep a leading minus so -5 is refused instead of becoming 5.
                                let digits = String(text.filter { "0123456789".contains($0) }.prefix(4))
                                draft.maxParticipants = (text.hasPrefix("-") ? "-" : "") + digits
                            }
                    }
                    FieldError(message: errors["max"])
                }
                Section("Details (optional)") {
                    TextField("Description", text: $draft.description, axis: .vertical)
                    FieldError(message: errors["description"])
                    TextField("What to bring", text: $draft.requirements, axis: .vertical)
                    FieldError(message: errors["requirements"])
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                PrimaryButton(title: busy ? "Saving…" : event == nil ? "Create" : "Save", symbol: "checkmark") { save() }
                    .disabled(busy).accessibilityIdentifier("event.save")
            }.navigationTitle(event == nil ? "Create Event" : "Edit Event").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
                .onAppear {
                    guard !loaded else { return }
                    loaded = true
                    if let event {
                        draft = EventDraft(name: event.name, trailID: event.trailId, startsAt: event.startsAt,
                            maxParticipants: String(event.maxParticipants), description: event.description, requirements: event.requirements)
                    } else { draft.startsAt = Date().addingTimeInterval(86400) }
                }
        }
    }
    private func save() {
        guard !busy else { return }
        let sameDate = event?.startsAt == draft.startsAt
        errors = draft.errors(dateUnchanged: sameDate)
        guard errors.isEmpty else { return }
        busy = true
        Task {
            problem = await store.perform { client, me, token in
                if let event { try await client.editEvent(event.id, draft, dateChanged: !sameDate, token: token) }
                else { try await client.createEvent(draft, id: id, organizer: me, token: token) }
            }
            busy = false
            if problem == nil { saved(); dismiss() }
        }
    }
}

// MARK: Trail submissions (TC-F9)

struct SubmitTrailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var resubmitting: TrailSubmission?
    var saved: () -> Void = { }
    @State private var id = UUID()
    @State private var draft = SubmissionDraft()
    @State private var errors: [String: String] = [:]
    @State private var problem: String?
    @State private var existing: Trail?
    @State private var busy = false
    @State private var done = false
    @State private var loaded = false
    var body: some View {
        Form {
            Section {
                TextField("Trail name", text: $draft.name).accessibilityIdentifier("submission.name")
                FieldError(message: errors["name"])
                TextField("Location, such as Morgan Hill, CA", text: $draft.location).accessibilityIdentifier("submission.location")
                FieldError(message: errors["location"])
                TextField("Distance in miles", text: $draft.miles).keyboardType(.numbersAndPunctuation).accessibilityIdentifier("submission.miles")
                FieldError(message: errors["distance"])
                Picker("Difficulty", selection: $draft.difficulty) { ForEach(Difficulty.allCases) { Text($0.rawValue).tag($0) } }
                Toggle("Pets allowed", isOn: $draft.dogsAllowed)
                TextField("Parking (optional)", text: $draft.parking)
                FieldError(message: errors["parking"])
                TextField("Description (optional)", text: $draft.description, axis: .vertical)
                FieldError(message: errors["description"])
            }
            if let problem {
                Section {
                    Text(problem).foregroundStyle(.red)
                    if let existing { NavigationLink("View \(existing.name)") { TrailDetailView(trail: existing) } }
                }
            }
            PrimaryButton(title: busy ? "Submitting…" : "Submit") { submit() }.disabled(busy).accessibilityIdentifier("submission.submit")
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle("Submit Trail").navigationBarTitleDisplayMode(.inline)
            .alert("Trail submitted for review", isPresented: $done) { Button("OK") { saved(); dismiss() } }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let old = resubmitting {
                    draft = SubmissionDraft(name: old.name, location: old.location,
                        miles: String(((old.distanceM / PreferencesRow.metersPerMile) * 10).rounded() / 10),
                        difficulty: Difficulty(rawValue: old.difficulty.capitalizedFirst) ?? .easy, dogsAllowed: old.dogsAllowed ?? false,
                        parking: old.parking ?? "", description: old.description)
                }
            }
    }
    private func submit() {
        guard !busy else { return }
        errors = draft.errors
        existing = nil
        problem = nil
        guard errors.isEmpty else { return }
        if let found = draft.existing(in: store.trails) {
            existing = found
            problem = "This trail already exists."
            return
        }
        busy = true
        Task {
            do {
                try await store.call { client, me, token in
                    if let old = resubmitting { try await client.resubmitTrail(old.id, draft, token: token) }
                    else { try await client.submitTrail(draft, id: id, me: me, token: token) }
                }
                done = true
            } catch BackendError.offline {
                problem = "No connection. Your trail was not submitted."
            } catch { problem = store.message(for: error) }
            busy = false
        }
    }
}

struct MySubmissionsView: View {
    @EnvironmentObject var store: AppStore
    @State private var problem: String?
    var body: some View {
        LoadedList(load: { client, me, token in try await client.mySubmissions(me: me, token: token) }) { items, reload in
            if items.isEmpty { Text("You haven't submitted a trail yet.").foregroundStyle(.secondary) }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name).font(.headline)
                    Text(item.location).font(.caption)
                    Text(item.statusText).font(.subheadline.bold())
                    if item.status == "changes_requested" {
                        NavigationLink("Update and Resubmit") { SubmitTrailView(resubmitting: item, saved: reload) }
                    }
                    if item.status == "pending" || item.status == "changes_requested" {
                        Button("Withdraw", role: .destructive) {
                            Task {
                                problem = await store.perform { client, _, token in try await client.withdrawSubmission(item.id, token: token) }
                                reload()
                            }
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }.navigationTitle("My Submissions").navigationBarTitleDisplayMode(.inline).problemAlert($problem)
    }
}
