import Foundation
import Speech

enum AppleSpeechError: Error, LocalizedError {
    case permissionDenied
    case recognizerUnavailable(String)
    case onDeviceUnsupported(String)
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Speech Recognition permission is required for on-device Apple Speech transcription. Grant access in System Settings or Setup Wizard."
        case .recognizerUnavailable(let locale):
            return "Apple Speech recognizer is currently unavailable for locale \(locale)."
        case .onDeviceUnsupported(let locale):
            return "On-device Apple Speech recognition is not downloaded/supported for locale \(locale)."
        case .recognitionFailed(let detail):
            return "Apple Speech transcription failed: \(detail)"
        }
    }
}

/// On-device transcription via Apple's built-in `SFSpeechRecognizer`.
/// Chunks audio into ~45s segments so arbitrary-length meetings stay well
/// within Apple's per-request recognition limit, with zero API keys or
/// third-party native libraries.
struct AppleSpeechTranscriptionClient {
    /// 16 kHz * 2 bytes/sample * 1 channel * 45 s = 1,440,000 bytes.
    static let maxChunkBytes = 1_440_000

    private let settings: SettingsStore

    init(settings: SettingsStore = .shared) {
        self.settings = settings
    }

    func transcribe(audioFileURL: URL) async throws -> String {
        if !AudioPermissions.isSpeechRecognitionGranted() {
            if AudioPermissions.speechRecognitionStatus() == .notDetermined {
                let granted = await AudioPermissions.requestSpeechRecognitionAccess()
                guard granted else { throw AppleSpeechError.permissionDenied }
            } else {
                throw AppleSpeechError.permissionDenied
            }
        }

        let locale = settings.appleSpeechLocale.resolvedLocale()
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw AppleSpeechError.recognizerUnavailable(locale.identifier)
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw AppleSpeechError.onDeviceUnsupported(locale.identifier)
        }

        let chunkURLs = try AudioChunker.chunk(url: audioFileURL, maxBytes: Self.maxChunkBytes)
        defer {
            for chunkURL in chunkURLs where chunkURL != audioFileURL {
                try? FileManager.default.removeItem(at: chunkURL)
            }
        }

        var parts: [String] = []
        for chunkURL in chunkURLs {
            let text = try await recognizeChunk(url: chunkURL, recognizer: recognizer)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                parts.append(trimmed)
            }
        }
        return parts.joined(separator: " ")
    }

    private func recognizeChunk(url: URL, recognizer: SFSpeechRecognizer) async throws -> String {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        return try await withCheckedThrowingContinuation { continuation in
            let lock = NSLock()
            var resumed = false
            var task: SFSpeechRecognitionTask?

            func finish(_ result: Result<String, Error>) {
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                task = nil
                continuation.resume(with: result)
            }

            task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    finish(.failure(AppleSpeechError.recognitionFailed(error.localizedDescription)))
                    return
                }
                guard let result, result.isFinal else { return }
                finish(.success(result.bestTranscription.formattedString))
            }
            _ = task
        }
    }
}
