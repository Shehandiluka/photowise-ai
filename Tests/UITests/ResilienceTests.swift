import XCTest

/// Situations a real phone produces: a large library, the app being killed, refused and limited access.
/// CI runs each on its own, in the state its comment describes.
final class ResilienceTests: XCTestCase {
    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func wait(_ seconds: TimeInterval, every: UInt32 = 8, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if done() { return true }; sleep(every) }
        return done()
    }

    private func scroll(to e: XCUIElement) { for _ in 0..<6 where !(e.exists && e.isHittable) { app.swipeUp(); usleep(400_000) } }

    private func checkedCount() -> Int? {
        let e = app.descendants(matching: .any)["scanChecked"]
        guard e.exists else { return nil }
        return Int((e.label + " " + ((e.value as? String) ?? "")).filter(\.isNumber))
    }

    /// Needs: journey done, then hundreds of pictures added to the library.
    func test1KilledScanContinuesWhereItStopped() throws {
        app.launch()
        XCTAssertTrue(app.buttons["Scan again"].waitForExistence(timeout: 30))
        app.buttons["Scan again"].tap()
        sleep(2)
        app.staticTexts["Tap for details"].firstMatch.tap()
        var before = 0
        XCTAssertTrue(wait(240, every: 5) { before = checkedCount() ?? 0; return before >= 150 }, "scan reached only \(before)")
        shot("50-before-kill")
        app.terminate()
        sleep(2)
        app.launch()
        // The scan carries on by itself.
        let card = app.staticTexts["Tap for details"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the interrupted scan did not continue")
        card.tap()
        var after = 0
        XCTAssertTrue(wait(40, every: 3) { after = checkedCount() ?? 0; return after > 0 })
        shot("51-after-relaunch")
        print("RESILIENCE checked before kill=\(before) first seen after relaunch=\(after)")
        XCTAssertGreaterThanOrEqual(after, before, "finished work was lost")
        // Leaving the app and returning must not lose the scan either.
        XCUIDevice.shared.press(.home)
        sleep(45)
        app.activate()
        XCTAssertTrue(wait(420) { app.buttons["See results"].exists || !app.descendants(matching: .any)["scanChecked"].exists }, "scan did not finish")
        shot("52-finished")
    }

    /// Needs: access granted. Prints a real PhotoKit measurement, though on a simulator.
    func test2DeviceCheckAndTestPhotos() throws {
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 30))
        _ = wait(300) { app.buttons["Scan again"].exists }
        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["Device check"].firstMatch
        scroll(to: row)
        row.tap()
        let start = app.buttons["startCheck"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        shot("60-device-check")
        start.tap()
        let report = app.staticTexts["checkReport"]
        XCTAssertTrue(wait(900, every: 15) { report.exists }, "no report")
        for line in report.label.split(separator: "\n") { print("DEVICECHECK \(line)") }
        XCTAssertTrue(report.label.contains("memory_peak_mb="))
        shot("61-device-check-result")
        let add = app.buttons["addTestPhotos"]
        scroll(to: add)
        add.tap()
        XCTAssertTrue(app.buttons["Added. Scan your library next"].waitForExistence(timeout: 60))
        shot("62-test-photos")
    }

    /// Needs: the app freshly installed, so iOS asks again.
    func test3RefusedAccess() throws {
        app.launchArguments = ["-resetForTesting"]
        app.launch()
        try reachPermission()
        XCTAssertTrue(tap(["Don’t Allow", "Don't Allow"]), "iOS did not ask")
        XCTAssertTrue(app.staticTexts["PhotoWise can’t see your photos"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Open iOS Settings"].exists)
        XCTAssertFalse(app.buttons["Scan my library"].exists)
        shot("70-refused")
        app.tabBars.buttons["Clean"].tap()
        XCTAssertTrue(app.staticTexts["PhotoWise can’t see your photos"].waitForExistence(timeout: 5))
    }

    /// Needs: the app freshly installed, so iOS asks again.
    func test4LimitedAccess() throws {
        app.launchArguments = ["-resetForTesting"]
        app.launch()
        try reachPermission()
        XCTAssertTrue(tap(["Limit Access…", "Limit Access...", "Select Photos…"]), "iOS did not ask")
        sleep(8)
        shot("80-picker")
        for x in [0.17, 0.5, 0.83] { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.45)).tap(); usleep(700_000) }
        shot("81-picked")
        if !tap(["Done", "Add", "Select"], timeout: 6) { app.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.13)).tap() }
        let scan = app.buttons["Scan my library"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 20))
        scan.tap()
        sleep(20)
        XCTAssertTrue(wait(120) { app.buttons["See results"].exists })
        shot("82-limited-result")
        XCTAssertTrue(app.staticTexts["Scan finished, with gaps"].exists || app.descendants(matching: .any)["scanFinished"].label.contains("gaps"), "a limited scan must not claim the whole library")
        app.buttons["See results"].tap()
        sleep(2)
        shot("83-limited-home")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Limited access'")).firstMatch.exists)
    }

    private func reachPermission() throws {
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 30))
        app.buttons["Continue"].tap()
        usleep(900_000)
        app.buttons["Continue"].tap()
        usleep(900_000)
        app.buttons["Choose photo access"].tap()
    }

    private func tap(_ labels: [String], timeout: TimeInterval = 20) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            for l in labels { for host in [springboard, app!] { let b = host.buttons[l]; if b.exists && b.isHittable { b.tap(); return true } } }
            usleep(400_000)
        }
        return false
    }
}
