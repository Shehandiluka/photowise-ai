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
        wait(90, "connected") { self.state.contains("still to send") }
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
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        shortcuts.launch()
        sleep(6)
        for b in ["Continue", "Not Now", "Get Started"] where shortcuts.buttons[b].exists { shortcuts.buttons[b].firstMatch.tap(); sleep(2) }
        shot("60-shortcuts")
        let tile = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Back up large videos'")).firstMatch
        if !tile.exists { let back = shortcuts.navigationBars.buttons.firstMatch; if back.exists, back.isHittable { shot("60b"); } }
        for name in ["PhotoWise AI", "All Shortcuts", "Shortcuts", "App Shortcuts"] where !tile.exists {
            let e = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
            if e.exists, e.isHittable { e.tap(); sleep(3) }
        }
        for _ in 0..<3 where !tile.exists { shortcuts.swipeUp(); sleep(1) }
        shot("61-shortcuts-app")
        if !tile.exists { print("SHORTCUTS TREE", shortcuts.debugDescription) }
        XCTAssertTrue(tile.exists, "the action isn't in Shortcuts")
        tile.tap()
        sleep(4)
        shot("62-running")
        sleep(40)
        shot("63-after")
        XCTAssertFalse(app.state == .runningForeground, "PhotoWise came to the front")
    }
}
