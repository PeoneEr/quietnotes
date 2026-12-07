import XCTest
import AVFoundation
@testable import QuietNotes

final class AudioChunkerTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-audiochunker-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func testFileUnderBudgetIsReturnedUnchanged() throws {
        let url = try writeSilentWAV(named: "small.wav", frames: 1_600) // 0.1s @ 16kHz mono Int16 ≈ 3.2KB

        let result = try AudioChunker.chunk(url: url, maxBytes: 1_000_000)

        XCTAssertEqual(result, [url])
    }

    func testFileOverBudgetIsSplitIntoMultipleChunks() throws {
        // 16kHz mono Int16 = 32,000 bytes/sec. 4 seconds ≈ 128,000 bytes.
        let url = try writeSilentWAV(named: "long.wav", frames: 64_000)
        let fileSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        XCTAssertGreaterThan(fileSize, 100_000)

        // Budget forces a 3-way split (roughly 1/3 of the file per chunk).
        let maxBytes = fileSize / 3 + 1000
        let chunks = try AudioChunker.chunk(url: url, maxBytes: maxBytes)

        XCTAssertGreaterThanOrEqual(chunks.count, 3)
        XCTAssertNotEqual(chunks, [url])
        // AVAudioFile pads a WAV's data chunk to a fixed ~4KB alignment
        // regardless of how much audio it holds (observed empirically —
        // constant across 100 to 64,000 frames), so every chunk file carries
        // that same fixed overhead on top of its audio payload. Irrelevant
        // at the real 20MB budget (defaultMaxBytes already leaves ~5MB of
        // headroom under Groq's cap for exactly this), but proportionally
        // large against this test's tiny budget — so the slack here is
        // generous on purpose, not a loosened correctness check.
        let fixedWAVHeaderSlack = 8192
        for chunkURL in chunks {
            XCTAssertTrue(FileManager.default.fileExists(atPath: chunkURL.path))
            let chunkSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: chunkURL.path)[.size] as? Int)
            XCTAssertLessThanOrEqual(chunkSize, maxBytes + fixedWAVHeaderSlack)
        }
    }

    func testChunksPreserveTotalFrameCountInOrder() throws {
        let url = try writeSilentWAV(named: "long.wav", frames: 48_000)
        let fileSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        let maxBytes = fileSize / 4 + 500

        let chunks = try AudioChunker.chunk(url: url, maxBytes: maxBytes)

        var totalFrames: AVAudioFramePosition = 0
        for chunkURL in chunks {
            let chunkFile = try AVAudioFile(forReading: chunkURL)
            totalFrames += chunkFile.length
        }
        XCTAssertEqual(totalFrames, 48_000)
    }

    func testEmptyFileIsReturnedUnchanged() throws {
        let url = try writeSilentWAV(named: "empty.wav", frames: 0)

        let result = try AudioChunker.chunk(url: url, maxBytes: 10)

        XCTAssertEqual(result, [url])
    }

    private func writeSilentWAV(named name: String, frames: AVAudioFrameCount) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        let format = AudioRecorder.transcriptionOutputFormat
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        if frames > 0 {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            try file.write(from: buffer)
        }
        return url
    }
}
