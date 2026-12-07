import Foundation

/// Persists `MenuBarController`'s "Recent Meetings" list across app
/// restarts — without this, `recentSessions` was pure in-memory state,
/// so quitting the app (or the Mac sleeping mid-pipeline) silently lost
/// the list, including any session that hadn't reached `.exported` yet.
///
/// Best-effort by design: a failed read/write just means the history
/// starts empty or a write doesn't stick — never worth surfacing to the
/// user, unlike failures touching the audio/transcript/notes the
/// sessions themselves point to.
struct SessionStore {
    private let fileURL: URL
    private let fileManager: FileManager

    init(
        directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("QuietNotes", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.fileURL = directory.appendingPathComponent("recent-sessions.json")
        self.fileManager = fileManager
    }

    func load() -> [RecordingSession] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([RecordingSession].self, from: data)) ?? []
    }

    func save(_ sessions: [RecordingSession]) {
        do {
            try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(sessions)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Best-effort — see type doc above.
        }
    }
}
