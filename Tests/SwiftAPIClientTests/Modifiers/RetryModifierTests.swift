import Foundation
import Logging
@testable import SwiftAPIClientCore
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class RetryModifierTests: XCTestCase {

	let client = APIClient(baseURL: URL(string: "https://example.com")!)
		.retryInterval(0)

	// MARK: - Basic Retry Tests

	func testDefaultRetryCondition() async throws {
		var attempts = 0
		let client = client.retry()

		// Should retry GET on network error
		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(attempts, 6) // 1 initial + 5 retries (default limit)
		}
	}

	func testRetryLimit() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryLimit(3)

		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(attempts, 4) // Retries up to limit (1 initial + retries)
		}
	}

	func testRetryLimitNil() async throws {
		var attempts = 0
		let maxAttempts = 10
		let client = client
			.retryLimit(nil)
			.retry()

		do {
			try await client.httpTest { _, _ -> Data in
				attempts += 1
				if attempts < maxAttempts {
					throw URLError(.networkConnectionLost)
				}
				return Data()
			}
		} catch {
			XCTFail("Should not throw \(error)")
		}

		XCTAssertEqual(attempts, maxAttempts)
	}

	// MARK: - Interval Tests

	func testFixedRetryInterval() async throws {
		let startTime = Date()
		var attempts = 0
		let interval: TimeInterval = 0.1

		let client = client
			.retry()
			.retryLimit(2)
			.retryInterval(interval)

		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			let elapsed = Date().timeIntervalSince(startTime)
			XCTAssertGreaterThanOrEqual(elapsed, interval * 2)
			XCTAssertEqual(attempts, 3)
		}
	}

	func testDynamicRetryInterval() async throws {
		let startTime = Date()
		var attempts = 0

		let client = client
			.retry()
			.retryLimit(2)
			.retryInterval { attempt, _ in
				TimeInterval(attempt + 1) * 0.05
			}

		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			let elapsed = Date().timeIntervalSince(startTime)
			XCTAssertGreaterThanOrEqual(elapsed, 0.15) // 0.05 + 0.1
			XCTAssertEqual(attempts, 3)
		}
	}

	func testExponentialBackoff() async throws {
		var attempts = 0
		var intervals: [TimeInterval] = []

		let client = client
			.retry()
			.retryLimit(3)
			.retryInterval { attempt, _ in
				let interval = min(0.01 * pow(2.0, Double(attempt)), 1.0)
				intervals.append(interval)
				return interval
			}

		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(attempts, 4)
			XCTAssertEqual(intervals, [0.01, 0.02, 0.04])
		}
	}

	// MARK: - Retry Condition Tests

	func testRequestFailedCondition() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryCondition(.requestFailed)
			.retryLimit(2)

		// Network error - should retry
		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(attempts, 3)
		}

		attempts = 0

		// Successful response - should not retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .ok))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)
	}

	func testRequestMethodIsSafeCondition() async throws {
		var getAttempts = 0
		var postAttempts = 0

		let client = client
			.retry()
			.retryCondition(.requestMethodIsSafe)
			.retryLimit(2)
			.retryInterval(0)

		// GET (safe) - should retry
		do {
			try await client.httpTest { _, _ -> Void in
				getAttempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(getAttempts, 3)
		}

		// POST (unsafe) - should not retry
		do {
			try await client.method(.post).httpTest { _, _ -> Void in
				postAttempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(postAttempts, 1)
		}
	}

	func testStatusCodesCondition() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryCondition(.statusCodes(.tooManyRequests, .internalServerError))
			.retryLimit(2)
			.retryInterval(0)

		// 429 - should retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)

		attempts = 0

		// 404 - should not retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .notFound))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)
	}

	func testMethodsCondition() async throws {
		var getAttempts = 0
		var postAttempts = 0

		let client = client
			.retry()
			.retryCondition(.methods(.get, .put))
			.retryLimit(2)
			.retryInterval(0)

		// GET - should retry
		do {
			try await client.httpTest { _, _ -> Void in
				getAttempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(getAttempts, 3)
		}

		// POST - should not retry
		do {
			try await client.method(.post).httpTest { _, _ -> Void in
				postAttempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(postAttempts, 1)
		}
	}

	func testRateLimitExceededCondition() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryCondition(.rateLimitExceeded)
			.retryLimit(2)
			.retryInterval(0)

		// 429 - should retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)

		attempts = 0

		// 500 - should not retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .internalServerError))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)
	}

	// MARK: - Condition Composition Tests

	func testAndCondition() async throws {
		var attempts = 0
		let condition = RetryRequestCondition.methods(.get).and(.statusCodes(.internalServerError))
		let client = client
			.retry()
			.retryCondition(condition)
			.retryLimit(2)
			.retryInterval(0)

		// GET + 500 - should retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .internalServerError))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)

		attempts = 0

		// GET + 404 - should not retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .notFound))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)

		attempts = 0

		// POST + 500 - should not retry
		do {
			try await client.method(.post).httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .internalServerError))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)
	}

	func testOrCondition() async throws {
		var attempts = 0
		let condition = RetryRequestCondition.statusCodes(.tooManyRequests).or(.statusCodes(.serviceUnavailable))
		let client = client
			.retry()
			.retryCondition(condition)
			.retryLimit(2)
			.retryInterval(0)

		// 429 - should retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)

		attempts = 0

		// 503 - should retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .serviceUnavailable))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)

		attempts = 0

		// 500 - should not retry
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .internalServerError))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)
	}

	func testComplexConditions() async throws {
		var attempts = 0
		let condition = RetryRequestCondition.and(
			.methods(.get, .post),
			.or(
				.requestFailed,
				.statusCodes(.serviceUnavailable)
			)
		)

		let client = client
			.retry()
			.retryCondition(condition)
			.retryLimit(2)
			.retryInterval(0)

		// GET + network error - should retry
		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(attempts, 3)
		}

		attempts = 0

		// POST + 503 - should retry
		do {
			try await client.method(.post).httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .serviceUnavailable))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)

		attempts = 0

		// DELETE + 503 - should not retry (wrong method)
		do {
			try await client.method(.delete).httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .serviceUnavailable))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)
	}

	// MARK: - Cancellation Tests

	func testCancellationNotRetried() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryCondition(.requestFailed)
			.retryLimit(3)
			.retryInterval(0)

		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw CancellationError()
			}
			XCTFail("Expected error")
		} catch is CancellationError {
			XCTAssertEqual(attempts, 1)
		} catch {
			XCTFail("Wrong error type")
		}
	}

	// MARK: - Success After Failure Tests

	func testSuccessAfterRetries() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryLimit(5)
			.retryInterval(0)

		do {
			try await client.httpTest { _, _ -> Data in
				attempts += 1
				if attempts < 3 {
					throw URLError(.networkConnectionLost)
				}
				return Data()
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)
	}

	func testSuccessAfterStatusCodeRetries() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryCondition(.statusCodes(.serviceUnavailable))
			.retryLimit(5)
			.retryInterval(0)

		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				if attempts < 4 {
					return (Data(), HTTPResponse(status: .serviceUnavailable))
				}
				return (Data(), HTTPResponse(status: .ok))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 4)
	}

	// MARK: - Retry-After Header Tests

	func testRetryAfterHeaderSeconds() async throws {
		let startTime = Date()
		var attempts = 0
		let client = client
			.retry()
			.retryCondition(.statusCodes(.tooManyRequests))
			.retryLimit(1)
			.retryInterval(0)

		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				if attempts == 1 {
					var response = HTTPResponse(status: .tooManyRequests)
					response.headerFields[.retryAfter] = "1"
					return (Data(), response)
				}
				return (Data(), HTTPResponse(status: .ok))
			}
		} catch {
			XCTFail("Should not throw")
		}

		let elapsed = Date().timeIntervalSince(startTime)
		XCTAssertEqual(attempts, 2)
		XCTAssertGreaterThanOrEqual(elapsed, 1.0)
	}

	func testRetryAfterOnlyForConfiguredStatusCodes() async throws {
		var attempts = 0
		let client = client
			.retry()
			.retryCondition(.statusCodes(.internalServerError))
			.retryLimit(1)
			.retryInterval(0.05)
			.configs(\.retryAfterHeaderStatusCodes, [.tooManyRequests]) // Only 429

		let startTime = Date()

		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				if attempts == 1 {
					var response = HTTPResponse(status: .internalServerError)
					response.headerFields[.retryAfter] = "5" // Should be ignored
					return (Data(), response)
				}
				return (Data(), HTTPResponse(status: .ok))
			}
		} catch {
			XCTFail("Should not throw")
		}

		let elapsed = Date().timeIntervalSince(startTime)
		XCTAssertEqual(attempts, 2)
		XCTAssertLessThan(elapsed, 1.0) // Should use regular interval, not Retry-After
	}

	// MARK: - Global Backoff Tests

	func testGlobalBackoffSynchronization() async throws {
		actor RequestTracker {
			var request1Attempts = 0
			var request2Attempts = 0
			var request1Times: [Date] = []
			var request2Times: [Date] = []

			func incrementRequest1() -> Int {
				request1Attempts += 1
				request1Times.append(Date())
				return request1Attempts
			}

			func incrementRequest2() {
				request2Attempts += 1
				request2Times.append(Date())
			}

			func getRequest1Attempts() -> Int { request1Attempts }
			func getRequest2Attempts() -> Int { request2Attempts }
			func getRequest1Times() -> [Date] { request1Times }
			func getRequest2Times() -> [Date] { request2Times }
		}

		let tracker = RequestTracker()

		let client = client
			.retry()
			.retryCondition(.statusCodes(.tooManyRequests))
			.retryLimit(2)
			.retryInterval(0.1)

		async let task1: Void = {
			do {
				try await client.httpTest { _, _ -> (Data, HTTPResponse) in
					let attempts = await tracker.incrementRequest1()
					if attempts == 1 {
						return (Data(), HTTPResponse(status: .tooManyRequests))
					}
					return (Data(), HTTPResponse(status: .ok))
				}
			} catch {
				XCTFail("Should not throw")
			}
		}()

		// Start second request slightly after first
		try await Task.sleep(nanoseconds: 10_000_000) // 10ms

		async let task2: Void = {
			do {
				try await client.httpTest { _, _ -> (Data, HTTPResponse) in
					await tracker.incrementRequest2()
					return (Data(), HTTPResponse(status: .ok))
				}
			} catch {
				XCTFail("Should not throw")
			}
		}()

		_ = await (task1, task2)

		let request1Attempts = await tracker.getRequest1Attempts()
		let request2Attempts = await tracker.getRequest2Attempts()
		XCTAssertEqual(request1Attempts, 2)
		XCTAssertEqual(request2Attempts, 1)

		// Request 2 should wait for request 1's backoff
		let request1Times = await tracker.getRequest1Times()
		let request2Times = await tracker.getRequest2Times()
		if request1Times.count >= 2 && request2Times.count >= 1 {
			let backoffEnd = request1Times[1]
			let request2Start = request2Times[0]
			XCTAssertGreaterThanOrEqual(request2Start, backoffEnd)
		}
	}

	func testSimultaneousRateLimitedRequestsShareBackoffWithoutCancellingEachOther() async throws {
		actor RequestAttempts {
			var counts: [Int: Int] = [:]
			func next(_ request: Int) -> Int {
				counts[request, default: 0] += 1
				return counts[request, default: 0]
			}
		}

		for round in 0 ..< 10 {
			let attempts = RequestAttempts()
			let client = APIClient(baseURL: URL(string: "https://backoff-\(round).example.com")!)
				.retry()
				.retryCondition(.statusCodes(.tooManyRequests))
				.retryLimit(2)
				.retryInterval(0.02)
				.configs(\.retryJitterConfigs, .off)

			try await withThrowingTaskGroup(of: Void.self) { group in
				for request in 0 ..< 10 {
					group.addTask {
						try await client.httpTest { _, _ -> (Data, HTTPResponse) in
							let attempt = await attempts.next(request)
							return (Data(), HTTPResponse(status: attempt == 1 ? .tooManyRequests : .ok))
						}
					}
				}
				do {
					try await group.waitForAll()
				} catch {
					XCTFail("Round \(round): \(error)")
				}
			}
		}
	}

	func testCancellingOneRateLimitedRequestDoesNotCancelAnothersBackoff() async throws {
		for round in 0 ..< 20 {
			let client = APIClient(baseURL: URL(string: "https://cancel-backoff-\(round).example.com")!)
				.retry()
				.retryCondition(.statusCodes(.tooManyRequests))
				.retryLimit(1)
				.retryInterval(0.05)
				.configs(\.retryJitterConfigs, .off)

			@Sendable func request() async throws {
				let attempts = Attempts()
				try await client.httpTest { _, _ -> (Data, HTTPResponse) in
					let attempt = await attempts.next()
					return (Data(), HTTPResponse(status: attempt == 1 ? .tooManyRequests : .ok))
				}
			}

			let cancelled = Task { try await request() }
			let kept = Task { try await request() }
			try await Task.sleep(nanoseconds: 10_000_000)
			cancelled.cancel()

			do {
				try await kept.value
			} catch {
				XCTFail("Round \(round): \(error)")
			}
			_ = try? await cancelled.value
		}
	}

	func testCustomBackoffPolicy() async throws {
		var attempts = 0
		let customPolicy = RetryBackoffPolicy(
			scopeHash: { request in
				request.urlComponents.path
			},
			isGlobalBackoff: { _, response in
				response.status == .tooManyRequests
			}
		)

		let client = client
			.retry()
			.retryBackoffPolicy(customPolicy)
			.retryCondition(.statusCodes(.tooManyRequests))
			.retryLimit(1)
			.retryInterval(0.05)

		do {
			try await client.path("test").httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				if attempts == 1 {
					return (Data(), HTTPResponse(status: .tooManyRequests))
				}
				return (Data(), HTTPResponse(status: .ok))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 2)
	}

	func testNoBackoffWhenPolicyReturnsNil() async throws {
		var attempts = 0
		let noScopePolicy = RetryBackoffPolicy(
			scopeHash: { _ in nil },
			isGlobalBackoff: { _, _ in true }
		)

		let client = client
			.retry()
			.retryBackoffPolicy(noScopePolicy)
			.retryCondition(.statusCodes(.tooManyRequests))
			.retryLimit(1)
			.retryInterval(0)

		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				if attempts == 1 {
					return (Data(), HTTPResponse(status: .tooManyRequests))
				}
				return (Data(), HTTPResponse(status: .ok))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 2)
	}

	// MARK: - Custom Retry Condition Tests

	func testCustomRetryCondition() async throws {
		var attempts = 0
		let customCondition = RetryRequestCondition { request, response, error, _ in
			// Only retry if path contains "retry"
			guard request.urlComponents.path.contains("retry") else {
				return false
			}
			return error != nil || response?.status.kind.isError == true
		}

		let client = client
			.retry()
			.retryCondition(customCondition)
			.retryLimit(2)
			.retryInterval(0)

		// Path with "retry" - should retry
		do {
			try await client.path("api/retry/endpoint").httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(attempts, 3)
		}

		attempts = 0

		// Path without "retry" - should not retry
		do {
			try await client.path("api/endpoint").httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(attempts, 1)
		}
	}

	// MARK: - Jitter Tests

	// MARK: - Per-Condition Rules Tests

	func testDefaultRetriesRateLimitOnUnsafeMethod() async throws {
		var attempts = 0
		let client = client.retry().retryLimit(2)

		// POST + 429 - default now allows rate-limit retries regardless of method
		do {
			try await client.method(.post).httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)
	}

	func testDefaultRetriesServiceUnavailableOnUnsafeMethod() async throws {
		var attempts = 0
		let client = client.retry().retryLimit(2)

		// POST + 503 - default allows it regardless of method
		do {
			try await client.method(.post).httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .serviceUnavailable))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3)
	}

	func testDefaultDoesNotRetryOtherErrorsOnUnsafeMethod() async throws {
		var attempts = 0
		let client = client.retry().retryLimit(2)

		// POST + 500 - not a rate-limit/unavailable code, unsafe method => no retry
		do {
			try await client.method(.post).httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .internalServerError))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1)
	}

	func testRetryWhenIsSelfSufficient() async throws {
		var attempts = 0
		// No `.retry()` call - `.retry(when:)` installs the middleware on its own.
		let client = client
			.retry(when: .rateLimitExceeded, limit: 3)

		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 4) // 1 initial + 3 retries
	}

	func testMultipleRulesIndependentLimits() async throws {
		var rateLimitAttempts = 0
		var networkAttempts = 0
		let client = client
			.retry(when: .rateLimitExceeded, limit: 5)
			.retry(when: .requestFailed, limit: 2)

		// 429 uses its own rule (limit 5)
		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				rateLimitAttempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}
		XCTAssertEqual(rateLimitAttempts, 6) // 1 + 5

		// network error uses the other rule (limit 2)
		do {
			try await client.httpTest { _, _ -> Void in
				networkAttempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			XCTAssertEqual(networkAttempts, 3) // 1 + 2
		}
	}

	func testLastMatchingRuleWins() async throws {
		var attempts = 0
		// Two overlapping rules for the same condition; the later one must win.
		let client = client
			.retry(when: .rateLimitExceeded, limit: 2)
			.retry(when: .rateLimitExceeded, limit: 5)

		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 6) // last rule (limit 5) wins => 1 + 5
	}

	func testNoRetryClearsInheritedRules() async throws {
		var attempts = 0
		let parent = client.retry(when: .rateLimitExceeded, limit: 5)
		let child = parent.noRetry()

		do {
			try await child.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 1) // no retries after noRetry()
	}

	func testChildOverridesInheritedRuleViaNoRetry() async throws {
		var attempts = 0
		let parent = client.retry(when: .rateLimitExceeded, limit: 10)
		let child = parent.noRetry().retry(when: .rateLimitExceeded, limit: 2)

		do {
			try await child.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		XCTAssertEqual(attempts, 3) // child's limit (2) => 1 + 2
	}

	func testPerRuleInterval() async throws {
		let startTime = Date()
		var attempts = 0
		let client = client
			.retry(when: .rateLimitExceeded, limit: 2, interval: { _, _ in 0.1 })

		do {
			try await client.httpTest { _, _ -> (Data, HTTPResponse) in
				attempts += 1
				return (Data(), HTTPResponse(status: .tooManyRequests))
			}
		} catch {
			XCTFail("Should not throw")
		}

		let elapsed = Date().timeIntervalSince(startTime)
		XCTAssertEqual(attempts, 3)
		XCTAssertGreaterThanOrEqual(elapsed, 0.2) // two retries * 0.1
	}

	func testJitterConfiguration() async throws {
		var attempts = 0
		let jitterConfig = RetryJitterConfigs(
			fraction: 0.0...0.0, // No jitter for predictable testing
			minNs: 0,
			maxNs: 0
		)

		let client = client
			.retry()
			.configs(\.retryJitterConfigs, jitterConfig)
			.retryLimit(1)
			.retryInterval(0.1)

		let startTime = Date()

		do {
			try await client.httpTest { _, _ -> Void in
				attempts += 1
				throw URLError(.networkConnectionLost)
			}
			XCTFail("Expected error")
		} catch {
			let elapsed = Date().timeIntervalSince(startTime)
			XCTAssertEqual(attempts, 2)
			// With no jitter, should be close to exact interval
			XCTAssertGreaterThanOrEqual(elapsed, 0.1)
			XCTAssertLessThan(elapsed, 0.15)
		}
	}
	// MARK: - Logging

	func testGlobalBackoffIsLoggedWithScopeAndDelay() async throws {
		let logs = CapturedLogs()
		let attempts = Attempts()
		let client = APIClient(baseURL: URL(string: "https://backoff-log.example.com")!)
			.logger(Logger(label: "test") { _ in CapturingLogHandler(logs: logs) })
			.retry()
			.retryLimit(1)
			.configs(\.retryJitterConfigs, .off)

		try await client.path("v1", "search").query("q", "secret").httpTest { _, _ -> (Data, HTTPResponse) in
			if await attempts.next() == 1 {
				var response = HTTPResponse(status: .tooManyRequests)
				response.headerFields[.retryAfter] = "0.05"
				return (Data(), response)
			}
			return (Data(), HTTPResponse(status: .ok))
		}

		let backoff = try XCTUnwrap(logs.messages.first { $0.message.hasPrefix("Backing off") })
		XCTAssertEqual(backoff.level, .debug)
		XCTAssertEqual(backoff.metadata["backoff_scope"], "backoff-log.example.com")
		XCTAssertEqual(backoff.metadata["retry_after_seconds"], "0.05")
		XCTAssertEqual(backoff.metadata["retry_attempt"], "1")
		XCTAssertTrue(backoff.message.contains("GET backoff-log.example.com/v1/search"))
		XCTAssertFalse(backoff.message.contains("secret"))
	}

	func testWaitingForAnotherRequestsBackoffIsLogged() async throws {
		let logs = CapturedLogs()
		let attempts = Attempts()
		let client = APIClient(baseURL: URL(string: "https://backoff-wait-log.example.com")!)
			.logger(Logger(label: "test") { _ in CapturingLogHandler(logs: logs) })
			.retry()
			.retryLimit(1)
			.retryInterval(0.3)
			.configs(\.retryJitterConfigs, .off)

		async let rateLimited = client.httpTest { _, _ -> (Data, HTTPResponse) in
			await attempts.next() == 1 ? (Data(), HTTPResponse(status: .tooManyRequests)) : (Data(), HTTPResponse(status: .ok))
		}
		try await Task.sleep(nanoseconds: 50_000_000)
		try await client.path("other").httpTest { _, _ -> (Data, HTTPResponse) in
			(Data(), HTTPResponse(status: .ok))
		}
		_ = try await rateLimited

		let wait = try XCTUnwrap(logs.messages.first { $0.message.hasPrefix("Waited") })
		XCTAssertEqual(wait.level, .debug)
		XCTAssertEqual(wait.metadata["backoff_scope"], "backoff-wait-log.example.com")
		XCTAssertGreaterThan(Double(wait.metadata["waited_seconds"] ?? "") ?? 0, 0.1)
	}

	func testPlainRetryIsLoggedAtDebug() async throws {
		let logs = CapturedLogs()
		let attempts = Attempts()
		let client = APIClient(baseURL: URL(string: "https://retry-log.example.com")!)
			.logger(Logger(label: "test") { _ in CapturingLogHandler(logs: logs) })
			.retry()
			.retryLimit(1)
			.retryInterval(0.01)

		try await client.httpTest { _, _ -> (Data, HTTPResponse) in
			if await attempts.next() == 1 {
				throw URLError(.timedOut)
			}
			return (Data(), HTTPResponse(status: .ok))
		}

		let retry = try XCTUnwrap(logs.messages.first { $0.message.hasPrefix("Retrying") })
		XCTAssertEqual(retry.level, .debug)
		XCTAssertNil(retry.metadata["backoff_scope"])
	}

	func testCancelledWhileWaitingForBackoffDoesNotSendRequest() async throws {
		let attempts = Attempts()
		let sent = Attempts()
		let client = APIClient(baseURL: URL(string: "https://backoff-cancel-wait.example.com")!)
			.retry()
			.retryLimit(1)
			.retryInterval(1)
			.configs(\.retryJitterConfigs, .off)

		async let rateLimited = client.httpTest { _, _ -> (Data, HTTPResponse) in
			await attempts.next() == 1 ? (Data(), HTTPResponse(status: .tooManyRequests)) : (Data(), HTTPResponse(status: .ok))
		}
		try await Task.sleep(nanoseconds: 50_000_000)
		let waiter = Task {
			try await client.path("other").httpTest { _, _ -> (Data, HTTPResponse) in
				_ = await sent.next()
				return (Data(), HTTPResponse(status: .ok))
			}
		}
		try await Task.sleep(nanoseconds: 50_000_000)
		waiter.cancel()
		let result = await waiter.result
		XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
		_ = try await rateLimited
		let sentCount = await sent.next() - 1
		XCTAssertEqual(sentCount, 0)
	}
}

private final class CapturedLogs: @unchecked Sendable {

	struct Message {
		let level: Logger.Level
		let message: String
		let metadata: [String: String]
	}

	private let lock = NSLock()
	private var storage: [Message] = []

	var messages: [Message] {
		lock.lock()
		defer { lock.unlock() }
		return storage
	}

	func append(_ message: Message) {
		lock.lock()
		storage.append(message)
		lock.unlock()
	}
}

private struct CapturingLogHandler: LogHandler {

	let logs: CapturedLogs
	var metadata: Logger.Metadata = [:]
	var logLevel: Logger.Level = .trace

	subscript(metadataKey key: String) -> Logger.Metadata.Value? {
		get { metadata[key] }
		set { metadata[key] = newValue }
	}

	func log(level: Logger.Level, message: Logger.Message, metadata: Logger.Metadata?, source: String, file: String, function: String, line: UInt) {
		let merged = self.metadata.merging(metadata ?? [:]) { _, new in new }
		logs.append(.init(level: level, message: message.description, metadata: merged.mapValues(\.description)))
	}
}

private actor Attempts {

	private var count = 0

	func next() -> Int {
		count += 1
		return count
	}
}
