import Testing

@testable import Player

struct LaunchStorageTests {
    @Test func aUITestLaunchKeepsItsDownloadsApart() {
        #expect(LaunchStorage.launched(with: []).downloadSessionID == "guru.junaid.player.downloads")
        #expect(LaunchStorage.launched(with: ["-uitesting"]).downloadSessionID == "guru.junaid.player.uitesting.downloads")
    }
}
