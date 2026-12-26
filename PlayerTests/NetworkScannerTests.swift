import Foundation
import Network
import Testing

@testable import Player

struct NetworkScannerTests {
    @Test func sweepsTheWholeNetworkExceptItself() {
        let hosts = LocalNetwork.hosts(around: "192.168.1.42", includingSelf: false)

        #expect(hosts.count == 253)
        #expect(hosts.first == "192.168.1.1")
        #expect(hosts.last == "192.168.1.254")
        #expect(!hosts.contains("192.168.1.42"))
    }

    @Test func canIncludeItself() {
        #expect(LocalNetwork.hosts(around: "10.0.0.7", includingSelf: true).count == 254)
    }

    @Test(arguments: ["", "not-an-address", "300.1.1.1", "fe80::1"])
    func rejectsAddressesThatAreNotIPv4(address: String) {
        #expect(LocalNetwork.hosts(around: address, includingSelf: true).isEmpty)
    }

    @Test func findsOnlyPlayerServers() async throws {
        let server = try await InfoServer.start(body: #"{"app":"player-server","name":"  Living\nroom  "}"#)
        defer { server.stop() }
        let scanner = NetworkScanner { ["127.0.0.2", "127.0.0.1", "127.0.0.1"] }

        await scanner.scan(port: server.port)

        #expect(scanner.found.map(\.name) == ["Living room"])
        #expect(scanner.found.map(\.address.host) == ["127.0.0.1"])
        #expect(!scanner.foundNothing)
        #expect(scanner.progress == 1)
        #expect(!scanner.isScanning)
        #expect(scanner.failure == nil)
    }

    @Test(arguments: [
        #"{"app":"something-else","name":"Printer"}"#,
        "not json"
    ])
    func ignoresOtherServers(body: String) async throws {
        let server = try await InfoServer.start(body: body)
        defer { server.stop() }
        let scanner = NetworkScanner { ["127.0.0.1"] }

        await scanner.scan(port: server.port)

        #expect(scanner.foundNothing)
        #expect(scanner.progress == 1)
    }

    @Test(arguments: [
        (#"{"app":"player-server","name":" "}"#, "127.0.0.1"),
        (#"{"app":"player-server","name":"\#(String(repeating: "a", count: 200))"}"#, String(repeating: "a", count: 60))
    ])
    func tidiesNames(body: String, expected: String) async throws {
        let server = try await InfoServer.start(body: body)
        defer { server.stop() }
        let scanner = NetworkScanner { ["127.0.0.1"] }

        await scanner.scan(port: server.port)

        #expect(scanner.found.map(\.name) == [expected])
    }

    @Test func reportsMissingWiFiAndClearsItOnTheNextScan() async {
        var hosts: [String]?
        let scanner = NetworkScanner { hosts }

        await scanner.scan(port: 9)
        #expect(scanner.failure == .notOnWiFi)
        #expect(!scanner.isScanning)
        #expect(!scanner.foundNothing)

        hosts = []
        await scanner.scan(port: 9)
        #expect(scanner.failure == nil)
    }

    @Test(.timeLimit(.minutes(1))) func cancelStopsTheSweepBeforeItFinishes() async throws {
        let scanner = NetworkScanner { (1...254).map { "192.0.2.\($0)" } }
        let scan = Task { await scanner.scan(port: 9) }
        try await eventually { scanner.isScanning }

        scanner.cancel()
        await scan.value

        #expect(!scanner.isScanning)
        #expect(!scanner.foundNothing)
        #expect(scanner.progress < 1)
    }

    @Test func newScanReplacesTheOldOne() async throws {
        let server = try await InfoServer.start(body: #"{"app":"player-server","name":"Den"}"#)
        defer { server.stop() }
        var hosts = (1...254).map { "192.0.2.\($0)" }
        let scanner = NetworkScanner { hosts }
        let old = Task { await scanner.scan(port: 9) }
        try await eventually { scanner.isScanning }

        hosts = ["127.0.0.1"]
        await scanner.scan(port: server.port)
        await old.value

        #expect(scanner.found.map(\.name) == ["Den"])
        #expect(scanner.progress == 1)
        #expect(!scanner.isScanning)
    }
}

private final class InfoServer {
    private let listener: NWListener

    var port: Int { Int(listener.port?.rawValue ?? 0) }

    static func start(body: String) async throws -> InfoServer {
        let server = try InfoServer(body: body)
        try await eventually { server.listener.state == .ready }
        return server
    }

    private init(body: String) throws {
        let response = "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { client in
            client.start(queue: .main)
            client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                guard data != nil else {
                    client.cancel()
                    return
                }

                client.send(content: Data(response.utf8), completion: .contentProcessed { _ in client.cancel() })
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        listener.cancel()
    }
}
