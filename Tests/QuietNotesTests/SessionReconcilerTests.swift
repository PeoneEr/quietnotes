import XCTest
@testable import QuietNotes

final class SessionReconcilerTests: XCTestCase {
    func testExportedIsLeftAlone() {
        let result = SessionReconciler.reconcile(
            stage: .exported(notePath: URL(fileURLWithPath: "/tmp/note.md")),
            recoveredAudioURL: nil
        )
        XCTAssertNil(result)
    }

    func testFailedIsLeftAlone() {
        let result = SessionReconciler.reconcile(
            stage: .failed(stage: .transcription, message: "some prior failure"),
            recoveredAudioURL: nil
        )
        XCTAssertNil(result)
    }

    func testRecordingWithRecoveredAudioUsesRecoveredMessage() throws {
        let result = try XCTUnwrap(SessionReconciler.reconcile(
            stage: .recording,
            recoveredAudioURL: URL(fileURLWithPath: "/tmp/meeting.wav")
        ))
        guard case .failed(let stage, let message) = result else {
            return XCTFail("expected .failed, got \(result)")
        }
        XCTAssertEqual(stage, .transcription)
        XCTAssertEqual(message, SessionReconciler.recoveredMessage)
    }

    func testRecordingWithoutRecoveredAudioUsesUnrecoverableMessage() throws {
        let result = try XCTUnwrap(SessionReconciler.reconcile(stage: .recording, recoveredAudioURL: nil))
        guard case .failed(let stage, let message) = result else {
            return XCTFail("expected .failed, got \(result)")
        }
        XCTAssertEqual(stage, .transcription)
        XCTAssertEqual(message, SessionReconciler.unrecoverableMessage)
    }

    func testTranscribingMapsToFailedTranscription() throws {
        let result = try XCTUnwrap(SessionReconciler.reconcile(stage: .transcribing, recoveredAudioURL: nil))
        XCTAssertEqual(result, .failed(stage: .transcription, message: SessionReconciler.interruptedMessage))
    }

    func testSummarizingMapsToFailedSummarization() throws {
        let result = try XCTUnwrap(SessionReconciler.reconcile(stage: .summarizing, recoveredAudioURL: nil))
        XCTAssertEqual(result, .failed(stage: .summarization, message: SessionReconciler.interruptedMessage))
    }

    func testExportingMapsToFailedExport() throws {
        let result = try XCTUnwrap(SessionReconciler.reconcile(stage: .exporting, recoveredAudioURL: nil))
        XCTAssertEqual(result, .failed(stage: .export, message: SessionReconciler.interruptedMessage))
    }

    /// `recoveredAudioURL` is only consulted for `.recording` — a stray
    /// non-nil value on any other stage must not change the outcome.
    func testRecoveredAudioURLIsIgnoredForNonRecordingStages() throws {
        let result = try XCTUnwrap(SessionReconciler.reconcile(
            stage: .transcribing,
            recoveredAudioURL: URL(fileURLWithPath: "/tmp/irrelevant.wav")
        ))
        XCTAssertEqual(result, .failed(stage: .transcription, message: SessionReconciler.interruptedMessage))
    }
}
