import NIOConcurrencyHelpers
import Vapor

final class OpenSockets: LifecycleHandler {
    private struct Entry {
        let socket: WebSocket
        let owner: String?
    }

    private struct State {
        var isClosing = false
        var entries: [UUID: Entry] = [:]
    }

    private let state = NIOLockedValueBox(State())

    func add(_ socket: WebSocket, id: UUID, owner: String? = nil) {
        let isAccepted = state.withLockedValue { state in
            guard !state.isClosing else { return false }

            state.entries[id] = Entry(socket: socket, owner: owner)
            return true
        }
        guard isAccepted else { return socket.close(code: .goingAway, promise: nil) }

        socket.pingInterval = .seconds(15)
        socket.onClose.whenComplete { [weak self] _ in self?.remove(id) }
    }

    func close(ownedBy owner: String) {
        let entries = state.withLockedValue { $0.entries.values.filter { $0.owner == owner } }

        for entry in entries {
            entry.socket.close(code: .policyViolation, promise: nil)
        }
    }

    func shutdownAsync(_ application: Application) async {
        let entries = state.withLockedValue { state in
            state.isClosing = true
            return state.entries.values
        }

        for entry in entries {
            entry.socket.close(code: .goingAway, promise: nil)
        }
    }

    private func remove(_ id: UUID) {
        state.withLockedValue { $0.entries[id] = nil }
    }
}
