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

    /// The system's delete dialog belongs to another process, may take half a minute on a build machine, and does not
    /// always show its buttons to the test. So: try by label, then by position, until the app shows it was answered.
    private func answerDeleteDialog(allow: Bool, shotName: String, answered: () -> Bool) -> Bool {
        sleep(12)
        shot(shotName)
        for _ in 0..<8 {
            if answered() { return true }
            if !tapFirst(allow ? ["Delete"] : ["Don’t Allow", "Don't Allow"], timeout: 3) {
                springboard.coordinate(withNormalizedOffset: CGVector(dx: allow ? 0.683 : 0.314, dy: 0.72)).tap()
            }
            sleep(6)
        }
        return answered()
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
        app.swipeUp(); usleep(700_000); shot("06b-home-more")
        app.swipeDown(); usleep(500_000)

        app.tabBars.buttons["Clean"].tap()
        XCTAssertTrue(app.buttons["clean.exact"].waitForExistence(timeout: 5))
        shot("07-clean")
        app.buttons["clean.exact"].tap()
        usleep(1_500_000)
        shot("08-exact-list")
        XCTAssertFalse(app.buttons["reviewAndDelete"].exists, "nothing may be marked before the user acts")
        // Marking right in the list: both copies of the first pair, which must raise the alarm.
        let marks = app.buttons.matching(identifier: "markInList")
        marks.element(boundBy: 0).tap(); usleep(700_000)
        marks.element(boundBy: 1).tap(); usleep(900_000)
        XCTAssertTrue(app.buttons["Keep the best one"].waitForExistence(timeout: 5), "marking every copy must warn")
        shot("08b-list-all-marked")
        app.buttons["reviewAndDelete"].tap()
        XCTAssertTrue(app.buttons["rescueCopies"].waitForExistence(timeout: 10))
        usleep(900_000); shot("08c-rescue")
        app.buttons["rescueCopies"].tap(); usleep(1_500_000)
        XCTAssertFalse(app.buttons["rescueCopies"].exists, "one copy is kept now")
        app.buttons["Close"].tap(); usleep(900_000)
        app.buttons["Clear selection"].tap(); usleep(900_000)
        app.buttons["markMany"].tap(); usleep(900_000); shot("08d-mark-many")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mark ' AND label ENDSWITH 'items'")).firstMatch.tap(); usleep(900_000)
        shot("08e-many-marked")
        XCTAssertTrue(app.buttons["reviewAndDelete"].exists)
        app.buttons["Clear selection"].tap(); usleep(900_000)
        app.buttons["Review one by one"].firstMatch.tap()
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
        XCTAssertTrue(answerDeleteDialog(allow: false, shotName: "12a-dialog-refused") { confirm.exists && confirm.isHittable }, "refusing must return to the plan")
        sleep(2)
        confirm.tap()
        XCTAssertTrue(answerDeleteDialog(allow: true, shotName: "12-system-dialog") { app.descendants(matching: .any)["deletionResult"].exists }, "deletion was not confirmed")
        XCTAssertTrue(app.descendants(matching: .any)["deletionResult"].waitForExistence(timeout: 40))
        shot("13-deleted")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '1 item deleted'")).firstMatch.exists || app.descendants(matching: .any)["deletionResult"].label.contains("1 item deleted"))
        app.buttons["Done"].firstMatch.tap()
        usleep(1_500_000)

        app.tabBars.buttons["Library"].tap(); usleep(2_500_000); shot("14-library")
        app.buttons["gridCell"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Details"].waitForExistence(timeout: 10))
        sleep(2); shot("14b-viewer")
        app.swipeLeft(); usleep(1_500_000); shot("14c-viewer-next")
        app.buttons["Details"].tap(); usleep(1_500_000); shot("14d-details")
        app.swipeDown(velocity: .fast); usleep(1_200_000)
        if !app.buttons["Close"].isHittable { app.swipeDown(velocity: .fast); usleep(1_200_000) }
        app.buttons["Close"].tap(); usleep(1_200_000)
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        app.tabBars.buttons["Storage"].tap(); usleep(1_500_000); shot("15-storage")
        app.swipeUp(); usleep(800_000); shot("16-storage-more")
        app.tabBars.buttons["Settings"].tap(); usleep(800_000); shot("17-settings")
        let assistant = app.buttons["Google Photos Assistant"].firstMatch
        for _ in 0..<4 where !(assistant.exists && assistant.isHittable) { app.swipeUp(); usleep(500_000) }
        assistant.tap(); usleep(800_000); shot("18-google-photos")
        app.tabBars.buttons["Home"].tap(); usleep(800_000)
        shot("19-home-after")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1 item, confirmed by Photos'")).firstMatch.exists || app.swipeAndFind("1 item, confirmed by Photos"))

        // Everything survives a relaunch, without scanning again.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["startReview"].waitForExistence(timeout: 15), "results were not saved")
        let review = app.buttons["startReview"]
        for _ in 0..<3 where !review.isHittable { app.swipeUp(); usleep(400_000) }
        review.tap()
        XCTAssertTrue(app.buttons["Keep all"].waitForExistence(timeout: 5))
        for name in ["20-review", "21-review-next", "22-review-next", "23-review-next", "24-review-next", "25-review-next"] {
            usleep(900_000); shot(name)
            if app.buttons["Keep all"].exists { app.buttons["Keep all"].tap() } else { break }
        }
    }

    /// Scripts/check_backup.py plays the computer meanwhile, from outside the simulator.
    func test3CopyToComputer() throws {
        app.launchArguments = ["-backupCodeForTesting"]
        app.launch()
        try XCTSkipUnless(app.tabBars.buttons["Storage"].waitForExistence(timeout: 15), "needs the journey test to have run first")
        app.tabBars.buttons["Storage"].tap(); usleep(900_000)
        let link = app.buttons["backupLink"]
        for _ in 0..<5 where !(link.exists && link.isHittable) { app.swipeUp(); usleep(500_000) }
        link.tap(); usleep(900_000)
        XCTAssertTrue(app.descendants(matching: .any)["backupCode"].waitForExistence(timeout: 10), "no code shown")
        shot("40-backup")
        let mark = app.buttons["markSent"], end = Date().addingTimeInterval(300)
        while !mark.exists, Date() < end { sleep(3) }
        XCTAssertTrue(mark.exists, "nothing was copied")
        shot("41-backup-done")
        for _ in 0..<3 where !mark.isHittable { app.swipeUp(); usleep(400_000) }
        mark.tap()
        XCTAssertTrue(app.buttons["reviewAndDelete"].waitForExistence(timeout: 5))
        shot("42-backup-marked")
        app.buttons["Clear selection"].tap()
        sleep(12)
    }

    /// Every main screen in Sinhala. Runs after the journey, on its results.
    func test4Sinhala() throws {
        app.launchArguments = ["-AppleLanguages", "(si)", "-AppleLocale", "si_LK"]
        app.launch()
        try XCTSkipUnless(app.tabBars.buttons.element(boundBy: 1).waitForExistence(timeout: 20), "needs the journey test to have run first")
        XCTAssertTrue(app.tabBars.buttons["මුල් පිටුව"].exists, "not in Sinhala")
        sleep(2); shot("45-si-home"); app.swipeUp(); usleep(600_000); shot("45b-si-home")
        for (i, name) in [(1, "46-si-clean"), (3, "47-si-storage"), (4, "48-si-settings")] {
            app.tabBars.buttons.element(boundBy: i).tap(); usleep(1_200_000); shot(name)
            app.swipeUp(); usleep(700_000); shot(name + "b")
        }
        app.tabBars.buttons.element(boundBy: 1).tap(); usleep(700_000)
        for _ in 0..<3 { app.swipeDown() }
        app.buttons["clean.burst"].tap(); usleep(1_500_000); shot("49-si-bursts")
        app.buttons.matching(identifier: "groupCard").firstMatch.tap(); sleep(2); shot("49b-si-review")
    }

    /// Needs a freshly installed app on an iPad with pictures.
    func test5Pad() throws {
        app.launch()
        for _ in 0..<2 { XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 30)); app.buttons["Continue"].tap(); usleep(900_000) }
        app.buttons["Choose photo access"].tap()
        tapFirst(["Allow Full Access", "Allow Access to All Photos"], timeout: 10)
        let scan = app.buttons["Scan my library"].firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 20)); scan.tap()
        let end = Date().addingTimeInterval(300)
        while !app.buttons["See results"].exists, Date() < end { sleep(5) }
        shot("90-pad-scan"); app.buttons["See results"].tap(); sleep(2); shot("91-pad-home")
        for (tab, name) in [("Clean", "92-pad-clean"), ("Library", "93-pad-library"), ("Storage", "94-pad-storage")] { app.buttons[tab].firstMatch.tap(); sleep(2); shot(name) }
        app.buttons["Clean"].firstMatch.tap(); sleep(1)
        app.buttons["clean.exact"].tap(); sleep(2); shot("95-pad-groups")
        app.buttons["Review one by one"].firstMatch.tap(); sleep(2); shot("96-pad-review")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); shot("97-pad-landscape")
        XCUIDevice.shared.orientation = .portrait; sleep(1)
    }

    func test2ClutterScreensInDarkModeWithLargeText() throws {
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"]
        app.launch()
        try XCTSkipUnless(app.tabBars.buttons["Clean"].waitForExistence(timeout: 15), "needs the journey test to have run first")
        sleep(1); shot("30-dark-home")
        app.tabBars.buttons["Clean"].tap()
        usleep(500_000); shot("31-dark-clean")
        for (row, name) in [("clean.burst", "32a-dark-bursts"), ("clean.nearVideos", "32b-dark-duplicate-videos"), ("clean.blurry", "32-dark-blurry"), ("clean.videos", "33-dark-videos")] {
            let b = app.buttons[row]
            var tries = 0
            while !(b.exists && b.isHittable) && tries < 5 { app.swipeUp(); tries += 1 }
            b.tap()
            usleep(1_800_000); shot(name)
            if row == "clean.nearVideos", app.buttons["Review one by one"].exists {
                app.buttons["Review one by one"].tap(); sleep(5); shot("32c-dark-video-review")
                app.swipeUp(); usleep(900_000); shot("32d-dark-video-frames")
                app.navigationBars.buttons.firstMatch.tap(); usleep(700_000)
            }
            if row == "clean.videos" {
                app.buttons["videoRow"].firstMatch.tap(); sleep(4); shot("33b-dark-video")
                app.buttons["playVideo"].tap(); sleep(3); shot("33c-dark-playing")
                app.buttons["Done"].firstMatch.tap(); usleep(900_000)
            }
            app.navigationBars.buttons.firstMatch.tap()
            usleep(600_000)
        }
    }
}

private extension XCUIApplication {
    func swipeAndFind(_ text: String) -> Bool {
        let e = descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        for _ in 0..<4 { if e.exists { return true }; swipeUp() }
        return e.exists
    }
}
