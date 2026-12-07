import AppKit
import Foundation
import Sparkle

/// Wraps Sparkle 2's `SPUStandardUpdaterController` so OTA updates are
/// automatically active inside packaged `.app` bundles while remaining
/// a harmless no-op in `swift run` / `swift test`.
@MainActor
final class UpdateManager: NSObject {
    static let shared = UpdateManager()

    private let updaterController: SPUStandardUpdaterController?

    init(bundle: Bundle = .main) {
        let isAppBundle = bundle.bundleURL.pathExtension == "app"
        let hasFeed = (bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let hasPublicKey = (bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false

        if isAppBundle && hasFeed && hasPublicKey {
            self.updaterController = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
        } else {
            self.updaterController = nil
        }
        super.init()
    }

    var isAvailable: Bool {
        updaterController != nil
    }

    var automaticallyChecksForUpdates: Bool {
        get { updaterController?.updater.automaticallyChecksForUpdates ?? false }
        set { updaterController?.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        guard let updaterController else { return }
        // Accessory-policy (menu bar) apps need explicit activation so
        // Sparkle's update dialog comes to the foreground.
        NSApp.activate(ignoringOtherApps: true)
        updaterController.checkForUpdates(nil)
    }

    static func versionDisplay(for bundle: Bundle = .main) -> String {
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short) (\(build))"
    }
}
