import XCTest
@testable import QuietNotes

/// Covers the prompt-construction behavior described in the
/// meeting-summarization delta spec: "Summarization with no live notes"
/// (byte-for-byte unchanged request) and "Summarization with live notes
/// present" (a clearly delimited notes section, worded as structure/emphasis
/// rather than a source of facts). Exercises the pure static functions
/// directly rather than `summarize(transcript:liveNotes:)` itself, which
/// needs a real keychain entry and network access.
final class OpenAISummarizationClientTests: XCTestCase {
    private let transcript = "участник A сказал X, участник B ответил Y"

    // MARK: - No live notes: unchanged from today's behavior

    func testUserMessageIsTranscriptVerbatimWhenLiveNotesEmpty() {
        XCTAssertEqual(
            OpenAISummarizationClient.userMessageContent(transcript: transcript, liveNotes: ""),
            transcript
        )
    }

    func testUserMessageIsTranscriptVerbatimWhenLiveNotesWhitespaceOnly() {
        XCTAssertEqual(
            OpenAISummarizationClient.userMessageContent(transcript: transcript, liveNotes: "   \n  "),
            transcript
        )
    }

    func testSystemMessageIsUnchangedWhenLiveNotesEmpty() {
        let withoutNotes = OpenAISummarizationClient.systemMessageContent(liveNotes: "")
        XCTAssertFalse(withoutNotes.contains("пометки"))
        XCTAssertFalse(withoutNotes.lowercased().contains("live"))
    }

    // MARK: - Live notes present: delimited section, structure/emphasis wording

    func testUserMessageIncludesDelimitedLiveNotesSectionBeforeTranscript() {
        let content = OpenAISummarizationClient.userMessageContent(
            transcript: transcript,
            liveNotes: "push back on Q3 date"
        )
        XCTAssertTrue(content.contains("push back on Q3 date"))
        XCTAssertTrue(content.contains(transcript))
        // The notes come first, clearly separated from the transcript that
        // follows — so the model can tell the two apart.
        let notesRange = content.range(of: "push back on Q3 date")!
        let transcriptRange = content.range(of: transcript)!
        XCTAssertTrue(notesRange.lowerBound < transcriptRange.lowerBound)
    }

    func testUserMessageTrimsLiveNotesWhitespace() {
        let content = OpenAISummarizationClient.userMessageContent(
            transcript: transcript,
            liveNotes: "  push back on Q3 date  \n"
        )
        XCTAssertFalse(content.contains("  push back on Q3 date  \n"))
        XCTAssertTrue(content.contains("push back on Q3 date"))
    }

    func testSystemMessageAddsInstructionsWhenLiveNotesPresent() {
        let withNotes = OpenAISummarizationClient.systemMessageContent(liveNotes: "push back on Q3 date")
        let withoutNotes = OpenAISummarizationClient.systemMessageContent(liveNotes: "")
        // Additive, not a replacement — the base instructions are still there.
        XCTAssertTrue(withNotes.hasPrefix(withoutNotes))
        XCTAssertTrue(withNotes.count > withoutNotes.count)
        // Tells the model to treat notes as structure/emphasis, transcript as
        // the source of facts (spec: "use it as structure/emphasis while
        // still drawing facts from the transcript").
        XCTAssertTrue(withNotes.contains("транскрипт"))
    }

    func testSystemMessageTreatsWhitespaceOnlyLiveNotesAsAbsent() {
        XCTAssertEqual(
            OpenAISummarizationClient.systemMessageContent(liveNotes: "   \n  "),
            OpenAISummarizationClient.systemMessageContent(liveNotes: "")
        )
    }
}
