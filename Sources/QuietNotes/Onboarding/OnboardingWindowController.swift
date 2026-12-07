import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 540),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "QuietNotes Setup"
            window.contentView = NSHostingView(
                rootView: OnboardingView { [weak self] in
                    self?.close()
                }
            )
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        } else {
            // Recreate rootView so reopening Setup Wizard always starts fresh at step 1.
            window?.contentView = NSHostingView(
                rootView: OnboardingView { [weak self] in
                    self?.close()
                }
            )
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if SettingsStore.shared.vaultFolder != nil {
            SettingsStore.shared.hasCompletedOnboarding = true
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
}
