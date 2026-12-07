import Foundation

/// Runs one session's transcribe → summarize → export chain sequentially.
/// Each session owns its own pipeline run — design.md decision #2:
/// "Sequential pipeline per session, not a shared queue/daemon". Multiple
/// sessions may be at different stages concurrently; a single session's
/// stages never run out of order.
actor MeetingPipeline {
    private let transcriptionClient: GroqTranscriptionClient
    private let summarizationClient: OpenAISummarizationClient
    private let exporter: ObsidianExporter

    /// Called on every stage transition so the menu bar can reflect
    /// progress — spec: menu-bar-control "Pipeline status visibility".
    private let onStageChange: @Sendable (UUID, SessionStage) -> Void

    init(
        transcriptionClient: GroqTranscriptionClient = GroqTranscriptionClient(),
        summarizationClient: OpenAISummarizationClient = OpenAISummarizationClient(),
        exporter: ObsidianExporter = ObsidianExporter(),
        onStageChange: @escaping @Sendable (UUID, SessionStage) -> Void
    ) {
        self.transcriptionClient = transcriptionClient
        self.summarizationClient = summarizationClient
        self.exporter = exporter
        self.onStageChange = onStageChange
    }

    /// Runs the full pipeline for a just-finished recording. Each stage's
    /// failure preserves the artifact the previous stage produced: a
    /// failed transcription keeps the audio file on disk, and a failed
    /// summarization keeps the transcript in `session` (spec:
    /// transcription/meeting-summarization "Provider failure handling").
    func process(session: RecordingSession) async {
        guard let audioFileURL = session.audioFileURL else {
            report(session, .failed(stage: .transcription, message: "No recording to process"))
            return
        }

        report(session, .transcribing)
        let transcript: String
        do {
            transcript = try await transcriptionClient.transcribe(audioFileURL: audioFileURL)
            session.transcript = transcript
        } catch {
            report(session, .failed(stage: .transcription, message: error.localizedDescription))
            return
        }

        report(session, .summarizing)
        do {
            session.notes = try await summarizationClient.summarize(transcript: transcript, liveNotes: session.liveNotes)
        } catch {
            report(session, .failed(stage: .summarization, message: error.localizedDescription))
            return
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

    /// Re-attempts summarization + export for a session whose transcript
    /// already exists but summarization or export previously failed —
    /// used by the menu bar's manual "Retry" action, without re-uploading
    /// audio that was already transcribed. Also skips re-summarizing when
    /// `notes` already exists (a session interrupted at `.exporting` has
    /// both transcript and notes already computed) — a session reaching
    /// this method's `.exporting`-only case would otherwise re-spend an
    /// OpenAI summarization call for nothing.
    func retryFromTranscript(session: RecordingSession) async {
        guard let transcript = session.transcript else {
            await process(session: session)
            return
        }
        if session.notes == nil {
            report(session, .summarizing)
            do {
                session.notes = try await summarizationClient.summarize(transcript: transcript, liveNotes: session.liveNotes)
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
}
