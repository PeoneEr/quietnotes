import Foundation

/// Non-secret app settings (vault folder, model choice). Deliberately
/// separate from KeychainStore — only credentials go through Keychain;
/// everything else is plain UserDefaults, which is fine to inspect/back up.
final class SettingsStore {
    static let shared = SettingsStore()

    private let defaults: UserDefaults
    private enum Keys {
        static let vaultFolder = "vaultFolderPath"
        static let openAIModel = "openAIModel"
        static let openAIBaseURL = "openAIBaseURLString"
        static let hotKeyCombo = "globalHotKeyComboData"
        static let notebookHotKeyCombo = "notebookHotKeyComboData"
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
