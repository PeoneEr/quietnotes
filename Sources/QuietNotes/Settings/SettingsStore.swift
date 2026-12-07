import Foundation

enum NotesFolderLayout: String, CaseIterable, Codable, Equatable {
    case dailyFolders = "daily_folders"
    case flat = "flat"

    var displayName: String {
        switch self {
        case .dailyFolders: return "Daily folders (YYYY-MM-DD/…)"
        case .flat: return "Single folder (YYYY-MM-DD-…)"
        }
    }

    var exampleRelativePath: String {
        switch self {
        case .dailyFolders: return "2026-12-07/1430-team-sync.md"
        case .flat: return "2026-12-07-1430-team-sync.md"
        }
    }
}

enum NotesMarkdownStyle: String, CaseIterable, Codable, Equatable {
    case obsidianFrontmatter = "obsidian_frontmatter"
    case plainMarkdown = "plain_markdown"

    var displayName: String {
        switch self {
        case .obsidianFrontmatter: return "YAML Frontmatter (Obsidian)"
        case .plainMarkdown: return "Standard Markdown (# Title)"
        }
    }

    var shortDescription: String {
        switch self {
        case .obsidianFrontmatter: return "Includes --- YAML frontmatter --- and compact section spacing tailored for Obsidian vaults."
        case .plainMarkdown: return "Starts with a # Title heading and readable spacing for any Markdown editor, Finder Quick Look, or folder."
        }
    }
}

enum NotesStoragePreset: String, CaseIterable, Equatable {
    case plainFolder
    case obsidianVault

    func apply(to settings: SettingsStore, folder: URL, createDirectory: Bool = false) {
        if createDirectory {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        settings.vaultFolder = folder
        switch self {
        case .plainFolder:
            settings.notesFolderLayout = .flat
            settings.notesMarkdownStyle = .plainMarkdown
        case .obsidianVault:
            settings.notesFolderLayout = .dailyFolders
            settings.notesMarkdownStyle = .obsidianFrontmatter
        }
    }
}

extension Notification.Name {
    static let quietNotesSettingsChanged = Notification.Name("ru.vbritvich.quietnotes.settingsChanged")
    static let quietNotesOpenOnboarding = Notification.Name("ru.vbritvich.quietnotes.openOnboarding")
}

/// Non-secret app settings (notes folder, storage layout, model choice).
/// Deliberately separate from KeychainStore — only credentials go through
/// Keychain; everything else is plain UserDefaults, which is fine to
/// inspect/back up.
final class SettingsStore {
    static let shared = SettingsStore()

    private let defaults: UserDefaults
    private enum Keys {
        static let vaultFolder = "vaultFolderPath"
        static let notesFolderLayout = "notesFolderLayout"
        static let notesMarkdownStyle = "notesMarkdownStyle"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let openAIModel = "openAIModel"
        static let openAIBaseURL = "openAIBaseURLString"
        static let hotKeyCombo = "globalHotKeyComboData"
        static let notebookHotKeyCombo = "notebookHotKeyComboData"
    }

    static var defaultNotesFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/QuietNotes", isDirectory: true)
    }

    /// Cheapest generally-available chat model at time of writing — spec:
    /// meeting-summarization "Model configurability" requires a low-cost default.
    /// (gpt-4o / gpt-4o-mini were retired by OpenAI in Feb 2026 — see README.)
    static let defaultOpenAIModel = "gpt-5.4-mini"

    /// What `OpenAISummarizationClient` talks to when no custom base URL is
    /// configured — spec: meeting-summarization "Provider configurability"
    /// (routing summarization through a work LLM-gateway). Kept as a string,
    /// not a `URL`, so it can round-trip through `openAIBaseURLString`
    /// exactly the same way a user-typed override does.
    static let defaultOpenAIBaseURLString = "https://api.openai.com/v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var vaultFolder: URL? {
        get {
            guard let path = defaults.string(forKey: Keys.vaultFolder) else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set {
            defaults.set(newValue?.path, forKey: Keys.vaultFolder)
        }
    }

    var notesFolderLayout: NotesFolderLayout {
        get {
            guard let raw = defaults.string(forKey: Keys.notesFolderLayout),
                  let layout = NotesFolderLayout(rawValue: raw) else {
                return .dailyFolders
            }
            return layout
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.notesFolderLayout)
        }
    }

    var notesMarkdownStyle: NotesMarkdownStyle {
        get {
            guard let raw = defaults.string(forKey: Keys.notesMarkdownStyle),
                  let style = NotesMarkdownStyle(rawValue: raw) else {
                return .obsidianFrontmatter
            }
            return style
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.notesMarkdownStyle)
        }
    }

    var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: Keys.hasCompletedOnboarding) }
        set { defaults.set(newValue, forKey: Keys.hasCompletedOnboarding) }
    }

    /// Existing users who already picked a folder before onboarding existed
    /// should not be interrupted at launch.
    var shouldShowOnboarding: Bool {
        !hasCompletedOnboarding && vaultFolder == nil
    }

    static func previewExportPath(folder: URL?, layout: NotesFolderLayout) -> String {
        let base = folder?.path ?? defaultNotesFolder.path
        return "\(base)/\(layout.exampleRelativePath)"
    }

    var openAIModel: String {
        get { defaults.string(forKey: Keys.openAIModel) ?? Self.defaultOpenAIModel }
        set { defaults.set(newValue, forKey: Keys.openAIModel) }
    }

    /// Raw text as typed into Settings — may be empty (meaning "use the
    /// default") or, in principle, not a valid URL at all. Code that
    /// actually needs to make a request should read `openAIBaseURL`
    /// below, not this.
    var openAIBaseURLString: String {
        get { defaults.string(forKey: Keys.openAIBaseURL) ?? "" }
        set { defaults.set(newValue, forKey: Keys.openAIBaseURL) }
    }

    /// Resolved base URL for OpenAI-compatible summarization requests —
    /// the configured gateway URL if one is set and actually parses as an
    /// absolute URL, otherwise OpenAI's own endpoint. Never `nil`, so
    /// `OpenAISummarizationClient` doesn't need its own fallback logic,
    /// and a garbled paste into the Settings field degrades to "use
    /// OpenAI" instead of crashing or silently making dead requests.
    var openAIBaseURL: URL {
        let trimmed = openAIBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let url = URL(string: trimmed), url.scheme != nil, url.host != nil {
            return url
        }
        return URL(string: Self.defaultOpenAIBaseURLString)!
    }

    /// Global start/stop-recording shortcut — spec: menu-bar-control
    /// "Global shortcut". Stored as JSON (not separate primitive keys) since
    /// `HotKeyCombo` is a small, self-contained value the app never needs to
    /// query field-by-field from UserDefaults directly.
    var hotKeyCombo: HotKeyCombo {
        get {
            guard let data = defaults.data(forKey: Keys.hotKeyCombo),
                  let combo = try? JSONDecoder().decode(HotKeyCombo.self, from: data) else {
                return HotKeyCombo.defaultCombo
            }
            return combo
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Keys.hotKeyCombo)
        }
    }

    /// Manual notes-panel toggle shortcut — spec: realtime-notebook "Manual
    /// panel toggle via hotkey". Same storage pattern as `hotKeyCombo`
    /// above: a separate UserDefaults key, JSON-encoded.
    var notebookHotKeyCombo: HotKeyCombo {
        get {
            guard let data = defaults.data(forKey: Keys.notebookHotKeyCombo),
                  let combo = try? JSONDecoder().decode(HotKeyCombo.self, from: data) else {
                return HotKeyCombo.defaultNotebookCombo
            }
            return combo
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Keys.notebookHotKeyCombo)
        }
    }
}
