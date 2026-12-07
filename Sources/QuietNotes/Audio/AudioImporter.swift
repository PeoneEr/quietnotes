import AVFoundation
import Foundation

enum AudioImporterError: Error, LocalizedError, Equatable {
    case fileNotFound(String)
    case emptyAudio
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let name):
            return "Could not find audio file '\(name)'."
        case .emptyAudio:
            return "The selected audio file contains no audio."
        case .conversionFailed(let detail):
            return "Failed to convert audio file: \(detail)"
        }
    }
}

struct ImportedAudio: Equatable, Sendable {
    let audioURL: URL
    let durationSeconds: TimeInterval
    let recordedAt: Date
}

/// Non-destructively imports external audio recordings (`.m4a`, `.wav`,
/// `.mp3`, `.caf`, `.aiff`, `.flac`, etc.) into Application Support as
/// 16 kHz mono Int16 PCM WAV ready for both Groq Whisper and Apple Speech.
enum AudioImporter {
    static let supportedExtensions: Set<String> = [
        "m4a", "wav", "mp3", "caf", "aac", "aiff", "aif", "flac"
    ]

    private static let blockFrames: AVAudioFrameCount = 65_536

    /// Reads basic metadata (`durationSeconds`, `recordedAt`) from `sourceURL`
    /// without creating any temporary files.
    static func inspectAudio(at sourceURL: URL) throws -> (durationSeconds: TimeInterval, recordedAt: Date) {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw AudioImporterError.fileNotFound(sourceURL.lastPathComponent)
        }
        let sourceFile: AVAudioFile
        do {
            sourceFile = try AVAudioFile(forReading: sourceURL)
        } catch {
            throw AudioImporterError.conversionFailed(error.localizedDescription)
        }
        guard sourceFile.length > 0 else {
            throw AudioImporterError.emptyAudio
        }
        let sampleRate = sourceFile.fileFormat.sampleRate
        let duration = sampleRate > 0 ? Double(sourceFile.length) / sampleRate : 0
        return (duration, inferredRecordedAt(for: sourceURL))
    }

    /// Converts `sourceURL` into 16 kHz mono Int16 PCM WAV inside
    /// `workingDirectory` without modifying or deleting `sourceURL`.
    static func importAudio(
        from sourceURL: URL,
        sessionID: UUID = UUID(),
        workingDirectory: URL = AudioRecorder.defaultWorkingDirectory
    ) throws -> ImportedAudio {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw AudioImporterError.fileNotFound(sourceURL.lastPathComponent)
        }

        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let destinationURL = workingDirectory.appendingPathComponent("import-\(sessionID.uuidString).wav")
        let duration = try convertToTranscriptionWAV(from: sourceURL, to: destinationURL)
        return ImportedAudio(
            audioURL: destinationURL,
            durationSeconds: duration,
            recordedAt: inferredRecordedAt(for: sourceURL)
        )
    }

    /// Streams `sourceURL` block by block into `destinationURL` using
    /// `AudioRecorder.transcriptionOutputFormat` (16 kHz mono Int16 PCM WAV).
    @discardableResult
    static func convertToTranscriptionWAV(from sourceURL: URL, to destinationURL: URL) throws -> TimeInterval {
        let sourceFile: AVAudioFile
        do {
            sourceFile = try AVAudioFile(forReading: sourceURL)
        } catch {
            throw AudioImporterError.conversionFailed(error.localizedDescription)
        }

        let totalFrames = sourceFile.length
        guard totalFrames > 0 else {
            throw AudioImporterError.emptyAudio
        }

        let inputFormat = sourceFile.processingFormat
        let outputFormat = AudioRecorder.transcriptionOutputFormat
        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw AudioImporterError.conversionFailed("could not create audio format converter")
        }

        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: blockFrames) else {
            throw AudioImporterError.conversionFailed("could not allocate input audio buffer")
        }

        let ratio = outputFormat.sampleRate / max(1.0, inputFormat.sampleRate)
        let outCapacity = AVAudioFrameCount((Double(blockFrames) * max(1.0, ratio)).rounded(.up)) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCapacity) else {
            throw AudioImporterError.conversionFailed("could not allocate output audio buffer")
        }

        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let partialURL = destinationURL.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: partialURL)

        do {
            // Scope so the AVAudioFile header is finalized before the atomic rename.
            do {
                let outputFile = try AVAudioFile(
                    forWriting: partialURL,
                    settings: outputFormat.settings,
                    commonFormat: outputFormat.commonFormat,
                    interleaved: outputFormat.isInterleaved
                )

                var position: AVAudioFramePosition = 0
                while position < totalFrames {
                    let framesToRead = AVAudioFrameCount(min(AVAudioFramePosition(blockFrames), totalFrames - position))
                    inputBuffer.frameLength = 0
                    try sourceFile.read(into: inputBuffer, frameCount: framesToRead)
                    guard inputBuffer.frameLength > 0 else { break }

                    position += AVAudioFramePosition(inputBuffer.frameLength)
                    let isLast = position >= totalFrames
                    try convertBlock(
                        inputBuffer,
                        with: converter,
                        into: outputBuffer,
                        to: outputFile,
                        endOfStream: isLast
                    )
                }
            }

            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: partialURL, to: destinationURL)
        } catch let error as AudioImporterError {
            try? FileManager.default.removeItem(at: partialURL)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: partialURL)
            throw AudioImporterError.conversionFailed(error.localizedDescription)
        }

        let sampleRate = sourceFile.fileFormat.sampleRate
        return sampleRate > 0 ? Double(totalFrames) / sampleRate : 0
    }

    private static func convertBlock(
        _ input: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        into output: AVAudioPCMBuffer,
        to file: AVAudioFile,
        endOfStream: Bool
    ) throws {
        var supplied = false
        var conversionError: NSError?
        output.frameLength = 0

        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
            if supplied {
                outStatus.pointee = endOfStream ? .endOfStream : .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return input
        }

        guard status != .error else {
            throw AudioImporterError.conversionFailed(conversionError?.localizedDescription ?? "unknown conversion error")
        }

        if output.frameLength > 0 {
            try file.write(from: output)
        }
    }

    private static func inferredRecordedAt(for sourceURL: URL) -> Date {
        let values = try? sourceURL.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate ?? Date()
    }
}
