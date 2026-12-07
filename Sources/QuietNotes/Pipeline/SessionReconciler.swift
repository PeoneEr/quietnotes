import Foundation

/// Pure classification logic for `MenuBarController.reconcileInterruptedSessions`
/// — extracted so it can be unit-tested without pulling in AppKit or the
/// `@MainActor` menu bar controller. A session loaded from `SessionStore`
/// that isn't already `.exported`/`.failed` was frozen mid-pipeline by an
/// interruption (app quit, or the Mac slept) rather than something still
/// running, since nothing is running yet at the point `reconcile` is
/// consulted. This decides what stage to move it to before showing it in
/// "Recent Meetings" again; the actual mutation and persistence stay in
/// `MenuBarController`.
enum SessionReconciler {
    /// Shown for `.transcribing`/`.summarizing`/`.exporting` sessions —
    /// the pipeline stage itself was interrupted, not the recording.
    static let interruptedMessage = "Обработка была прервана (закрытие приложения или сон Mac) — нажмите, чтобы повторить"
    /// Shown for a `.recording` session whose audio was salvaged from the
    /// leftover per-source `.caf` files (see `AudioRecorder.recoverInterruptedRecording`).
    static let recoveredMessage = "Запись была прервана, но аудио удалось восстановить — нажмите, чтобы обработать"
    /// Shown for a `.recording` session where recovery found nothing usable.
    static let unrecoverableMessage = "Запись была прервана, восстановить аудио не удалось"

    /// Returns the stage a session should move to, or `nil` if it's
    /// already terminal (`.exported`/`.failed`) and should be left alone.
    /// For `.recording`, `recoveredAudioURL` must be the result of an
    /// already-attempted recovery — this function only classifies, it
    /// never itself touches disk.
    static func reconcile(stage: SessionStage, recoveredAudioURL: URL?) -> SessionStage? {
        switch stage {
        case .exported, .failed:
            return nil
        case .recording:
            return .failed(
                stage: .transcription,
                message: recoveredAudioURL != nil ? recoveredMessage : unrecoverableMessage
            )
        case .transcribing:
            return .failed(stage: .transcription, message: interruptedMessage)
        case .summarizing:
            return .failed(stage: .summarization, message: interruptedMessage)
        case .exporting:
            return .failed(stage: .export, message: interruptedMessage)
        }
    }
}
