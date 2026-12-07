import XCTest
import AVFoundation
@testable import QuietNotes

final class AudioRecorderTests: XCTestCase {
    private var tempDir: URL!
    private var recorder: AudioRecorder!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-audiorecorder-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        recorder = AudioRecorder(workingDirectory: tempDir)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    func testRecoverInterruptedRecordingReturnsNilWhenNothingWasCaptured() {
        XCTAssertNil(recorder.recoverInterruptedRecording(sessionID: UUID()))
    }

    func testRecoverInterruptedRecordingRecoversWhenOnlyOneSourceExists() throws {
        let sessionID = UUID()
        try writeSilentCAF(named: "system-\(sessionID.uuidString).caf", frames: 480)
        // Single-source recovery preserves captured audio when only one track exists.

        let recovered = try XCTUnwrap(recorder.recoverInterruptedRecording(sessionID: sessionID))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recovered.path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("system-\(sessionID.uuidString).caf").path))
    }

    func testRecoverInterruptedRecordingMixesDownLeftoverFiles() throws {
        let sessionID = UUID()
        try writeSilentCAF(named: "system-\(sessionID.uuidString).caf", frames: 480)
        try writeSilentCAF(named: "mic-\(sessionID.uuidString).caf", frames: 480)

        let recovered = try XCTUnwrap(recorder.recoverInterruptedRecording(sessionID: sessionID))

        XCTAssertTrue(FileManager.default.fileExists(atPath: recovered.path))
        // Same cleanup a normal stop() does — the intermediate per-source
        // files are consumed once the mixdown exists.
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("system-\(sessionID.uuidString).caf").path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("mic-\(sessionID.uuidString).caf").path))
    }

    /// The mixdown must land in `transcriptionOutputFormat` (16kHz/mono/
    /// Int16) rather than the raw 48kHz/stereo/Float32 capture format —
    /// this is what keeps a real ~30+ minute meeting's upload small enough
    /// for `AudioChunker` to have any headroom to work with at all.
    func testRecoverInterruptedRecordingProducesTranscriptionFormat() throws {
        let sessionID = UUID()
        // 1 second of silence at the 48kHz capture rate.
        try writeSilentCAF(named: "system-\(sessionID.uuidString).caf", frames: 48_000)
        try writeSilentCAF(named: "mic-\(sessionID.uuidString).caf", frames: 48_000)

        let recovered = try XCTUnwrap(recorder.recoverInterruptedRecording(sessionID: sessionID))
        let recoveredFile = try AVAudioFile(forReading: recovered)
        // `processingFormat` is always Float32 — AVAudioFile's standard
        // in-memory buffer convention, independent of what's on disk.
        // `fileFormat` reflects the actual stored format instead.
        let format = recoveredFile.fileFormat

        XCTAssertEqual(format.sampleRate, 16_000)
        XCTAssertEqual(format.channelCount, 1)
        XCTAssertEqual(format.commonFormat, .pcmFormatInt16)

        // ~1 second of input should resample to ~1 second of output —
        // allow slack for AVAudioConverter's internal buffering.
        let expectedFrames = 16_000.0
        let tolerance = 1_600.0 // 100ms
        XCTAssertEqual(Double(recoveredFile.length), expectedFrames, accuracy: tolerance)
    }

    /// Several blocks (block = 65 536 frames) and sources of different
    /// length: output length must match the longer source (48k → 16k).
    func testMixDownStreamsMultipleBlocksWithUnequalSources() throws {
        let sessionID = UUID()
        let long: AVAudioFrameCount = 48_000 * 10 + 123  // ~7.3 blocks
        try writeSilentCAF(named: "system-\(sessionID.uuidString).caf", frames: long)
        try writeSilentCAF(named: "mic-\(sessionID.uuidString).caf", frames: 48_000 * 3)

        let recovered = try XCTUnwrap(recorder.recoverInterruptedRecording(sessionID: sessionID))
        let out = try AVAudioFile(forReading: recovered)
        XCTAssertEqual(out.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(out.processingFormat.channelCount, 1)
        let expected = Double(long) / 3.0
        XCTAssertEqual(Double(out.length), expected, accuracy: 2_000)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: tempDir.appendingPathComponent("meeting-\(sessionID.uuidString).wav.partial").path))
    }

    private func writeSilentCAF(named name: String, frames: AVAudioFrameCount) throws {
        let url = tempDir.appendingPathComponent(name)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        try file.write(from: buffer)
    }
}
