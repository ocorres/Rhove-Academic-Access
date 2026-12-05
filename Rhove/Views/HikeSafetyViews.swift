import SwiftUI

struct SafetyReviewSections: View {
    let trail: Trail
    let start: Date
    let preparation: HikePreparation
    var daylightOverride: DaylightWindow? = nil
    var weather = HikeWeatherAssessment(forecastAvailable: false, notices: [], conditions: [])
    var isExample = false

    private var duration: Int? { HikeDuration.minutes(for: trail, extraMinutes: preparation.extraMinutes) }
    private var daylight: DaylightWindow? {
        daylightOverride ?? SolarEstimate.daylight(on: start, latitude: trail.latitude,
            longitude: trail.longitude, timeZone: HikeSafety.trailTimeZone)
    }
    private var timing: TimingAssessment {
        HikeSafety.assess(start: start, durationMinutes: duration, daylight: daylight,
                         closing: preparation.closingTime, timeZone: HikeSafety.trailTimeZone)
    }
    private func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium; formatter.timeStyle = .short
        formatter.timeZone = HikeSafety.trailTimeZone
        return formatter.string(from: date) + " " + (HikeSafety.trailTimeZone.abbreviation(for: date) ?? "")
    }

    var body: some View {
        Section("Daylight & closing time") {
            Text(HikeSafety.noNightHikes).fontWeight(.semibold)
            LabeledContent("Start", value: time(start))
            if let duration {
                LabeledContent("Estimated whole outing", value: "\(duration / 60) hr \(duration % 60) min")
            }
            if let finish = timing.estimatedFinish { LabeledContent("Estimated return", value: time(finish)) }
            if let daylight {
                LabeledContent(isExample ? "Example sunrise" : "Approximate sunrise", value: time(daylight.sunrise))
                LabeledContent(isExample ? "Example sunset" : "Approximate sunset", value: time(daylight.sunset))
            }
            if let closing = preparation.closingTime {
                LabeledContent(isExample ? "Example earliest closing" : "Closing time you entered", value: time(closing))
            }
            ForEach(timing.issues) { issue in
                Label(issue.message, systemImage: issue.needsTimingReview ? "exclamationmark.triangle.fill" : "questionmark.circle")
                    .foregroundStyle(issue.needsTimingReview ? RhoveTheme.clay : Color.secondary)
                    .accessibilityIdentifier("safety." + issue.rawValue)
            }
            if let startBy = timing.suggestedStartBy, timing.needsTimingReview {
                Text("To leave a 60-minute margin, start by \(time(startBy)), or shorten the outing. Recheck conditions before going.")
            }
            Text("Estimate uses the full route mileage, difficulty and ascent, plus 30 minutes for stops and delays and any extra time you add. Actual time can be longer. Trees, terrain and weather can reduce usable light before sunset.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Weather & official notices") {
            if isExample { Text("ILLUSTRATIVE EXAMPLE — not a current forecast or warning.").font(.caption.bold()) }
            if !weather.forecastAvailable {
                Label("Weather unavailable — check the forecast and official alerts before going.", systemImage: "cloud.bolt")
                    .accessibilityIdentifier("safety.weatherUnavailable")
                Text("No current weather or alerts have been fetched for this hike. Missing or outdated information does not mean there are no hazards.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(weather.notices) { notice in
                VStack(alignment: .leading, spacing: 8) {
                    Label(notice.title, systemImage: "exclamationmark.triangle.fill").font(.headline)
                    Text(notice.instruction)
                    Text("\(notice.source) · \(time(notice.startsAt)) – \(time(notice.endsAt))").font(.caption)
                    Link("Source & safety guidance", destination: notice.sourceURL)
                }.foregroundStyle(RhoveTheme.clay).accessibilityIdentifier("safety.notice." + notice.id)
            }
            if weather.conditions.contains(.rain) { Text("Rain is in this example forecast. Pack rain protection and reassess slippery surfaces and water crossings.") }
            if weather.conditions.contains(.cold) || weather.conditions.contains(.wind) {
                Text("Cold or wind is in this example forecast. Add insulation and wind protection; reconsider exposed routes.")
            }
            if weather.conditions.contains(.heat) { Text("Heat is in this example forecast. Reconsider the timing, exposure and water needs.") }
            if let url = URL(string: "https://forecast.weather.gov/MapClick.php?lat=\(trail.latitude)&lon=\(trail.longitude)") {
                Link("Check NWS near the approximate park location", destination: url)
            }
            Text("Live weather, route-specific alerts and notification delivery are pending. Check posted park closures as well.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section(timing.needsTimingReview ? "Before cutting it close" : "Pack for changing conditions") {
            if timing.needsTimingReview {
                Text("Staying for sunset views? Include viewing time AND the return trip. Prefer an earlier start or shorter route.").fontWeight(.semibold)
            }
            ForEach(HikeSafety.equipment, id: \.self) { Text($0) }
            Text("Equipment is backup for delays. It does not make night hiking, hazardous conditions or entry after closing a recommended plan.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct StartHikeSafetyView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var recorder: HikeRecorder
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var scenePhase
    let trail: Trail
    @State private var now = Date()
    private var preparation: HikePreparation {
        store.profile?.planned.first { $0.trailID == trail.id }?.preparation ?? HikePreparation()
    }
    var body: some View {
        NavigationStack {
            if recorder.session != nil {
                ActiveHikeView().toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
            } else { safetyCheck }
        }
    }
    private var safetyCheck: some View {
            List {
                Section {
                    Text(trail.name).font(.title2.bold())
                    Text("Review these checks using your actual start time, even if you reviewed the plan earlier.")
                    Button("Recheck start time") { now = Date() }
                }
                SafetyReviewSections(trail: trail, start: now, preparation: preparation)
                Section("Safety first") { Text(DemoData.safetyNotice) }
                Section {
                    PrimaryButton(title: "Start Recording", symbol: "record.circle") {
                        if let owner = store.profile?.id { recorder.start(trailID: trail.id, owner: owner) }
                    }.accessibilityIdentifier("hike.start")
                    Text("Rhove records your route, time and distance, even when your phone is locked.").font(.caption)
                }
            }.navigationTitle("Before you start").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
                .onAppear { now = Date() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { now = Date() } }
                .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
                .locationPrompt(recorder)
    }
}

struct PlanTimingLabel: View {
    let trail: Trail
    let plan: PlannedHike
    var body: some View {
        if let start = plan.scheduledAt {
            let preparation = plan.preparation ?? HikePreparation()
            let timing = HikeSafety.assess(start: start,
                durationMinutes: HikeDuration.minutes(for: trail, extraMinutes: preparation.extraMinutes),
                daylight: SolarEstimate.daylight(on: start, latitude: trail.latitude,
                    longitude: trail.longitude, timeZone: HikeSafety.trailTimeZone),
                closing: preparation.closingTime, timeZone: HikeSafety.trailTimeZone)
            Label(timing.needsTimingReview ? "Timing needs review · check your plan" : "Check weather and closing hours before going",
                  systemImage: timing.needsTimingReview ? "exclamationmark.triangle" : "info.circle")
                .font(.caption).foregroundStyle(timing.needsTimingReview ? RhoveTheme.clay : Color.secondary)
        }
    }
}

enum SafetyExample: String, CaseIterable, Identifiable {
    case sunset = "Near sunset", night = "After sunset", closing = "Closing first"
    case coastal = "Coastal warning", unavailable = "Weather unavailable"
    var id: String { rawValue }
}

struct SafetyExamplesView: View {
    @State private var example: SafetyExample = .sunset
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = HikeSafety.trailTimeZone; return calendar
    }
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }
    private var start: Date {
        switch example {
        case .sunset, .closing: return at(15, 30)
        case .night: return at(17)
        default: return at(10)
        }
    }
    private var trail: Trail {
        Trail(id: "safety-example", name: "Illustrative safety scenario", city: "Example only",
              park: "Not a real trail alert", miles: 1, elevationFeet: 0, difficulty: .easy,
              dogsAllowed: false, accessible: false, rating: 0, latitude: 37, longitude: -122,
              image: "forest", summary: "", parking: "", tags: [])
    }
    private var weather: HikeWeatherAssessment {
        guard example == .coastal else { return .init(forecastAvailable: false, notices: [], conditions: []) }
        let notice = HikeWeatherNotice(id: "coastal-example", hazard: .sneakerWaves,
            title: "Example: sneaker-wave danger on coastal trails",
            instruction: "Avoid exposed beaches, shoreline rocks and driftwood. Sneaker waves can reach far beyond the usual surf. Choose an inland route and follow official closure and evacuation instructions.",
            source: "Illustrative notice · NWS safety guidance linked below",
            sourceURL: URL(string: "https://www.weather.gov/safety/sneaker-waves")!,
            areaIDs: ["example-coast"], startsAt: at(9), endsAt: at(18))
        let snapshot = HikeWeatherSnapshot(checkedAt: at(10), forecastStart: at(9), forecastEnd: at(18),
            conditions: [.rain, .wind, .cold], notices: [notice])
        return HikeWeatherRules.assess(snapshot, areaIDs: ["example-coast"], coastal: true,
            start: start, finish: start.addingTimeInterval(3600), now: at(10))
    }
    var body: some View {
        List {
            Section {
                Text("Safety examples").font(.title2.bold())
                Text("These invented times and conditions demonstrate the warnings. They do not describe any real trail, current weather or live notification.")
                Picker("Scenario", selection: $example) {
                    ForEach(SafetyExample.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu).accessibilityIdentifier("safety.examplePicker")
            }
            SafetyReviewSections(trail: trail, start: start,
                preparation: HikePreparation(closingTime: example == .closing ? at(16) : at(18)),
                daylightOverride: DaylightWindow(sunrise: at(7), sunset: example == .closing ? at(19) : at(17)),
                weather: weather, isExample: true)
        }.navigationTitle("Safety examples").navigationBarTitleDisplayMode(.inline)
    }
}
