import Foundation
import UserNotifications

/// Thin seam over `UNUserNotificationCenter` so tests can verify what
/// `CompletionNotifier` requests without touching the real, sandboxed
/// notification center — mirrors how `GroqTranscriptionClient` injects
/// `URLSession` rather than always hitting the network directly.
protocol NotificationPoster {
    func requestAuthorization(options: UNAuthorizationOptions, completionHandler: @escaping @Sendable (Bool, Error?) -> Void)
    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable (Error?) -> Void)?)
}

extension UNUserNotificationCenter: NotificationPoster {}

/// Posts a banner + the standard system sound when a recording session
/// reaches a terminal stage — `.exported` or `.failed`. Every other stage
/// (`.recording`/`.transcribing`/`.summarizing`/`.exporting`) is silent;
/// this is deliberately a completion/error signal, not a general
/// progress-notification system, and there is no icon-blinking (dock
/// bounce doesn't apply to an accessory-policy app anyway).
struct CompletionNotifier {
    private let center: NotificationPoster

    init(center: NotificationPoster = UNUserNotificationCenter.current()) {
        self.center = center
    }

    /// Requests permission to show alerts/sounds. Call once at launch —
    /// if the user declines, `notify(for:)` below still runs but
    /// `UNUserNotificationCenter` silently drops the banner, so there is
    /// nothing further to branch on here.
    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notify(for stage: SessionStage) {
        let content = UNMutableNotificationContent()
        content.sound = .default

        switch stage {
        case .exported(let notePath):
            content.title = "Meeting notes ready"
            content.body = notePath.lastPathComponent
        case .failed(let failedStage, let message):
            content.title = "Recording failed (\(failedStage.rawValue))"
            content.body = message
        case .recording, .transcribing, .summarizing, .exporting:
            return
        }

        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request, withCompletionHandler: nil)
    }
}
