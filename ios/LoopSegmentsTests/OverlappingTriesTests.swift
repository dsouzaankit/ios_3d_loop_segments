import XCTest
@testable import LoopSegments

final class OverlappingTriesTests: XCTestCase {
    private actor Starts {
        private(set) var attempts: [Int] = []
        func add(_ attempt: Int) { attempts.append(attempt) }
    }

    private func sleep(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testFastAnswerStartsNoSecondTry() async throws {
        let starts = Starts()
        let winner = try await WebDAVMediaSession.overlappingTries(maxAttempts: 3, stagger: 5) { attempt in
            await starts.add(attempt)
            return attempt
        }
        XCTAssertEqual(winner, 1)
        let attempts = await starts.attempts
        XCTAssertEqual(attempts, [1])
    }

    /// The bug: a slow first answer was thrown away when the next try started.
    func testSlowFirstTryStaysOpenAndWins() async throws {
        let starts = Starts()
        let winner = try await WebDAVMediaSession.overlappingTries(maxAttempts: 3, stagger: 0.2) { attempt in
            await starts.add(attempt)
            try await self.sleep(attempt == 1 ? 1.5 : 30)
            return attempt
        }
        XCTAssertEqual(winner, 1)
        let attempts = await starts.attempts
        XCTAssertEqual(attempts, [1, 2, 3])
    }

    func testLaterTryWinsWhenFirstIsStuck() async throws {
        let winner = try await WebDAVMediaSession.overlappingTries(maxAttempts: 3, stagger: 0.2) { attempt in
            if attempt == 1 { try await self.sleep(30) }
            return attempt
        }
        XCTAssertEqual(winner, 2)
    }

    func testDroppedTriesRetryWithoutWaitingForTheStagger() async {
        let starts = Starts()
        let began = Date()
        do {
            _ = try await WebDAVMediaSession.overlappingTries(
                maxAttempts: 3, stagger: 30, retryPause: 0.05
            ) { attempt -> Int in
                await starts.add(attempt)
                throw URLError(.networkConnectionLost)
            }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost)
        }
        let attempts = await starts.attempts
        XCTAssertEqual(attempts, [1, 2, 3])
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
    }

    func testNonRetriableErrorEndsAtOnce() async {
        let starts = Starts()
        do {
            _ = try await WebDAVMediaSession.overlappingTries(
                maxAttempts: 3, stagger: 30, retryPause: 0.05
            ) { attempt -> Int in
                await starts.add(attempt)
                throw URLError(.badURL)
            }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .badURL)
        }
        let attempts = await starts.attempts
        XCTAssertEqual(attempts, [1])
    }
}
