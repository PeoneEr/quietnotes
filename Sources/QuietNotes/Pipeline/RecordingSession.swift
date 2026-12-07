import Foundation

/// The stage a single recording session is currently in. Drives the
/// menu bar status display (see MenuBarController) — spec:
/// menu-bar-control "Pipeline status visibility".
enum SessionStage: Equatable, Codable {
    case recording
    case transcribing
    case summarizing
    case exporting
    case exported(notePath: URL)
    case failed(stage: FailedStage, message: String)

    enum FailedStage: String, Equatable, Codable {
        case transcription
        case summarization
        case export
    }
}

/// One meeting recording, from the moment "Start Recording" is pressed
/// until its notes are exported (or the pipeline fails). Identity is a
/// UUID plus the start timestamp so filenames and frontmatter can be
/// derived deterministically.
///
/// This instance is genuinely shared across concurrency domains —
/// `MenuBarController` (`@MainActor`) reads/writes it directly, and
/// `MeetingPipeline` (a separate `actor`) mutates it while `await`-ing
/// network calls in between. `@unchecked Sendable` is only honest here
/// because every mutable property below is funneled through `lock`; do
/// not add a stored property without also going through it.
final class RecordingSession: Identifiable, @unchecked Sendable {
    let id: UUID
    let startedAt: Date

    private let lock = NSLock()
    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private var _audioFileURL: URL?
    /// Raw locally-recorded audio file (see AudioRecorder). Kept on disk
    /// for the lifetime of the app run so a failed transcription never
    /// loses the source recording (spec: transcription "Provider failure
    /// handling").
    var audioFileURL: URL? {
        get { withLock { _audioFileURL } }
        set { withLock { _audioFileURL = newValue } }
    }

    private var _endedAt: Date?
    var endedAt: Date? {
        get { withLock { _endedAt } }
        set { withLock { _endedAt = newValue } }
    }

    private var _transcript: String?
    var transcript: String? {
        get { withLock { _transcript } }
        set { withLock { _transcript = newValue } }
    }

    private var _notes: MeetingNotes?
    var notes: MeetingNotes? {
        get { withLock { _notes } }
        set { withLock { _notes = newValue } }
    }

    private var _stage: SessionStage = .recording
    var stage: SessionStage {
        withLock { _stage }
    }

    private var _liveNotes: String = ""
    /// Free-form notes the user types during the meeting via the
    /// non-activating notes panel — spec: realtime-notebook "Free-form
    /// note capture, no live transcript". Persisted alongside the rest of
    /// the session so it survives a crash (spec: realtime-notebook "Notes
    /// persist across a crash") and is later handed to summarization
    /// (spec: realtime-notebook "Live notes feed into summarization").
    var liveNotes: String {
        get { withLock { _liveNotes } }
        set { withLock { _liveNotes = newValue } }
    }

    init(id: UUID = UUID(), startedAt: Date = Date()) {
        self.id = id
        self.startedAt = startedAt
    }

    func update(stage: SessionStage) {
        withLock { _stage = stage }
    }

    var durationSeconds: Int {
        let end = endedAt ?? Date()
        return max(0, Int(end.timeIntervalSince(startedAt)))
    }

    /// Human-facing duration for exported notes — spec: obsidian-export
    /// "Meeting duration display" wants minutes, not raw seconds. Rounded
    /// (not floored) to the nearest minute so a 34m50s meeting reads as
    /// "35", matching how a person would describe it out loud.
    var durationMinutes: Int {
        Int((Double(durationSeconds) / 60).rounded())
    }

    /// Live "MM:SS" (or "H:MM:SS" past an hour) for the menu bar's ticking
    /// duration display while recording — spec: menu-bar-control "Pipeline
    /// status visibility". Unlike `durationMinutes` this is never rounded:
    /// a per-second display that skipped seconds would look broken.
    var durationClockString: String {
        let total = durationSeconds
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// All mutable fields read under a single `lock` acquisition — used by
    /// `encode(to:)` so persistence sees one consistent moment in time.
    /// Reading each computed property separately (one lock/unlock per
    /// field) would let `MeetingPipeline` advance `stage` between two of
    /// those reads, producing an impossible combination on disk (e.g.
    /// `stage: .summarizing` alongside `transcript: nil`).
    fileprivate struct Snapshot {
        var audioFileURL: URL?
        var endedAt: Date?
        var transcript: String?
        var notes: MeetingNotes?
        var stage: SessionStage
        var liveNotes: String
    }

    fileprivate func snapshot() -> Snapshot {
        withLock {
            Snapshot(audioFileURL: _audioFileURL, endedAt: _endedAt, transcript: _transcript, notes: _notes, stage: _stage, liveNotes: _liveNotes)
        }
    }
}

/// A single topic/question discussed during the meeting, with the key
/// points that came up under it — spec: meeting-summarization "Topic
/// grouping" (key points are grouped by topic instead of one flat stream,
/// so a meeting covering several unrelated questions stays legible in the
/// generated notes and the exported Markdown). `name` is `nil` when there
/// is no real topic label; today that only happens via the legacy-decode
/// fallback below, wrapping a pre-topic-grouping `MeetingNotes` as a
/// single unnamed topic.
struct MeetingTopic: Equatable, Codable {
    var name: String?
    var points: [String]
}

/// Structured output of the summarization step. Matches the sections
/// required by spec: meeting-summarization "Structured notes generation"
/// (a summary, key points grouped by topic, and action items), plus a
/// short LLM-generated `title` (spec: obsidian-export "Content-based
/// filenames") used to name the exported note instead of a bare
/// timestamp.
struct MeetingNotes: Equatable {
    var summary: String
    var topics: [MeetingTopic]
    var actionItems: [String]
    var title: String
    /// What went well specifically about how *this* meeting played out
    /// (spec: meeting-summarization "Meeting retrospective feedback") —
    /// grounded in what actually happened, not a generic pep-talk list.
    /// Empty when the model finds nothing worth calling out.
    var positives: [String]
    /// What could be improved next time, grounded the same way as
    /// `positives`. Empty when nothing specific came up.
    var improvements: [String]
    /// What was explicitly agreed/decided (spec: meeting-summarization
    /// "Decisions, risks and open questions"). Empty when nothing was.
    var decisions: [String]
    /// Risks and blockers that came up. Empty when none were stated.
    var risks: [String]
    /// Questions left unanswered at the end of the meeting.
    var openQuestions: [String]

    // Explicit, not synthesized: an explicit init here suppresses Swift's
    // memberwise-init synthesis, which is what lets `title` default to ""
    // (and the later fields to []) for existing call sites
    // (tests, previews) written before these fields existed.
    init(summary: String, topics: [MeetingTopic], actionItems: [String], title: String = "", positives: [String] = [], improvements: [String] = [], decisions: [String] = [], risks: [String] = [], openQuestions: [String] = []) {
        self.summary = summary
        self.topics = topics
        self.actionItems = actionItems
        self.title = title
        self.positives = positives
        self.improvements = improvements
        self.decisions = decisions
        self.risks = risks
        self.openQuestions = openQuestions
    }
}

/// Manual `Codable`, not synthesized: `title` is a field added after this
/// app already had persisted sessions on disk (see SessionStore). A
/// synthesized `Decodable` would throw on any old JSON missing the key —
/// and since `SessionStore.load()` decodes the whole "Recent Meetings"
/// array in one shot, one old-format session would silently wipe the
/// entire list. `decodeIfPresent` with a `""` fallback keeps old data
/// loading; `topics` gets the same treatment below, falling back to the
/// pre-topic-grouping flat `keyPoints` key.
extension MeetingNotes: Codable {
    private enum CodingKeys: String, CodingKey {
        case summary, topics, keyPoints, actionItems, title, positives, improvements, decisions, risks, openQuestions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        summary = try container.decode(String.self, forKey: .summary)
        if let decodedTopics = try container.decodeIfPresent([MeetingTopic].self, forKey: .topics) {
            topics = decodedTopics
        } else {
            // Old persisted sessions predate topic grouping and stored a
            // flat `keyPoints: [String]` instead — wrap it as a single
            // unnamed topic rather than losing the content. `encode`
            // below never writes `keyPoints` again; the next save
            // migrates this session to the `topics` shape.
            let legacyKeyPoints = try container.decodeIfPresent([String].self, forKey: .keyPoints) ?? []
            topics = legacyKeyPoints.isEmpty ? [] : [MeetingTopic(name: nil, points: legacyKeyPoints)]
        }
        actionItems = try container.decode([String].self, forKey: .actionItems)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        // Old persisted sessions predate the retrospective-feedback fields —
        // same decodeIfPresent-with-fallback treatment as `title` above.
        positives = try container.decodeIfPresent([String].self, forKey: .positives) ?? []
        improvements = try container.decodeIfPresent([String].self, forKey: .improvements) ?? []
        decisions = try container.decodeIfPresent([String].self, forKey: .decisions) ?? []
        risks = try container.decodeIfPresent([String].self, forKey: .risks) ?? []
        openQuestions = try container.decodeIfPresent([String].self, forKey: .openQuestions) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(summary, forKey: .summary)
        try container.encode(topics, forKey: .topics)
        try container.encode(actionItems, forKey: .actionItems)
        try container.encode(title, forKey: .title)
        try container.encode(positives, forKey: .positives)
        try container.encode(improvements, forKey: .improvements)
        try container.encode(decisions, forKey: .decisions)
        try container.encode(risks, forKey: .risks)
        try container.encode(openQuestions, forKey: .openQuestions)
    }
}

/// Manual `Codable` rather than synthesized: every stored value lives
/// behind `lock` via computed properties, and synthesis can't see
/// through those — encoding/decoding goes through the same public
/// getters/setters everything else uses, so the lock invariant holds.
/// This is what lets `SessionStore` persist "Recent Meetings" across app
/// restarts (see MenuBarController).
extension RecordingSession: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, startedAt, audioFileURL, endedAt, transcript, notes, stage, liveNotes
    }

    convenience init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            startedAt: try container.decode(Date.self, forKey: .startedAt)
        )
        audioFileURL = try container.decodeIfPresent(URL.self, forKey: .audioFileURL)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        transcript = try container.decodeIfPresent(String.self, forKey: .transcript)
        notes = try container.decodeIfPresent(MeetingNotes.self, forKey: .notes)
        update(stage: try container.decode(SessionStage.self, forKey: .stage))
        // Old persisted sessions predate this field — decodeIfPresent with
        // a "" fallback keeps them loading instead of wiping "Recent
        // Meetings" (same pattern as MeetingNotes.title above).
        liveNotes = try container.decodeIfPresent(String.self, forKey: .liveNotes) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        let snapshot = snapshot()
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encodeIfPresent(snapshot.audioFileURL, forKey: .audioFileURL)
        try container.encodeIfPresent(snapshot.endedAt, forKey: .endedAt)
        try container.encodeIfPresent(snapshot.transcript, forKey: .transcript)
        try container.encodeIfPresent(snapshot.notes, forKey: .notes)
        try container.encode(snapshot.stage, forKey: .stage)
        try container.encode(snapshot.liveNotes, forKey: .liveNotes)
    }
}
