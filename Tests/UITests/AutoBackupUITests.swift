import XCTest

/// Sends videos to the real PhotoWise Backup program, which the workflow starts first. PAIR_LINK is what its QR code holds.
final class AutoBackupUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES"]
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func wait(_ seconds: TimeInterval, _ what: String, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { usleep(300_000) }
        if !done() { shot("failed-\(what)"); XCTFail(what) }
    }

    private var state: String { app.staticTexts["autoBackupState"].exists ? app.staticTexts["autoBackupState"].label : "" }

    func test1PairAndSend() throws {
        let link = try XCTUnwrap(ProcessInfo.processInfo.environment["PAIR_LINK"].flatMap(URL.init(string:)), "PAIR_LINK is missing")
        app.launch()
        sleep(3)
        app.open(link)
        XCTAssertTrue(app.alerts.buttons["Connect"].waitForExistence(timeout: 20), "nothing asked before connecting")
        shot("50-pair")
        app.alerts.buttons["Connect"].tap()
        sleep(3)
        let ask = app.buttons["Choose photo access"]
        if ask.exists {
            // Where the workflow's own grant didn't take.
            ask.firstMatch.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = springboard.buttons["Allow Full Access"]
            if allow.waitForExistence(timeout: 15) { allow.tap(); sleep(3) }
        }
        wait(90, "connected") { self.state.contains("still to send") || self.state.contains("All large") }
        shot("51-connected")
        app.buttons["backUpNow"].tap()
        wait(10, "sending") { self.app.buttons["Stop"].exists || self.state.contains("All large") }
        shot("52-sending")
        wait(180, "all sent") { self.state.contains("All large videos are on the computer") }
        shot("53-sent")
        app.swipeUp()
        shot("54-shortcut-steps")
        // Restarted, it still knows the computer: the key is in the keychain.
        app.terminate()
        app.launch()
        sleep(4)
        app.tabBars.buttons["Storage"].tap()
        let entry = app.buttons["backupLink"]
        for _ in 0..<5 where !(entry.exists && entry.isHittable) { app.swipeUp(); usleep(500_000) }
        entry.tap()
        XCTAssertTrue(app.buttons["autoBackupLink"].waitForExistence(timeout: 5))
        shot("55-copy-screen")
        app.buttons["autoBackupLink"].tap()
        wait(30, "knows the computer again") { self.state.contains("All large videos are on the computer") }
    }

    /// Shortcuts runs the action while PhotoWise isn't open, which is what the Wi-Fi automation does.
    func test2FromShortcuts() throws {
        app.launch(); sleep(2); app.terminate()
        if #available(iOS 27.0, *), runFromSpotlight() { return }
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        shortcuts.launch()
        sleep(6)
        for b in ["Continue", "Not Now", "Get Started"] where shortcuts.buttons[b].exists { shortcuts.buttons[b].firstMatch.tap(); sleep(2) }
        shot("60-shortcuts")
        func named(_ text: String) -> XCUIElement { shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch }
        let tile = named("Back up large videos")
        if !tile.exists {
            // iOS 27 doesn't list actions of apps among the shortcuts, so one is made, as in the automation.
            let add = shortcuts.buttons["main.button.newshortcut"].exists ? shortcuts.buttons["main.button.newshortcut"] : shortcuts.buttons["New Shortcut"]
            add.tap(); sleep(4)
            shot("61a-new")
            for b in ["Continue", "Not Now", "Skip", "Create Manually", "Edit", "Add Action", "Add Actions"] where shortcuts.buttons[b].exists && shortcuts.buttons[b].isHittable { shortcuts.buttons[b].firstMatch.tap(); sleep(2) }
            let field = shortcuts.searchFields.firstMatch.exists ? shortcuts.searchFields.firstMatch : shortcuts.textFields.firstMatch
            // The sheet with the actions slides in from below.
            for _ in 0..<20 where !field.isHittable || field.frame.minY > shortcuts.frame.height - 60 { sleep(1) }
            shot("61b-sheet")
            // The first tap may only pull the sheet up, and a tip covers the first keyboard.
            func focus() {
                for _ in 0..<5 where (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap(); sleep(3) }
            }
            focus()
            for b in ["Continue"] where shortcuts.buttons[b].exists { shortcuts.buttons[b].firstMatch.tap(); sleep(1) }
            // A new simulator fills its list of actions slowly.
            for word in ["PhotoWise", "Text", "Back up", "PhotoWise", "PhotoWise"] where !tile.exists {
                if shortcuts.buttons["Clear text"].exists { shortcuts.buttons["Clear text"].tap(); sleep(1) }
                focus()
                field.typeText(word); sleep(8)
                shot("61b-search-\(word)")
                print("SHORTCUTS FOUND for", word, shortcuts.cells.allElementsBoundByIndex.prefix(8).map(\.label), shortcuts.collectionViews.count)
                if !tile.exists { sleep(25) }
            }
            if !tile.exists { print("SHORTCUTS TREE", shortcuts.debugDescription) }
            XCTAssertTrue(tile.exists, "the action isn't in Shortcuts")
            tile.tap(); sleep(3)
            shot("61c-added")
            for b in ["Close", "Done", "Cancel"] where !shortcuts.buttons["Run"].exists && !shortcuts.buttons["Play"].exists { if shortcuts.buttons[b].exists { shortcuts.buttons[b].firstMatch.tap(); sleep(2) } }
            let run = shortcuts.buttons.matching(NSPredicate(format: "label IN {'Run', 'Play', 'Run Shortcut'} OR identifier CONTAINS[c] 'play' OR identifier CONTAINS[c] 'run'")).firstMatch
            if !run.exists { print("SHORTCUTS TREE", shortcuts.debugDescription) }
            XCTAssertTrue(run.exists, "no way to run it")
            run.tap()
        } else {
            shot("61-shortcuts-app")
            tile.tap()
        }
        sleep(4)
        shot("62-running")
        sleep(40)
        shot("63-after")
        XCTAssertFalse(app.state == .runningForeground, "PhotoWise came to the front")
    }

    /// Spotlight offers the action as well, and runs it the same way.
    private func runFromSpotlight() -> Bool {
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home); sleep(2)
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
        sleep(3)
        for host in [board, XCUIApplication(bundleIdentifier: "com.apple.Spotlight")] {
            let field = host.searchFields.firstMatch.exists ? host.searchFields.firstMatch : host.textFields.firstMatch
            guard field.exists else { continue }
            field.tap(); sleep(2)
            shot("64-spotlight")
            guard host.keyboards.count > 0 else { continue }
            host.typeText("PhotoWise"); sleep(6)
            shot("65-spotlight-found")
            let action = host.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Back up large'")).firstMatch
            print("SHORTCUTS FOUND in Spotlight", action.exists)
            guard action.exists else { continue }
            action.tap(); sleep(5)
            shot("66-running")
            sleep(45)
            shot("67-after")
            return true
        }
        return false
    }
}
