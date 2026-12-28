import XCTest

final class ConnectionTests: PlayerUITestCase {
    func testWrongPasswordShowsSignInFailure() throws {
        launch()
        try signIn(password: "definitely-not-the-password")

        expect(app.staticTexts["The password is wrong. Type it again and connect."], timeout: Self.networkTimeout)

        tap(app.buttons["Done"])
        expect(app.buttons["Server, Offline"])
    }

    func testRightPasswordConnects() throws {
        _ = try ownerPassword()
        launch()

        try connect()
    }
}
