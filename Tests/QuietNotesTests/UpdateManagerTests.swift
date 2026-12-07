import XCTest
@testable import QuietNotes

final class UpdateManagerTests: XCTestCase {
    @MainActor
    func testUpdateManagerIsSafeNoOpOutsidePackagedAppBundle() {
        let manager = UpdateManager(bundle: Bundle(for: UpdateManagerTests.self))

        XCTAssertFalse(manager.isAvailable)
        XCTAssertFalse(manager.automaticallyChecksForUpdates)
        manager.checkForUpdates()
    }

    @MainActor
    func testVersionDisplayFallsBackCleanly() {
        let display = UpdateManager.versionDisplay(for: Bundle(for: UpdateManagerTests.self))
        XCTAssertFalse(display.isEmpty)
        XCTAssertTrue(display.contains("("))
    }
}
