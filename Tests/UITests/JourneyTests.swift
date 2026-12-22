import XCTest

/// The whole journey on a real (simulated) photo library: permission, scan, review, and an actual deletion.
final class JourneyTests: XCTestCase {
    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-resetForTesting"]
    }

    fileprivate func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @discardableResult
    private func tapFirst(_ labels: [String], timeout: TimeInterval = 10) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            for label in labels { for host in [springboard, app!] { let b = host.buttons[label]; if b.exists && b.isHittable { b.tap(); return true } } }
            usleep(300_000)
        }
        return false
    }

    /// The system's delete dialog belongs to another process and can take a while on a build machine. If its buttons
    /// are not exposed to the test, they are tapped where they are drawn.
    private func answerDeleteDialog(allow: Bool, shotName: String) {
        sleep(12)
        shot(shotName)
        if tapFirst(allow ? ["Delete"] : ["Don’t Allow", "Don't Allow"], timeout: 8) { print("DIALOG tapped by label"); return }
        print("DIALOG tapped by position")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: allow ? 0.683 : 0.314, dy: 0.72)).tap()
    }

    private func count() -> Int { Int(app.staticTexts["totalAssets"].label.filter(\.isNumber)) ?? Int(app.otherElements["totalAssets"].label.prefix { $0 != " " }.filter(\.isNumber)) ?? -1 }

    func test1FullJourney() throws {
        app.launch()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 20))
        shot("01-welcome")
        app.buttons["Continue"].tap()
        usleep(900_000); shot("02-control")
        app.buttons["Continue"].tap()
        app.buttons["Choose photo access"].tap()
        tapFirst(["Allow Full Access", "Allow Access to All Photos"], timeout: 8)

        let scan = app.buttons["Scan my library"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 15))
        shot("03-home-before")
        scan.tap()
        usleep(1_500_000)
        shot("04-scanning")
        // Checked gently: constant queries would compete with the scan for the build machine's few cores.
        let deadline = Date().addingTimeInterval(300)
        while !app.buttons["See results"].exists, Date() < deadline { sleep(6) }
        XCTAssertTrue(app.buttons["See results"].exists, "scan did not finish")
        shot("05-scan-result")
        app.buttons["See results"].tap()
        XCTAssertTrue(app.buttons["startReview"].waitForExistence(timeout: 10))
        shot("06-home")

        app.tabBars.buttons["Clean"].tap()
        XCTAssertTrue(app.buttons["clean.exact"].waitForExistence(timeout: 5))
        shot("07-clean")
        app.buttons["clean.exact"].tap()
        usleep(1_500_000)
        shot("08-exact-list")
        app.scrollViews.buttons.firstMatch.tap()
        let keep = app.buttons["Keep recommended"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reviewAndDelete"].exists, "nothing may be marked before the user acts")
        usleep(800_000)
        keep.tap()
        XCTAssertTrue(app.buttons["reviewAndDelete"].waitForExistence(timeout: 5))
        usleep(600_000)
        shot("09-review-marked")

        app.buttons["Compare up close"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        usleep(1_500_000)
        shot("10-compare")
        app.buttons["Close"].tap()
        sleep(2)
        XCTAssertTrue(app.buttons["Done, next"].isHittable, "the review buttons must stay reachable while something is marked")

        XCTAssertTrue(app.buttons["reviewAndDelete"].waitForExistence(timeout: 5))
        app.buttons["reviewAndDelete"].tap()
        sleep(3)
        shot("11a-delete-sheet")
        let confirm = app.buttons["confirmDelete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        usleep(800_000)
        shot("11-delete-plan")

        // Refusing the system dialog must leave everything as it was.
        confirm.tap()
        answerDeleteDialog(allow: false, shotName: "12a-dialog-refused")
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), "refusing must return to the plan")
        sleep(2)
        confirm.tap()
        answerDeleteDialog(allow: true, shotName: "12-system-dialog")
        XCTAssertTrue(app.descendants(matching: .any)["deletionResult"].waitForExistence(timeout: 40))
        shot("13-deleted")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '1 item deleted'")).firstMatch.exists || app.descendants(matching: .any)["deletionResult"].label.contains("1 item deleted"))
        app.buttons["Done"].firstMatch.tap()
        usleep(1_500_000)

        app.tabBars.buttons["Library"].tap(); usleep(1_800_000); shot("14-library")
        app.tabBars.buttons["Storage"].tap(); usleep(1_200_000); shot("15-storage")
        app.swipeUp(); usleep(600_000); shot("16-storage-more")
        app.tabBars.buttons["Settings"].tap(); usleep(800_000); shot("17-settings")
        app.buttons["Google Photos Assistant"].firstMatch.tap(); usleep(800_000); shot("18-google-photos")
        app.tabBars.buttons["Home"].tap(); usleep(800_000)
        XCTAssertTrue(app.staticTexts["Deleted with PhotoWise"].waitForExistence(timeout: 5) || app.swipeAndFind("Deleted with PhotoWise"))
        shot("19-home-after")

        // Everything survives a relaunch, without scanning again.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["startReview"].waitForExistence(timeout: 15), "results were not saved")
        app.buttons["startReview"].tap()
        XCTAssertTrue(app.buttons["Keep all"].waitForExistence(timeout: 5))
        for name in ["20-review", "21-review-next", "22-review-next", "23-review-next", "24-review-next", "25-review-next"] {
            usleep(900_000); shot(name)
            if app.buttons["Keep all"].exists { app.buttons["Keep all"].tap() } else { break }
        }
    }

    func test2ClutterScreensInDarkModeWithLargeText() throws {
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"]
        app.launch()
        try XCTSkipUnless(app.tabBars.buttons["Clean"].waitForExistence(timeout: 15), "needs the journey test to have run first")
        sleep(1); shot("30-dark-home")
        app.tabBars.buttons["Clean"].tap()
        usleep(500_000); shot("31-dark-clean")
        for (row, name) in [("Blurry photos", "32-dark-blurry"), ("Large videos", "33-dark-videos")] {
            let b = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
            var tries = 0
            while !(b.exists && b.isHittable) && tries < 5 { app.swipeUp(); tries += 1 }
            b.tap()
            usleep(1_500_000); shot(name)
            app.navigationBars.buttons.firstMatch.tap()
            usleep(600_000)
        }
    }
}

private extension XCUIApplication {
    func swipeAndFind(_ text: String) -> Bool {
        for _ in 0..<4 { if staticTexts[text].exists { return true }; swipeUp() }
        return staticTexts[text].exists
    }
}
