import Foundation

enum ExportError: Error, LocalizedError {
    case noVaultFolderConfigured
    case writeFailed(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .noVaultFolderConfigured:
            return "No notes folder configured. Choose a folder in Setup Wizard or Settings before exporting notes."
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

        let trimmedTranscript = session.transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let markdown: String
        if let notes = session.notes {
            markdown = renderMarkdown(session: session, notes: notes)
        } else if !trimmedTranscript.isEmpty {
            markdown = renderTranscriptOnlyMarkdown(session: session, transcript: trimmedTranscript)
        } else {
            throw ExportError.writeFailed(underlying: ProviderError.malformedResponse("no notes or transcript to export"))
        }

        let layout = settings.notesFolderLayout
        let targetFolder: URL = switch layout {
        case .dailyFolders:
            vaultFolder.appendingPathComponent(dayFolderName(for: session), isDirectory: true)
        case .flat:
            vaultFolder
        }

        do {
            try fileManager.createDirectory(at: targetFolder, withIntermediateDirectories: true)
        } catch {
            throw ExportError.writeFailed(underlying: error)
        }

        // `filename(for:existingNames:layout:)` only avoids collisions among the
        // names it's given — without actually listing the target folder
        // here, `existingNames` was always the empty default, so two
        // sessions ending in the same minute silently overwrote each
        // other's notes despite the numeric-suffix logic existing.
        let existingNames = Set((try? fileManager.contentsOfDirectory(atPath: targetFolder.path)) ?? [])
        let fileURL = targetFolder.appendingPathComponent(
            filename(for: session, existingNames: existingNames, layout: layout)
        )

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

    /// Filename for the exported note, avoiding same-minute collisions with
    /// a numeric suffix.
    func filename(
        for session: RecordingSession,
        existingNames: Set<String> = [],
        layout: NotesFolderLayout = .dailyFolders
    ) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmm"
        formatter.timeZone = .current
        let stamp = formatter.string(from: session.startedAt)
        let noteSlug = slug(from: session.notes?.title)
        let base: String = switch layout {
        case .dailyFolders:
            "\(stamp)-\(noteSlug)"
        case .flat:
            "\(dayFolderName(for: session))-\(stamp)-\(noteSlug)"
        }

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
        dateOnly.timeZone = .current
        let timeOnly = DateFormatter()
        timeOnly.dateFormat = "HH:mm"
        timeOnly.timeZone = .current

        let dateString = dateOnly.string(from: session.startedAt)
        let displayTitle = notes.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Встреча \(dateString)"
            : notes.title

        let actionBlock = notes.actionItems.isEmpty
            ? "- (нет)"
            : notes.actionItems.map { "- [ ] \($0)" }.joined(separator: "\n")

        let sections: [(heading: String, content: String)] = [
            ("## Контекст и цель", notes.summary),
            ("## Ключевые итоги", renderTopics(notes.topics, blankLineBetween: settings.notesMarkdownStyle == .plainMarkdown)),
            ("## Решения", renderBullets(notes.decisions)),
            ("## Действия", actionBlock),
            ("## Риски / блокеры", renderBullets(notes.risks)),
            ("## Открытые вопросы", renderBullets(notes.openQuestions)),
            ("## Что было хорошо", renderBullets(notes.positives)),
            ("## Что можно улучшить", renderBullets(notes.improvements))
        ]

        return formatSections(
            session: session,
            displayTitle: displayTitle,
            dateString: dateString,
            timeString: timeOnly.string(from: session.startedAt),
            isoFormatter: isoFormatter,
            sections: sections
        )
    }

    private func renderTranscriptOnlyMarkdown(session: RecordingSession, transcript: String) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = .current
        let dateOnly = DateFormatter()
        dateOnly.dateFormat = "yyyy-MM-dd"
        dateOnly.timeZone = .current
        let timeOnly = DateFormatter()
        timeOnly.dateFormat = "HH:mm"
        timeOnly.timeZone = .current

        let dateString = dateOnly.string(from: session.startedAt)
        let displayTitle = "Запись встречи \(dateString)"

        var sections: [(heading: String, content: String)] = []
        let trimmedLiveNotes = session.liveNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLiveNotes.isEmpty {
            sections.append(("## Заметки", trimmedLiveNotes))
        }
        sections.append(("## Транскрипт", transcript))

        return formatSections(
            session: session,
            displayTitle: displayTitle,
            dateString: dateString,
            timeString: timeOnly.string(from: session.startedAt),
            isoFormatter: isoFormatter,
            sections: sections
        )
    }

    private func formatSections(
        session: RecordingSession,
        displayTitle: String,
        dateString: String,
        timeString: String,
        isoFormatter: ISO8601DateFormatter,
        sections: [(heading: String, content: String)]
    ) -> String {
        switch settings.notesMarkdownStyle {
        case .obsidianFrontmatter:
            var frontmatter = "---\n"
            frontmatter += "date: \(dateString)\n"
            frontmatter += "title: \(displayTitle)\n"
            frontmatter += "started_at: \(isoFormatter.string(from: session.startedAt))\n"
            frontmatter += "ended_at: \(isoFormatter.string(from: session.endedAt ?? session.startedAt))\n"
            frontmatter += "duration_minutes: \(session.durationMinutes)\n"
            frontmatter += "---\n"

            // Deliberately no blank lines anywhere in Obsidian compact mode.
            let body = sections.map { "\($0.heading)\n\($0.content)" }.joined(separator: "\n") + "\n"
            return frontmatter + body

        case .plainMarkdown:
            let header = "# \(displayTitle)\n\n_\(dateString), \(timeString) · \(session.durationMinutes) мин_\n\n"
            let body = sections.map { "\($0.heading)\n\n\($0.content)" }.joined(separator: "\n\n") + "\n"
            return header + body
        }
    }

    private func renderBullets(_ items: [String]) -> String {
        guard !items.isEmpty else { return "- (нет)" }
        return items.map { "- \($0)" }.joined(separator: "\n")
    }

    private func renderTopics(_ topics: [MeetingTopic], blankLineBetween: Bool) -> String {
        let renderable = topics.filter { !$0.points.isEmpty }
        guard !renderable.isEmpty else { return "(нет)" }
        let separator = blankLineBetween ? "\n\n" : "\n"
        return renderable.map { topic in
            let bullets = topic.points.map { "- \($0)" }.joined(separator: "\n")
            guard let name = topic.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return bullets
            }
            return "### \(name)\n\(bullets)"
        }.joined(separator: separator)
    }
}
