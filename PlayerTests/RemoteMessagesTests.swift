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

    @Test func addressRejectsBadInput() {
        #expect(ServerAddress(host: " ", port: 9330) == nil)
        #expect(ServerAddress(host: "192.168.1.2", port: 70_000) == nil)
        #expect(ServerAddress(host: "192.168.1.2:9330", port: 9330) == nil)
        #expect(ServerAddress(host: "http://192.168.1.2", port: 9330) == nil)
        #expect(ServerAddress(host: "my server", port: 9330) == nil)
        #expect(ServerAddress(host: "192.168.1.2/", port: 9330) == nil)
        #expect(ServerAddress(host: "fe80::1%en0", port: 9330) == nil)
        #expect(ServerAddress(host: "nas.lan", port: 9330) == nil)
        #expect(ServerAddress(host: "Studio-Mac.local", port: 9330) != nil)
        #expect(ServerAddress(host: "fe80::1", port: 9330)?.infoURL?.absoluteString == "http://[fe80::1]:9330/info")
        #expect(ServerAddress(host: "192.168.1.2", port: 9330)?.remoteURL?.absoluteString == "ws://192.168.1.2:9330/remote")
    }

    @Test func filenameNeverLeavesItsFolder() {
        let video = Video(id: "../../etc/passwd", title: "", duration: 1, size: 1, url: "/x")

        #expect(!video.localFilename.contains("/"))
    }
}
