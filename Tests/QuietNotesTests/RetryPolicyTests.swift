import XCTest
@testable import QuietNotes

final class RetryPolicyTests: XCTestCase {
    private struct DummyError: Error {}

    func testSucceedsWithoutRetryingOnFirstSuccess() async throws {
        var callCount = 0
        let result = try await RetryPolicy.run {
            callCount += 1
            return "ok"
        }

        XCTAssertEqual(result, "ok")
        XCTAssertEqual(callCount, 1)
    }

    func testRetriesRetryableErrorsUpToAttemptLimit() async {
        var callCount = 0
        do {
            _ = try await RetryPolicy.run(attempts: 3, initialDelay: 0.01, isRetryable: { _ in true }) {
                callCount += 1
                throw DummyError()
            }
            XCTFail("expected RetryPolicy.run to throw")
        } catch {
            XCTAssertEqual(callCount, 3)
        }
    }

    func testDoesNotRetryNonRetryableErrors() async {
        var callCount = 0
        do {
            _ = try await RetryPolicy.run(attempts: 3, initialDelay: 0.01, isRetryable: { _ in false }) {
                callCount += 1
                throw DummyError()
            }
            XCTFail("expected RetryPolicy.run to throw")
        } catch {
            XCTAssertEqual(callCount, 1)
        }
    }

    func testExhaustedRetriesSurfaceAsProviderFailure() async {
        do {
            _ = try await RetryPolicy.run(attempts: 2, initialDelay: 0.01) {
                throw DummyError()
            }
            XCTFail("expected RetryPolicy.run to throw")
        } catch let error as ProviderError {
            if case .providerFailure(_, let attempts) = error {
                XCTAssertEqual(attempts, 2)
            } else {
                XCTFail("expected .providerFailure, got \(error)")
            }
        } catch {
            XCTFail("expected ProviderError, got \(error)")
        }
    }

    func testDelayBeforeRetryOverridesDefaultBackoff() async {
        var observedDelays: [TimeInterval] = []
        var callCount = 0
        do {
            _ = try await RetryPolicy.run(
                attempts: 3,
                initialDelay: 0.01,
                isRetryable: { _ in true },
                delayBeforeRetry: { _, defaultDelay in
                    observedDelays.append(defaultDelay)
                    return 0 // don't actually wait in the test
                }
            ) {
                callCount += 1
                throw DummyError()
            }
            XCTFail("expected RetryPolicy.run to throw")
        } catch {
            XCTAssertEqual(callCount, 3)
            // Default exponential backoff still doubles even though the
            // override discards it for the actual sleep.
            XCTAssertEqual(observedDelays, [0.01, 0.02])
        }
    }

    // MARK: - isRetryableHTTPError / retryDelay (429 handling)

    func testIsRetryableHTTPErrorRetriesShortRateLimit() {
        let error = HTTPClientError.rateLimited(retryAfter: 5, body: "")
        XCTAssertTrue(isRetryableHTTPError(error))
    }

    func testIsRetryableHTTPErrorDoesNotRetryLongRateLimit() {
        // A daily-quota-style Retry-After — retrying within this process's
        // lifetime is pointless, so this should fail fast instead.
        let error = HTTPClientError.rateLimited(retryAfter: 3600, body: "")
        XCTAssertFalse(isRetryableHTTPError(error))
    }

    func testIsRetryableHTTPErrorDoesNotRetryRateLimitWithNoHeader() {
        let error = HTTPClientError.rateLimited(retryAfter: nil, body: "")
        XCTAssertFalse(isRetryableHTTPError(error))
    }

    func testIsRetryableHTTPErrorDoesNotRetryPlainClientError() {
        let error = HTTPClientError.clientError(status: 400, body: "")
        XCTAssertFalse(isRetryableHTTPError(error))
    }

    func testRetryDelayHonorsRetryAfterHeader() {
        let error = HTTPClientError.rateLimited(retryAfter: 42, body: "")
        XCTAssertEqual(retryDelay(for: error, defaultDelay: 1.0), 42)
    }

    func testRetryDelayFallsBackToDefaultForNonRateLimitErrors() {
        let error = HTTPClientError.serverError(status: 503, body: "")
        XCTAssertEqual(retryDelay(for: error, defaultDelay: 1.0), 1.0)
    }
}
