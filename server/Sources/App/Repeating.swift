import NIOConcurrencyHelpers
import Vapor

final class Repeating: LifecycleHandler {
    private let interval: Duration
    private let work: @Sendable () async -> Void
    private let running = NIOLockedValueBox<Task<Void, any Error>?>(nil)

    init(every interval: Duration, _ work: @escaping @Sendable () async -> Void) {
        self.interval = interval
        self.work = work
    }

    func didBootAsync(_ application: Application) async throws {
        running.withLockedValue { task in
            task = Task { [interval, work] in
                while true {
                    try await Task.sleep(for: interval)

                    await work()
                }
            }
        }
    }

    func shutdownAsync(_ application: Application) async {
        running.withLockedValue { $0?.cancel() }
    }
}
