import Foundation
import CoreGraphics
import AppKit

/// ScreenCaptureKit's system-audio capture is gated behind the same TCC
/// permission as screen recording, even when no video is ever read —
/// spec: audio-capture "OS permission handling" requires a clear in-app
/// explanation rather than a bare OS dialog with no context.
enum AudioPermissions {
    static func isScreenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Triggers the system permission prompt. Returns whether access is
    /// granted immediately after — on first request macOS shows its
    /// dialog synchronously; on a later call (already denied) this
    /// returns false without re-prompting, since macOS only asks once.
    @discardableResult
    static func requestScreenRecordingAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Opens System Settings > Privacy & Security > Screen Recording,
    /// used when the user has previously denied access and macOS will no
    /// longer show its own prompt.
    static func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
