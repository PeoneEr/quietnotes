import XCTest
@testable import QuietNotes

final class KeychainStoreTests: XCTestCase {
    // A dedicated test-only service — never the production
    // "ru.vbritvich.quietnotes.apikeys" one, so running tests can't touch
    // the user's real, live Groq/OpenAI keys.
    private let store = KeychainStore(service: "ru.vbritvich.quietnotes.apikeys.tests")

    override func tearDown() {
        try? store.delete(.groq)
        try? store.delete(.openAI)
        super.tearDown()
    }

    func testSetThenGetRoundTrips() throws {
        try store.set("test-key-value", for: .groq)

        XCTAssertEqual(try store.get(.groq), "test-key-value")
    }

    func testUpdateOverwritesExistingValue() throws {
        try store.set("first-value", for: .groq)
        try store.set("second-value", for: .groq)

        XCTAssertEqual(try store.get(.groq), "second-value")
    }

    func testGetReturnsNilWhenNoKeyStored() throws {
        XCTAssertNil(try store.get(.openAI))
    }

    func testHasKeyReflectsPresence() throws {
        XCTAssertFalse(store.hasKey(for: .groq))
        try store.set("present", for: .groq)
        XCTAssertTrue(store.hasKey(for: .groq))
    }

    func testDeleteRemovesValue() throws {
        try store.set("to-delete", for: .groq)
        try store.delete(.groq)

        XCTAssertNil(try store.get(.groq))
    }
}
