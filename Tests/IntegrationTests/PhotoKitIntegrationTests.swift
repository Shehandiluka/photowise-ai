import XCTest

/// Checks the PhotoKit services against the simulator's real photo library, filled with the drawn pictures in
/// TestAssets. Run after the UI journey, which grants access and deletes one exact copy.
final class PhotoKitIntegrationTests: XCTestCase {
    func testServicesAgainstTheRealLibrary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-integrationReport"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let text = app.staticTexts["integrationReport"]
        let deadline = Date().addingTimeInterval(240)
        while !text.exists, Date() < deadline { sleep(5) }
        XCTAssertTrue(text.exists, "no report")
        var r: [String: String] = [:]
        for line in text.label.split(separator: "\n") {
            print("INTEGRATION \(line)")
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            r[parts[0]] = parts.count > 1 ? parts[1] : ""
        }
        func n(_ k: String) -> Int { Int(r[k] ?? "") ?? -1 }
        func sizes(_ k: String) -> [Int] { (r[k] ?? "").split(separator: ",").compactMap { Int($0) } }

        XCTAssertEqual(r["access"], "full")
        XCTAssertGreaterThanOrEqual(n("photoKitCount"), 39)
        XCTAssertEqual(n("ids"), n("photoKitCount"), "every asset is seen once")
        XCTAssertEqual(n("analyzed"), n("photoKitCount"))
        XCTAssertEqual(n("skipped"), 0)
        XCTAssertEqual(r["whole"], "true")
        XCTAssertEqual(n("unverified"), 0)
        XCTAssertEqual(n("exactSizes"), n("photoKitCount"), "the size key is no longer readable, so sizes would be estimates")
        XCTAssertEqual(n("screenshots"), 3)
        XCTAssertEqual(n("recordings"), 1)
        XCTAssertTrue([[2, 2], [2, 2, 2]].contains(sizes("exact")), "three pairs planted, one copy may be deleted already")
        XCTAssertEqual(sizes("near"), [2, 2])
        XCTAssertTrue(sizes("burst").contains(4))
        if r["similarModel"] == "true" { XCTAssertTrue(sizes("similar").contains { $0 >= 3 }, "four takes of one scene were planted") }
        XCTAssertTrue((2...6).contains(n("blurry")))
        XCTAssertEqual(r["missing"], "missing")
        XCTAssertEqual(n("missingExists"), 0)
    }
}
