import XCTest

final class FirstLaunchTests: PlayerUITestCase {
    func testFirstLaunchShowsEmptyLibraryAndOfflineStatus() {
        launch()

        expect(app.staticTexts["No videos yet"])
        expect(app.buttons["Open server"])
        expect(app.buttons["Server, Offline"])
        expect(app.buttons["Profile, Kids"])
    }

    func testHeaderChipsOpenOnlyOnDoubleTap() {
        launch()

        expectOpensOnDoubleTap(app.buttons["Profile, Kids"], revealing: app.buttons["Add profile"])
        expectOpensOnDoubleTap(app.buttons["Server, Offline"], revealing: app.textFields["Address"])
    }

    private func expectOpensOnDoubleTap(
        _ chip: XCUIElement,
        revealing content: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        tap(chip, file: file, line: line)
        XCTAssertFalse(content.waitForExistence(timeout: 2), "One tap opened \(chip)", file: file, line: line)

        doubleTap(chip, file: file, line: line)
        expect(content, file: file, line: line)

        tap(app.buttons["Done"], file: file, line: line)
        expectGone(content, file: file, line: line)
    }
}
