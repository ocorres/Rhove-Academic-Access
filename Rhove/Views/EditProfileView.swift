import SwiftUI

/// TC-F1-08: preferences and pets.
struct EditProfileView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var difficulty: Difficulty = .easy
    @State private var minMiles = 0.0
    @State private var maxMiles = 6.0
    @State private var pets: [Pet] = []
    @State private var newName = ""
    @State private var newType = "Dog"
    @State private var problem: String?
    @State private var busy = false
    @State private var loaded = false
    @State private var done = false
    var body: some View {
        Form {
            Section("Preferences") {
                Picker("Difficulty", selection: $difficulty) { ForEach(Difficulty.allCases) { Text($0.rawValue).tag($0) } }
                Stepper("From \(minMiles.formatted()) mi", value: $minMiles, in: 0...maxMiles)
                Stepper("Up to \(maxMiles.formatted()) mi", value: $maxMiles, in: max(1, minMiles)...50)
            }
            if store.isCloud {
                Section("Pets") {
                    ForEach(pets) { Text("\($0.name) (\($0.type))") }
                        .onDelete { offsets in
                            for pet in offsets.map({ pets[$0] }) { remove(pet) }
                        }
                    TextField("Pet name", text: $newName).onChange(of: newName) { _, t in newName = t.limited(to: 50) }
                    TextField("Pet type", text: $newType).onChange(of: newType) { _, t in newType = t.limited(to: 30) }
                    Button("Add Pet") { add() }.disabled(busy || blank(newName) || blank(newType))
                }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
            PrimaryButton(title: busy ? "Saving…" : "Save", symbol: "checkmark") { save() }.disabled(busy)
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle("Edit Profile").navigationBarTitleDisplayMode(.inline)
            .alert("Profile updated", isPresented: $done) { Button("OK") { dismiss() } }
            .task {
                guard !loaded, let preferences = store.profile?.preferences else { return }
                loaded = true
                difficulty = preferences.difficulty
                maxMiles = max(1, preferences.maxMiles)
                minMiles = min(preferences.minMiles ?? 0, maxMiles)
                await loadPets()
            }
    }
    private func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func loadPets() async {
        guard store.isCloud else { return }
        do { pets = try await store.call { client, _, token in try await client.pets(token: token) } }
        catch { problem = store.message(for: error) }
    }
    private func add() {
        busy = true
        Task {
            let name = newName.trimmingCharacters(in: .whitespacesAndNewlines), type = newType.trimmingCharacters(in: .whitespacesAndNewlines)
            problem = await store.perform { client, me, token in
                try await client.addPet(name: name, type: type, owner: me, token: token)
                try await client.setHikesWithPets(true, userID: me, token: token)
            }
            if problem == nil { newName = "" }
            await loadPets()
            busy = false
        }
    }
    private func remove(_ pet: Pet) {
        let last = pets.count == 1
        Task {
            problem = await store.perform { client, me, token in
                try await client.deletePet(pet.id, token: token)
                if last { try await client.setHikesWithPets(false, userID: me, token: token) }
            }
            await loadPets()
        }
    }
    private func save() {
        let saved = store.editProfile {
            $0.preferences.difficulty = difficulty
            $0.preferences.minMiles = minMiles > 0 ? minMiles : nil
            $0.preferences.maxMiles = maxMiles
        }
        if saved { done = true } else { problem = "Your changes weren't saved. Please try again." }
    }
}

/// TC-F3-01: trails swiped right, on this phone or another.
struct LikedTrailsView: View {
    @EnvironmentObject var store: AppStore
    @State private var server: [String] = []
    private var trails: [Trail] {
        let signals = store.profile?.signals ?? [:]
        // This phone knows about swipes still waiting to upload, so it wins where it has an answer.
        return store.trails.filter { trail in
            guard let signal = signals[trail.id] else { return server.contains(trail.id) }
            if !signal.likedPostIDs.isEmpty { return true }
            return signal.passedPostIDs.isEmpty && server.contains(trail.id)
        }
    }
    var body: some View {
        List {
            if trails.isEmpty { Text("Swipe right on trails you like.").foregroundStyle(.secondary) }
            ForEach(trails) { trail in NavigationLink { TrailDetailView(trail: trail) } label: { TrailRow(trail: trail) } }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream).navigationTitle("Liked Trails").navigationBarTitleDisplayMode(.inline)
            .task {
                guard store.isCloud else { return }
                server = (try? await store.call { client, _, token in try await client.likedTrailIDs(token: token) }) ?? []
            }
    }
}

/// TC-F4-01.
struct SavedTrailsView: View {
    @EnvironmentObject var store: AppStore
    private var trails: [Trail] { store.trails.filter { store.isInterested($0.id) } }
    var body: some View {
        List {
            if trails.isEmpty { Text("No saved trails yet.").foregroundStyle(.secondary) }
            ForEach(trails) { trail in NavigationLink { TrailDetailView(trail: trail) } label: { TrailRow(trail: trail) } }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream).navigationTitle("Saved Trails").navigationBarTitleDisplayMode(.inline)
    }
}
