import XCTest
@testable import QuietNotes

/// Covers spec: meeting-summarization "Dynamic model list". Parsing,
/// filtering and merging are exercised as pure functions; the fetch
/// fallbacks go through a `URLProtocol` stub — never a real gateway.
final class OpenAIModelCatalogTests: XCTestCase {
    private func json(_ ids: [String]) -> Data {
        let entries = ids.map { "{\"id\":\"\($0)\",\"object\":\"model\"}" }.joined(separator: ",")
        return Data("{\"object\":\"list\",\"data\":[\(entries)]}".utf8)
    }

    // MARK: - Parsing

    func testParseReturnsSortedUniqueIDs() {
        let data = json(["gpt-6-mini", "claude-opus", "gpt-6-mini", "gpt-5.6-terra"])
        XCTAssertEqual(OpenAIModelCatalog.parse(data: data), ["claude-opus", "gpt-5.6-terra", "gpt-6-mini"])
    }

    func testParseReturnsNilForInvalidJSON() {
        XCTAssertNil(OpenAIModelCatalog.parse(data: Data("not json".utf8)))
    }

    func testParseReturnsNilWhenDataKeyIsMissing() {
        XCTAssertNil(OpenAIModelCatalog.parse(data: Data("{\"error\":\"nope\"}".utf8)))
    }

    func testParseReturnsNilForEmptyList() {
        XCTAssertNil(OpenAIModelCatalog.parse(data: json([])))
    }

    func testParseDropsObviousNonTextModels() {
        let data = json([
            "gpt-5.6-luna", "text-embedding-3-small", "whisper-1", "tts-1-hd",
            "dall-e-3", "gpt-image-1", "omni-moderation-latest", "claude-sonnet"
        ])
        XCTAssertEqual(OpenAIModelCatalog.parse(data: data), ["claude-sonnet", "gpt-5.6-luna"])
    }

    func testParseReturnsNilWhenOnlyNonTextModelsRemain() {
        XCTAssertNil(OpenAIModelCatalog.parse(data: json(["whisper-1", "text-embedding-3-large"])))
    }

    func testFilterIsConservativeAboutUnknownIDs() {
        XCTAssertTrue(OpenAIModelCatalog.isLikelyTextModel("gpt-4o-audio-preview"))
        XCTAssertTrue(OpenAIModelCatalog.isLikelyTextModel("my-custom-model"))
        XCTAssertTrue(OpenAIModelCatalog.isLikelyTextModel("outputs-v2")) // "tts" only matches as a whole token
        XCTAssertFalse(OpenAIModelCatalog.isLikelyTextModel("gpt-4o-mini-tts"))
    }

    // MARK: - Choices (saved model outside the list)

    func testChoicesUseFallbackWhenNothingFetched() {
        XCTAssertEqual(
            OpenAIModelCatalog.choices(fetched: nil, selected: "gpt-5.4-mini"),
            OpenAIModelCatalog.fallbackModels
        )
    }

    func testChoicesKeepSavedModelMissingFromFetchedList() {
        let choices = OpenAIModelCatalog.choices(fetched: ["gpt-6-mini"], selected: "gpt-5.5")
        XCTAssertEqual(choices, ["gpt-6-mini", "gpt-5.5"])
    }

    func testChoicesKeepSavedModelMissingFromFallbackList() {
        let choices = OpenAIModelCatalog.choices(fetched: nil, selected: "custom-model")
        XCTAssertTrue(choices.contains("custom-model"))
    }

    func testChoicesDoNotDuplicateSavedModelPresentInList() {
        XCTAssertEqual(OpenAIModelCatalog.choices(fetched: ["a", "b"], selected: "b"), ["a", "b"])
    }

    func testChoicesIgnoreEmptySelection() {
        XCTAssertEqual(OpenAIModelCatalog.choices(fetched: ["a"], selected: ""), ["a"])
    }

    func testSavedModelOutsideListIsNotRewrittenInSettingsStore() {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-model-catalog-tests-\(UUID().uuidString)")!)
        store.openAIModel = "gpt-5.5"
        _ = OpenAIModelCatalog.choices(fetched: ["gpt-6-mini"], selected: store.openAIModel)
        XCTAssertEqual(store.openAIModel, "gpt-5.5")
    }

    // MARK: - URL building

    func testModelsURLWithV1Suffix() {
        let base = URL(string: "https://gateway.test/v1")!
        XCTAssertEqual(OpenAIEndpoint.models(baseURL: base).absoluteString, "https://gateway.test/v1/models")
    }

    func testModelsURLWithoutV1Suffix() {
        let base = URL(string: "https://gateway.test")!
        XCTAssertEqual(OpenAIEndpoint.models(baseURL: base).absoluteString, "https://gateway.test/models")
    }

    func testModelsURLWithTrailingSlash() {
        let base = URL(string: "https://gateway.test/v1/")!
        XCTAssertEqual(OpenAIEndpoint.models(baseURL: base).absoluteString, "https://gateway.test/v1/models")
    }

    // MARK: - Fetch (stubbed transport)

    private let baseURL = URL(string: "https://gateway.test/v1")!

    func testFetchReturnsModelsAndSendsBearerKeyToModelsURL() async {
        let stub = StubURLProtocol.session(status: 200, body: json(["gpt-6-mini", "whisper-1"]))
        let models = await OpenAIModelCatalog.fetch(baseURL: baseURL, apiKey: "test-key", session: stub)
        XCTAssertEqual(models, ["gpt-6-mini"])
        let request = StubURLProtocol.lastRequest
        XCTAssertEqual(request?.url?.absoluteString, "https://gateway.test/v1/models")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(request?.timeoutInterval, OpenAIModelCatalog.requestTimeout)
    }

    func testFetchReturnsNilOnNon200() async {
        let stub = StubURLProtocol.session(status: 403, body: json(["gpt-6-mini"]))
        let models = await OpenAIModelCatalog.fetch(baseURL: baseURL, apiKey: "k", session: stub)
        XCTAssertNil(models)
    }

    func testFetchReturnsNilOnInvalidJSON() async {
        let stub = StubURLProtocol.session(status: 200, body: Data("<html>".utf8))
        let models = await OpenAIModelCatalog.fetch(baseURL: baseURL, apiKey: "k", session: stub)
        XCTAssertNil(models)
    }

    func testFetchReturnsNilOnTransportError() async {
        let stub = StubURLProtocol.session(error: URLError(.timedOut))
        let models = await OpenAIModelCatalog.fetch(baseURL: baseURL, apiKey: "k", session: stub)
        XCTAssertNil(models)
    }
}

/// Minimal `URLProtocol` stub: answers every request with a canned
/// response or error. Static state, so these tests must not run in
/// parallel with each other (XCTest runs one test at a time per class).
private final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var error: Error?
    nonisolated(unsafe) static var lastRequest: URLRequest?

    static func session(status: Int, body: Data) -> URLSession {
        self.status = status
        self.body = body
        self.error = nil
        self.lastRequest = nil
        return makeSession()
    }

    static func session(error: Error) -> URLSession {
        self.error = error
        self.lastRequest = nil
        return makeSession()
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        if let error = Self.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
