import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Owns the app's only UI surface — a menu bar status item. No Dock icon,
/// no main window — spec: menu-bar-control "Start/stop recording control",
/// "Pipeline status visibility", "Settings access".
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let audioRecorder = AudioRecorder()
    private let sessionStore = SessionStore()
    private let completionNotifier = CompletionNotifier()
    private lazy var pipeline = MeetingPipeline { [weak self] sessionID, stage in
        Task { @MainActor in self?.handleStageChange(sessionID: sessionID, stage: stage) }
    }

    /// The one recording currently being captured, if any — v1 records
    /// one meeting at a time (single ScreenCaptureKit stream), though a
    /// prior session's transcribe/summarize/export pipeline may still be
    /// running in the background while a new recording starts.
    private var activeSession: RecordingSession?
    private var recentSessions: [RecordingSession] = []
    private let maxRecentSessions = 5

    private var settingsWindow: NSWindow?
    private let onboardingController = OnboardingWindowController()
    private let importController = ImportAudioWindowController()
    private let notebookPanel = NotebookPanelController()

    private let globalHotKey = GlobalHotKey()
    /// The last combo that registered successfully — used to roll back if a
    /// newly-recorded combo in Settings turns out to already be claimed by
    /// another app or the system (see `registerGlobalHotKey`).
    private var lastWorkingHotKeyCombo: HotKeyCombo
    /// Guards against `registerGlobalHotKey`'s own rollback re-entering
    /// `handleShortcutChanged` — it posts the same notification (so
    /// Settings' UI picks up the reverted value), which would otherwise
    /// trigger a second, redundant registration of the same combo.
    private var isApplyingHotKeyRollback = false

    /// Separate `GlobalHotKey` instance for the notes-panel toggle — spec:
    /// realtime-notebook "Manual panel toggle via hotkey". Kept as its own
    /// instance (rather than reusing `globalHotKey`) since each instance
    /// owns at most one registered combo (see `GlobalHotKey`'s doc comment),
    /// and this shortcut is independent of start/stop recording.
    private let notebookHotKey = GlobalHotKey()
    private var lastWorkingNotebookHotKeyCombo: HotKeyCombo
    private var isApplyingNotebookHotKeyRollback = false
    /// Last time `toggleRecording` actually ran. The "Start/Stop Recording"
    /// menu item now shows the same combo as a real `keyEquivalent` (see
    /// `rebuildMenu`) purely for visual parity with "Settings…"/"Quit" — but
    /// unlike those, this combo is *also* live as a Carbon global hotkey, so
    /// pressing it while the status menu happens to be open could plausibly
    /// fire both NSMenu's local key-equivalent dispatch and the global
    /// handler for the same keystroke. A short debounce turns that into a
    /// harmless no-op instead of an instant start-then-stop.
    private var lastToggleAt: Date?

    /// Repeats once a second while `activeSession` is recording, ticking
    /// the status item's title — spec: menu-bar-control "Pipeline status
    /// visibility". Nil whenever nothing is being recorded.
    private var durationTimer: Timer?

    override init() {
        // `.variableLength`, not `.squareLength`: the fixed square width was
        // sized for an icon-only button. Once `updateDurationTitle` adds a
        // ticking "MM:SS" title next to the icon, the square frame is too
        // narrow for the real content — AppKit was seen compressing it into
        // a garbled, doubled-up render instead of just clipping cleanly.
        // Variable length grows for the title and shrinks back to icon-only
        // once `stopDurationTimer` clears it.
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        lastWorkingHotKeyCombo = SettingsStore.shared.hotKeyCombo
        lastWorkingNotebookHotKeyCombo = SettingsStore.shared.notebookHotKeyCombo
        super.init()
        statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "QuietNotes")
        // Explicit, not left to NSStatusBarButton's default: makes room for
        // the ticking duration title (see `updateDurationTitle`) to sit to
        // the right of the icon instead of possibly overlapping it.
        statusItem.button?.imagePosition = .imageLeft
        // Delivered off the main thread by ScreenCaptureKit — hop back
        // before touching any @MainActor state.
        audioRecorder.onUnexpectedStop = { [weak self] error, audioURL in
            Task { @MainActor in self?.handleUnexpectedStop(error: error, audioURL: audioURL) }
        }
        notebookPanel.onSave = { [weak self] in self?.persistRecentSessions() }
        recentSessions = sessionStore.load()
        // Show the menu bar icon/menu immediately — interrupted-session
        // recovery (below) can involve a synchronous mixdown of a
        // multi-hour recording, and running it ahead of `rebuildMenu()`
        // made the app look hung for however long that took right after
        // a crash/relaunch.
        rebuildMenu()
        presentOnboardingIfNeeded()
        registerGlobalHotKey(rollbackTo: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleShortcutChanged),
            name: .quietNotesGlobalShortcutChanged, object: nil
        )
        registerNotebookHotKey(rollbackTo: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleNotebookShortcutChanged),
            name: .quietNotesNotebookShortcutChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleSettingsChanged),
            name: .quietNotesSettingsChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(openOnboarding),
            name: .quietNotesOpenOnboarding, object: nil
        )
        Task { [weak self] in
            await self?.reconcileInterruptedSessions()
        }
    }

    /// A session is only ever written to `SessionStore` while sitting in
    /// `recentSessions` (see `addRecent`/`persistRecentSessions`), so
    /// anything loaded here still short of `.exported`/`.failed` was
    /// frozen mid-pipeline by an interruption — the app quit, or the Mac
    /// slept — rather than something still running, since nothing is
    /// running yet at this point in `init`. Classification of what stage
    /// each one should move to lives in `SessionReconciler` (kept pure and
    /// separately testable); this just drives it and applies the result.
    /// The existing "click to retry" affordance on failed rows (see
    /// `rebuildMenu`) takes it from there — retrying is deliberately
    /// manual, not automatic, since the app launching is not consent to
    /// immediately re-spend Groq/OpenAI calls.
    private func reconcileInterruptedSessions() async {
        for session in recentSessions {
            var recoveredAudioURL: URL?
            if session.stage == .recording {
                // Off the main actor — see `recoverInterruptedRecordingAsync`.
                recoveredAudioURL = await audioRecorder.recoverInterruptedRecordingAsync(sessionID: session.id)
                if let recoveredAudioURL {
                    session.audioFileURL = recoveredAudioURL
                }
                session.endedAt = session.endedAt ?? Date()
            }
            if let newStage = SessionReconciler.reconcile(stage: session.stage, recoveredAudioURL: recoveredAudioURL) {
                session.update(stage: newStage)
            }
        }
        persistRecentSessions()
        rebuildMenu()
    }

    /// First-run setup wizard — guides new users through choosing a notes
    /// folder/format, adding API keys, and granting audio permissions.
    private func presentOnboardingIfNeeded() {
        guard SettingsStore.shared.shouldShowOnboarding else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onboardingController.show()
        }
    }

    // MARK: - Menu construction

    private func rebuildMenu() {
        let menu = NSMenu()

        if SettingsStore.shared.vaultFolder == nil {
            let setupItem = NSMenuItem(title: "Finish Setup…", action: #selector(openOnboarding), keyEquivalent: "")
            menu.addItem(setupItem)
            menu.addItem(.separator())
        }

        let toggleTitle = activeSession != nil ? "Stop Recording" : "Start Recording"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleRecording), keyEquivalent: "")
        // Cosmetic parity with "Settings…"/"Quit" below — actually toggling
        // still goes through the Carbon global hotkey (see
        // `registerGlobalHotKey`); this just shows the same combo natively
        // in the menu. `lastToggleAt`'s debounce (in `toggleRecording`)
        // covers the edge case where both fire for one keystroke.
        let combo = SettingsStore.shared.hotKeyCombo
        toggleItem.keyEquivalent = combo.displayCharacter.lowercased()
        toggleItem.keyEquivalentModifierMask = combo.modifiers
        menu.addItem(toggleItem)

        // Only meaningful while a recording is in progress — spec:
        // realtime-notebook "Notes panel is opt-in, not automatic". Mirrors
        // `toggleTitle` above: same disabled-when-inactive treatment as
        // every other session-scoped menu item.
        if activeSession != nil {
            let notebookTitle = notebookPanel.isVisible ? "Hide Notebook" : "Show Notebook"
            let notebookItem = NSMenuItem(title: notebookTitle, action: #selector(toggleNotebookPanel), keyEquivalent: "")
            let notebookCombo = SettingsStore.shared.notebookHotKeyCombo
            notebookItem.keyEquivalent = notebookCombo.displayCharacter.lowercased()
            notebookItem.keyEquivalentModifierMask = notebookCombo.modifiers
            menu.addItem(notebookItem)
        }

        menu.addItem(withTitle: "Import Audio File…", action: #selector(importAudioFile), keyEquivalent: "i")

        if !recentSessions.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "Recent Meetings", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for session in recentSessions.reversed() {
                let item = NSMenuItem(title: title(for: session), action: nil, keyEquivalent: "")
                switch session.stage {
                case .exported(let noteURL):
                    item.action = #selector(openExportedNote(_:))
                    item.representedObject = noteURL
                case .failed:
                    // A failed session's audio (and transcript, if it got that
                    // far) is preserved on disk — make the row itself the retry
                    // action so a transcript that already succeeded isn't re-uploaded.
                    item.action = #selector(retryFailedSession(_:))
                    item.representedObject = session
                default:
                    item.isEnabled = false
                }
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let openFolderItem = NSMenuItem(title: "Open Notes Folder", action: #selector(openNotesFolder), keyEquivalent: "")
        openFolderItem.isEnabled = SettingsStore.shared.vaultFolder != nil
        menu.addItem(openFolderItem)
        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updatesItem.isEnabled = UpdateManager.shared.isAvailable
        menu.addItem(updatesItem)
        menu.addItem(withTitle: "Setup Wizard…", action: #selector(openOnboarding), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit QuietNotes", action: #selector(quit), keyEquivalent: "q")

        for item in menu.items {
            item.target = self
        }
        statusItem.menu = menu
    }

    private func title(for session: RecordingSession) -> String {
        let time = DateFormatter.localizedString(from: session.startedAt, dateStyle: .none, timeStyle: .short)
        switch session.stage {
        case .recording: return "\(time) — Recording…"
        case .transcribing: return "\(time) — Transcribing…"
        case .summarizing: return "\(time) — Summarizing…"
        case .exporting: return "\(time) — Exporting…"
        case .exported:
            if let noteTitle = session.notes?.title.trimmingCharacters(in: .whitespacesAndNewlines),
               !noteTitle.isEmpty {
                let truncated = noteTitle.count > 40 ? "\(noteTitle.prefix(39))…" : noteTitle
                return "\(time) — \(truncated) ✓"
            }
            return "\(time) — Exported ✓"
        case .failed(let stage, _): return "\(time) — Failed (\(stage.rawValue)) — click to retry"
        }
    }

    // MARK: - Actions

    @objc private func startRecording() {
        guard AudioPermissions.isScreenRecordingGranted() else {
            if !AudioPermissions.requestScreenRecordingAccess() {
                AudioPermissions.openScreenRecordingSettings()
            }
            return
        }

        let session = RecordingSession()
        activeSession = session
        // Added to recentSessions (and persisted) immediately, not just
        // once it's stopped — otherwise a session that never reaches
        // `stopRecording()` at all (app quit, Mac slept mid-recording)
        // is invisible on the next launch instead of showing up as an
        // interrupted recording to retry.
        addRecent(session)
        statusItem.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Recording")
        startDurationTimer()
        // Hidden by default — the panel is opt-in per recording, shown only
        // via the notebook hotkey or the menu item below, not automatically
        // tied to recording start. See `toggleNotebookPanel()` — spec:
        // realtime-notebook "Notes panel is opt-in, not automatic".
        rebuildMenu()

        Task {
            do {
                try await audioRecorder.start(session: session)
            } catch {
                activeSession = nil
                // Nothing was ever captured, so there's nothing a retry
                // could do with this entry — drop it rather than leave a
                // dead, unretryable row in Recent Meetings.
                recentSessions.removeAll { $0.id == session.id }
                statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "QuietNotes")
                stopDurationTimer()
                notebookPanel.hide()
                presentError(error)
                persistRecentSessions()
                rebuildMenu()
            }
        }
    }

    @objc private func stopRecording() {
        guard let session = activeSession else { return }
        activeSession = nil
        statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "QuietNotes")
        stopDurationTimer()
        // If the user opened the panel for this session (via hotkey or
        // menu), it has nothing left to show once the session ends — hide
        // it unconditionally (a no-op if it was already hidden).
        // `persistRecentSessions()` right after covers any live notes typed
        // right up to the moment recording stopped.
        notebookPanel.hide()
        rebuildMenu()

        Task {
            do {
                let audioURL = try await audioRecorder.stop()
                session.audioFileURL = audioURL
                session.endedAt = Date()
                persistRecentSessions()
            } catch {
                presentError(error)
                return
            }
            await pipeline.process(session: session)
        }
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "QuietNotes Settings"
            window.contentView = NSHostingView(rootView: SettingsView())
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openOnboarding() {
        onboardingController.show()
    }

    @objc private func checkForUpdates() {
        UpdateManager.shared.checkForUpdates()
    }

    @objc private func handleSettingsChanged() {
        rebuildMenu()
    }

    @objc private func openNotesFolder() {
        guard let folder = SettingsStore.shared.vaultFolder else { return }
        NSWorkspace.shared.open(folder)
    }

    @objc private func openExportedNote(_ sender: NSMenuItem) {
        guard let noteURL = sender.representedObject as? URL else { return }
        guard FileManager.default.fileExists(atPath: noteURL.path) else {
            let alert = NSAlert()
            alert.messageText = "Note file not found"
            alert.informativeText = "Could not find \(noteURL.lastPathComponent). It may have been moved or deleted."
            alert.alertStyle = .informational
            alert.runModal()
            return
        }
        NSWorkspace.shared.open(noteURL)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func importAudioFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Audio Recording"
        panel.message = "Choose an audio recording (.m4a, .wav, .mp3, .caf) to transcribe and summarize."
        var allowedTypes: [UTType] = [.audio, .mpeg4Audio, .wav, .mp3, .aiff]
        for ext in ["caf", "flac"] {
            if let type = UTType(filenameExtension: ext) {
                allowedTypes.append(type)
            }
        }
        panel.allowedContentTypes = allowedTypes
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }

        importController.show(fileURL: selectedURL) { [weak self] fileURL, liveNotes in
            guard let self else { return }
            try await self.processImportedAudio(fileURL: fileURL, liveNotes: liveNotes)
        }
    }

    private func processImportedAudio(fileURL: URL, liveNotes: String) async throws {
        let sessionID = UUID()
        let imported = try await Task.detached {
            try AudioImporter.importAudio(from: fileURL, sessionID: sessionID)
        }.value

        let session = RecordingSession(id: sessionID, startedAt: imported.recordedAt)
        session.endedAt = imported.recordedAt.addingTimeInterval(imported.durationSeconds)
        session.audioFileURL = imported.audioURL
        session.liveNotes = liveNotes
        session.update(stage: .transcribing)

        addRecent(session)
        rebuildMenu()

        Task {
            await pipeline.process(session: session)
        }
    }

    /// Fired by the global shortcut and by clicking the menu's Start/Stop
    /// item (see `rebuildMenu`) — spec: menu-bar-control "Global shortcut".
    /// Single toggle so recording and its keyboard trigger can never
    /// disagree about which action is next. Debounced: the menu item now
    /// shows the same combo as a real `keyEquivalent`, so a keystroke while
    /// the menu is open could in principle reach both NSMenu's local
    /// dispatch and the Carbon global hotkey handler — without this, that
    /// would start a recording and immediately stop it again.
    @objc private func toggleRecording() {
        if let lastToggleAt, Date().timeIntervalSince(lastToggleAt) < 0.5 {
            return
        }
        lastToggleAt = Date()
        if activeSession != nil {
            stopRecording()
        } else {
            startRecording()
        }
    }

    // MARK: - Global shortcut

    @objc private func handleShortcutChanged() {
        guard !isApplyingHotKeyRollback else { return }
        registerGlobalHotKey(rollbackTo: lastWorkingHotKeyCombo)
    }

    /// Registers whatever combo is currently in `SettingsStore`. On failure
    /// (combo already claimed by another app or the system), shows an
    /// alert and, if `rollbackTo` names a combo that's known to have
    /// worked, reverts the store to it and re-registers that instead —
    /// otherwise a bad shortcut would leave the toggle silently broken.
    /// `rollbackTo` is `nil` only for the very first registration at
    /// launch, where there's nothing yet to fall back to.
    private func registerGlobalHotKey(rollbackTo: HotKeyCombo?) {
        let combo = SettingsStore.shared.hotKeyCombo
        do {
            try globalHotKey.register(combo) { [weak self] in
                Task { @MainActor in self?.toggleRecording() }
            }
            lastWorkingHotKeyCombo = combo
        } catch {
            presentError(error)
            guard let rollbackTo, rollbackTo != combo else { return }
            isApplyingHotKeyRollback = true
            SettingsStore.shared.hotKeyCombo = rollbackTo
            NotificationCenter.default.post(name: .quietNotesGlobalShortcutChanged, object: nil)
            isApplyingHotKeyRollback = false
            try? globalHotKey.register(rollbackTo) { [weak self] in
                Task { @MainActor in self?.toggleRecording() }
            }
            lastWorkingHotKeyCombo = rollbackTo
        }
    }

    /// Fired by the notes-panel hotkey and the "Show/Hide Notebook" menu
    /// item — spec: realtime-notebook "Notes panel is opt-in, not
    /// automatic". Only meaningful while a recording is in progress (the
    /// panel is scoped to `activeSession`); with no recording there is no
    /// session to show notes for, so this is a no-op.
    @objc private func toggleNotebookPanel() {
        guard let session = activeSession else { return }
        if notebookPanel.isVisible {
            notebookPanel.hide()
            // `hide()` drops any pending debounced save (see its doc
            // comment) — callers other than `stopRecording()` need to
            // persist explicitly so a toggle-hide mid-recording doesn't
            // lose notes typed just before it.
            persistRecentSessions()
        } else {
            notebookPanel.show(for: session)
        }
        // Flips the menu item's "Show Notebook"/"Hide Notebook" label to
        // match the new state.
        rebuildMenu()
    }

    @objc private func handleNotebookShortcutChanged() {
        guard !isApplyingNotebookHotKeyRollback else { return }
        registerNotebookHotKey(rollbackTo: lastWorkingNotebookHotKeyCombo)
    }

    /// Mirrors `registerGlobalHotKey` exactly, for the separate notebook
    /// toggle shortcut — see that method's doc comment for the rollback
    /// rationale.
    private func registerNotebookHotKey(rollbackTo: HotKeyCombo?) {
        let combo = SettingsStore.shared.notebookHotKeyCombo
        do {
            try notebookHotKey.register(combo) { [weak self] in
                Task { @MainActor in self?.toggleNotebookPanel() }
            }
            lastWorkingNotebookHotKeyCombo = combo
        } catch {
            presentError(error)
            guard let rollbackTo, rollbackTo != combo else { return }
            isApplyingNotebookHotKeyRollback = true
            SettingsStore.shared.notebookHotKeyCombo = rollbackTo
            NotificationCenter.default.post(name: .quietNotesNotebookShortcutChanged, object: nil)
            isApplyingNotebookHotKeyRollback = false
            try? notebookHotKey.register(rollbackTo) { [weak self] in
                Task { @MainActor in self?.toggleNotebookPanel() }
            }
            lastWorkingNotebookHotKeyCombo = rollbackTo
        }
    }

    @objc private func retryFailedSession(_ sender: NSMenuItem) {
        guard let session = sender.representedObject as? RecordingSession else { return }
        Task {
            await pipeline.retryFromTranscript(session: session)
        }
    }

    /// ScreenCaptureKit stopped the stream on its own (permission revoked
    /// mid-meeting, display disconnected, etc.) — reconcile the UI/session
    /// state the same way a normal `stopRecording()` does, instead of
    /// leaving the menu stuck showing "Stop Recording" for a session that
    /// isn't actually recording anymore.
    private func handleUnexpectedStop(error: Error, audioURL: URL?) {
        guard let session = activeSession else { return }
        activeSession = nil
        statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "QuietNotes")
        stopDurationTimer()
        notebookPanel.hide()
        session.audioFileURL = audioURL
        session.endedAt = Date()
        persistRecentSessions()
        presentError(error)
        rebuildMenu()

        Task {
            await pipeline.process(session: session)
        }
    }

    // MARK: - Duration display

    /// Ticks `statusItem.button?.title` once a second while recording.
    /// Fired eagerly (not just on the timer's first tick) so the title
    /// reads "00:00" immediately instead of blank for the first second.
    private func startDurationTimer() {
        updateDurationTitle()
        durationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateDurationTitle() }
        }
    }

    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
        statusItem.button?.title = ""
    }

    private func updateDurationTitle() {
        statusItem.button?.title = activeSession.map { " \($0.durationClockString)" } ?? ""
    }

    // MARK: - Pipeline status

    private func handleStageChange(sessionID: UUID, stage: SessionStage) {
        // Sessions are reference types held in recentSessions/activeSession
        // already, so their `stage` is up to date — just redraw the menu.
        if case .exported = stage, let session = recentSessions.first(where: { $0.id == sessionID }) {
            cleanUpAudio(for: session)
        }
        // MeetingPipeline only ever reports .exported/.failed (see its
        // report() call sites) — completionNotifier.notify(for:) still
        // guards on stage defensively since SessionStage is a general
        // type, but in practice every call here is a real terminal event,
        // and the menu can already be closed by the time it happens, so a
        // banner is the only way the user finds out without reopening it.
        completionNotifier.notify(for: stage)
        persistRecentSessions()
        rebuildMenu()
    }

    /// Once notes are safely exported to the vault, the raw recording no
    /// longer serves a purpose — its only job was letting a failed
    /// transcription/summarization retry without re-recording (spec:
    /// transcription/meeting-summarization "Provider failure handling").
    /// Deleting it here is what keeps meeting audio from quietly
    /// accumulating in Application Support forever.
    private func cleanUpAudio(for session: RecordingSession) {
        if let audioURL = session.audioFileURL {
            try? FileManager.default.removeItem(at: audioURL)
        }
        session.audioFileURL = nil
    }

    private func addRecent(_ session: RecordingSession) {
        recentSessions.append(session)
        pruneFinishedOverflow()
        persistRecentSessions()
    }

    /// Evicts the oldest *finished* (`.exported`/`.failed`) sessions once
    /// `recentSessions` exceeds `maxRecentSessions`. A session whose
    /// pipeline is still running (`.recording`/`.transcribing`/
    /// `.summarizing`/`.exporting`) is left in place even past the limit —
    /// evicting it early would mean its later `.exported` transition can
    /// no longer find it via `recentSessions.first(where:)` in
    /// `handleStageChange`, so `cleanUpAudio` never runs and its audio
    /// file leaks on disk forever. If there aren't enough finished
    /// sessions to prune down to the limit, `recentSessions` is left
    /// temporarily over the limit rather than losing that cleanup path.
    private func pruneFinishedOverflow() {
        var overflow = recentSessions.count - maxRecentSessions
        guard overflow > 0 else { return }
        recentSessions.removeAll { session in
            guard overflow > 0 else { return false }
            switch session.stage {
            case .exported, .failed:
                cleanUpAudio(for: session)
                overflow -= 1
                return true
            default:
                return false
            }
        }
    }

    private func persistRecentSessions() {
        sessionStore.save(recentSessions)
    }

    private func presentError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "QuietNotes"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }
}
