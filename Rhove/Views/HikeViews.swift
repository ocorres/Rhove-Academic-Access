import SwiftUI
import MapKit

private func clock(_ seconds: TimeInterval) -> String {
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
private func miles(_ meters: Double) -> String { String(format: "%.2f mi", meters / PreferencesRow.metersPerMile) }

/// The route, drawn as separate lines so pauses aren't joined up.
struct RouteMap: View {
    struct Line: Identifiable { var id: Int; var points: [CLLocationCoordinate2D] }
    let lines: [Line]
    init(_ points: [(segment: Int, latitude: Double, longitude: Double)]) {
        lines = Dictionary(grouping: points, by: \.segment).sorted { $0.key < $1.key }.map { key, value in
            Line(id: key, points: value.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
        }
    }
    var body: some View {
        if lines.isEmpty { Text("No route was recorded.").foregroundStyle(.secondary) }
        else {
            Map {
                ForEach(lines) { MapPolyline(coordinates: $0.points).stroke(RhoveTheme.copper, lineWidth: 5) }
                if let start = lines.first?.points.first { Marker("Start", coordinate: start) }
            }.frame(height: 240).clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}

extension HikeSession {
    var mapPoints: [(segment: Int, latitude: Double, longitude: Double)] {
        points.map { ($0.segment, $0.fix.latitude, $0.fix.longitude) }
    }
}

/// TC-F5: the hike in progress, then its summary.
struct ActiveHikeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var recorder: HikeRecorder
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false
    var body: some View {
        List {
            if let hike = recorder.session {
                Section {
                    Text(store.trail(hike.trailID)?.name ?? "Hike").font(.title2.bold())
                    Text(clock(recorder.activeSeconds)).font(.system(size: 54, weight: .bold).monospacedDigit())
                        .accessibilityIdentifier("hike.timer")
                    LabeledContent("Distance", value: miles(hike.distanceMeters))
                    LabeledContent("Climb", value: "\(Int(hike.ascentMeters * 3.28084)) ft")
                    if hike.state == .paused { Label("Paused", systemImage: "pause.circle") }
                    if recorder.signalLost {
                        Label("GPS signal lost", systemImage: "location.slash").foregroundStyle(RhoveTheme.clay)
                        Text("The timer is still running.").font(.caption)
                    }
                }
                Section { RouteMap(hike.mapPoints) }
                Section {
                    if hike.state == .completed {
                        Button("Save Hike") { if store.saveHike(hike) { recorder.clear(); dismiss() } }.bold()
                        Button("Discard", role: .destructive) { confirmDiscard = true }
                    } else {
                        if hike.state == .active { Button("Pause") { recorder.pause() } }
                        else { Button("Resume") { recorder.resume() } }
                        Button("Stop", role: .destructive) { recorder.stop() }
                    }
                }
            } else { Text("No hike in progress.") }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle(recorder.session?.state == .completed ? "Hike summary" : "Your hike").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Discard this hike? It can't be recovered.", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { recorder.clear(); dismiss() }
            }
            .locationPrompt(recorder)
    }
}

/// Stays visible while a hike is in progress.
struct HikeBanner: View {
    @EnvironmentObject var recorder: HikeRecorder
    let open: () -> Void
    var body: some View {
        if let hike = recorder.session {
            Button(action: open) {
                HStack {
                    Image(systemName: "figure.hiking")
                    Text(hike.state == .completed ? "Finish saving your hike" : hike.state == .paused ? "Hike paused" : "Hike in progress")
                    Spacer()
                    Text(clock(recorder.activeSeconds)).monospacedDigit()
                }.font(.subheadline.bold()).padding(12).foregroundStyle(RhoveTheme.pine).background(RhoveTheme.copper)
            }.buttonStyle(.plain).accessibilityIdentifier("hike.banner")
        }
    }
}

private struct LocationPrompt: ViewModifier {
    @ObservedObject var recorder: HikeRecorder
    @Environment(\.openURL) private var openURL
    func body(content: Content) -> some View {
        content.alert("Rove needs your location to track hikes", isPresented: $recorder.needsPermission) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("Cancel", role: .cancel) { }
        }
    }
}
extension View {
    func locationPrompt(_ recorder: HikeRecorder) -> some View { modifier(LocationPrompt(recorder: recorder)) }
}

struct MyHikesView: View {
    @EnvironmentObject var store: AppStore
    @State private var server: [ServerHike] = []
    @State private var problem: String?
    private var elsewhere: [ServerHike] { server.filter { h in !store.hikes.contains { $0.id == h.id } } }
    var body: some View {
        List {
            if store.hikes.isEmpty && elsewhere.isEmpty { Text("No hikes yet.").foregroundStyle(.secondary) }
            ForEach(store.hikes) { hike in
                NavigationLink {
                    HikeSummaryView(trailID: hike.trailID, date: hike.startedAt, seconds: hike.activeSeconds(at: hike.endedAt ?? hike.startedAt),
                                    meters: hike.distanceMeters, ascent: hike.ascentMeters, local: hike, serverID: nil)
                } label: { row(hike.trailID, hike.startedAt, hike.activeSeconds(at: hike.endedAt ?? hike.startedAt), hike.distanceMeters) }
            }
            ForEach(elsewhere) { hike in
                NavigationLink {
                    HikeSummaryView(trailID: hike.trailId, date: hike.startedAt, seconds: hike.activeSeconds,
                                    meters: hike.distanceM, ascent: hike.ascentM, local: nil, serverID: hike.id)
                } label: { row(hike.trailId, hike.startedAt, hike.activeSeconds, hike.distanceM) }
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream).navigationTitle("My Hikes").navigationBarTitleDisplayMode(.inline)
            .task { await load() }.refreshable { await load() }
    }
    private func load() async {
        guard store.isCloud else { return }
        do { server = try await store.call { client, _, token in try await client.hikes(token: token) }; problem = nil }
        catch { problem = store.message(for: error) }
    }
    private func row(_ trail: String, _ date: Date, _ seconds: TimeInterval, _ meters: Double) -> some View {
        VStack(alignment: .leading) {
            Text(store.trail(trail)?.name ?? "Hike").font(.headline)
            Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
            Text("\(clock(seconds)) · \(miles(meters))").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct HikeSummaryView: View {
    @EnvironmentObject var store: AppStore
    let trailID: String
    let date: Date
    let seconds: TimeInterval
    let meters: Double
    let ascent: Double
    let local: HikeSession?
    let serverID: UUID?
    @State private var points: [ServerPoint]?
    @State private var problem: String?
    var body: some View {
        List {
            Section {
                Text(store.trail(trailID)?.name ?? "Hike").font(.title2.bold())
                LabeledContent("Date", value: date.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Time", value: clock(seconds))
                LabeledContent("Distance", value: miles(meters))
                LabeledContent("Climb", value: "\(Int(ascent * 3.28084)) ft")
            }
            Section {
                if let local { RouteMap(local.mapPoints) }
                else if let points { RouteMap(points.map { ($0.segment, $0.latitude, $0.longitude) }) }
                else if let problem { Text(problem).foregroundStyle(.red) }
                else { ProgressView() }
            }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream).navigationTitle("Hike summary").navigationBarTitleDisplayMode(.inline)
            .task {
                guard let serverID, points == nil else { return }
                do { points = try await store.call { client, _, token in try await client.hikePoints(serverID, token: token) } }
                catch { problem = store.message(for: error) }
            }
    }
}
