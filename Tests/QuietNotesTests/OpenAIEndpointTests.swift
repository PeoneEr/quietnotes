import XCTest
@testable import QuietNotes

final class OpenAIEndpointTests: XCTestCase {
    func testChatCompletionsAppendsPathToOpenAIBaseURL() {
        let base = URL(string: "https://api.openai.com/v1")!
        XCTAssertEqual(
            OpenAIEndpoint.chatCompletions(baseURL: base).absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
    }

    func testModelsAppendsPathToOpenAIBaseURL() {
        let base = URL(string: "https://api.openai.com/v1")!
        XCTAssertEqual(
            OpenAIEndpoint.models(baseURL: base).absoluteString,
            "https://api.openai.com/v1/models"
        )
    }

    /// The whole point of this type — a work LLM-gateway with its own path
    /// prefix in front of the OpenAI-compatible surface still gets the
    /// right endpoint paths appended.
    func testChatCompletionsWorksWithGatewayBaseURL() {
        let base = URL(string: "https://llm-gateway.internal.example.com/openai/v1")!
        XCTAssertEqual(
            OpenAIEndpoint.chatCompletions(baseURL: base).absoluteString,
            "https://llm-gateway.internal.example.com/openai/v1/chat/completions"
        )
    }

    func testModelsWorksWithGatewayBaseURL() {
        let base = URL(string: "https://llm-gateway.internal.example.com/openai/v1")!
        XCTAssertEqual(
            OpenAIEndpoint.models(baseURL: base).absoluteString,
            "https://llm-gateway.internal.example.com/openai/v1/models"
        )
    }
}

final class SettingsStoreOpenAIBaseURLTests: XCTestCase {
    private func makeStore() -> SettingsStore {
        SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-openai-baseurl-tests-\(UUID().uuidString)")!)
    }

    func testDefaultsToOpenAIWhenNothingConfigured() {
        let store = makeStore()
        XCTAssertEqual(store.openAIBaseURL.absoluteString, SettingsStore.defaultOpenAIBaseURLString)
    }

    func testDefaultsToOpenAIWhenConfiguredValueIsBlank() {
        let store = makeStore()
        store.openAIBaseURLString = "   "
        XCTAssertEqual(store.openAIBaseURL.absoluteString, SettingsStore.defaultOpenAIBaseURLString)
    }

    func testDefaultsToOpenAIWhenConfiguredValueIsNotAnAbsoluteURL() {
        let store = makeStore()
        store.openAIBaseURLString = "not a url"
        XCTAssertEqual(store.openAIBaseURL.absoluteString, SettingsStore.defaultOpenAIBaseURLString)
    }

    func testUsesConfiguredGatewayURLWhenValid() {
        let store = makeStore()
        store.openAIBaseURLString = "https://llm-gateway.internal.example.com/openai/v1"
        XCTAssertEqual(store.openAIBaseURL.absoluteString, "https://llm-gateway.internal.example.com/openai/v1")
    }

    func testTrimsWhitespaceAroundConfiguredURL() {
        let store = makeStore()
        store.openAIBaseURLString = "  https://llm-gateway.internal.example.com/openai/v1  "
        XCTAssertEqual(store.openAIBaseURL.absoluteString, "https://llm-gateway.internal.example.com/openai/v1")
    }
}
