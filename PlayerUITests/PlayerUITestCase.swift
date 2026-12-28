import XCTest

@MainActor
class PlayerUITestCase: XCTestCase {
    static let dunes = "Sample Dunes"
    static let summit = "Sample Summit"

    static let screenTimeout: TimeInterval = 10
    static let networkTimeout: TimeInterval = 90

    let app = XCUIApplication()

    func launch() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait

        app.launchArguments = ["-uitesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        app.launch()
    }

    func ownerPassword() throws -> String {
        let password = ProcessInfo.processInfo.environment["PLAYER_PASSWORD"] ?? ""
        try XCTSkipIf(password.isEmpty, "PLAYER_PASSWORD is not set")

        return password
    }

    func ownerServer() throws -> String {
        let server = ProcessInfo.processInfo.environment["PLAYER_SERVER"] ?? ""
        try XCTSkipIf(server.isEmpty, "PLAYER_SERVER is not set")

        return server
    }

    func text(containing fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    func expect(_ element: XCUIElement, timeout: TimeInterval = screenTimeout, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Missing \(element)", file: file, line: line)
    }

    func expectGone(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: Self.screenTimeout), "Still showing \(element)", file: file, line: line)
    }

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        expect(element, file: file, line: line)
        element.tap()
    }

    func doubleTap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        expect(element, file: file, line: line)
        element.doubleTap()
    }

    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        var swipes = 0

        while !(element.waitForExistence(timeout: 1) && element.isHittable), swipes < 6 {
            app.swipeUp()
            swipes += 1
        }

        XCTAssertTrue(element.isHittable, "Cannot reach \(element)", file: file, line: line)
    }

    func focus(_ field: XCUIElement) {
        expect(field)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.7)).tap()
    }

    func replaceText(of field: XCUIElement, with text: String) {
        focus(field)

        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + text)
    }

    func signIn(password: String) throws {
        doubleTap(app.buttons["Server, Offline"])
        replaceText(of: app.textFields["Address"], with: try ownerServer())

        focus(app.secureTextFields["Password"])
        app.secureTextFields["Password"].typeText(password)

        tap(app.buttons["Connect"])
    }

    func connect() throws {
        try signIn(password: try ownerPassword())
        tap(app.buttons["Done"])

        expect(app.buttons["Server, Connected"], timeout: Self.networkTimeout)
    }

    func syncSampleClips() throws {
        try connect()
        doubleTap(app.buttons["Server, Connected"])

        let sync = app.buttons["Sync video list"]
        reveal(sync)
        sync.tap()

        let finished = text(containing: "on this iPhone. New videos")
        expect(finished, timeout: Self.networkTimeout)

        tap(app.buttons["Done"])
    }

    func addToPlaylist(_ titles: [String]) {
        doubleTap(app.buttons["Profile, Kids"])

        for title in titles {
            let add = app.buttons["Add \(title)"]
            reveal(add)
            add.tap()

            expectGone(add)
        }
    }
}
