import AppKit
import SwiftUI

@MainActor
final class ImportAudioWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show(
        fileURL: URL,
        onConfirm: @escaping @MainActor (URL, String) async throws -> Void
    ) {
        let rootView = ImportAudioView(
            fileURL: fileURL,
            onCancel: { [weak self] in
                self?.close()
            },
            onConfirm: { [weak self] notes in
                try await onConfirm(fileURL, notes)
                self?.close()
            }
        )

        if let existing = window {
            existing.contentView = NSHostingView(rootView: rootView)
        } else {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 380),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Import Audio Recording"
            window.contentView = NSHostingView(rootView: rootView)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }

        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }
}
