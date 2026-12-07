import Foundation
import AVFoundation

enum AudioChunkerError: Error, LocalizedError {
    case chunkingFailed(String)

    var errorDescription: String? {
        switch self {
        case .chunkingFailed(let detail):
            return "Failed to split audio for upload: \(detail)"
        }
    }
}

/// Splits a mixed-down recording into consecutive same-format chunk files
/// small enough to fit under a remote transcription provider's per-request
/// upload limit. Groq's Whisper endpoint rejects anything over 25MB (free
/// tier) with HTTP 413 — even at `AudioRecorder`'s 16kHz/mono/16-bit
/// output, a real meeting (which reliably runs 30+ minutes here) still
/// blows past that after roughly 13 minutes, so chunking upload-side is
/// what actually scales to arbitrary meeting length, independent of
/// whatever format the mixdown happens to use.
enum AudioChunker {
    /// Comfortably under Groq's 25MB cap, leaving headroom for the WAV
    /// header and multipart form overhead on every chunk.
    static let defaultMaxBytes = 20_000_000

    /// Returns `[url]` unchanged if the file is already within `maxBytes`;
    /// otherwise splits it into consecutive chunk files (written alongside
    /// `url`, same audio format) and returns their URLs in playback order.
    /// Callers own cleanup of any returned URL that isn't the original
    /// `url` — see `GroqTranscriptionClient`.
    static func chunk(url: URL, maxBytes: Int = defaultMaxBytes) throws -> [URL] {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = attributes[.size] as? Int ?? 0
        guard fileSize > maxBytes else { return [url] }

        let file = try AVAudioFile(forReading: url)
        guard file.length > 0 else { return [url] }

        // Bytes/frame derived from the file's actual on-disk size rather
        // than assumed from the format — stays correct regardless of bit
        // depth/channel count/sample rate, including older leftover files
        // from before the mixdown format changed.
        let bytesPerFrame = Double(fileSize) / Double(file.length)
        guard bytesPerFrame > 0 else { return [url] }
        let framesPerChunk = AVAudioFrameCount(max(1, Int(Double(maxBytes) / bytesPerFrame)))

        var chunkURLs: [URL] = []
        var remaining = file.length
        var index = 0
        let baseName = url.deletingPathExtension().lastPathComponent
        let directory = url.deletingLastPathComponent()

        while remaining > 0 {
            let framesToRead = AVAudioFrameCount(min(AVAudioFramePosition(framesPerChunk), remaining))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: framesToRead) else {
                throw AudioChunkerError.chunkingFailed("could not allocate chunk buffer")
            }
            try file.read(into: buffer, frameCount: framesToRead)

            let chunkURL = directory.appendingPathComponent("\(baseName)-chunk\(index).wav")
            let chunkFile = try AVAudioFile(
                forWriting: chunkURL,
                settings: file.fileFormat.settings,
                commonFormat: file.processingFormat.commonFormat,
                interleaved: file.processingFormat.isInterleaved
            )
            try chunkFile.write(from: buffer)

            chunkURLs.append(chunkURL)
            remaining -= AVAudioFramePosition(framesToRead)
            index += 1
        }

        return chunkURLs
    }
}
