import SwiftUI

struct MyTrailsView: View {
    @EnvironmentObject var store: AppStore
    @State private var tab = 0
    @State private var editing = false
    @State private var draft: [PlannedHike] = []
    @State private var editPlan: Trail?
    private var interestedTrails: [Trail] {
        let dates = store.profile?.interested ?? [:]
        return store.trails.filter { dates[$0.id] != nil }.sorted { (dates[$0.id] ?? .distantPast) > (dates[$1.id] ?? .distantPast) }
    }
    private var plans: [PlannedHike] { editing ? draft : (store.profile?.planned ?? []) }
    var body: some View {
        List {
            Section {
                Picker("Your trails", selection: $tab) {
                    Text("Interested").tag(0); Text("Future Hikes").tag(1)
                }.pickerStyle(.segmented).disabled(editing)
            }.listRowBackground(Color.clear)
            if tab == 0 {
                Section {
                    if interestedTrails.isEmpty {
                        ContentUnavailableView("A little curiosity goes a long way", systemImage: "bookmark", description: Text("Tap Interested on a post or trail. Likes alone don't add trails here."))
                    }
                    ForEach(interestedTrails) { trail in
                        NavigationLink { TrailDetailView(trail: trail) } label: { TrailRow(trail: trail) }
                    }
                } header: { Text("Get to know these trails") } footer: {
                    Text("Interested helps bring you more perspectives on a trail. You decide when to plan it.")
                }
            } else {
                Section {
                    if plans.isEmpty {
                        ContentUnavailableView("Make room for an adventure", systemImage: "calendar", description: Text("Choose Plan Hike on a trail. A date is optional."))
                    }
                    ForEach(plans) { plan in
                        if let trail = store.trail(plan.trailID) {
                            VStack(alignment: .leading, spacing: 8) {
                                if editing { TrailRow(trail: trail) }
                                else { NavigationLink { TrailDetailView(trail: trail) } label: { TrailRow(trail: trail) } }
                                HStack {
                                    if let date = plan.scheduledAt {
                                        Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                                    } else { Label("Someday · no date set", systemImage: "sun.horizon") }
                                    Spacer()
                                    if !editing { Button("Schedule") { editPlan = trail }.buttonStyle(.borderless) }
                                }.font(.caption).foregroundStyle(.secondary)
                                if !editing { PlanTimingLabel(trail: trail, plan: plan) }
                            }
                        }
                    }.onMove { offsets, destination in
                        guard editing else { return }
                        draft.move(fromOffsets: offsets, toOffset: destination)
                    }.onDelete { offsets in
                        guard editing else { return }
                        draft.remove(atOffsets: offsets)
                    }.moveDisabled(!editing).deleteDisabled(!editing)
                } header: { Text(editing ? "Drag to reorder · top means next" : "Your next adventures, in your order") } footer: {
                    Text(editing ? "Done saves your changes. Cancel leaves the list unchanged." : "Tap Edit List to reorder or remove trails. Normal browsing keeps the order locked.")
                }
            }
        }.navigationTitle("My Trails").scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .toolbar {
                if tab == 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(editing ? "Done" : "Edit List") {
                            if editing {
                                if store.editProfile({ $0.planned = draft }) { editing = false }
                            } else { draft = store.profile?.planned ?? []; editing = true }
                        }
                    }
                    if editing { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { editing = false } } }
                }
            }.sheet(item: $editPlan) { PlanHikeView(trail: $0) }
    }
}
