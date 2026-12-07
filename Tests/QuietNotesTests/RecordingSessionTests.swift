import XCTest
@testable import QuietNotes

final class RecordingSessionTests: XCTestCase {
    func testDurationSecondsUsesEndedAtWhenSet() {
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_000))
        session.endedAt = Date(timeIntervalSince1970: 1_090)

        XCTAssertEqual(session.durationSeconds, 90)
    }

    func testDurationMinutesRoundsToNearestMinute() {
        let roundsDown = RecordingSession(startedAt: Date(timeIntervalSince1970: 0))
        roundsDown.endedAt = Date(timeIntervalSince1970: 29) // 29s -> 0m
        XCTAssertEqual(roundsDown.durationMinutes, 0)

        let roundsUp = RecordingSession(startedAt: Date(timeIntervalSince1970: 0))
        roundsUp.endedAt = Date(timeIntervalSince1970: 31) // 31s -> 1m
        XCTAssertEqual(roundsUp.durationMinutes, 1)

        let wholeMinutes = RecordingSession(startedAt: Date(timeIntervalSince1970: 0))
        wholeMinutes.endedAt = Date(timeIntervalSince1970: 2_090) // 34m50s -> 35m
        XCTAssertEqual(wholeMinutes.durationMinutes, 35)
    }

    func testDurationClockStringFormatsMinutesAndSeconds() {
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 0))
        session.endedAt = Date(timeIntervalSince1970: 65) // 1m5s

        XCTAssertEqual(session.durationClockString, "01:05")
    }

    func testDurationClockStringAddsHoursPastOneHour() {
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 0))
        session.endedAt = Date(timeIntervalSince1970: 3_725) // 1h2m5s

        XCTAssertEqual(session.durationClockString, "1:02:05")
    }

    func testUpdateStageChangesStage() {
        let session = RecordingSession()
        XCTAssertEqual(session.stage, .recording)

        session.update(stage: .transcribing)

        XCTAssertEqual(session.stage, .transcribing)
    }

    // MARK: - Codable (persistence round trip — see SessionStore)

    func testCodableRoundTripPreservesAllFields() throws {
        let session = RecordingSession(startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        session.audioFileURL = URL(fileURLWithPath: "/tmp/audio.wav")
        session.endedAt = Date(timeIntervalSince1970: 1_700_000_600)
        session.transcript = "hello"
        session.notes = MeetingNotes(summary: "s", topics: [MeetingTopic(name: "Topic", points: ["a"])], actionItems: ["b"], title: "t", positives: ["went well"], improvements: ["could improve"])
        session.update(stage: .exported(notePath: URL(fileURLWithPath: "/tmp/note.md")))
        session.liveNotes = "push back on Q3 date"

        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: data)

        XCTAssertEqual(decoded.id, session.id)
        XCTAssertEqual(decoded.startedAt, session.startedAt)
        XCTAssertEqual(decoded.audioFileURL, session.audioFileURL)
        XCTAssertEqual(decoded.endedAt, session.endedAt)
        XCTAssertEqual(decoded.transcript, session.transcript)
        XCTAssertEqual(decoded.notes, session.notes)
        XCTAssertEqual(decoded.stage, session.stage)
        XCTAssertEqual(decoded.liveNotes, session.liveNotes)
    }

    func testCodableRoundTripPreservesFailedStageWithMessage() throws {
        let session = RecordingSession()
        session.update(stage: .failed(stage: .summarization, message: "boom"))

        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: data)

        XCTAssertEqual(decoded.stage, .failed(stage: .summarization, message: "boom"))
    }

    func testCodableRoundTripWithNoOptionalFieldsSet() throws {
        let session = RecordingSession()

        let data = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(RecordingSession.self, from: data)

        XCTAssertNil(decoded.audioFileURL)
        XCTAssertNil(decoded.endedAt)
        XCTAssertNil(decoded.transcript)
        XCTAssertNil(decoded.notes)
        XCTAssertEqual(decoded.stage, .recording)
        XCTAssertEqual(decoded.liveNotes, "")
    }

    /// `liveNotes` was added after this app already had persisted "Recent
    /// Meetings" on disk — old JSON without the key must still decode
    /// (to "") instead of wiping the whole list (same pattern as
    /// `MeetingNotes.title` below). Simulate "old format" by encoding a
    /// real session and stripping the `liveNotes` key back out, rather
    /// than hand-writing `stage`'s (synthesized) JSON shape.
    func testRecordingSessionDecodesOldFormatWithoutLiveNotesField() throws {
        let session = RecordingSession()
        session.liveNotes = "should not survive the strip below"

        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as! [String: Any]
        json.removeValue(forKey: "liveNotes")
        let oldFormatData = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(RecordingSession.self, from: oldFormatData)

        XCTAssertEqual(decoded.liveNotes, "")
    }

    /// `MeetingNotes.title` was added after this app already had persisted
    /// "Recent Meetings" on disk (see SessionStore) — old JSON without the
    /// key must still decode instead of wiping the whole list. This JSON
    /// also predates topic grouping (flat `keyPoints`, no `topics` key) —
    /// see `testMeetingNotesDecodesOldFormatWithFlatKeyPoints` below for
    /// that migration specifically.
    func testMeetingNotesDecodesOldFormatWithoutTitleField() throws {
        let oldFormatJSON = """
        {"summary": "s", "keyPoints": ["a"], "actionItems": ["b"]}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MeetingNotes.self, from: oldFormatJSON)

        XCTAssertEqual(decoded.summary, "s")
        XCTAssertEqual(decoded.title, "")
    }

    /// `positives`/`improvements` were added after this app already had
    /// persisted "Recent Meetings" on disk — old JSON without those keys
    /// must still decode (to `[]`) instead of wiping the whole list (same
    /// pattern as `title` above).
    func testMeetingNotesDecodesOldFormatWithoutRetrospectiveFields() throws {
        let oldFormatJSON = """
        {"summary": "s", "topics": [], "actionItems": ["b"], "title": "t"}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MeetingNotes.self, from: oldFormatJSON)

        XCTAssertEqual(decoded.positives, [])
        XCTAssertEqual(decoded.improvements, [])
    }

    /// `decisions`/`risks`/`openQuestions` follow the same
    /// decodeIfPresent-with-fallback rule (spec: meeting-summarization
    /// "Old persisted session").
    func testMeetingNotesDecodesOldFormatWithoutDecisionsRisksQuestions() throws {
        let oldFormatJSON = """
        {"summary": "s", "topics": [], "actionItems": [], "title": "t", "positives": [], "improvements": []}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MeetingNotes.self, from: oldFormatJSON)

        XCTAssertEqual(decoded.decisions, [])
        XCTAssertEqual(decoded.risks, [])
        XCTAssertEqual(decoded.openQuestions, [])
    }

    /// `topics` replaced the flat `keyPoints: [String]` — old persisted
    /// sessions still have `keyPoints` and no `topics` key. They must
    /// decode as a single unnamed topic wrapping the old flat list,
    /// rather than throwing and wiping "Recent Meetings" (same
    /// backward-compat concern as `title` above).
    func testMeetingNotesDecodesOldFormatWithFlatKeyPoints() throws {
        let oldFormatJSON = """
        {"summary": "s", "keyPoints": ["a", "b"], "actionItems": []}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MeetingNotes.self, from: oldFormatJSON)

        XCTAssertEqual(decoded.topics.count, 1)
        XCTAssertNil(decoded.topics.first?.name)
        XCTAssertEqual(decoded.topics.first?.points, ["a", "b"])
    }

    /// Same migration, but the old flat list was empty — must decode to
    /// no topics at all, not a single empty-points topic.
    func testMeetingNotesDecodesOldFormatWithEmptyFlatKeyPoints() throws {
        let oldFormatJSON = """
        {"summary": "s", "keyPoints": [], "actionItems": []}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MeetingNotes.self, from: oldFormatJSON)

        XCTAssertEqual(decoded.topics, [])
    }
}
