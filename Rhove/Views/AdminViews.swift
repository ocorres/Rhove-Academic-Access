import SwiftUI

/// TC-F11. Hiding screens is only a convenience: the database refuses these actions to anyone who isn't an admin.
struct AdminDashboardView: View {
    @State private var tab = 0
    var body: some View {
        LoadedGate { tabs }
            .background(RhoveTheme.cream).navigationTitle("Admin Dashboard").navigationBarTitleDisplayMode(.inline)
    }
    private var tabs: some View {
        VStack(spacing: 0) {
            Picker("Admin", selection: $tab) {
                Text("Reports").tag(0); Text("Users").tag(1); Text("Reviews").tag(2); Text("Trails").tag(3)
            }.pickerStyle(.segmented).padding()
            switch tab {
            case 0: AdminReportsView()
            case 1: AdminUsersView()
            case 2: AdminReviewsView()
            default: AdminTrailsView()
            }
        }
    }
}

private struct LoadedGate<Content: View>: View {
    @EnvironmentObject var store: AppStore
    @ViewBuilder let content: () -> Content
    @State private var admin: Bool?
    @State private var problem: String?
    var body: some View {
        Group {
            if admin == true { content() }
            else {
                VStack(spacing: 16) {
                    if admin == false { Text("Access denied.").font(.headline) }
                    else if let problem {
                        Text(problem)
                        Button("Try again") { Task { await check() } }
                    } else { ProgressView() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.task { await check() }
    }
    private func check() async {
        do { admin = try await store.call { client, _, token in try await client.isAdmin(token: token) } }
        catch { problem = store.message(for: error) }
    }
}

private struct AdminReportsView: View {
    @State private var open = true
    var body: some View {
        VStack(spacing: 0) {
            Picker("Status", selection: $open) { Text("Open").tag(true); Text("Resolved").tag(false) }.pickerStyle(.segmented).padding(.horizontal)
            LoadedList(reloadID: "\(open)", load: { client, _, token in try await client.reports(open: open, token: token) }) { reports, reload in
                if reports.isEmpty { Text("No reports.").foregroundStyle(.secondary) }
                ForEach(reports) { report in
                    NavigationLink { AdminReportView(report: report, changed: reload) } label: {
                        VStack(alignment: .leading) {
                            Text("\(ReportReason(rawValue: report.reason)?.title ?? report.reason): \(report.targetType)").font(.headline)
                            Text(report.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct AdminReportView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let report: ContentReport
    let changed: () -> Void
    @State private var note = ""
    @State private var days = 7
    @State private var problem: String?
    @State private var busy = false
    @State private var pending: (title: String, action: String)?
    private struct Page { var text: String?; var person: PublicProfile? }
    var body: some View {
        LoadedList(load: { client, _, token in
            let people = try await client.publicProfiles(report.targetUserId.map { [$0] } ?? [], token: token)
            return Page(text: try await client.reportedText(report, token: token), person: people.first)
        }) { page, _ in
            Section {
                LabeledContent("Reason", value: ReportReason(rawValue: report.reason)?.title ?? report.reason)
                if let person = page.person { LabeledContent("User", value: person.username) }
                if let text = page.text { LabeledContent("Reported \(report.targetType)") { Text(verbatim: text) } }
                if !report.details.isEmpty { LabeledContent("Details") { Text(verbatim: report.details) } }
                LabeledContent("Status", value: report.status.capitalizedFirst)
                if let resolution = report.resolution { LabeledContent("Outcome", value: resolution.replacingOccurrences(of: "_", with: " ").capitalizedFirst) }
            }
            if report.status == "open" {
                Section("Note (optional)") { TextField("Reason shown to the user", text: $note, axis: .vertical).onChange(of: note) { _, t in note = t.limited(to: 1000) } }
                Section {
                    Button("Resolve") { pending = ("Resolve", "resolve") }
                    Button("Dismiss") { pending = ("Dismiss", "dismiss") }
                    if report.targetUserId != nil {
                        Button("Warn User") { pending = ("Warn User", "warn_user") }
                        Stepper("Suspend for \(days) days", value: $days, in: 1...365)
                        Button("Suspend User", role: .destructive) { pending = ("Suspend User", "suspend_user") }
                        Button("Ban User", role: .destructive) { pending = ("Ban User", "ban_user") }
                    }
                    if report.targetType != "user" {
                        Button("Delete \(report.targetType.capitalizedFirst)", role: .destructive) { pending = ("Delete", "delete_content") }
                    }
                } footer: { Text("Every choice here also closes the report.") }.disabled(busy)
            }
        }.navigationTitle("Report").navigationBarTitleDisplayMode(.inline).problemAlert($problem)
            .confirmationDialog("\(pending?.title ?? "")?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { choice in
                Button(choice.title, role: .destructive) { run(choice.action) }
            }
    }
    private func run(_ action: String) {
        busy = true
        Task {
            let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
            let result = await store.perform { client, _, token in
                try await client.resolveReport(report.id, action: action, note: clean.isEmpty ? nil : clean,
                                               days: action == "suspend_user" ? days : nil, token: token)
            }
            busy = false
            changed()
            if let result { problem = result } else { dismiss() }
        }
    }
}

private struct AdminUsersView: View {
    @State private var search = ""
    @State private var term = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Username or email", text: $search).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().onSubmit { term = search }
                Button("Search") { term = search }
            }.padding(.horizontal)
            LoadedList(reloadID: term, load: { client, _, token in try await client.adminUsers(search: term, token: token) }) { users, reload in
                if users.isEmpty { Text("No users found.").foregroundStyle(.secondary) }
                ForEach(users) { user in
                    NavigationLink { AdminUserView(user: user, changed: reload) } label: {
                        VStack(alignment: .leading) {
                            Text(user.username).font(.headline)
                            Text(user.email ?? "").font(.caption)
                            Text("\(user.status.capitalizedFirst) · \(user.openReports) open reports").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct AdminUserView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let user: AdminUser
    let changed: () -> Void
    @State private var reason = ""
    @State private var days = 7
    @State private var problem: String?
    @State private var busy = false
    @State private var pending: String?
    var body: some View {
        Form {
            Section {
                LabeledContent("Name", value: user.displayName)
                LabeledContent("Username", value: user.username)
                LabeledContent("Status", value: user.status.capitalizedFirst)
            }
            Section("Reason") { TextField("Shown to the user", text: $reason, axis: .vertical).onChange(of: reason) { _, t in reason = t.limited(to: 1000) } }
            Section {
                Button("Warn") { pending = "warn" }
                Picker("Length", selection: $days) { ForEach([1, 3, 7, 14, 30, 90, 365], id: \.self) { Text("\($0) days").tag($0) } }
                Button("Suspend", role: .destructive) { pending = "suspend" }
                Button("Ban", role: .destructive) { pending = "ban" }
                if user.status != "active" { Button("Restore") { pending = "restore" } }
            }.disabled(busy)
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle(user.username).navigationBarTitleDisplayMode(.inline).problemAlert($problem)
            .confirmationDialog("\(pending?.capitalizedFirst ?? "") \(user.username)?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { action in
                Button(action.capitalizedFirst, role: .destructive) { run(action) }
            }
    }
    private func run(_ action: String) {
        busy = true
        Task {
            let result = await store.perform { client, _, token in
                try await client.moderate(user.id, action: action, reason: reason, days: action == "suspend" ? days : nil, token: token)
            }
            busy = false
            changed()
            if let result { problem = result } else { dismiss() }
        }
    }
}

private struct AdminReviewsView: View {
    @EnvironmentObject var store: AppStore
    @State private var problem: String?
    @State private var deleting: TrailReview?
    var body: some View {
        LoadedList(load: { client, _, token in try await client.reviews(token: token) }) { reviews, reload in
            if reviews.isEmpty { Text("No reviews.").foregroundStyle(.secondary) }
            ForEach(reviews) { review in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(review.username) · \(review.rating) stars").font(.headline)
                    Text(store.trail(review.trailId)?.name ?? review.trailId).font(.caption)
                    Text(verbatim: review.body)
                    Button("Delete Review", role: .destructive) { deleting = review }.buttonStyle(.borderless)
                        .confirmationDialog("Delete this review?", isPresented: Binding(get: { deleting?.id == review.id }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                            Button("Delete Review", role: .destructive) {
                                Task {
                                    problem = await store.perform { client, _, token in
                                        try await client.removeContent("review", id: review.id.uuidString, reason: "Removed by an admin", token: token)
                                    }
                                    reload()
                                }
                            }
                        }
                }
            }
        }.problemAlert($problem)
    }
}

private struct AdminTrailsView: View {
    @State private var status = "pending"
    var body: some View {
        VStack(spacing: 0) {
            Picker("Status", selection: $status) {
                Text("Pending").tag("pending"); Text("Approved").tag("approved"); Text("Rejected").tag("rejected")
            }.pickerStyle(.segmented).padding(.horizontal)
            LoadedList(reloadID: status, load: { client, _, token in try await client.submissions(status: status, token: token) }) { items, reload in
                if items.isEmpty { Text("No trails here.").foregroundStyle(.secondary) }
                ForEach(items) { item in
                    NavigationLink { AdminSubmissionView(item: item, changed: reload) } label: {
                        VStack(alignment: .leading) { Text(item.name).font(.headline); Text(item.location).font(.caption) }
                    }
                }
            }
        }
    }
}

private struct AdminSubmissionView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let item: TrailSubmission
    let changed: () -> Void
    @State private var asking: String?
    @State private var reason = ""
    @State private var problem: String?
    @State private var busy = false
    var body: some View {
        Form {
            Section {
                LabeledContent("Name", value: item.name)
                LabeledContent("Location", value: item.location)
                LabeledContent("Distance", value: String(format: "%.1f mi", item.distanceM / PreferencesRow.metersPerMile))
                LabeledContent("Difficulty", value: item.difficulty.capitalizedFirst)
                LabeledContent("Pets allowed", value: item.dogsAllowed.map { $0 ? "Yes" : "No" } ?? "Unknown")
                if let parking = item.parking { LabeledContent("Parking", value: parking) }
                if !item.description.isEmpty { Text(verbatim: item.description) }
                LabeledContent("Status", value: item.statusText)
            }
            if item.status == "pending" {
                Section {
                    Button("Approve") { run("approve", nil) }
                    Button("Request Changes") { reason = ""; asking = "request_changes" }
                    Button("Reject", role: .destructive) { reason = ""; asking = "reject" }
                }.disabled(busy)
            }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle("Submission").navigationBarTitleDisplayMode(.inline).problemAlert($problem)
            .alert("Reason for the hiker", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { decision in
                TextField("Reason", text: $reason)
                Button("Confirm") { run(decision, reason) }
                Button("Cancel", role: .cancel) { }
            }
    }
    private func run(_ decision: String, _ note: String?) {
        busy = true
        Task {
            let result = await store.perform { client, _, token in
                try await client.reviewSubmission(item.id, decision: decision, note: note, token: token)
            }
            busy = false
            changed()
            if result == nil { await store.refreshFromServer() }
            if let result { problem = result } else { dismiss() }
        }
    }
}
