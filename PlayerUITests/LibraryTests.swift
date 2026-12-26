import XCTest

final class LibraryTests: PlayerUITestCase {
    func testSyncedClipsAppearInShelfAndPlay() throws {
        _ = try ownerPassword()
        launch()

        try syncSampleClips()
        addToPlaylist([Self.summit, Self.dunes])
        tap(app.buttons["Done"])
        tap(app.buttons["More videos"])

        let summit = card(Self.summit)
        let dunes = card(Self.dunes)
        expect(summit)
        expect(dunes)
        XCTAssertEqual(summit.value as? String, "Playing now")
        XCTAssertTrue((dunes.value as? String ?? "").hasPrefix("Saved"), "Dunes is not downloaded")

        dunes.tap()

        expect(app.buttons["Pause"])
        expect(app.staticTexts[Self.dunes])

        let advanced = NSPredicate(format: "value MATCHES %@", "([3-9]|1[01]) seconds of 12 seconds")
        let position = expectation(for: advanced, evaluatedWith: app.otherElements["Position"])
        wait(for: [position], timeout: Self.screenTimeout)
    }

    func testPlaylistVideoCanBeRemovedAndAddedBack() throws {
        _ = try ownerPassword()
        launch()

        try syncSampleClips()
        addToPlaylist([Self.summit, Self.dunes])

        let row = app.otherElements[Self.dunes]
        let add = app.buttons["Add \(Self.dunes)"]
        reveal(row)
        row.swipeLeft()
        tap(app.buttons["Delete"])

        expect(add)
        expectGone(row)

        reveal(add)
        add.tap()

        expect(row)
        expectGone(add)
    }

    private func card(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title),")).firstMatch
    }
}
