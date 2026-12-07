import XCTest
@testable import QuietNotes

final class LocalProvidersTests: XCTestCase {
    private func makeStore() -> SettingsStore {
        SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-local-providers-\(UUID().uuidString)")!)
    }

    func testProviderDefaultsRemainBackwardCompatible() {
        let store = makeStore()

        XCTAssertEqual(store.transcriptionProvider, .groq)
        XCTAssertEqual(store.appleSpeechLocale, .system)
        XCTAssertEqual(store.summarizationProvider, .openAI)
        XCTAssertEqual(store.localLLMBaseURL.absoluteString, "http://localhost:11434/v1")
        XCTAssertEqual(store.localLLMModel, "llama3.2")
    }

    func testEffectiveSummarizationRoutingSwitchesForLocalLLM() {
        let store = makeStore()
        store.summarizationProvider = .localLLM
        store.localLLMBaseURLString = "http://127.0.0.1:1234/v1"
        store.localLLMModel = "qwen2.5:14b"

        XCTAssertEqual(store.effectiveSummarizationBaseURL.absoluteString, "http://127.0.0.1:1234/v1")
        XCTAssertEqual(store.effectiveSummarizationModel, "qwen2.5:14b")

        store.summarizationProvider = .openAI
        XCTAssertEqual(store.effectiveSummarizationBaseURL.absoluteString, "https://api.openai.com/v1")
        XCTAssertEqual(store.effectiveSummarizationModel, SettingsStore.defaultOpenAIModel)
    }

    func testIsLoopbackURLMatchesLocalHostsOnly() {
        XCTAssertTrue(SettingsStore.isLoopbackURL(URL(string: "http://localhost:11434/v1")!))
        XCTAssertTrue(SettingsStore.isLoopbackURL(URL(string: "http://127.0.0.1:1234/v1")!))
        XCTAssertTrue(SettingsStore.isLoopbackURL(URL(string: "http://macbook.local:8000/v1")!))
        XCTAssertFalse(SettingsStore.isLoopbackURL(URL(string: "https://api.openai.com/v1")!))
    }

    func testExtractJSONObjectStripsCodeFencesAndSurroundingProse() {
        let wrapped = """
        Here is the JSON:
        ```json
        {"title": "Sync", "summary": "Ok", "topics": [], "action_items": []}
        ```
        """
        let extracted = OpenAISummarizationClient.extractJSONObject(from: wrapped)
        XCTAssertEqual(extracted, "{\"title\": \"Sync\", \"summary\": \"Ok\", \"topics\": [], \"action_items\": []}")
    }

    func testModelCatalogFetchOmitsAuthorizationHeaderWhenKeyIsEmpty() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LocalStubURLProtocol.self]
        LocalStubURLProtocol.lastRequest = nil
        LocalStubURLProtocol.nextData = Data("{\"data\":[{\"id\":\"llama3.2\"}]}".utf8)
        let session = URLSession(configuration: config)

        let models = await OpenAIModelCatalog.fetch(
            baseURL: URL(string: "http://localhost:11434/v1")!,
            apiKey: "",
            session: session
        )

        XCTAssertEqual(models, ["llama3.2"])
        XCTAssertNil(LocalStubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"))
    }

    func testTranscriptOnlyExportWorksInBothStylesWithLiveNotes() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("quietnotes-transcript-only-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = makeStore()
        store.vaultFolder = tempDir
        store.notesFolderLayout = .flat
        store.notesMarkdownStyle = .plainMarkdown

        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 15, minute: 0))!
        let session = RecordingSession(startedAt: start)
        session.endedAt = start.addingTimeInterval(300)
        session.transcript = "Hello team, let's ship v0.4.0."
        session.liveNotes = "- Check OTA"

        let exporter = ObsidianExporter(settings: store)
        let plainURL = try exporter.export(session: session)
        let plainContents = try String(contentsOf: plainURL, encoding: .utf8)

        XCTAssertTrue(plainContents.hasPrefix("# Запись встречи 2026-12-07\n\n"))
        XCTAssertTrue(plainContents.contains("## Заметки\n\n- Check OTA"))
        XCTAssertTrue(plainContents.contains("## Транскрипт\n\nHello team, let's ship v0.4.0."))

        store.notesMarkdownStyle = .obsidianFrontmatter
        let obsidianURL = try exporter.export(session: session)
        let obsidianContents = try String(contentsOf: obsidianURL, encoding: .utf8)

        XCTAssertTrue(obsidianContents.hasPrefix("---\n"))
        XCTAssertTrue(obsidianContents.contains("## Заметки\n- Check OTA\n## Транскрипт\nHello team, let's ship v0.4.0."))
        XCTAssertFalse(obsidianContents.contains("\n\n"))
    }
}

private final class LocalStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var nextData = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.nextData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
