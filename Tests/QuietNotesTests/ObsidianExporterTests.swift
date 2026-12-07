import XCTest
@testable import QuietNotes

final class ObsidianExporterTests: XCTestCase {
    func testFilenameIsTimestampBased() {
        let exporter = ObsidianExporter()
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))

        let filename = exporter.filename(for: session)

        XCTAssertTrue(filename.hasSuffix("-meeting-notes.md"))
    }

    func testFilenameAvoidsCollisionWithNumericSuffix() {
        let exporter = ObsidianExporter()
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let first = exporter.filename(for: session)

        let second = exporter.filename(for: session, existingNames: [first])

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(second.hasSuffix("-meeting-notes-2.md"))
    }

    func testFilenameUsesSlugOfNotesTitleWhenAvailable() {
        let exporter = ObsidianExporter()
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(summary: "s", topics: [], actionItems: [], title: "Синк по релизу r26")

        let filename = exporter.filename(for: session)

        XCTAssertTrue(filename.hasSuffix("-синк-по-релизу-r26.md"), filename)
    }

    func testFilenameFallsBackToGenericNameWhenTitleIsBlank() {
        let exporter = ObsidianExporter()
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(summary: "s", topics: [], actionItems: [], title: "   ")

        let filename = exporter.filename(for: session)

        XCTAssertTrue(filename.hasSuffix("-meeting-notes.md"))
    }

    func testFilenameHasTimeOnlyAndFolderHasDate() {
        let exporter = ObsidianExporter()
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 6, hour: 14, minute: 30))!
        let session = RecordingSession(startedAt: start)
        session.notes = MeetingNotes(summary: "s", topics: [], actionItems: [], title: "Синк по релизу")

        XCTAssertEqual(exporter.dayFolderName(for: session), "2026-10-06")
        XCTAssertEqual(exporter.filename(for: session), "1430-синк-по-релизу.md")
    }

    func testExportWritesIntoDateFolderAndKeepsCollidingNamesDistinct() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 6, hour: 14, minute: 30))!
        let first = RecordingSession(startedAt: start)
        first.notes = MeetingNotes(summary: "s", topics: [], actionItems: [], title: "Синк")
        let second = RecordingSession(startedAt: start)
        second.notes = MeetingNotes(summary: "s", topics: [], actionItems: [], title: "Синк")

        let firstURL = try exporter.export(session: first)
        let secondURL = try exporter.export(session: second)

        XCTAssertEqual(firstURL.deletingLastPathComponent().lastPathComponent, "2026-10-06")
        XCTAssertEqual(firstURL.lastPathComponent, "1430-синк.md")
        XCTAssertEqual(secondURL.lastPathComponent, "1430-синк-2.md")
    }

    func testExportWritesMarkdownFileToVaultFolder() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.endedAt = Date(timeIntervalSince1970: 1_700_000_600) // +600s = 10m
        session.notes = MeetingNotes(
            summary: "We discussed the roadmap.",
            topics: [
                MeetingTopic(name: "Roadmap", points: ["Point one", "Point two"]),
                MeetingTopic(name: "Hiring", points: ["Point three"])
            ],
            actionItems: ["Follow up with design"],
            title: "Roadmap sync",
            positives: ["Stayed on time"],
            improvements: ["Send agenda beforehand"]
        )

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertTrue(contents.hasPrefix("---\n"))
        XCTAssertTrue(contents.contains("title: Roadmap sync"))
        XCTAssertTrue(contents.contains("duration_minutes: 10"))
        XCTAssertFalse(contents.contains("duration_seconds"))
        XCTAssertTrue(contents.contains("started_at:"))
        XCTAssertTrue(contents.contains("ended_at:"))
        XCTAssertFalse(contents.contains("recorded_at:"))
        XCTAssertTrue(contents.contains("## Контекст и цель"))
        XCTAssertTrue(contents.contains("We discussed the roadmap."))
        XCTAssertTrue(contents.contains("### Roadmap"))
        XCTAssertTrue(contents.contains("- Point one"))
        XCTAssertTrue(contents.contains("- Point two"))
        XCTAssertTrue(contents.contains("### Hiring"))
        XCTAssertTrue(contents.contains("- Point three"))
        XCTAssertTrue(contents.contains("- [ ] Follow up with design"))
        XCTAssertTrue(contents.contains("## Что было хорошо\n- Stayed on time"))
        XCTAssertTrue(contents.contains("## Что можно улучшить\n- Send agenda beforehand"))
    }

    func testExportRendersPlaceholderWhenNoRetrospectiveFeedback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(summary: "s", topics: [], actionItems: [])

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertTrue(contents.contains("## Что было хорошо\n- (нет)"))
        XCTAssertTrue(contents.contains("## Что можно улучшить\n- (нет)"))
    }

    func testExportRendersSectionsInOrderWithPlaceholders() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(summary: "s", topics: [], actionItems: [])

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertTrue(contents.contains("## Решения\n- (нет)\n## Действия\n- (нет)\n## Риски / блокеры\n- (нет)\n## Открытые вопросы\n- (нет)\n## Что было хорошо"))
        XCTAssertFalse(contents.contains("\n\n"))
    }

    func testExportRendersDecisionsRisksAndQuestions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(
            summary: "s", topics: [], actionItems: [],
            decisions: ["Выкатываем в пятницу"], risks: ["Нет доступа к стенду"], openQuestions: ["Кто владелец метрики?"]
        )

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertTrue(contents.contains("## Решения\n- Выкатываем в пятницу"))
        XCTAssertTrue(contents.contains("## Риски / блокеры\n- Нет доступа к стенду"))
        XCTAssertTrue(contents.contains("## Открытые вопросы\n- Кто владелец метрики?"))
    }

    func testExportRendersUnnamedTopicWithoutHeading() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(
            summary: "s",
            topics: [MeetingTopic(name: nil, points: ["Legacy point"])],
            actionItems: []
        )

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertTrue(contents.contains("- Legacy point"))
        XCTAssertFalse(contents.contains("###"))
    }

    func testExportFiltersTopicsWithNoPoints() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(
            summary: "s",
            topics: [MeetingTopic(name: "Empty topic", points: [])],
            actionItems: []
        )

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertFalse(contents.contains("Empty topic"))
        XCTAssertTrue(contents.contains("## Ключевые итоги\n(нет)"))
    }

    func testExportFallsBackToGenericTitleWhenNoTitleGenerated() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.notes = MeetingNotes(summary: "s", topics: [], actionItems: [])

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertTrue(contents.contains("title: Встреча "))
    }

    func testExportAvoidsCollisionWithExistingFileInVault() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        let exporter = ObsidianExporter(settings: settings)

        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let notes = MeetingNotes(summary: "x", topics: [], actionItems: [])

        let first = RecordingSession(startedAt: startedAt)
        first.notes = notes
        let firstURL = try exporter.export(session: first)

        // Same-minute second session — export() must actually see the
        // first file on disk and avoid overwriting it, not just avoid
        // colliding with names passed in by the caller.
        let second = RecordingSession(startedAt: startedAt)
        second.notes = notes
        let secondURL = try exporter.export(session: second)

        XCTAssertNotEqual(firstURL, secondURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondURL.path))
    }

    func testExportWithoutVaultFolderThrows() {
        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-tests-novault-\(UUID().uuidString)")!)
        let exporter = ObsidianExporter(settings: settings)
        let session = RecordingSession()
        session.notes = MeetingNotes(summary: "x", topics: [], actionItems: [])

        XCTAssertThrowsError(try exporter.export(session: session)) { error in
            XCTAssertTrue(error is ExportError)
        }
    }

    func testFlatLayoutExportsDirectlyIntoRootFolderWithDatePrefixAndCollisionSuffix() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-flat-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-flat-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        settings.notesFolderLayout = .flat
        let exporter = ObsidianExporter(settings: settings)

        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 14, minute: 30))!
        let first = RecordingSession(startedAt: start)
        first.notes = MeetingNotes(summary: "s", topics: [], actionItems: [], title: "Team Sync")
        let second = RecordingSession(startedAt: start)
        second.notes = MeetingNotes(summary: "s", topics: [], actionItems: [], title: "Team Sync")

        let firstURL = try exporter.export(session: first)
        let secondURL = try exporter.export(session: second)

        XCTAssertEqual(firstURL.deletingLastPathComponent().standardizedFileURL, tempDir.standardizedFileURL)
        XCTAssertEqual(firstURL.lastPathComponent, "2026-12-07-1430-team-sync.md")
        XCTAssertEqual(secondURL.lastPathComponent, "2026-12-07-1430-team-sync-2.md")
    }

    func testPlainMarkdownStyleUsesHeadingAndStandardBlankLinesWithoutFrontmatter() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-export-plain-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-export-plain-\(UUID().uuidString)")!)
        settings.vaultFolder = tempDir
        settings.notesFolderLayout = .flat
        settings.notesMarkdownStyle = .plainMarkdown
        let exporter = ObsidianExporter(settings: settings)

        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 14, minute: 30))!
        let session = RecordingSession(startedAt: start)
        session.endedAt = start.addingTimeInterval(900)
        session.notes = MeetingNotes(
            summary: "Discussed release.",
            topics: [
                MeetingTopic(name: "Packaging", points: ["Signed DMG", "Notarized"]),
                MeetingTopic(name: "Site", points: ["Deployed"])
            ],
            actionItems: ["Publish v0.2.0"],
            title: "Release Sync"
        )

        let fileURL = try exporter.export(session: session)
        let contents = try String(contentsOf: fileURL, encoding: .utf8)

        XCTAssertTrue(contents.hasPrefix("# Release Sync\n\n"))
        XCTAssertFalse(contents.hasPrefix("---\n"))
        XCTAssertTrue(contents.contains("_2026-12-07, 14:30 · 15 мин_"))
        XCTAssertTrue(contents.contains("## Контекст и цель\n\nDiscussed release."))
        XCTAssertTrue(contents.contains("### Packaging\n- Signed DMG\n- Notarized\n\n### Site\n- Deployed"))
        XCTAssertTrue(contents.contains("## Действия\n\n- [ ] Publish v0.2.0"))
    }
}
