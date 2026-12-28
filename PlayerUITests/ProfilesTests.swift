import XCTest

final class ProfilesTests: PlayerUITestCase {
    func testProfileCanBeAddedRenamedSwitchedAndDeleted() {
        launch()
        doubleTap(app.buttons["Profile, Kids"])

        tap(app.buttons["Add profile"])
        save(name: "Guests")
        expectActive("Guests")

        tap(app.buttons["Rename Guests"])
        save(name: "Visitors")
        expectActive("Visitors")
        expectGone(app.buttons["Guests"])

        tap(app.buttons["Kids"])
        expectActive("Kids")

        tap(app.buttons["Visitors"])
        expectActive("Visitors")

        tap(app.buttons["Delete Visitors"])
        tap(app.buttons["Delete profile"])

        expectGone(app.buttons["Visitors"])
        expectActive("Kids")
    }

    private func save(name: String) {
        replaceText(of: app.alerts.textFields.firstMatch, with: name)
        tap(app.alerts.buttons["Save"])
    }

    private func expectActive(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let active = app.buttons.matching(NSPredicate(format: "label == %@ AND isSelected == true", name)).firstMatch

        expect(active, file: file, line: line)
    }
}
