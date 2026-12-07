import Foundation

/// Runs one session's transcribe → summarize → export chain sequentially.
/// Each session owns its own pipeline run — design.md decision #2:
/// "Sequential pipeline per session, not a shared queue/daemon". Multiple
/// sessions may be at different stages concurrently; a single session's
/// stages never run out of order.
actor MeetingPipeline {
    private let transcriptionClient: GroqTranscriptionClient
    private let appleSpeechClient: AppleSpeechTranscriptionClient
    private let summarizationClient: OpenAISummarizationClient
    private let exporter: ObsidianExporter
    private let settings: SettingsStore

    /// Called on every stage transition so the menu bar can reflect
    /// progress — spec: menu-bar-control "Pipeline status visibility".
    private let onStageChange: @Sendable (UUID, SessionStage) -> Void

    init(
        transcriptionClient: GroqTranscriptionClient = GroqTranscriptionClient(),
        appleSpeechClient: AppleSpeechTranscriptionClient = AppleSpeechTranscriptionClient(),
        summarizationClient: OpenAISummarizationClient = OpenAISummarizationClient(),
        exporter: ObsidianExporter = ObsidianExporter(),
        settings: SettingsStore = .shared,
        onStageChange: @escaping @Sendable (UUID, SessionStage) -> Void
    ) {
        self.transcriptionClient = transcriptionClient
        self.appleSpeechClient = appleSpeechClient
        self.summarizationClient = summarizationClient
        self.exporter = exporter
        self.settings = settings
        self.onStageChange = onStageChange
    }

    /// Runs the full pipeline for a just-finished recording. Each stage's
    /// failure preserves the artifact the previous stage produced: a
    /// failed transcription keeps the audio file on disk, and a failed
    /// summarization keeps the transcript in `session`.
    func process(session: RecordingSession) async {
        guard let audioFileURL = session.audioFileURL else {
            report(session, .failed(stage: .transcription, message: "No recording to process"))
            return
        }

        report(session, .transcribing)
        let transcript: String
        do {
            switch settings.transcriptionProvider {
            case .groq:
                transcript = try await transcriptionClient.transcribe(audioFileURL: audioFileURL)
            case .appleSpeech:
                transcript = try await appleSpeechClient.transcribe(audioFileURL: audioFileURL)
            }
            session.transcript = transcript
        } catch {
            report(session, .failed(stage: .transcription, message: error.localizedDescription))
            return
        }

        await summarizeAndExport(session: session, transcript: transcript)
    }

    /// Re-attempts summarization + export for a session whose transcript
    /// already exists but summarization or export previously failed —
    /// used by the menu bar's manual "Retry" action, without re-transcribing.
    func retryFromTranscript(session: RecordingSession) async {
        guard let transcript = session.transcript else {
            await process(session: session)
            return
        }
        await summarizeAndExport(session: session, transcript: transcript)
    }

    private func summarizeAndExport(session: RecordingSession, transcript: String) async {
        if session.notes == nil && settings.summarizationProvider != .none {
            report(session, .summarizing)
            do {
                session.notes = try await summarizationClient.summarize(
                    transcript: transcript,
                    liveNotes: session.liveNotes
                )
            } catch {
                report(session, .failed(stage: .summarization, message: error.localizedDescription))
                return
            }
        }

        report(session, .exporting)
        do {
            let noteURL = try exporter.export(session: session)
            report(session, .exported(notePath: noteURL))
        } catch {
            report(session, .failed(stage: .export, message: error.localizedDescription))
        }
    }

    private func report(_ session: RecordingSession, _ stage: SessionStage) {
        session.update(stage: stage)
        onStageChange(session.id, stage)
    }
}
