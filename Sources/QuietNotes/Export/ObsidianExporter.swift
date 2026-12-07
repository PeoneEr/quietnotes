import Foundation

enum ExportError: Error, LocalizedError {
    case noVaultFolderConfigured
    case writeFailed(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .noVaultFolderConfigured:
            return "No vault folder configured. Set one in Settings before exporting notes."
        case .writeFailed(let underlying):
            return "Could not write note file: \(underlying.localizedDescription)"
        }
    }
}

/// Writes generated notes as a plain Markdown file into a user-configured
/// vault folder. Deliberately has zero dependency on Obsidian itself being
/// installed or running — a vault is just a folder of Markdown files —
/// spec: obsidian-export "No Obsidian process dependency".
struct ObsidianExporter {
    private let settings: SettingsStore
    private let fileManager: FileManager

    init(settings: SettingsStore = .shared, fileManager: FileManager = .default) {
        self.settings = settings
        self.fileManager = fileManager
    }

    /// Writes `session`'s notes to the configured vault folder and returns
    /// the file's URL. Filenames are timestamp-based so two sessions on
    /// the same day never collide — spec: "Non-colliding filenames".
    func export(session: RecordingSession) throws -> URL {
        guard let vaultFolder = settings.vaultFolder else {
            throw ExportError.noVaultFolderConfigured
        }
        guard let notes = session.notes else {
            throw ExportError.writeFailed(underlying: ProviderError.malformedResponse("no notes to export"))
        }

        // One subfolder per day (spec: obsidian-export "Date folders and
        // time-based filenames"), so the vault reads as a day-by-day list.
        let dayFolder = vaultFolder.appendingPathComponent(dayFolderName(for: session), isDirectory: true)
        do {
            try fileManager.createDirectory(at: dayFolder, withIntermediateDirectories: true)
        } catch {
            throw ExportError.writeFailed(underlying: error)
        }

        // `filename(for:existingNames:)` only avoids collisions among the
        // names it's given — without actually listing the day folder
        // here, `existingNames` was always the empty default, so two
        // sessions ending in the same minute silently overwrote each
        // other's notes despite the numeric-suffix logic existing.
        let existingNames = Set((try? fileManager.contentsOfDirectory(atPath: dayFolder.path)) ?? [])
        let fileURL = dayFolder.appendingPathComponent(filename(for: session, existingNames: existingNames))
        let markdown = renderMarkdown(session: session, notes: notes)

        do {
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            throw ExportError.writeFailed(underlying: error)
        }
        return fileURL
    }

    /// `YYYY-MM-DD` — name of the per-day subfolder, local time zone.
    func dayFolderName(for session: RecordingSession) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return formatter.string(from: session.startedAt)
    }

    /// `HHmm-<slug>.md` — the date lives in the day folder, so the name
    /// carries only the time. Minute-resolution is enough to avoid
    /// collisions for realistic same-day meeting counts; if two
    /// sessions somehow start in the same minute a numeric suffix is added.
    /// `<slug>` is derived from the LLM-generated meeting title (spec:
    /// obsidian-export "Content-based filenames") so files read by their
    /// topic instead of a bare "meeting-notes" — falls back to that when
    /// no title is available (session not yet summarized, or an older
    /// session persisted before this field existed).
    func filename(for session: RecordingSession, existingNames: Set<String> = []) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmm"
        formatter.timeZone = .current
        let stamp = formatter.string(from: session.startedAt)
        let base = "\(stamp)-\(slug(from: session.notes?.title))"

        var candidate = "\(base).md"
        var suffix = 2
        while existingNames.contains(candidate) {
            candidate = "\(base)-\(suffix).md"
            suffix += 1
        }
        return candidate
    }

    /// Lowercases, replaces whitespace with hyphens, strips anything that
    /// isn't alphanumeric (Unicode-aware, so Cyrillic titles survive) or a
    /// hyphen, and caps length so one runaway LLM title can't produce an
    /// unreasonably long filename.
    private func slug(from title: String?) -> String {
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "meeting-notes"
        }
        let lowered = title.lowercased()
        let hyphenated = lowered.replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
        let stripped = hyphenated.unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }
            .map(Character.init)
        let collapsed = String(stripped).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard !collapsed.isEmpty else { return "meeting-notes" }
        return String(collapsed.prefix(60))
    }

    private func renderMarkdown(session: RecordingSession, notes: MeetingNotes) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = .current
        let dateOnly = DateFormatter()
        dateOnly.dateFormat = "yyyy-MM-dd"

        let displayTitle = notes.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Встреча \(dateOnly.string(from: session.startedAt))"
            : notes.title

        var frontmatter = "---\n"
        frontmatter += "date: \(dateOnly.string(from: session.startedAt))\n"
        frontmatter += "title: \(displayTitle)\n"
        frontmatter += "started_at: \(isoFormatter.string(from: session.startedAt))\n"
        frontmatter += "ended_at: \(isoFormatter.string(from: session.endedAt ?? session.startedAt))\n"
        frontmatter += "duration_minutes: \(session.durationMinutes)\n"
        frontmatter += "---\n"

        // Headings and placeholders are Russian to match the summarization
        // prompt's output language (see OpenAISummarizationClient) — this
        // app is built for the author's own Russian-language work meetings.
        // Deliberately no blank lines anywhere (heading-to-content,
        // section-to-section) — a dense, source-compact note rather than
        // conventional Markdown spacing; this is a personal-preference
        // formatting choice, not a CommonMark requirement.
        // Section order follows the n8n "default" meeting-summary layout
        // (spec: obsidian-export "Section order in exported note").
        var body = "## Контекст и цель\n\(notes.summary)\n"
        body += "## Ключевые итоги\n"
        body += renderTopics(notes.topics)
        body += "## Решения\n"
        body += renderBullets(notes.decisions)
        body += "## Действия\n"
        if notes.actionItems.isEmpty {
            body += "- (нет)\n"
        } else {
            body += notes.actionItems.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n"
        }
        body += "## Риски / блокеры\n"
        body += renderBullets(notes.risks)
        body += "## Открытые вопросы\n"
        body += renderBullets(notes.openQuestions)
        body += "## Что было хорошо\n"
        body += renderBullets(notes.positives)
        body += "## Что можно улучшить\n"
        body += renderBullets(notes.improvements)

        return frontmatter + body
    }

    /// Renders `positives`/`improvements` as a plain bullet list, or the
    /// same "(нет)" placeholder used for empty `actionItems` — these are
    /// meta-feedback about how the meeting itself went (spec:
    /// meeting-summarization "Meeting retrospective feedback"), grounded
    /// in what actually happened rather than always populated.
    private func renderBullets(_ items: [String]) -> String {
        guard !items.isEmpty else { return "- (нет)\n" }
        return items.map { "- \($0)" }.joined(separator: "\n") + "\n"
    }

    /// Renders key points grouped by topic (spec: meeting-summarization
    /// "Topic grouping") — one `### <name>` sub-heading plus its bullets
    /// per named topic, or just the bullets when a topic has no name (the
    /// legacy-decode fallback in `MeetingNotes`). Topics with no points at
    /// all are dropped rather than left as a bare, content-free heading —
    /// this can happen if the model names a topic but doesn't attach any
    /// points to it. Mirrors the empty-state handling already used for
    /// `actionItems` below. Always ends with a trailing newline so the
    /// caller can append the next section heading directly, with no blank
    /// line in between (see `renderMarkdown`'s no-blank-lines convention).
    private func renderTopics(_ topics: [MeetingTopic]) -> String {
        let renderable = topics.filter { !$0.points.isEmpty }
        guard !renderable.isEmpty else { return "(нет)\n" }
        return renderable.map { topic in
            let bullets = topic.points.map { "- \($0)" }.joined(separator: "\n")
            guard let name = topic.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return bullets
            }
            return "### \(name)\n\(bullets)"
        }.joined(separator: "\n") + "\n"
    }
}
