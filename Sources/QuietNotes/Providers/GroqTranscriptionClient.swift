import Foundation

/// Talks to Groq's OpenAI-compatible audio transcription endpoint using
/// whisper-large-v3-turbo. Deliberately returns a single plain-text
/// transcript with no speaker attribution — spec: transcription
/// "No diarization in this version".
struct GroqTranscriptionClient {
    private let keychain: KeychainStore
    private let session: URLSession
    private let model = "whisper-large-v3-turbo"
    private let endpoint = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!

    init(keychain: KeychainStore = KeychainStore(), session: URLSession = .shared) {
        self.keychain = keychain
        self.session = session
    }

    /// Uploads `audioFileURL` and returns its transcript. Files over
    /// Groq's per-request upload cap are split via `AudioChunker` first —
    /// real meetings here reliably run 30+ minutes, well past what fits in
    /// one request even at the recorder's compact mixdown format — and
    /// each chunk's transcript is stitched back together in order.
    /// Throws `.missingAPIKey` immediately (no network call) if no Groq
    /// key is configured — spec: "Missing API key handling".
    func transcribe(audioFileURL: URL) async throws -> String {
        guard let apiKey = try keychain.get(.groq), !apiKey.isEmpty else {
            throw ProviderError.missingAPIKey(.groq)
        }

        let chunkURLs = try AudioChunker.chunk(url: audioFileURL)
        defer {
            // Only the chunker's own temp files — never `audioFileURL`
            // itself, which the caller (RecordingSession, cleaned up by
            // MenuBarController.cleanUpAudio) still owns.
            for chunkURL in chunkURLs where chunkURL != audioFileURL {
                try? FileManager.default.removeItem(at: chunkURL)
            }
        }

        var transcripts: [String] = []
        for chunkURL in chunkURLs {
            let text = try await RetryPolicy.run(isRetryable: isRetryableHTTPError, delayBeforeRetry: retryDelay) {
                try await performUpload(audioFileURL: chunkURL, apiKey: apiKey)
            }
            transcripts.append(text)
        }
        return transcripts.joined(separator: " ")
    }

    /// A lightweight call used by Settings to validate a key the user just
    /// entered, without requiring a real recording — spec:
    /// api-key-management "Key validation". Groq has no dedicated
    /// "whoami" endpoint, so we list models, which requires only a valid
    /// bearer token and costs nothing.
    func validateKey(_ apiKey: String) async throws -> Bool {
        var request = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/models")!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private func performUpload(audioFileURL: URL, apiKey: String) async throws -> String {
        let boundary = "quietnotes-\(UUID().uuidString)"
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let audioData = try Data(contentsOf: audioFileURL)
        request.httpBody = MultipartFormBuilder(boundary: boundary)
            .addField(name: "model", value: model)
            .addField(name: "response_format", value: "json")
            .addFile(name: "file", filename: audioFileURL.lastPathComponent, mimeType: "audio/wav", data: audioData)
            .build()

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.malformedResponse("no HTTP response")
        }
        if http.statusCode == 401 {
            throw ProviderError.invalidKey(.groq)
        }
        if http.statusCode == 429 {
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            throw HTTPClientError.rateLimited(retryAfter: retryAfter, body: String(data: data, encoding: .utf8) ?? "")
        }
        if (500...599).contains(http.statusCode) {
            throw HTTPClientError.serverError(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        if !(200...299).contains(http.statusCode) {
            throw HTTPClientError.clientError(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }

        struct TranscriptionResponse: Decodable { let text: String }
        let decoded = try JSONDecoder().decode(TranscriptionResponse.self, from: data)
        return decoded.text
    }
}

/// Minimal multipart/form-data builder — deliberately dependency-free so
/// this project has zero third-party packages to audit.
struct MultipartFormBuilder {
    private let boundary: String
    private var body = Data()

    init(boundary: String) {
        self.boundary = boundary
    }

    func addField(name: String, value: String) -> MultipartFormBuilder {
        var copy = self
        copy.body.append("--\(boundary)\r\n".data(using: .utf8)!)
        copy.body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
        copy.body.append("\(value)\r\n".data(using: .utf8)!)
        return copy
    }

    func addFile(name: String, filename: String, mimeType: String, data: Data) -> MultipartFormBuilder {
        var copy = self
        copy.body.append("--\(boundary)\r\n".data(using: .utf8)!)
        copy.body.append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        copy.body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        copy.body.append(data)
        copy.body.append("\r\n".data(using: .utf8)!)
        return copy
    }

    func build() -> Data {
        var final = body
        final.append("--\(boundary)--\r\n".data(using: .utf8)!)
        return final
    }
}
