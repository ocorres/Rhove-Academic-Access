import Foundation
import CoreLocation

/// Records a hike with GPS (FR014-FR016). Progress is saved to a file as it happens, so a dead battery
/// loses at most a few seconds (TC-F5-07).
@MainActor
final class HikeRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    private struct Saved: Codable { var session: HikeSession; var checkpoint: Date }

    @Published private(set) var session: HikeSession?
    @Published private(set) var now = Date()
    @Published private(set) var signalLost = false
    @Published var needsPermission = false
    /// Set when an unfinished hike was found at launch.
    @Published var offerRecovery = false

    private let manager = CLLocationManager()
    private var timer: Timer?
    private var lastFix = Date()
    private var lastSave = Date.distantPast
    private var waitingToStart: (trailID: String, owner: UUID)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
    }

    var isRecording: Bool { session != nil && session?.state != .completed }
    var activeSeconds: TimeInterval { session?.activeSeconds(at: now) ?? 0 }

    private func file(_ owner: UUID) -> URL { URL.documentsDirectory.appendingPathComponent("active-hike-\(owner.uuidString).json") }

    /// Finds a hike this hiker didn't finish. Time after the last save isn't counted.
    func load(owner: UUID) {
        guard session?.ownerID != owner else { return }
        suspend()
        guard let data = try? Data(contentsOf: file(owner)), var saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        if saved.session.state == .active {
            let last = saved.session.points.last?.fix.observedAt ?? saved.session.startedAt
            saved.session.pause(at: max(saved.checkpoint, saved.session.lastTransitionAt, last))
        }
        session = saved.session
        now = Date()
        save()
        offerRecovery = true
    }

    /// Stops recording when someone logs out; the hike waits for their next login.
    func suspend() {
        if session?.state == .active { session?.pause(at: moment) }
        save()
        stopUpdates()
        session = nil
        offerRecovery = false
        waitingToStart = nil
    }

    func start(trailID: String, owner: UUID) {
        guard session == nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingToStart = (trailID, owner)
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            now = Date()
            session = HikeSession(ownerID: owner, trailID: trailID, startedAt: now)
            save()
            startUpdates()
        default:
            needsPermission = true
        }
    }

    func pause() { if session?.pause(at: moment) == true { stopUpdates(); save() } }

    func resume() {
        guard manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse else {
            needsPermission = true
            return
        }
        offerRecovery = false
        if session?.resume(at: moment) == true { startUpdates(); save() }
    }

    /// Ends the hike. It stays here until the hiker saves or discards it.
    func stop() { if session?.finish(at: moment) == true { stopUpdates(); save() } }

    func clear() {
        stopUpdates()
        if let owner = session?.ownerID { try? FileManager.default.removeItem(at: file(owner)) }
        session = nil
        offerRecovery = false
    }

    /// Never earlier than what was already recorded, even if the phone's clock moves back.
    private var moment: Date {
        guard let session else { return Date() }
        return max(Date(), session.lastTransitionAt, session.points.last?.fix.observedAt ?? session.startedAt)
    }

    private func save() {
        guard let session, let data = try? JSONEncoder().encode(Saved(session: session, checkpoint: Date())) else { return }
        try? data.write(to: file(session.ownerID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        lastSave = Date()
    }

    private func startUpdates() {
        lastFix = Date()
        signalLost = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopUpdates() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        timer?.invalidate()
        timer = nil
        now = Date()
        signalLost = false
    }

    private func tick() {
        now = Date()
        signalLost = now.timeIntervalSince(lastFix) > 20
        if now.timeIntervalSince(lastSave) >= 10 { save() }
    }

    private func receive(_ locations: [CLLocation]) {
        guard session?.state == .active else { return }
        for location in locations {
            let fix = GPSFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                             observedAt: location.timestamp, horizontalAccuracyMeters: location.horizontalAccuracy,
                             altitudeMeters: location.altitude, verticalAccuracyMeters: location.verticalAccuracy)
            switch session?.record(fix, receivedAt: Date()) {
            case .recorded, .stationary: lastFix = Date()
            default: break
            }
        }
        // A suspended app may wake only for locations, so save here as well as on the timer.
        if Date().timeIntervalSince(lastSave) >= 10 { save() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { receive(locations) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            let status = self.manager.authorizationStatus
            guard status != .notDetermined else { return }
            if let waiting = waitingToStart {
                waitingToStart = nil
                start(trailID: waiting.trailID, owner: waiting.owner)
            } else if status == .denied || status == .restricted, session?.state == .active {
                pause()
                needsPermission = true
            }
        }
    }
}

/// One location for buddy matching, rounded to about a kilometer before it leaves the phone.
enum ApproximateLocation {
    @MainActor
    static func current() async -> (latitude: Double, longitude: Double)? {
        let manager = CLLocationManager()
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
            for _ in 0..<60 where manager.authorizationStatus == .notDetermined {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else { return nil }
        manager.startUpdatingLocation()
        defer { manager.stopUpdatingLocation() }
        for _ in 0..<20 {
            if let place = manager.location?.coordinate {
                return ((place.latitude * 100).rounded() / 100, (place.longitude * 100).rounded() / 100)
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return nil
    }
}
