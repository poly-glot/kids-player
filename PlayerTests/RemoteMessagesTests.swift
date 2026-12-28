import Foundation
import Testing

@testable import Player

struct RemoteMessagesTests {
    private func decode(_ json: String) throws -> RemoteCommand {
        try JSONDecoder().decode(RemoteCommand.self, from: Data(json.utf8))
    }

    private func encode(_ reply: RemoteReply) throws -> NSDictionary {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(reply)) as? NSDictionary)
    }

    @Test func loadUsesDefaultsWhenFieldsAreMissing() throws {
        let command = try decode(#"{"id":1,"type":"load","videoId":"reef"}"#)

        #expect(command == RemoteCommand(id: 1, action: .load(videoID: "reef", position: 0, autoplay: true)))
    }

    @Test func setRepeatReadsMode() throws {
        let command = try decode(#"{"id":2,"type":"setRepeat","mode":"one"}"#)

        #expect(command.action == .setRepeat(mode: .one))
    }

    @Test(arguments: [
        #"{"id":1,"type":"explode"}"#,
        #"{"id":1,"type":"seek"}"#,
        #"{"type":"play"}"#
    ])
    func malformedCommandsThrow(json: String) {
        #expect(throws: (any Error).self) { try decode(json) }
    }

    @Test func stateReplyIsFlat() throws {
        let state = PlayerState(
            profileId: "kids", profiles: [.init(id: "kids", name: "Kids")], repeat: .one, videoId: "reef",
            position: 3, duration: 9, playing: true, downloaded: ["reef"]
        )
        let reply = try encode(.state(id: 7, state))

        #expect(reply["type"] as? String == "state")
        #expect(reply["id"] as? Int == 7)
        #expect(reply["repeat"] as? String == "one")
        #expect(reply["videoId"] as? String == "reef")
    }

    @Test func errorReplyCarriesReason() throws {
        let reply = try encode(.error(id: 4, .notInProfile))

        #expect(reply == ["id": 4, "type": "error", "reason": "not_in_profile"])
    }

    @Test(arguments: [
        (
            #"{"id":1,"type":"load","videoId":"reef","position":4.5,"autoplay":false}"#,
            RemoteCommand.Action.load(videoID: "reef", position: 4.5, autoplay: false)
        ),
        (#"{"id":1,"type":"seek","position":12}"#, .seek(position: 12)),
        (#"{"id":1,"type":"play"}"#, .play),
        (#"{"id":1,"type":"pause"}"#, .pause),
        (#"{"id":1,"type":"next"}"#, .next),
        (#"{"id":1,"type":"previous"}"#, .previous),
        (#"{"id":1,"type":"setProfile","profileId":"me"}"#, .setProfile(profileID: "me")),
        (#"{"id":1,"type":"getState"}"#, .getState),
        (#"{"id":1,"type":"sync"}"#, .sync)
    ])
    func everyCommandDecodes(json: String, action: RemoteCommand.Action) throws {
        #expect(try decode(json) == RemoteCommand(id: 1, action: action))
    }

    @Test func helloCarriesTheDeviceAndItsState() throws {
        let state = PlayerState(
            profileId: "kids", profiles: [], repeat: .next, videoId: nil, position: 0, duration: 0, playing: false, downloaded: []
        )
        let reply = try encode(.hello(device: "Den iPhone", state: state))
        let sent = try #require(reply["state"] as? NSDictionary)

        #expect(reply["type"] as? String == "hello")
        #expect(reply["device"] as? String == "Den iPhone")
        #expect(sent["profileId"] as? String == "kids")
        #expect(sent["videoId"] == nil)
    }

    @Test func progressRepliesCarryOnlyTheirID() throws {
        #expect(try encode(.ok(id: 3)) == ["id": 3, "type": "ok"])
        #expect(try encode(.downloading(id: 3)) == ["id": 3, "type": "downloading"])
    }

    @Test func errorWithoutACommandHasNoID() throws {
        #expect(try encode(.error(id: nil, .badRequest)) == ["type": "error", "reason": "bad_request"])
    }

    @Test(arguments: [
        " ", "192.168.1.2:9330", "http://192.168.1.2", "my server", "192.168.1.2/", "fe80::1%en0", ".local", "nas", "300.1.1.1", "example.com:443",
        "https://example.com", "example.com/", "-a.example.com", "a..com"
    ])
    func addressRefusesAnythingButAHostName(host: String) {
        #expect(ServerAddress(host: host, port: 9330) == nil)
    }

    @Test(arguments: [0, -1, 65_536, 70_000])
    func addressRefusesPortsOutOfRange(port: Int) {
        #expect(ServerAddress(host: "player.example.com", port: port) == nil)
    }

    @Test(arguments: ["192.168.1.2", "fe80::1", "Studio-Mac.local", "::1"])
    func addressRefusesTheLocalNetwork(host: String) {
        #expect(ServerAddress(host: host, port: 9330) == nil)
    }

    @Test func addressBuildsEachServerURL() {
        let address = ServerAddress(host: "127.0.0.1", port: 9330)

        #expect(address?.infoURL?.absoluteString == "http://127.0.0.1:9330/info")
        #expect(address?.videosURL?.absoluteString == "http://127.0.0.1:9330/videos")
        #expect(address?.remoteURL?.absoluteString == "ws://127.0.0.1:9330/remote")
    }

    @Test(arguments: ["127.0.0.1", "localhost"])
    func thisMachineUsesPlainHTTP(host: String) {
        let address = ServerAddress(host: host, port: ServerAddress.defaultPort(for: host))

        #expect(address?.isPublic == false)
        #expect(address?.port == 9330)
        #expect(address?.infoURL?.scheme == "http")
        #expect(address?.remoteURL?.scheme == "ws")
    }

    @Test func publicNamesUseHTTPSAndLeaveOutTheUsualPort() {
        let host = " Player.Example.com "
        let address = ServerAddress(host: host, port: ServerAddress.defaultPort(for: host))

        #expect(address?.isPublic == true)
        #expect(address?.sessionURL?.absoluteString == "https://player.example.com/api/session")
        #expect(address?.videosURL?.absoluteString == "https://player.example.com/videos")
        #expect(address?.remoteURL?.absoluteString == "wss://player.example.com/remote")
        #expect(ServerAddress(host: "nas.lan", port: 8443)?.infoURL?.absoluteString == "https://nas.lan:8443/info")
    }

    @Test func addressSavedByAnOlderVersionStillOpens() throws {
        let saved = Data(#"{"host":"player.example.com","port":443}"#.utf8)

        #expect(try JSONDecoder().decode(ServerAddress.self, from: saved) == ServerAddress(host: "player.example.com", port: 443))
    }

    @Test(
        arguments: [
            ("player-1.a.run.app", "player-1.a.run.app"), ("192.168.1.2", nil), ("studio.local", nil),
            ("localhost", nil), ("evil.example/x", nil), ("a.run.app:8080", nil), (nil, nil)
        ] as [(String?, String?)])
    func directHostMustBeAPublicName(direct: String?, expected: String?) {
        #expect(ServerInfo(app: "player-server", name: "", direct: direct).directAddress?.host == expected)
    }

    @Test(arguments: [
        ("https://a.example:443/x", "https://a.example/videos", true),
        ("https://a.example/x", "https://a.example/videos", true),
        ("https://b.example/x", "https://a.example/videos", false),
        ("https://a.example:8443/x", "https://a.example/videos", false),
        ("http://a.example:443/x", "https://a.example/videos", false),
        ("http://192.168.1.2/x", "http://192.168.1.2:80/videos", true),
        ("http://192.168.1.2/x", "http://192.168.1.2:9330/videos", false)
    ])
    func transfersStayOnTheirServer(url: String, origin: String, isAllowed: Bool) throws {
        #expect(TransferDelegate.isAllowed(try #require(URL(string: url)), origin: try #require(URL(string: origin))) == isAllowed)
    }

    @Test func bucketLinksCarryNoSession() throws {
        let address = try #require(ServerAddress(host: "player-1.a.run.app", port: 443))
        let server = VideoServer(route: ServerRoute(address: address, token: "secret"), session: .shared)
        let video = { Video(id: "a", title: "a", duration: 1, size: 1, url: $0) }

        #expect(try server.request(for: video("/media/a.mp4")).value(forHTTPHeaderField: "Cookie") != nil)
        #expect(try server.request(for: video("https://storage.googleapis.com/b/a.mp4")).value(forHTTPHeaderField: "Cookie") == nil)
        #expect(throws: URLError.self) { try server.request(for: video("http://storage.googleapis.com/b/a.mp4")) }
    }

    @Test func filenameNeverLeavesItsFolder() {
        let video = Video(id: "../../etc/passwd", title: "", duration: 1, size: 1, url: "/x")

        #expect(!video.localFilename.contains("/"))
    }
}
