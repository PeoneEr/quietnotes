import AppKit
import SwiftUI

/// Owns the floating notes panel shown while a recording is in progress —
/// spec: realtime-notebook "Notes panel lifecycle tied to recording",
/// "Panel does not steal focus". `MenuBarController` shows/hides this from
/// `startRecording()`/`stopRecording()`, symmetric with how it starts/stops
/// the duration timer.
@MainActor
final class NotebookPanelController {
    private var panel: NSPanel?

    /// Whether the panel is currently shown — spec: realtime-notebook
    /// "Manual panel toggle via hotkey" needs this to decide whether a
    /// hotkey press should show or hide it. `false` before the panel is
    /// ever created (`makePanel()` is lazy, on first `show(for:)`).
    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Debounced disk save so a keystroke doesn't trigger a write on every
    /// character — see design.md "Persistence: debounced save through the
    /// existing persistRecentSessions() path". Wired by `MenuBarController`
    /// to its existing `persistRecentSessions()`.
    var onSave: () -> Void = {}
    private var debounceTimer: Timer?
    private let debounceInterval: TimeInterval = 3

    /// Shows the panel for `session`, creating it on first use.
    /// `orderFront(nil)` on a panel created with `.nonactivatingPanel`
    /// shows the window without changing the app's key/main window or
    /// calling `NSApp.activate` — that's what keeps it from stealing
    /// keyboard focus from whatever app (e.g. a call) the user was in
    /// (spec: "Panel does not steal focus").
    func show(for session: RecordingSession) {
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.contentView = makeContentView(for: session)
        panel.orderFront(nil)
    }

    /// Hides the panel and drops any pending debounced save — the caller
    /// (`MenuBarController.stopRecording()`) already calls
    /// `persistRecentSessions()` itself right after this, so nothing is
    /// lost.
    func hide() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 260),
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Meeting Notes"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // Without an elevated level, this panel sits at the same `.normal`
        // level as every other window and stays visually behind whatever
        // app is actually active (e.g. Zoom/Meet) — `orderFront(nil)` alone
        // only reorders it among windows at that same level, it doesn't
        // rise above the frontmost app. `.floating` is what actually makes
        // it appear on top without activating QuietNotes (spec:
        // realtime-notebook "Panel does not steal focus" — the panel must
        // *appear*, not just avoid taking focus).
        panel.level = .floating
        // Persists position/size across app runs by name, like a normal
        // window, so the panel opens where the user last left it instead
        // of jumping around (see design.md Risks/Trade-offs).
        panel.setFrameAutosaveName("QuietNotesNotebookPanel")
        return panel
    }

    private func makeContentView(for session: RecordingSession) -> NSView {
        let binding = Binding<String>(
            get: { session.liveNotes },
            set: { session.liveNotes = $0 }
        )
        let view = NotebookView(text: binding) { [weak self] in
            self?.scheduleSave()
        }
        return NSHostingView(rootView: view)
    }

    private func scheduleSave() {
        debounceTimer?.invalidate()
        debounceTimer = Timer.scheduledTimer(withTimeInterval: debounceInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.onSave() }
        }
    }
}
