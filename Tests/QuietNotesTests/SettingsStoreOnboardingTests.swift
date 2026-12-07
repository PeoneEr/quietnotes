import XCTest
@testable import QuietNotes

final class SettingsStoreOnboardingTests: XCTestCase {
    private func makeStore() -> SettingsStore {
        SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-onboarding-tests-\(UUID().uuidString)")!)
    }

    func testDefaultsPreserveBackwardCompatibleStorageSettings() {
        let store = makeStore()

        XCTAssertEqual(store.notesFolderLayout, .dailyFolders)
        XCTAssertEqual(store.notesMarkdownStyle, .obsidianFrontmatter)
        XCTAssertFalse(store.hasCompletedOnboarding)
        XCTAssertTrue(store.shouldShowOnboarding)
    }

    func testExistingUserWithFolderDoesNotTriggerOnboarding() {
        let store = makeStore()
        store.vaultFolder = URL(fileURLWithPath: "/tmp/ExistingVault", isDirectory: true)

        XCTAssertFalse(store.shouldShowOnboarding)
    }

    func testCompletedOnboardingSuppressesPromptEvenWithoutFolder() {
        let store = makeStore()
        store.hasCompletedOnboarding = true

        XCTAssertFalse(store.shouldShowOnboarding)
    }

    func testStorageSettingsRoundTrip() {
        let store = makeStore()
        store.notesFolderLayout = .flat
        store.notesMarkdownStyle = .plainMarkdown

        XCTAssertEqual(store.notesFolderLayout, .flat)
        XCTAssertEqual(store.notesMarkdownStyle, .plainMarkdown)
    }

    func testPresetsApplyExpectedFolderLayoutAndMarkdownStyle() {
        let store = makeStore()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-preset-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        NotesStoragePreset.plainFolder.apply(to: store, folder: folder, createDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(store.vaultFolder?.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(store.notesFolderLayout, .flat)
        XCTAssertEqual(store.notesMarkdownStyle, .plainMarkdown)

        NotesStoragePreset.obsidianVault.apply(to: store, folder: folder)
        XCTAssertEqual(store.notesFolderLayout, .dailyFolders)
        XCTAssertEqual(store.notesMarkdownStyle, .obsidianFrontmatter)
    }
}
