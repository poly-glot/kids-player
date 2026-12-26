import NIOConcurrencyHelpers
import Vapor

final class PhonePolling: LifecycleHandler {
    private let phones: PhoneRegistry
    private let panels: PanelHub
    private let interval: Duration
    private let polling = NIOLockedValueBox<Task<Void, any Error>?>(nil)

    init(phones: PhoneRegistry, panels: PanelHub, interval: Duration) {
        self.phones = phones
        self.panels = panels
        self.interval = interval
    }

    func didBootAsync(_ application: Application) async throws {
        polling.withLockedValue { task in
            task?.cancel()
            task = Task { [phones, panels, interval] in
                while true {
                    try await Task.sleep(for: interval)

                    if await panels.hasViewers { await phones.requestStates() }
                }
            }
        }
    }

    func shutdownAsync(_ application: Application) async {
        polling.withLockedValue { $0?.cancel() }
    }
}
