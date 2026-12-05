import SwiftUI
import UIKit
import Network
import UserNotifications

/// Watches for lost connections ("You are offline.", TC-F3-06).
@MainActor
final class Connectivity: ObservableObject {
    @Published private(set) var offline = false
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let lost = path.status != .satisfied
            Task { @MainActor [weak self] in self?.offline = lost }
        }
        monitor.start(queue: DispatchQueue(label: "rhove.connectivity"))
    }
}

/// New-message alerts while Rhove is running (TC-F7-02). Alerts for a closed app need Apple's paid push service.
final class MessageAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MessageAlerts()
    func activate() { UNUserNotificationCenter.current().delegate = self }
    func askPermission() { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    func show(_ message: ChatMessage) {
        let content = UNMutableNotificationContent()
        content.title = "New Rhove message"
        content.body = message.body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: message.id.uuidString, content: content, trigger: nil))
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

/// Notices touches anywhere in the window, without interfering with them, for the idle logout (TC-F12-02).
struct ActivityWatcher: UIViewRepresentable {
    let onTouch: () -> Void
    final class Watcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        var onTouch: () -> Void = { }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            onTouch()
            state = .failed
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    final class Host: UIView {
        let watcher = Watcher(target: nil, action: nil)
        override func didMoveToWindow() {
            super.didMoveToWindow()
            watcher.view?.removeGestureRecognizer(watcher)
            watcher.cancelsTouchesInView = false
            watcher.delegate = watcher
            window?.addGestureRecognizer(watcher)
        }
    }
    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.isUserInteractionEnabled = false
        host.watcher.onTouch = onTouch
        return host
    }
    func updateUIView(_ host: Host, context: Context) { host.watcher.onTouch = onTouch }
}
