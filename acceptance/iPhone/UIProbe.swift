import XCTest

@MainActor final class UIProbe: XCTestCase {
    let app = XCUIApplication()
    let studio = "Studio review on Thursday"
    let coast = "A weekend by the coast"
    let draft = "Feedback on your draft"
    let receipt = "Your ticket receipt"
    let edit = "The weekly edit"

    func save(_ label: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = label
        shot.lifetime = .keepAlways
        add(shot)
    }

    func button(_ label: String) -> XCUIElement {
        app.buttons[label].firstMatch
    }

    func press(_ label: String) {
        let direct = button(label)
        if direct.exists && direct.isHittable {
            direct.tap()
            return
        }
        let any = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
        guard (any.exists || any.waitForExistence(timeout: 3)) && any.isHittable else {
            save("Missing control")
            print("PROBE UI", app.debugDescription)
            XCTFail("Cannot tap \(label)")
            return
        }
        any.tap()
    }

    func row(_ subject: String) -> XCUIElement {
        let startsWith = NSPredicate(format: "label CONTAINS %@ AND identifier != %@", subject, "archiveUndo")
        return app.buttons.matching(startsWith).firstMatch
    }

    func start() {
        continueAfterFailure = false
        app.launch()
        guard button("Explore with sample mail").waitForExistence(timeout: 12) else {
            save("Sample onboarding missing")
            print("PROBE UI", app.debugDescription)
            XCTFail("Sample mail onboarding did not appear")
            return
        }
        let keychainNotice = app.alerts["Buddha Mail"]
        if keychainNotice.exists {
            XCTAssertTrue(keychainNotice.staticTexts["Unlock your iPhone to use Keychain."].exists)
            keychainNotice.buttons["OK"].tap()
        }
        press("Explore with sample mail")
        XCTAssertTrue(row(studio).waitForExistence(timeout: 12), app.debugDescription)
        press("All mail")
    }

    func swipeRight(_ subject: String) {
        let message = row(subject)
        guard message.exists && message.isHittable else {
            save("Swipe row missing")
            print("PROBE UI", app.debugDescription)
            XCTFail("Missing Inbox row \(subject)")
            return
        }
        let start = message.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
        let end = message.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        if message.exists {
            save("Row after right swipe")
            print("PROBE SWIPE", app.buttons.allElementsBoundByIndex.map { $0.label })
        }
    }

    func chooseFolder(_ folder: String) {
        let picker = app.buttons["mailboxPicker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), app.debugDescription)
        picker.tap()
        press(folder)
        let showsFolder = NSPredicate(format: "value == %@", folder)
        expectation(for: showsFolder, evaluatedWith: picker)
        waitForExpectations(timeout: 4)
    }

    func undoButtons() -> XCUIElementQuery {
        app.buttons.matching(identifier: "archiveUndo")
    }

    func testArchiveSearch() {
        start()
        let field = app.searchFields.firstMatch
        if !field.isHittable && button("Search").isHittable { button("Search").tap() }
        if !field.isHittable { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 6), app.debugDescription)
        field.tap()
        field.typeText("studio")
        XCTAssertTrue(row(studio).waitForExistence(timeout: 4))
        XCTAssertTrue(button("Search iCloud Archive").waitForExistence(timeout: 4), app.debugDescription)
        field.buttons.firstMatch.tap()
        field.typeText("orchard")
        let older = row("Remote reservation")
        XCTAssertTrue(older.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(button("Search all iCloud folders").exists)
        save("Automatic iCloud Archive result")
        older.tap()
        let body = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "orchard on Friday")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 5), app.debugDescription)
    }

    func testCustomFolderRoundTripFromMailboxHeading() {
        start()
        let folder = "Studio Projects"
        let inboxRow = row(studio)
        XCTAssertTrue(inboxRow.isHittable, app.debugDescription)
        XCTAssertTrue(app.buttons["mailboxPicker"].firstMatch.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "mailboxPicker").count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Compose message")).count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Turn on Zen Mode")).count, 1)

        inboxRow.tap()
        press("More")
        press("Move to Folder")
        press(folder)
        chooseFolder(folder)
        let moved = row(studio)
        XCTAssertTrue(moved.waitForExistence(timeout: 8), "The moved message should open from the custom folder")
        save("Custom mailbox selected")

        moved.tap()
        press("Return to inbox")
        chooseFolder("Inbox")
        XCTAssertTrue(row(studio).waitForExistence(timeout: 8), "The returned message should be back in Inbox")
        chooseFolder(folder)
        XCTAssertFalse(row(studio).exists, "The custom folder should no longer contain the returned message")
    }

    func testConsecutiveArchiveAndUndo() {
        start()
        swipeRight(studio)
        XCTAssertFalse(row(studio).exists, "First full right swipe should remove the first row immediately")
        swipeRight(coast)
        XCTAssertFalse(row(coast).exists, "Second full right swipe should remove another row immediately")
        let undos = undoButtons()
        let labels = undos.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels.count, 2, "Each action needs its own Undo")
        XCTAssertTrue(labels.contains { $0.contains(studio) })
        XCTAssertTrue(labels.contains { $0.contains(coast) })
        save("Two archive actions")
        undos.firstMatch.tap()
        XCTAssertTrue(row(coast).exists, "Undo restores the most recent message")
        XCTAssertFalse(row(studio).exists, "Undo must restore only the selected message")
        save("Independent archive Undo")
        XCTAssertTrue(undos.firstMatch.waitForNonExistence(timeout: 5))
        chooseFolder("Archive")
        XCTAssertTrue(row(studio).exists, "The older archive should commit on its own deadline")
        XCTAssertFalse(row(coast).exists, "The undone message must stay out of Archive")

    }

    func testArchiveExpiryAndInboxZero() {
        start()
        swipeRight(studio)
        let start = Date()
        XCTAssertFalse(row(studio).exists)
        XCTAssertTrue(undoButtons().firstMatch.exists)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(undoButtons().firstMatch.exists, "Undo disappeared near one second")
        XCTAssertTrue(undoButtons().firstMatch.waitForNonExistence(timeout: 5), "Undo did not expire")
        let elapsed = Date().timeIntervalSince(start)
        print("PROBE Undo expiry observed at \(elapsed) sec after the swipe returned")
        XCTAssertGreaterThan(elapsed, 2.5)
        XCTAssertLessThan(elapsed, 6)
        chooseFolder("Archive")
        XCTAssertTrue(row(studio).waitForExistence(timeout: 4), "The expired item should be in Archive")
        chooseFolder("Inbox")
        XCTAssertFalse(row(studio).exists, "The settled archive should not return to Inbox")
        press("All mail")
        for subject in [coast, draft, receipt, edit] {
            swipeRight(subject)
            XCTAssertFalse(row(subject).exists, "\(subject) should leave Inbox")
        }
        XCTAssertTrue(button("See the tea break").waitForExistence(timeout: 6), "Inbox Zero should follow the final archive")
        Thread.sleep(forTimeInterval: 4.2)
        save("Inbox Zero after archiving")
        chooseFolder("Archive")
        XCTAssertTrue(row(edit).exists, "The last archived item should be in Archive")
        save("Archive after Inbox Zero")
    }

    func testSenderReviewAtInboxZeroAndUnreadFilter() {
        start()
        row(studio).tap()
        press("example.com")
        press("Review again")
        press("Inbox")
        XCTAssertTrue(row("5 messages waiting").waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(button("See the tea break").exists, "Pending reviews should remain accessible at Inbox Zero")
        save("Five pending reviews at Inbox Zero")
        row("5 messages waiting").tap()
        XCTAssertTrue(row(studio).waitForExistence(timeout: 3))
        row(studio).tap()
        XCTAssertTrue(button("Allow domain…").exists && button("Decline").exists,
                      "Open held messages must provide both domain actions")
        press("Decline")
        XCTAssertTrue(row("example.com").label.contains("Declined"))
        press("example.com")
        press("Allow domain…")
        XCTAssertTrue(app.alerts["Allow mail from example.com?"].waitForExistence(timeout: 4))
        press("Allow domain")
        XCTAssertTrue(row("example.com").label.contains("Allowed"))
        press("Sender Review")
        press("Done")
        XCTAssertTrue(row(coast).waitForExistence(timeout: 4), "Allow should restore previously read mail in the normal Inbox")
        XCTAssertFalse(row("5 messages waiting").exists)
        press("Filter and select")
        press("Unread only")
        XCTAssertFalse(row(coast).exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Unread only hides")).firstMatch.exists)
        save("Unread only retains the filter")
        press("Show all")
        XCTAssertTrue(row(coast).exists, "Show all should reveal previously read sample mail")
    }

    func testZenArchiveAndUndo() {
        start()
        press("Turn on Zen Mode")
        XCTAssertTrue(button("Switch to Classic").exists, "Zen should be active")
        XCTAssertTrue(row(studio).exists, "Turning on Zen should keep the inbox available")
        press("My day")
        XCTAssertTrue(app.navigationBars["My day"].waitForExistence(timeout: 4))
        press("Close")
        XCTAssertTrue(row(studio).exists, app.debugDescription)
        swipeRight(studio)
        XCTAssertFalse(row(studio).exists, "Zen full right swipe should remove the message immediately")
        XCTAssertTrue(undoButtons().firstMatch.exists, "Zen archive should be reversible")
        save("Zen archive Undo")
        undoButtons().firstMatch.tap()
        XCTAssertTrue(row(studio).exists, "Undo should return the message in Zen")
    }
}
