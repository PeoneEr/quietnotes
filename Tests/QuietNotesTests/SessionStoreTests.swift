import XCTest
@testable import QuietNotes

final class SessionStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-sessionstore-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func testLoadReturnsEmptyArrayWhenNothingSaved() {
        let store = SessionStore(directory: tempDir)

        XCTAssertEqual(store.load().count, 0)
    }

    func testSaveThenLoadRoundTripsSessions() {
        let store = SessionStore(directory: tempDir)
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.transcript = "hello"
        session.update(stage: .failed(stage: .transcription, message: "boom"))

        store.save([session])
        let loaded = store.load()

        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.id, session.id)
        XCTAssertEqual(loaded.first?.transcript, "hello")
        XCTAssertEqual(loaded.first?.stage, .failed(stage: .transcription, message: "boom"))
    }

    func testSaveOverwritesPreviousContents() {
        let store = SessionStore(directory: tempDir)
        store.save([RecordingSession()])

        store.save([])

        XCTAssertEqual(store.load().count, 0)
    }

    func testSaveCreatesDirectoryIfMissing() {
        // `tempDir` is never created here — save() must create it (and
        // any intermediate components) itself, the same way a first-run
        // app with no prior Application Support/QuietNotes folder would.
        let store = SessionStore(directory: tempDir)

        store.save([RecordingSession()])

        XCTAssertEqual(store.load().count, 1)
    }
}
