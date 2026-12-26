import XCTest

final class FirstLaunchTests: PlayerUITestCase {
    func testFirstLaunchShowsEmptyLibraryAndOfflineStatus() {
        launch()

        expect(app.staticTexts["No videos yet"])
        expect(app.buttons["Open server"])
        expect(app.buttons["Server, Offline"])
        expect(app.buttons["Profile, Kids"])
    }
}
