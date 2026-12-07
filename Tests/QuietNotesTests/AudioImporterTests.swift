import AVFoundation
import XCTest
@testable import QuietNotes

final class AudioImporterTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-import-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func writePCMTestFile(
        to url: URL,
        sampleRate: Double = 48_000,
        channels: AVAudioChannelCount = 2,
        durationSeconds: Double = 1.0
    ) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let frameCount = AVAudioFrameCount(sampleRate * durationSeconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        for channel in 0..<Int(channels) {
            if let data = buffer.floatChannelData?[channel] {
                for frame in 0..<Int(frameCount) {
                    data[frame] = sinf(Float(frame) * 0.05) * 0.25
                }
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    func testImportStereoWAVConvertsTo16kHzMonoAndPreservesSource() throws {
        let tempDir = try makeTempDir()
        let sourceURL = tempDir.appendingPathComponent("meeting-stereo.wav")
        let workingDir = tempDir.appendingPathComponent("working", isDirectory: true)
        try writePCMTestFile(to: sourceURL, sampleRate: 48_000, channels: 2, durationSeconds: 1.0)

        let imported = try AudioImporter.importAudio(from: sourceURL, workingDirectory: workingDir)

        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.audioURL.path))
        XCTAssertNotEqual(imported.audioURL.standardizedFileURL, sourceURL.standardizedFileURL)
        XCTAssertEqual(imported.durationSeconds, 1.0, accuracy: 0.05)

        let outputFile = try AVAudioFile(forReading: imported.audioURL)
        XCTAssertEqual(outputFile.fileFormat.sampleRate, 16_000)
        XCTAssertEqual(outputFile.fileFormat.channelCount, 1)
        XCTAssertGreaterThan(outputFile.length, 15_000)
    }

    func testImportCompressedAACM4AFile() throws {
        let tempDir = try makeTempDir()
        let wavURL = tempDir.appendingPathComponent("voice-memo-src.wav")
        let m4aURL = tempDir.appendingPathComponent("voice-memo.m4a")
        let workingDir = tempDir.appendingPathComponent("working", isDirectory: true)
        try writePCMTestFile(to: wavURL, sampleRate: 44_100, channels: 1, durationSeconds: 1.0)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        process.arguments = ["-f", "m4af", "-d", "aac", wavURL.path, m4aURL.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let imported = try AudioImporter.importAudio(from: m4aURL, workingDirectory: workingDir)

        XCTAssertTrue(FileManager.default.fileExists(atPath: m4aURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.audioURL.path))
        let outputFile = try AVAudioFile(forReading: imported.audioURL)
        XCTAssertEqual(outputFile.fileFormat.sampleRate, 16_000)
        XCTAssertEqual(outputFile.fileFormat.channelCount, 1)
        XCTAssertGreaterThan(outputFile.length, 14_000)
    }

    func testImportMissingFileThrowsFileNotFound() throws {
        let tempDir = try makeTempDir()
        let missingURL = tempDir.appendingPathComponent("does-not-exist.m4a")

        XCTAssertThrowsError(try AudioImporter.importAudio(from: missingURL, workingDirectory: tempDir)) { error in
            XCTAssertEqual(error as? AudioImporterError, .fileNotFound("does-not-exist.m4a"))
        }
    }

    func testAudioRecorderRecoversMicOnlyRecordingWithoutSystemTrack() throws {
        let workingDir = try makeTempDir()
        let sessionID = UUID()
        let micURL = workingDir.appendingPathComponent("mic-\(sessionID.uuidString).caf")
        try writePCMTestFile(to: micURL, sampleRate: 48_000, channels: 1, durationSeconds: 0.75)

        let recorder = AudioRecorder(workingDirectory: workingDir)
        let recoveredURL = recorder.recoverInterruptedRecording(sessionID: sessionID)

        let outputURL = try XCTUnwrap(recoveredURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: micURL.path))

        let outputFile = try AVAudioFile(forReading: outputURL)
        XCTAssertEqual(outputFile.fileFormat.sampleRate, 16_000)
        XCTAssertEqual(outputFile.fileFormat.channelCount, 1)
        XCTAssertGreaterThan(outputFile.length, 10_000)
    }
}
