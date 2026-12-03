import SwiftUI
import MapKit

struct TrailRow: View {
    let trail: Trail
    var body: some View {
        HStack(spacing: 14) {
            BundledPhoto(name: trail.image).frame(width: 72, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 5) {
                Text(trail.name).font(.headline).foregroundStyle(RhoveTheme.forest)
                Text(trail.city).font(.caption).foregroundStyle(.secondary)
                Text("\(trail.miles.formatted()) mi · \(trail.difficulty.rawValue) · ★ \(trail.rating.formatted())")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }
}

struct SearchView: View {
    @EnvironmentObject var store: AppStore
    @State private var filter = TrailFilter()
    @State private var filtersOpen = false
    // Published trails from Supabase (bundled fixtures offline or in the local demo).
    private var results: [Trail] { store.trails.filter { filter.matches($0) } }
    var body: some View {
        List {
            Section {
                HStack {
                    Text("\(results.count) trails").font(.headline)
                    Spacer()
                    Button { filtersOpen = true } label: { Label("Filters", systemImage: "slider.horizontal.3") }
                }
                if results.isEmpty {
                    ContentUnavailableView("No trails found.", systemImage: "magnifyingglass", description: Text("Try a different search."))
                    Button("Clear Search & Filters") { filter = TrailFilter() }
                }
                ForEach(results) { trail in
                    NavigationLink { TrailDetailView(trail: trail) } label: { TrailRow(trail: trail) }
                }
            }
            Section { Text(DemoData.fixtureNotice).font(.caption).foregroundStyle(.secondary) }
        }.searchable(text: $filter.query, prompt: "Enter a trail name or city.")
            .navigationTitle("Find your next trail")
            .scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .sheet(isPresented: $filtersOpen) {
                NavigationStack {
                    Form {
                        Picker("Difficulty", selection: $filter.difficulty) {
                            Text("Any").tag(Optional<Difficulty>.none)
                            ForEach(Difficulty.allCases) { Text($0.rawValue).tag(Optional($0)) }
                        }
                        Section("Maximum distance: \(filter.maxMiles.formatted()) mi") {
                            Slider(value: $filter.maxMiles, in: 1...15, step: 0.5)
                        }
                        Section("Maximum elevation gain: \(Int(filter.maxElevation)) ft") {
                            Slider(value: $filter.maxElevation, in: 0...5000, step: 100)
                        }
                        Toggle("Pet-friendly", isOn: $filter.dogsOnly)
                        Toggle("Accessible", isOn: $filter.accessibleOnly)
                        Picker("Minimum rating", selection: $filter.minimumRating) {
                            Text("Any").tag(0.0); Text("4+").tag(4.0); Text("4.5+").tag(4.5); Text("4.8+").tag(4.8)
                        }
                        Button("Reset Filters") {
                            let query = filter.query; filter = TrailFilter(); filter.query = query
                        }
                    }.navigationTitle("Trail filters").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { filtersOpen = false } } }
                }.presentationDetents([.large])
            }
    }
}

struct TrailDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let trail: Trail
    @State private var planning = false
    @State private var startNotice = false
    var coordinate: CLLocationCoordinate2D { .init(latitude: trail.latitude, longitude: trail.longitude) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                BundledPhoto(name: trail.image).frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .overlay(alignment: .bottomTrailing) { Text("Illustrative sample photo").font(.caption2).padding(8).background(.ultraThinMaterial, in: Capsule()).padding(12) }
                VStack(alignment: .leading, spacing: 8) {
                    Text(trail.name).font(.largeTitle.bold()).foregroundStyle(RhoveTheme.forest)
                    Label(trail.park + " · " + trail.city, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
                    HStack { Pill(text: trail.difficulty.rawValue); Pill(text: "\(trail.miles.formatted()) mi"); Pill(text: "+\(trail.elevationFeet) ft") }
                }
                Text(trail.summary)
                HStack {
                    Label(trail.dogsAllowed ? "Dogs allowed (demo)" : "No dogs (demo)", systemImage: "pawprint")
                    Spacer()
                    Label("\(trail.rating.formatted())", systemImage: "star.fill")
                }.font(.subheadline).foregroundStyle(RhoveTheme.forest)
                Text(trail.accessible ? "Accessibility: sample accessible option" : "Accessibility: sample uneven terrain")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    if store.isInterested(trail.id) { store.removeInterested(trail.id) }
                    else { store.addInterested(trail.id) }
                } label: {
                    Label(store.isInterested(trail.id) ? "In Interested · tap to remove" : "Add to Interested",
                          systemImage: store.isInterested(trail.id) ? "bookmark.fill" : "bookmark")
                        .frame(maxWidth: .infinity).padding().background(.white, in: RoundedRectangle(cornerRadius: 16))
                }
                PrimaryButton(title: store.isPlanned(trail.id) ? "Edit Hike Plan" : "Plan Hike", symbol: "calendar.badge.plus") { planning = true }
                section("Before you go", symbol: "exclamationmark.bubble") {
                    Text(HikeSafety.noNightHikes).fontWeight(.semibold)
                    Text("Plan Hike compares your estimated return with sunset and the earliest closing time you enter. Review weather and equipment again at Start Hike.").font(.subheadline)
                    Text("Community conditions aren't connected yet.").fontWeight(.medium)
                    Text("No reports does not mean a trail is clear. Live weather and official alerts, including coastal hazards, are not connected yet.").font(.subheadline).foregroundStyle(.secondary)
                }
                section("Getting there", symbol: "car") {
                    Text(trail.parking)
                    Map(initialPosition: .region(MKCoordinateRegion(center: coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)))) {
                        Marker(trail.park, coordinate: coordinate)
                    }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 16))
                    Text("Approximate park location, not a verified trailhead or route.").font(.caption).foregroundStyle(.secondary)
                    Button("Open park in Apple Maps") {
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
                        item.name = trail.park
                        item.openInMaps()
                    }
                }
                section("Timing & crowds", symbol: "clock") {
                    Text("Choose a start time in Plan Hike to review estimated daylight and closing-time margins.")
                    Text("Crowd estimates and verified park hours aren't available. Weather must be checked separately.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Start Hike · preview safety notice") { startNotice = true }.frame(maxWidth: .infinity)
                Text(DemoData.fixtureNotice).font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }.background(RhoveTheme.cream).navigationTitle("Explore hike").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $planning) { PlanHikeView(trail: trail) }
            .sheet(isPresented: $startNotice) { StartHikeSafetyView(trail: trail) }
    }
    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(RhoveTheme.forest)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct PlanHikeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let trail: Trail
    @State private var scheduled = false
    @State private var date = Date().addingTimeInterval(86400)
    @State private var preparation = HikePreparation()
    @State private var closingKnown = false
    @State private var closingTime = Date()
    @State private var confirmTiming = false
    @State private var loaded = false
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = HikeSafety.trailTimeZone; return calendar
    }
    private var draftPreparation: HikePreparation {
        HikePreparation(extraMinutes: preparation.extraMinutes, closingTime: scheduled && closingKnown ? closingTime : nil)
    }
    private var assessment: TimingAssessment {
        HikeSafety.assess(start: date,
            durationMinutes: HikeDuration.minutes(for: trail, extraMinutes: preparation.extraMinutes),
            daylight: SolarEstimate.daylight(on: date, latitude: trail.latitude,
                longitude: trail.longitude, timeZone: HikeSafety.trailTimeZone),
            closing: draftPreparation.closingTime, timeZone: HikeSafety.trailTimeZone)
    }
    private func save() {
        store.plan(trail.id, date: scheduled ? date : nil, preparation: draftPreparation)
        if store.storageError == nil { dismiss() }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TrailRow(trail: trail)
                    Text("Keep it for someday, or choose a date. You can change this later.").foregroundStyle(.secondary)
                }
                Section("Optional schedule") {
                    Toggle("Choose a date & time", isOn: $scheduled)
                    if scheduled {
                        DatePicker("Hike date", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        Text("Times are local to the California trail (Pacific time).").font(.caption)
                    }
                    else { Label("Someday · no date set", systemImage: "sun.horizon") }
                }
                Section {
                    Text("Saving a plan does not mean its timing or conditions are suitable. Review the checks below before going.").font(.footnote)
                    PrimaryButton(title: "Save to Future Hikes", symbol: "checkmark") {
                        if scheduled && assessment.needsTimingReview { confirmTiming = true }
                        else { save() }
                    }
                }
                Section("Allow time to get back") {
                    Stepper("Extra stops / viewing: \(preparation.extraMinutes) min",
                            value: $preparation.extraMinutes, in: 0...240, step: 15)
                    Text("Add time for breaks, sunset views and group needs. The estimate already includes the full route and a 30-minute reserve.").font(.caption)
                    if scheduled {
                        Toggle("I checked the earliest closing time", isOn: $closingKnown)
                        if closingKnown {
                            DatePicker("Earliest closing", selection: $closingTime, displayedComponents: .hourAndMinute)
                        }
                        Text("Check official park, trail and parking-gate hours for this date. Enter the earliest of them. Live hours are not connected; your entry is not verified by Rhove.").font(.caption)
                    }
                }
                if scheduled { SafetyReviewSections(trail: trail, start: date, preparation: draftPreparation) }
                else {
                    Section("Before you choose a date") {
                        Text(HikeSafety.noNightHikes)
                        Text("Choose a date and time to compare your return with sunset and closing time. Weather and official alerts still need checking before the hike.")
                    }
                }
            }.navigationTitle("Plan hike").navigationBarTitleDisplayMode(.inline)
                .environment(\.timeZone, HikeSafety.trailTimeZone)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
                .onAppear {
                    guard !loaded else { return }
                    if let existing = store.profile?.planned.first(where: { $0.trailID == trail.id }) {
                        if let scheduledAt = existing.scheduledAt { scheduled = true; date = scheduledAt }
                        preparation = existing.preparation ?? HikePreparation()
                    }
                    closingKnown = preparation.closingTime != nil
                    closingTime = preparation.closingTime ?? calendar.date(bySettingHour: 17, minute: 0, second: 0, of: date)!
                    loaded = true
                }
                .onChange(of: date) { old, new in
                    guard loaded, !calendar.isDate(old, inSameDayAs: new),
                          !calendar.isDate(closingTime, inSameDayAs: new) else { return }
                    closingKnown = false
                    closingTime = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: new)!
                }
                .alert(assessment.exceedsLimit ? "Choose daylight and open hours" : "This timing is cutting it close", isPresented: $confirmTiming) {
                    Button("Change Time", role: .cancel) { }
                    Button(assessment.exceedsLimit ? "Keep plan to revise" : "Save with timing warning") { save() }
                } message: {
                    Text(assessment.issues.filter { $0.needsTimingReview }.map(\.message).joined(separator: "\n\n")
                         + "\n\nReview lighting for every person, charged batteries, warm layers and rain protection. Equipment does not remove these risks.")
                }
        }
    }
}
