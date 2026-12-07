import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia

enum AudioRecorderError: Error, LocalizedError {
    case permissionDenied
    case noDisplayAvailable
    case alreadyRecording
    case notRecording
    case mixdownFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required to capture system audio."
        case .noDisplayAvailable:
            return "No display available to capture system audio from."
        case .alreadyRecording:
            return "A recording is already in progress."
        case .notRecording:
            return "No recording is in progress."
        case .mixdownFailed(let detail):
            return "Failed to combine microphone and system audio: \(detail)"
        }
    }
}

/// Captures system output audio (via ScreenCaptureKit) and microphone
/// input (via AVAudioEngine) simultaneously, then mixes both into a
/// single audio file per session — spec: audio-capture "Combined audio
/// capture", "No visible meeting participant" (ScreenCaptureKit captures
/// audio without joining any call as a participant), "Manual recording
/// lifecycle", "Local-only storage of raw audio".
final class AudioRecorder: NSObject {
    private var stream: SCStream?
    private let engine = AVAudioEngine()
    private let audioQueue = DispatchQueue(label: "ru.vbritvich.quietnotes.audioqueue")

    private var systemAudioFile: AVAudioFile?
    private var micAudioFile: AVAudioFile?
    private var systemAudioURL: URL?
    private var micAudioURL: URL?
    private var isRecording = false

    private let workingDirectory: URL

    /// Fires when ScreenCaptureKit stops the stream on its own — Screen
    /// Recording permission revoked mid-meeting, the captured display
    /// disconnected, etc. — rather than via an explicit `stop()` call.
    /// The second parameter is a best-effort mixdown of whatever was
    /// actually captured before the stream died (nil if nothing usable
    /// was captured yet). `MenuBarController` wires this the same way it
    /// wires a normal `stop()`, so the session's UI/pipeline state stays
    /// in sync instead of showing "Stop Recording" for a capture that's
    /// already dead.
    var onUnexpectedStop: (@Sendable (Error, URL?) -> Void)?

    /// Lives in Application Support, not the system temp directory —
    /// temp is fine for the lifetime of one process, but a session that
    /// gets persisted (see SessionStore) specifically to survive a
    /// relaunch needs its audio to survive too, and the OS is free to
    /// clean temp between runs.
    static let defaultWorkingDirectory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("QuietNotes", isDirectory: true)
        .appendingPathComponent("Recordings", isDirectory: true)

    init(workingDirectory: URL = AudioRecorder.defaultWorkingDirectory) {
        self.workingDirectory = workingDirectory
        super.init()
    }

    /// Best-effort recovery for a session whose recording was
    /// interrupted before `stop()` ever ran — app quit, crash, or the
    /// Mac slept and the process never got to finish. The per-source
    /// `.caf` files are flushed to disk continuously while capturing, so
    /// they can still be sitting in `workingDirectory` even though no
    /// mixdown ever happened for this session. Returns nil if nothing
    /// usable is found (nothing was ever captured for `sessionID` on
    /// this instance).
    func recoverInterruptedRecording(sessionID: UUID) -> URL? {
        let systemURL = workingDirectory.appendingPathComponent("system-\(sessionID.uuidString).caf")
        let micURL = workingDirectory.appendingPathComponent("mic-\(sessionID.uuidString).caf")
        let systemExists = FileManager.default.fileExists(atPath: systemURL.path)
        let micExists = FileManager.default.fileExists(atPath: micURL.path)
        guard systemExists || micExists else {
            return nil
        }
        return try? mixDown(systemURL: systemURL, micURL: micURL, sessionID: sessionID)
    }

    /// Async wrapper around `recoverInterruptedRecording` — the mixdown it
    /// performs reads whole intermediate files into memory, which can take
    /// a while for a multi-hour meeting. Run off whatever actor called it
    /// (see `MenuBarController.reconcileInterruptedSessions`, which awaits
    /// this instead of calling the synchronous version directly, so a
    /// recovery on launch never blocks the main actor long enough to make
    /// the app look hung). Safe to run detached: at the point this runs,
    /// no active recording exists yet on this instance, so there is no
    /// `audioQueue`-guarded state for it to race with.
    func recoverInterruptedRecordingAsync(sessionID: UUID) async -> URL? {
        await Task.detached { [weak self] in
            self?.recoverInterruptedRecording(sessionID: sessionID)
        }.value
    }

    /// Starts capturing both sources for `session`. Files are written to
    /// `workingDirectory`, which lives entirely on local disk — nothing
    /// is uploaded until the transcription step explicitly does so.
    func start(session: RecordingSession) async throws {
        guard audioQueue.sync(execute: { !isRecording }) else { throw AudioRecorderError.alreadyRecording }
        guard AudioPermissions.isScreenRecordingGranted() else {
            throw AudioRecorderError.permissionDenied
        }

        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw AudioRecorderError.noDisplayAvailable
        }

        // Audio-only capture: excludes all windows from the (unused)
        // video track, but SCStreamConfiguration.capturesAudio still
        // requires a display-scoped content filter.
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // Minimize the (discarded) video track's cost; we only read audio output.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)

        let sessionStamp = session.id.uuidString
        let systemURL = workingDirectory.appendingPathComponent("system-\(sessionStamp).caf")
        let micURL = workingDirectory.appendingPathComponent("mic-\(sessionStamp).caf")
        // `systemAudioURL`/`micAudioURL`/`stream`/`isRecording`/`*AudioFile`
        // are also touched from `didOutputSampleBuffer` (runs on
        // `audioQueue` already, via `sampleHandlerQueue` above) and from
        // `didStopWithError` (ScreenCaptureKit's delegate callback, which
        // Apple documents as firing on an arbitrary thread — not
        // necessarily `audioQueue`). Routing every access here through
        // `audioQueue` too is what makes all three contexts see a
        // consistent, non-torn view of this state instead of racing.
        audioQueue.sync {
            systemAudioURL = systemURL
            micAudioURL = micURL
        }

        // Mic capture and the ScreenCaptureKit stream have to come up
        // together. If either half fails, roll back whatever the other
        // half already started — otherwise a failed `stream.startCapture()`
        // after a successful `startMicrophoneCapture()` leaves the mic
        // engine/tap/file running with `isRecording` still false, and
        // there is no way to stop it short of relaunching the app (`stop()`
        // immediately throws `.notRecording`). `self.stream` is also only
        // assigned once both halves succeed, so a failure here never
        // leaves a dead `SCStream` referenced.
        do {
            try startMicrophoneCapture(micURL: micURL)
            try await stream.startCapture()
        } catch {
            audioQueue.sync {
                engine.inputNode.removeTap(onBus: 0)
                if engine.isRunning { engine.stop() }
                micAudioFile = nil
                systemAudioFile = nil
            }
            throw error
        }

        audioQueue.sync {
            self.stream = stream
            isRecording = true
        }
    }

    /// Stops both capture sources, closes the intermediate files, mixes
    /// them down into a single file, and returns that file's URL.
    func stop() async throws -> URL {
        guard let capturedStream = audioQueue.sync(execute: { isRecording ? stream : nil }) else {
            throw AudioRecorderError.notRecording
        }

        audioQueue.sync {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }

        // Reset capture state unconditionally, even if `stopCapture()`
        // throws below — otherwise a single transient ScreenCaptureKit
        // error leaves `isRecording`/`self.stream` stuck forever, and
        // every future `start()` call fails with `.alreadyRecording`
        // until the app is relaunched.
        defer {
            audioQueue.sync {
                self.stream = nil
                isRecording = false
                systemAudioFile = nil
                micAudioFile = nil
            }
        }

        try await capturedStream.stopCapture()

        guard let urls = audioQueue.sync(execute: { () -> (system: URL, mic: URL)? in
            guard let s = systemAudioURL, let m = micAudioURL else { return nil }
            return (s, m)
        }) else {
            throw AudioRecorderError.mixdownFailed("missing intermediate recordings")
        }
        return try mixDown(systemURL: urls.system, micURL: urls.mic, sessionID: UUID())
    }

    // MARK: - Microphone capture

    private func startMicrophoneCapture(micURL: URL) throws {
        let inputNode = engine.inputNode
        let inputFormat = inputNode.inputFormat(forBus: 0)
        let micFile = try AVAudioFile(forWriting: micURL, settings: inputFormat.settings)
        audioQueue.sync { micAudioFile = micFile }

        // AVAudioEngine delivers taps on its own internal high-priority
        // queue — not `audioQueue` — so without hopping onto `audioQueue`
        // here, this write would race with `stop()`/`didStopWithError`
        // nil-ing out `micAudioFile` from elsewhere. The tap calls back
        // serially and in order, so dispatching each buffer with `.async`
        // (itself FIFO) preserves write order.
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.audioQueue.async { [weak self] in
                try? self?.micAudioFile?.write(from: buffer)
            }
        }
        try engine.start()
    }

    // MARK: - Mixdown

    /// The format the final mixed file is written in — 16-bit mono at
    /// 16kHz. Whisper resamples its input to 16kHz mono internally
    /// regardless of what's uploaded, so capturing/mixing at
    /// Float32/stereo/48kHz and shipping that straight to Groq was pure
    /// waste: ~384KB/sec, which blows past Groq's 25MB upload cap after
    /// about a minute of real audio. This format is ~12x smaller for the
    /// same duration with no loss of transcription quality. Anything still
    /// over budget at this format (any real meeting past ~13 minutes) is
    /// handled by `AudioChunker` splitting the upload, not by shrinking
    /// this further.
    static let transcriptionOutputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    /// Frames processed per block. Memory use is bounded by this, not by
    /// the recording length: a 3-hour capture is ~4 GB per source at
    /// 48 kHz float stereo and does not fit into one `AVAudioPCMBuffer`.
    private static let mixBlockFrames: AVAudioFrameCount = 65_536

    /// Streams the two independently-captured files block by block,
    /// sums them sample-for-sample, converts to the transcription format
    /// and writes the result. Source files are deleted only after the
    /// output file is completely written.
    private func mixDown(systemURL: URL, micURL: URL, sessionID: UUID) throws -> URL {
        let systemFile = FileManager.default.fileExists(atPath: systemURL.path)
            ? (try? AVAudioFile(forReading: systemURL))
            : nil
        let micFile = FileManager.default.fileExists(atPath: micURL.path)
            ? (try? AVAudioFile(forReading: micURL))
            : nil

        let systemTotalFrames = systemFile?.length ?? 0
        let micTotalFrames = micFile?.length ?? 0
        let totalFrames = max(systemTotalFrames, micTotalFrames)
        guard totalFrames > 0 else {
            throw AudioRecorderError.mixdownFailed("no audio captured")
        }

        let outputURL = workingDirectory.appendingPathComponent("meeting-\(sessionID.uuidString).wav")
        if systemTotalFrames == 0 || micTotalFrames == 0 {
            let singleURL = systemTotalFrames > 0 ? systemURL : micURL
            _ = try AudioImporter.convertToTranscriptionWAV(from: singleURL, to: outputURL)
            try? FileManager.default.removeItem(at: systemURL)
            try? FileManager.default.removeItem(at: micURL)
            return outputURL
        }

        guard let systemFile, let micFile else {
            throw AudioRecorderError.mixdownFailed("missing intermediate audio track")
        }

        let mixFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let outputFormat = Self.transcriptionOutputFormat
        guard let converter = AVAudioConverter(from: mixFormat, to: outputFormat) else {
            throw AudioRecorderError.mixdownFailed("could not create format converter")
        }
        guard let systemBuffer = AVAudioPCMBuffer(pcmFormat: systemFile.processingFormat, frameCapacity: Self.mixBlockFrames),
              let micBuffer = AVAudioPCMBuffer(pcmFormat: micFile.processingFormat, frameCapacity: Self.mixBlockFrames),
              let mixedBuffer = AVAudioPCMBuffer(pcmFormat: mixFormat, frameCapacity: Self.mixBlockFrames) else {
            throw AudioRecorderError.mixdownFailed("could not allocate block buffers")
        }
        let ratio = outputFormat.sampleRate / mixFormat.sampleRate
        let outCapacity = AVAudioFrameCount((Double(Self.mixBlockFrames) * ratio).rounded(.up)) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCapacity) else {
            throw AudioRecorderError.mixdownFailed("could not allocate output block buffer")
        }

        let partialURL = workingDirectory.appendingPathComponent("meeting-\(sessionID.uuidString).wav.partial")
        try? FileManager.default.removeItem(at: partialURL)

        do {
            // Scope so the AVAudioFile is closed (header finalized) before the rename.
            do {
                let outputFile = try AVAudioFile(
                    forWriting: partialURL,
                    settings: outputFormat.settings,
                    commonFormat: outputFormat.commonFormat,
                    interleaved: outputFormat.isInterleaved
                )

                var position: AVAudioFramePosition = 0
                while position < totalFrames {
                    let block = AVAudioFrameCount(min(AVAudioFramePosition(Self.mixBlockFrames), totalFrames - position))

                    systemBuffer.frameLength = 0
                    micBuffer.frameLength = 0
                    if position < systemFile.length { try systemFile.read(into: systemBuffer, frameCount: block) }
                    if position < micFile.length { try micFile.read(into: micBuffer, frameCount: block) }

                    mixedBuffer.frameLength = block
                    for channel in 0..<Int(mixFormat.channelCount) {
                        guard let mixedChannel = mixedBuffer.floatChannelData?[channel] else { continue }
                        let systemChannel = channelData(of: systemBuffer, channel: channel)
                        let micChannel = channelData(of: micBuffer, channel: channel)
                        let systemFrames = Int(systemBuffer.frameLength)
                        let micFrames = Int(micBuffer.frameLength)
                        for frame in 0..<Int(block) {
                            let s = frame < systemFrames ? (systemChannel?[frame] ?? 0) : 0
                            let m = frame < micFrames ? (micChannel?[frame] ?? 0) : 0
                            mixedChannel[frame] = max(-1.0, min(1.0, s + m))
                        }
                    }

                    position += AVAudioFramePosition(block)
                    let isLast = position >= totalFrames
                    try convert(mixedBuffer, with: converter, into: outBuffer, to: outputFile, endOfStream: isLast)
                }
            }

            try? FileManager.default.removeItem(at: outputURL)
            try FileManager.default.moveItem(at: partialURL, to: outputURL)
        } catch {
            try? FileManager.default.removeItem(at: partialURL)
            throw error
        }

        // Only now that the mixed file is fully written are the
        // intermediate per-source files safe to delete.
        try? FileManager.default.removeItem(at: systemURL)
        try? FileManager.default.removeItem(at: micURL)

        return outputURL
    }

    /// Converts one mixed block with a long-lived converter (it keeps
    /// resampler state between blocks) and appends the result to `file`.
    private func convert(_ input: AVAudioPCMBuffer, with converter: AVAudioConverter,
                         into output: AVAudioPCMBuffer, to file: AVAudioFile, endOfStream: Bool) throws {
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
            throw AudioRecorderError.mixdownFailed(conversionError?.localizedDescription ?? "unknown downsample error")
        }
        if output.frameLength > 0 {
            try file.write(from: output)
        }
    }

    private func channelData(of buffer: AVAudioPCMBuffer, channel: Int) -> UnsafeMutablePointer<Float>? {
        guard let channelData = buffer.floatChannelData else { return nil }
        let channelCount = Int(buffer.format.channelCount)
        // Mono sources: fall back to channel 0 for any requested channel.
        return channelData[channel < channelCount ? channel : 0]
    }
}

// MARK: - SCStreamOutput / SCStreamDelegate

extension AudioRecorder: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }

        if systemAudioFile == nil, let systemURL = systemAudioURL,
           let formatDescription = sampleBuffer.formatDescription,
           var asbd = formatDescription.audioStreamBasicDescription,
           let format = AVAudioFormat(streamDescription: &asbd) {
            systemAudioFile = try? AVAudioFile(forWriting: systemURL, settings: format.settings)
        }

        guard let pcmBuffer = makePCMBuffer(from: sampleBuffer) else { return }
        try? systemAudioFile?.write(from: pcmBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Apple documents this delegate callback as firing on an arbitrary
        // thread, not necessarily `audioQueue` — dispatch onto `audioQueue`
        // so this teardown can't race with `start()`/`stop()` touching the
        // same state (see the comments there).
        audioQueue.async { [weak self] in
            self?.handleStreamStoppedOnQueue(error: error)
        }
    }

    /// Runs on `audioQueue` — mirrors `stop()`'s teardown, but for a stream
    /// ScreenCaptureKit tore down on its own (permission revoked mid-meeting,
    /// display disconnected, etc.). Without this, the mic engine/tap kept
    /// running forever with no way to stop it, and `MenuBarController` never
    /// found out — it kept showing "Stop Recording" for a session that had
    /// already died.
    private func handleStreamStoppedOnQueue(error: Error) {
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        self.stream = nil
        isRecording = false
        systemAudioFile = nil
        micAudioFile = nil

        // Best-effort: salvage whatever was captured before the stream
        // died rather than losing the recording outright. `mixDown`
        // returns nil (via the throw) if nothing usable exists yet.
        let salvagedURL = systemAudioURL.flatMap { systemURL in
            micAudioURL.flatMap { micURL in
                try? mixDown(systemURL: systemURL, micURL: micURL, sessionID: UUID())
            }
        }
        onUnexpectedStop?(error, salvagedURL)
    }

    private func makePCMBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let formatDescription = sampleBuffer.formatDescription,
              var asbd = formatDescription.audioStreamBasicDescription,
              let format = AVAudioFormat(streamDescription: &asbd) else {
            return nil
        }

        var resultBuffer: AVAudioPCMBuffer?
        do {
            // `withAudioBufferList` vends an `UnsafeMutableAudioBufferListPointer`
            // (a Swift wrapper), not a raw `AudioBufferList` — its
            // `.unsafePointer` is what `AVAudioPCMBuffer` wants.
            try sampleBuffer.withAudioBufferList { audioBufferList, _ in
                resultBuffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: audioBufferList.unsafePointer)
            }
        } catch {
            return nil
        }
        return resultBuffer
    }
}
