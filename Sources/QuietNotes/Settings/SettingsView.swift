import SwiftUI
import AppKit

/// The app's only additional window besides the menu bar itself — spec:
/// api-key-management "Key entry UI" and obsidian-export "Vault folder
/// configuration". Reachable only via the menu bar menu
/// (menu-bar-control "Settings access").
struct SettingsView: View {
    @StateObject private var viewModel = SettingsViewModel()

    var body: some View {
        Form {
            Section("Groq") {
                keyRow(provider: .groq, value: $viewModel.groqKey, status: viewModel.groqStatus) {
                    viewModel.validate(.groq)
                }
                Text("Used for transcription (Whisper). Stored only in the macOS Keychain — this app ships with no bundled key of its own, see README.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Notes Storage") {
                LabeledContent("Folder") {
                    HStack {
                        Text(viewModel.vaultFolderDisplayPath)
                            .foregroundStyle(viewModel.vaultFolder == nil ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose…") { viewModel.chooseVaultFolder() }
                        Button("Open") { viewModel.openNotesFolder() }
                            .disabled(viewModel.vaultFolder == nil)
                    }
                }
                Picker("Organization", selection: $viewModel.notesFolderLayout) {
                    ForEach(NotesFolderLayout.allCases, id: \.self) { layout in
                        Text(layout.displayName).tag(layout)
                    }
                }
                Picker("Markdown Format", selection: $viewModel.notesMarkdownStyle) {
                    ForEach(NotesMarkdownStyle.allCases, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                Text("Example: \(viewModel.exampleExportPath)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Section("OpenAI") {
                keyRow(provider: .openAI, value: $viewModel.openAIKey, status: viewModel.openAIStatus) {
                    viewModel.validate(.openAI)
                }
                TextField("Base URL", text: $viewModel.openAIBaseURL, prompt: Text(SettingsStore.defaultOpenAIBaseURLString))
                Picker("Model", selection: $viewModel.openAIModel) {
                    ForEach(viewModel.availableModels, id: \.self) { model in
                        Text(model).tag(model)
                    }
                }
                Text("Used for meeting summarization. Leave Base URL empty to use OpenAI directly, or point it at an OpenAI-compatible gateway (e.g. a work LLM proxy). The model list is fetched from the endpoint.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let hint = viewModel.modelListHint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = viewModel.keychainErrorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Section("Global Shortcut") {
                LabeledContent("Shortcut") {
                    HStack {
                        shortcutField
                        Button("Reset to Default") { viewModel.resetShortcut() }
                    }
                }
                Text("Toggles start/stop recording from anywhere. Click the field, then press a key combination (at least one modifier required).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let message = viewModel.shortcutErrorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                // Second, independent shortcut — spec: realtime-notebook
                // "Manual panel toggle via hotkey". Mirrors the row above
                // exactly, bound to `notebookHotKeyCombo` instead.
                LabeledContent("Notes Panel") {
                    HStack {
                        notebookShortcutField
                        Button("Reset to Default") { viewModel.resetNotebookShortcut() }
                    }
                }
                Text("Shows/hides the notes panel from anywhere, independent of start/stop recording. No effect while nothing is recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let message = viewModel.notebookShortcutErrorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Updates") {
                Toggle("Automatically check for updates", isOn: $viewModel.automaticallyChecksForUpdates)
                    .disabled(!viewModel.updatesAvailable)
                HStack {
                    Text("Version \(UpdateManager.versionDisplay())")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Check for Updates…") {
                        viewModel.checkForUpdates()
                    }
                    .disabled(!viewModel.updatesAvailable)
                }
            }

            Section {
                HStack {
                    Text("Need to re-check folder, API keys, or macOS permissions?")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Run Setup Wizard…") {
                        NotificationCenter.default.post(name: .quietNotesOpenOnboarding, object: nil)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 600)
        .onAppear { viewModel.load() }
    }

    private var shortcutField: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.4))
            Text(viewModel.isRecordingShortcut ? "Press keys… (Esc to cancel)" : viewModel.hotKeyCombo.displayString)
                .foregroundStyle(viewModel.isRecordingShortcut ? .secondary : .primary)
                .padding(.horizontal, 8)
            ShortcutRecorderView(isRecording: $viewModel.isRecordingShortcut) { combo in
                viewModel.hotKeyCombo = combo
            }
            .opacity(0) // captures keys; the Text above is what's shown
        }
        .frame(width: 220, height: 24)
        .contentShape(Rectangle())
        .onTapGesture { viewModel.isRecordingShortcut = true }
    }

    private var notebookShortcutField: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.4))
            Text(viewModel.isRecordingNotebookShortcut ? "Press keys… (Esc to cancel)" : viewModel.notebookHotKeyCombo.displayString)
                .foregroundStyle(viewModel.isRecordingNotebookShortcut ? .secondary : .primary)
                .padding(.horizontal, 8)
            ShortcutRecorderView(isRecording: $viewModel.isRecordingNotebookShortcut) { combo in
                viewModel.notebookHotKeyCombo = combo
            }
            .opacity(0) // captures keys; the Text above is what's shown
        }
        .frame(width: 220, height: 24)
        .contentShape(Rectangle())
        .onTapGesture { viewModel.isRecordingNotebookShortcut = true }
    }

    @ViewBuilder
    private func keyRow(provider: APIProvider, value: Binding<String>, status: KeyValidationStatus, validate: @escaping () -> Void) -> some View {
        HStack {
            SecureField("\(provider.displayName) API key", text: value)
                .onSubmit { viewModel.save(provider) }
            Button("Test") { validate() }
            statusIcon(status)
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: KeyValidationStatus) -> some View {
        switch status {
        case .unknown:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.small)
        case .valid:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .invalid:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}

enum KeyValidationStatus {
    case unknown, checking, valid, invalid
}

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var groqKey: String = "" { didSet { saveIfUserEdited(.groq) } }
    @Published var openAIKey: String = "" {
        didSet {
            saveIfUserEdited(.openAI)
            guard !isLoading else { return }
            refreshModels()
        }
    }
    @Published var groqStatus: KeyValidationStatus = .unknown
    @Published var openAIStatus: KeyValidationStatus = .unknown
    @Published var vaultFolder: URL?
    @Published var notesFolderLayout: NotesFolderLayout = .dailyFolders {
        didSet {
            guard !isLoading else { return }
            settings.notesFolderLayout = notesFolderLayout
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var notesMarkdownStyle: NotesMarkdownStyle = .obsidianFrontmatter {
        didSet {
            guard !isLoading else { return }
            settings.notesMarkdownStyle = notesMarkdownStyle
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }
    @Published var openAIModel: String = SettingsStore.defaultOpenAIModel {
        didSet { guard !isLoading else { return }; settings.openAIModel = openAIModel }
    }
    /// Raw text from the Settings field — empty means "use OpenAI directly".
    /// `SettingsStore.openAIBaseURL` is what resolves this (with fallback)
    /// into the `URL` `OpenAISummarizationClient` actually requests against.
    @Published var openAIBaseURL: String = "" {
        didSet {
            guard !isLoading else { return }
            settings.openAIBaseURLString = openAIBaseURL
            refreshModels()
        }
    }
    /// Global start/stop-recording shortcut — spec: menu-bar-control
    /// "Global shortcut". Saving here also notifies `MenuBarController` to
    /// re-register (see `.quietNotesGlobalShortcutChanged`); if that
    /// re-registration fails (combo already claimed elsewhere),
    /// `MenuBarController` rolls the store back and re-posts the
    /// notification, which the observer below picks up to refresh this
    /// field back to the working value.
    @Published var hotKeyCombo: HotKeyCombo = HotKeyCombo.defaultCombo {
        didSet {
            guard !isLoading else { return }
            settings.hotKeyCombo = hotKeyCombo
            NotificationCenter.default.post(name: .quietNotesGlobalShortcutChanged, object: nil)
        }
    }
    @Published var isRecordingShortcut = false
    /// Set only from the external-rollback path described above — cleared
    /// as soon as the user records a new combo.
    @Published var shortcutErrorMessage: String?

    /// Notes-panel toggle shortcut — spec: realtime-notebook "Manual panel
    /// toggle via hotkey". Mirrors `hotKeyCombo` above exactly, but posts
    /// the separate `.quietNotesNotebookShortcutChanged` notification so
    /// saving one shortcut never re-registers the other.
    @Published var notebookHotKeyCombo: HotKeyCombo = HotKeyCombo.defaultNotebookCombo {
        didSet {
            guard !isLoading else { return }
            settings.notebookHotKeyCombo = notebookHotKeyCombo
            NotificationCenter.default.post(name: .quietNotesNotebookShortcutChanged, object: nil)
        }
    }
    @Published var isRecordingNotebookShortcut = false
    @Published var notebookShortcutErrorMessage: String?
    @Published var automaticallyChecksForUpdates: Bool = false {
        didSet {
            guard !isLoading else { return }
            UpdateManager.shared.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    var updatesAvailable: Bool {
        UpdateManager.shared.isAvailable
    }

    /// Guards the `didSet` observers above while `load()` is populating
    /// fields from the Keychain/UserDefaults. Without this, every
    /// programmatic assignment in `load()` re-triggers `didSet` and writes
    /// the value straight back out — turning "open Settings" into a Keychain
    /// *write* (SecItemUpdate) on top of the read, every single time, which
    /// is what was causing the repeated Keychain access prompt even after
    /// clicking "Always Allow" (the write is a distinct operation from the
    /// read as far as the Keychain ACL prompt is concerned).
    private var isLoading = false
    /// Non-nil only when a Keychain read/write genuinely *failed* (e.g. this
    /// build's code signature no longer matches the one the key was saved
    /// under — see `scripts/build-app.sh`'s ad-hoc signing). Previously
    /// `load()`/`save()` swallowed this via `try?`, so a Keychain ACL
    /// mismatch looked identical to "no key was ever set" — the app just
    /// showed an empty field and the user assumed the key had vanished.
    @Published var keychainErrorMessage: String?

    /// Live model ids from `GET {baseURL}/models`; `nil` until fetched or
    /// when the fetch failed (the picker then shows the built-in list).
    @Published private(set) var fetchedModels: [String]?
    /// Light, non-blocking note shown under the picker when the built-in
    /// list is in use. Never an error state.
    @Published private(set) var modelListHint: String?
    private var modelRefreshTask: Task<Void, Never>?
    private static let modelRefreshDebounce: UInt64 = 600_000_000 // ns

    /// Picker entries. Always contains the saved model, even when the
    /// gateway does not list it — see `OpenAIModelCatalog.choices`.
    var availableModels: [String] {
        OpenAIModelCatalog.choices(fetched: fetchedModels, selected: openAIModel)
    }

    private let keychain = KeychainStore()
    private let settings = SettingsStore.shared
    private let groqClient = GroqTranscriptionClient()
    private let openAIClient = OpenAISummarizationClient()
    private var shortcutChangeObserver: NSObjectProtocol?
    private var notebookShortcutChangeObserver: NSObjectProtocol?
    private var settingsChangeObserver: NSObjectProtocol?

    init() {
        // Picks up MenuBarController's rollback when a newly-recorded combo
        // fails to register (already claimed by another app/the system) —
        // see `hotKeyCombo`'s didSet above.
        shortcutChangeObserver = NotificationCenter.default.addObserver(
            forName: .quietNotesGlobalShortcutChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let stored = self.settings.hotKeyCombo
                guard stored != self.hotKeyCombo else { return }
                self.isLoading = true
                self.hotKeyCombo = stored
                self.isLoading = false
                self.shortcutErrorMessage = "That shortcut is already in use by another app or the system — reverted to the previous one."
            }
        }
        // Same rollback pickup, for the separate notebook-toggle shortcut —
        // spec: realtime-notebook "Manual panel toggle via hotkey".
        notebookShortcutChangeObserver = NotificationCenter.default.addObserver(
            forName: .quietNotesNotebookShortcutChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let stored = self.settings.notebookHotKeyCombo
                guard stored != self.notebookHotKeyCombo else { return }
                self.isLoading = true
                self.notebookHotKeyCombo = stored
                self.isLoading = false
                self.notebookShortcutErrorMessage = "That shortcut is already in use by another app or the system — reverted to the previous one."
            }
        }
        settingsChangeObserver = NotificationCenter.default.addObserver(
            forName: .quietNotesSettingsChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isLoading else { return }
                self.syncStorageFromStore()
            }
        }
    }

    deinit {
        if let shortcutChangeObserver {
            NotificationCenter.default.removeObserver(shortcutChangeObserver)
        }
        if let notebookShortcutChangeObserver {
            NotificationCenter.default.removeObserver(notebookShortcutChangeObserver)
        }
        if let settingsChangeObserver {
            NotificationCenter.default.removeObserver(settingsChangeObserver)
        }
    }

    var vaultFolderDisplayPath: String {
        guard let path = vaultFolder?.path else {
            return "Not set — required before notes can be exported"
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    var exampleExportPath: String {
        let full = SettingsStore.previewExportPath(folder: vaultFolder, layout: notesFolderLayout)
        return (full as NSString).abbreviatingWithTildeInPath
    }

    private func syncStorageFromStore() {
        isLoading = true
        defer { isLoading = false }
        vaultFolder = settings.vaultFolder
        notesFolderLayout = settings.notesFolderLayout
        notesMarkdownStyle = settings.notesMarkdownStyle
    }

    func load() {
        isLoading = true
        defer { isLoading = false }
        do {
            groqKey = try keychain.get(.groq) ?? ""
        } catch {
            reportKeychainFailure(error)
        }
        do {
            openAIKey = try keychain.get(.openAI) ?? ""
        } catch {
            reportKeychainFailure(error)
        }
        vaultFolder = settings.vaultFolder
        notesFolderLayout = settings.notesFolderLayout
        notesMarkdownStyle = settings.notesMarkdownStyle
        openAIModel = settings.openAIModel
        openAIBaseURL = settings.openAIBaseURLString
        hotKeyCombo = settings.hotKeyCombo
        notebookHotKeyCombo = settings.notebookHotKeyCombo
        automaticallyChecksForUpdates = UpdateManager.shared.automaticallyChecksForUpdates
        refreshModels(debounce: false)
    }

    /// (Re)loads the model list in the background. Each call cancels the
    /// previous in-flight one; edits to key/Base URL are debounced so
    /// typing doesn't fire a request per keystroke. Never touches
    /// `openAIModel` — the saved choice is only ever changed by the user.
    func refreshModels(debounce: Bool = true) {
        modelRefreshTask?.cancel()
        let key = openAIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            fetchedModels = nil
            modelListHint = nil
            return
        }
        let baseURL = settings.openAIBaseURL
        modelRefreshTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(nanoseconds: Self.modelRefreshDebounce) // cancelled => checked below
            }
            guard !Task.isCancelled else { return }
            let models = await OpenAIModelCatalog.fetch(baseURL: baseURL, apiKey: key)
            guard !Task.isCancelled, let self else { return }
            self.fetchedModels = models
            self.modelListHint = models == nil ? "Couldn't load the model list — showing the built-in one." : nil
        }
    }

    private func saveIfUserEdited(_ provider: APIProvider) {
        guard !isLoading else { return }
        save(provider)
    }

    func save(_ provider: APIProvider) {
        let value = provider == .groq ? groqKey : openAIKey
        do {
            try keychain.set(value, for: provider)
        } catch {
            reportKeychainFailure(error)
        }
    }

    private func reportKeychainFailure(_ error: Error) {
        keychainErrorMessage = "Could not read/save API key in Keychain (\(error.localizedDescription)). If the app was rebuilt, macOS may ask permission to access the saved key — allow access in the system prompt."
    }

    func validate(_ provider: APIProvider) {
        let key = provider == .groq ? groqKey : openAIKey
        guard !key.isEmpty else {
            setStatus(.invalid, for: provider)
            return
        }
        setStatus(.checking, for: provider)
        Task {
            let isValid: Bool
            switch provider {
            case .groq:
                isValid = (try? await groqClient.validateKey(key)) ?? false
            case .openAI:
                isValid = (try? await openAIClient.validateKey(key)) ?? false
            }
            setStatus(isValid ? .valid : .invalid, for: provider)
        }
    }

    private func setStatus(_ status: KeyValidationStatus, for provider: APIProvider) {
        switch provider {
        case .groq: groqStatus = status
        case .openAI: openAIStatus = status
        }
    }

    func chooseVaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Notes Folder"

        if panel.runModal() == .OK, let url = panel.url {
            vaultFolder = url
            settings.vaultFolder = url
            NotificationCenter.default.post(name: .quietNotesSettingsChanged, object: nil)
        }
    }

    func openNotesFolder() {
        guard let vaultFolder else { return }
        NSWorkspace.shared.open(vaultFolder)
    }

    func resetShortcut() {
        shortcutErrorMessage = nil
        hotKeyCombo = HotKeyCombo.defaultCombo
    }

    func resetNotebookShortcut() {
        notebookShortcutErrorMessage = nil
        notebookHotKeyCombo = HotKeyCombo.defaultNotebookCombo
    }

    func checkForUpdates() {
        UpdateManager.shared.checkForUpdates()
    }
}
