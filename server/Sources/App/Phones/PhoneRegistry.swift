import Vapor

actor PhoneRegistry {
    private struct Phone {
        let address: String
        let connectedAt = ContinuousClock.now
        let send: @Sendable (String) -> Void
        var summary: PhoneSummary?
    }

    private static let maximumPhones = 50
    private static let maximumDeviceNameLength = 60

    private struct Waiter {
        let phoneID: UUID
        let continuation: CheckedContinuation<CommandResult, Never>
    }

    private var phones: [UUID: Phone] = [:]
    private var waiters: [Int: Waiter] = [:]
    private var downloads: [Int: UUID] = [:]
    private var lastCommandID = Int.random(in: 1...1_000_000_000)

    private let replyTimeout: Duration
    private let publish: @Sendable (PanelEvent) -> Void

    init(replyTimeout: Duration, publish: @escaping @Sendable (PanelEvent) -> Void) {
        self.replyTimeout = replyTimeout
        self.publish = publish
    }

    var summaries: [PhoneSummary] {
        phones.values
            .sorted { $0.connectedAt < $1.connectedAt }
            .compactMap(\.summary)
    }

    func connect(_ id: UUID, address: String, send: @escaping @Sendable (String) -> Void) -> Bool {
        guard phones.count < Self.maximumPhones else { return false }

        phones[id] = Phone(address: address, send: send)
        return true
    }

    func disconnect(_ id: UUID) {
        guard phones.removeValue(forKey: id) != nil else { return }

        downloads = downloads.filter { $0.value != id }

        for commandID in waiters.filter({ $0.value.phoneID == id }).keys {
            finish(commandID, with: .disconnected)
        }

        publishPhones()
    }

    func receive(_ text: String, from phoneID: UUID) {
        guard let message = try? JSONDecoder().decode(PhoneMessage.self, from: Data(text.utf8)) else { return }

        if let state = message.state {
            update(phoneID, device: message.device, state: state)
        }

        guard let commandID = message.id, isAwaiting(commandID, from: phoneID) else { return }

        switch message.kind {
        case .downloading:
            downloads[commandID] = phoneID
            finish(commandID, with: CommandResult(status: .downloading))
        case .ok, .state:
            complete(commandID, with: CommandResult(status: .ok), from: phoneID)
        case .error:
            complete(commandID, with: CommandResult(status: .error, reason: message.reason), from: phoneID)
        case .hello:
            break
        }
    }

    func run(_ command: PhoneCommand, on phoneID: UUID) async throws -> CommandResult {
        guard let phone = phones[phoneID] else {
            throw Abort(.notFound, reason: "That phone is no longer connected.")
        }

        let numbered = number(command)
        let text = try encode(numbered.command)

        return await withCheckedContinuation { continuation in
            waiters[numbered.id] = Waiter(phoneID: phoneID, continuation: continuation)
            phone.send(text)

            Task {
                try? await Task.sleep(for: replyTimeout)
                finish(numbered.id, with: .timedOut)
            }
        }
    }

    func requestStates() {
        for phone in phones.values {
            guard let text = try? encode(number(PhoneCommand(type: .getState)).command) else { continue }

            phone.send(text)
        }
    }

    private func number(_ command: PhoneCommand) -> (id: Int, command: PhoneCommand) {
        lastCommandID += 1
        var numbered = command
        numbered.id = lastCommandID

        return (lastCommandID, numbered)
    }

    private func encode(_ command: PhoneCommand) throws -> String {
        String(decoding: try JSONEncoder().encode(command), as: UTF8.self)
    }

    private func update(_ phoneID: UUID, device: String?, state: PlayerState) {
        guard let phone = phones[phoneID] else { return }

        let summary = PhoneSummary(
            id: phoneID,
            device: device.map { String($0.prefix(Self.maximumDeviceNameLength)) } ?? phone.summary?.device ?? "Phone",
            address: phone.address,
            state: state
        )
        guard summary != phone.summary else { return }

        phones[phoneID]?.summary = summary
        publishPhones()
    }

    private func complete(_ commandID: Int, with result: CommandResult, from phoneID: UUID) {
        guard downloads[commandID] == phoneID else { return finish(commandID, with: result) }

        downloads[commandID] = nil
        publish(.downloadFinished(phoneID: phoneID, result: result))
    }

    private func isAwaiting(_ commandID: Int, from phoneID: UUID) -> Bool {
        waiters[commandID]?.phoneID == phoneID || downloads[commandID] == phoneID
    }

    private func finish(_ commandID: Int, with result: CommandResult) {
        waiters.removeValue(forKey: commandID)?.continuation.resume(returning: result)
    }

    private func publishPhones() {
        publish(.phones(summaries))
    }
}
