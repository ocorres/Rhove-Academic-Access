import SwiftUI

struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @State private var interview = false
    @State private var pets: [Pet] = []
    var body: some View {
        List {
            if let profile = store.profile {
                Section {
                    HStack(spacing: 16) {
                        Text(String(profile.name.prefix(1)).uppercased()).font(.title.bold())
                            .frame(width: 64, height: 64).background(RhoveTheme.sage, in: Circle()).foregroundStyle(RhoveTheme.pine)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.name).font(.title2.bold())
                            Text("@" + profile.username).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 12)
                    Text("\(profile.interested.count) interested · \(profile.planned.count) future hikes")
                }
                Section("Your preferences") {
                    if profile.preferences.completed {
                        LabeledContent("Experience", value: profile.preferences.experience)
                        LabeledContent("Difficulty", value: profile.preferences.difficulty.rawValue)
                        LabeledContent("Distance", value: profile.preferences.minMiles.map { "\($0.formatted()) to \(profile.preferences.maxMiles.formatted()) mi" }
                                       ?? "Up to \(profile.preferences.maxMiles.formatted()) mi")
                        if !profile.preferences.topPriorities.isEmpty {
                            ForEach(Array(profile.preferences.topPriorities.enumerated()), id: \.offset) { index, item in
                                Label(item, systemImage: "\(index + 1).circle")
                            }
                        }
                    } else { Text("Your interview is waiting whenever you're ready.").foregroundStyle(.secondary) }
                }
                Section {
                    if !pets.isEmpty { LabeledContent("Pets", value: pets.map(\.name).joined(separator: ", ")) }
                    NavigationLink("Edit Profile") { EditProfileView() }
                }
                Section("Your trails") {
                    NavigationLink("Liked Trails") { LikedTrailsView() }
                    NavigationLink("Saved Trails") { SavedTrailsView() }
                    NavigationLink("My Hikes") { MyHikesView() }
                }
                Section("Settings") {
                    Button { interview = true } label: { Label("Hiking Preferences Interview", systemImage: "slider.horizontal.3") }
                    NavigationLink("About This Demo") { about }
                    NavigationLink("Sample Media Credits") { credits }
                    NavigationLink("Safety Preview Examples") { SafetyExamplesView() }
                    if store.isCloud {
                        NavigationLink { AccountSettingsView() } label: {
                            Label(profile.username.isEmpty ? "Finish Your Profile" : "Account", systemImage: "person.text.rectangle")
                        }.accessibilityIdentifier("profile.account")
                        NavigationLink("Admin Dashboard") { AdminDashboardView() }.accessibilityIdentifier("profile.admin")
                        Button("Log Out", role: .destructive) { store.signOut() }
                            .accessibilityIdentifier("profile.logOut")
                    } else {
                        Button("Switch Local Profile") { store.useProfile(nil) }
                    }
                }
                Section {
                    if store.isCloud {
                        Text("Signed in as \(profile.email). Your preferences, saved trails and plans sync to your Rhove account\(store.isSyncing ? " (syncing…)" : "") and stay available offline on this phone.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("This profile is saved only on this device. Demo passwords are not stored. Switching profiles is not secure account authentication.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle("Your space").scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .sheet(isPresented: $interview) { InterviewView() }
            .onAppear {
                guard store.isCloud else { return }
                Task { pets = (try? await store.call { client, _, token in try await client.pets(token: token) }) ?? pets }
            }
    }
    private var about: some View {
        List {
            Section("Working in this build") {
                Text("Local profile registration and availability checks; optional interview with top-three priorities; photo/video swipe cards; Interested suggestions; search and filters; trail details; Interested and Future Hikes; optional schedules; Edit List ordering; local persistence; GPS hike recording; approximate daylight and outing-time checks; closing-time comparisons using your entry; equipment prompts and safety examples. With a Rhove account: reviews, buddies, messages, group events, trail submissions, reports and moderation.")
            }
            Section("Not in this build") {
                Text("Photo uploads, music, live weather and official coastal alerts, verified park/trail hours, community hazard reporting, push alerts while the app is closed, contribution awards, and Apple Watch.")
            }
            Section("Sample data") { Text(DemoData.fixtureNotice) }
            Section("Safety first") { Text(DemoData.safetyNotice) }
        }.navigationTitle("About this demo")
    }
    private var credits: some View {
        List {
            Section("Photos") {
                Text("Illustrative scenery from Unsplash. These images do not claim to depict the associated test trails. Exact source URLs are included in MEDIA_CREDITS.md in the repository.")
                Link("Unsplash license", destination: URL(string: "https://unsplash.com/license")!)
            }
            Section("Video") {
                Text("Forest walk in Kodaikanal — Mathanprasath K / Wikimedia Commons. Licensed CC BY 4.0. Trimmed to 12 seconds, resized, compressed, and muted. Not footage of the associated California trail; no endorsement implied.")
                Link("Original video & full title", destination: URL(string: "https://commons.wikimedia.org/wiki/File:Wandering_through_the_greenish_forest,_I_follow_an_unknown_path_where_every_leaf_hides_a_secret_and_every_step_feels_like_discovery.webm")!)
                Link("Creative Commons Attribution 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
        }.navigationTitle("Media credits")
    }
}
