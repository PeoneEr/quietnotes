import Foundation

/// Errors any provider client can throw. `providerFailure` after retries
/// are exhausted is what the pipeline turns into a user-facing message
/// without discarding the recording/transcript — spec: transcription and
/// meeting-summarization "Provider failure handling".
enum ProviderError: Error, LocalizedError {
    case missingAPIKey(APIProvider)
    case invalidKey(APIProvider)
    case providerFailure(underlying: Error, attempts: Int)
    case malformedResponse(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "No \(provider.displayName) API key configured. Add one in Settings."
        case .invalidKey(let provider):
            return "\(provider.displayName) rejected this API key."
        case .providerFailure(let underlying, let attempts):
            return "\(underlying.localizedDescription) (failed after \(attempts) attempts)"
        case .malformedResponse(let detail):
            return "Unexpected response: \(detail)"
        }
    }
}

/// A small bounded-retry-with-backoff helper shared by the Groq and
/// OpenAI clients, so both providers fail the same way (spec: "Provider
/// failure handling" is nearly identical wording in both transcription
/// and meeting-summarization specs).
enum RetryPolicy {
    /// - Parameters:
    ///   - attempts: total attempts including the first try (default 3).
    ///   - initialDelay: delay before the first retry; doubles each subsequent retry.
    ///   - isRetryable: only retry on errors this returns true for (e.g. network/5xx);
    ///     anything else (like an invalid-key 401) should surface immediately.
    ///   - delayBeforeRetry: computes the actual wait before the next attempt
    ///     from the error just caught and the default exponential-backoff
    ///     delay; defaults to just using that default. Lets a 429's own
    ///     `Retry-After` override blind backoff (see `retryDelay`).
    static func run<T>(
        attempts: Int = 3,
        initialDelay: TimeInterval = 1.0,
        isRetryable: @escaping (Error) -> Bool = { _ in true },
        delayBeforeRetry: @escaping (Error, TimeInterval) -> TimeInterval = { _, defaultDelay in defaultDelay },
        operation: () async throws -> T
    ) async throws -> T {
        var lastError: Error!
        var delay = initialDelay

        for attempt in 1...max(1, attempts) {
            do {
                return try await operation()
            } catch {
                lastError = error
                let isLastAttempt = attempt == attempts
                if isLastAttempt || !isRetryable(error) {
                    throw ProviderError.providerFailure(underlying: error, attempts: attempt)
                }
                let wait = max(0, delayBeforeRetry(error, delay))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                delay *= 2
            }
        }
        throw ProviderError.providerFailure(underlying: lastError, attempts: attempts)
    }
}

/// A `Retry-After` longer than this isn't worth an in-process retry — e.g.
/// a daily-quota reset many hours out. Retrying blindly there just delays
/// an inevitable failure by a few seconds for no benefit; better to fail
/// fast with a clear message and let the preserved recording/transcript
/// (spec: "Provider failure handling") be retried later via the menu's
/// manual Retry action. A short wait (an RPM-style limit resetting within
/// a minute or two) is worth honoring automatically.
let maxWorthwhileRateLimitWait: TimeInterval = 120

/// Shared classification of "worth retrying" HTTP failures: network-level
/// errors, 5xx server responses, and a 429 whose own `Retry-After` is
/// short enough to be worth waiting out. Any other 4xx (bad key, bad
/// request, or a rate limit with no/long `Retry-After`) surfaces
/// immediately rather than burning retries.
func isRetryableHTTPError(_ error: Error) -> Bool {
    if error is URLError { return true }
    if case HTTPClientError.serverError = error { return true }
    if case HTTPClientError.rateLimited(let retryAfter, _) = error {
        // No header at all means we can't tell short from long — don't guess.
        guard let retryAfter else { return false }
        return retryAfter <= maxWorthwhileRateLimitWait
    }
    return false
}

/// Honors the server's own `Retry-After` on a 429 instead of blind
/// exponential backoff — the server already told us exactly when it'll
/// accept requests again. Every other error keeps the default backoff.
func retryDelay(for error: Error, defaultDelay: TimeInterval) -> TimeInterval {
    if case HTTPClientError.rateLimited(let retryAfter, _) = error, let retryAfter {
        return retryAfter
    }
    return defaultDelay
}

enum HTTPClientError: Error, LocalizedError {
    case serverError(status: Int, body: String)
    case clientError(status: Int, body: String)
    /// `retryAfter` is the response's `Retry-After` header in seconds, when
    /// the provider sends one (both Groq and OpenAI do on 429). `nil` means
    /// a 429 with no header — we don't know how long the limit lasts.
    case rateLimited(retryAfter: TimeInterval?, body: String)

    var errorDescription: String? {
        switch self {
        case .serverError(let status, _):
            return "Server error (HTTP \(status))"
        case .clientError(let status, _):
            return "Request rejected (HTTP \(status))"
        case .rateLimited(let retryAfter, _):
            guard let retryAfter else { return "Rate limit exceeded" }
            if retryAfter <= maxWorthwhileRateLimitWait {
                return "Rate limited — retrying in \(Int(retryAfter))s"
            }
            return "Rate limit exceeded — try again in ~\(Int(retryAfter / 60)) min"
        }
    }
}
