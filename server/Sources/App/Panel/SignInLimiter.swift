import Crypto
import Vapor

actor SignInLimiter {
    private struct Failures {
        var count: Int
        var lastAt: ContinuousClock.Instant
    }

    private static let allowedFailures = 5
    private static let pause = Duration.seconds(60)
    private static let maximumTrackedAddresses = 10_000

    private var failures: [String: Failures] = [:]

    func check(_ attempt: String, against password: String, from address: String) throws {
        forgetOldFailures()

        guard failures[address, default: Failures(count: 0, lastAt: .now)].count < Self.allowedFailures else {
            throw Abort(.tooManyRequests, reason: "Too many wrong passwords. Wait a minute, then try again.")
        }
        guard SHA256.hash(data: Data(attempt.utf8)) == SHA256.hash(data: Data(password.utf8)) else {
            recordFailure(from: address)
            throw Abort(.unauthorized, reason: "That password is not right.")
        }

        failures[address] = nil
    }

    private func recordFailure(from address: String) {
        guard failures.count < Self.maximumTrackedAddresses || failures[address] != nil else { return }

        failures[address] = Failures(count: (failures[address]?.count ?? 0) + 1, lastAt: .now)
    }

    private func forgetOldFailures() {
        failures = failures.filter { $0.value.lastAt.duration(to: .now) < Self.pause }
    }
}
