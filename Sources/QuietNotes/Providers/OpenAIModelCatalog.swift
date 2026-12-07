import Foundation

/// The list of chat models offered in Settings — spec: meeting-summarization
/// "Dynamic model list". Fetched from the OpenAI-compatible `GET /models`
/// of the configured base URL (so a gateway's own catalog shows up), with
/// the built-in list as a fallback. Parsing, filtering and merging are pure
/// so they can be unit-tested without a network client, same idea as
/// `OpenAIEndpoint`.
enum OpenAIModelCatalog {
    /// Used whenever the live listing is unavailable (no key, network error,
    /// timeout, non-200, invalid JSON, nothing usable in the response).
    static let fallbackModels = ["gpt-5.4-nano", "gpt-5.4-mini", "gpt-5.4", "gpt-5.5"]

    static let requestTimeout: TimeInterval = 10

    /// Substrings of model ids that are obviously not chat/text models.
    /// Deliberately short: showing an extra entry is better than hiding a
    /// model the user actually needs.
    private static let nonTextIDFragments = [
        "embed", "whisper", "dall-e", "image", "moderation", "rerank", "transcribe", "sora"
    ]

    /// Whole-token matches (split on non-alphanumerics) — "tts" as a plain
    /// substring could appear inside unrelated ids.
    private static let nonTextIDTokens: Set<String> = ["tts"]

    static func isLikelyTextModel(_ id: String) -> Bool {
        let lowered = id.lowercased()
        if nonTextIDFragments.contains(where: { lowered.contains($0) }) { return false }
        let tokens = lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return !tokens.contains(where: { nonTextIDTokens.contains($0) })
    }

    /// Parses an OpenAI-style `{"data":[{"id":...}]}` response into a
    /// de-duplicated, sorted list of text-capable model ids. Returns `nil`
    /// when the JSON is invalid or nothing usable remains, so callers fall
    /// back to `fallbackModels`.
    static func parse(data: Data) -> [String]? {
        struct Listing: Decodable {
            struct Entry: Decodable { let id: String }
            let data: [Entry]
        }
        guard let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return nil }
        let ids = Set(listing.data.map(\.id).filter { !$0.isEmpty && isLikelyTextModel($0) })
        return ids.isEmpty ? nil : ids.sorted()
    }

    /// Picker entries: the fetched list (or the fallback when `nil`), plus
    /// the currently saved model when it is not part of it — so a model
    /// written outside the UI (e.g. `defaults write`) stays visible and
    /// selected instead of being silently replaced.
    static func choices(fetched: [String]?, selected: String) -> [String] {
        var result = fetched ?? fallbackModels
        if !selected.isEmpty, !result.contains(selected) {
            result.append(selected)
        }
        return result
    }

    /// Best-effort fetch: any failure (transport error, cancellation,
    /// non-200, invalid body) yields `nil` rather than throwing — the
    /// listing is a convenience, never a reason to block Settings.
    static func fetch(baseURL: URL, apiKey: String, session: URLSession = .shared) async -> [String]? {
        var request = URLRequest(url: OpenAIEndpoint.models(baseURL: baseURL))
        request.timeoutInterval = requestTimeout
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        return parse(data: data)
    }
}
