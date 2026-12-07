import XCTest
import UserNotifications
@testable import QuietNotes

final class CompletionNotifierTests: XCTestCase {
    private final class FakePoster: NotificationPoster {
        var addedRequests: [UNNotificationRequest] = []
        var authorizationRequested = false
        var requestedOptions: UNAuthorizationOptions = []

        func requestAuthorization(options: UNAuthorizationOptions, completionHandler: @escaping (Bool, Error?) -> Void) {
            authorizationRequested = true
            requestedOptions = options
            completionHandler(true, nil)
        }

        func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: ((Error?) -> Void)?) {
            addedRequests.append(request)
            completionHandler?(nil)
        }
    }

    func testExportedStagePostsNotificationWithNotePathInBody() {
        let poster = FakePoster()
        let notifier = CompletionNotifier(center: poster)
        let notePath = URL(fileURLWithPath: "/tmp/2026-08-21-standup.md")

        notifier.notify(for: .exported(notePath: notePath))

        XCTAssertEqual(poster.addedRequests.count, 1)
        let content = poster.addedRequests[0].content
        XCTAssertEqual(content.title, "Meeting notes ready")
        XCTAssertEqual(content.body, "2026-08-21-standup.md")
        XCTAssertEqual(content.sound, .default)
    }

    func testFailedStagePostsNotificationWithMessageInBody() {
        let poster = FakePoster()
        let notifier = CompletionNotifier(center: poster)

        notifier.notify(for: .failed(stage: .transcription, message: "HTTP 413"))

        XCTAssertEqual(poster.addedRequests.count, 1)
        let content = poster.addedRequests[0].content
        XCTAssertEqual(content.title, "Recording failed (transcription)")
        XCTAssertEqual(content.body, "HTTP 413")
        XCTAssertEqual(content.sound, .default)
    }

    func testNonTerminalStagesDoNotPostAnyNotification() {
        let poster = FakePoster()
        let notifier = CompletionNotifier(center: poster)
        let nonTerminalStages: [SessionStage] = [.recording, .transcribing, .summarizing, .exporting]

        for stage in nonTerminalStages {
            notifier.notify(for: stage)
        }

        XCTAssertTrue(poster.addedRequests.isEmpty)
    }

    func testRequestAuthorizationAsksForAlertAndSound() {
        let poster = FakePoster()
        let notifier = CompletionNotifier(center: poster)

        notifier.requestAuthorization()

        XCTAssertTrue(poster.authorizationRequested)
        XCTAssertEqual(poster.requestedOptions, [.alert, .sound])
    }
}
