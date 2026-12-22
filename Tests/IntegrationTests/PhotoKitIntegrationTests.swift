import XCTest

/// Checks the PhotoKit services against the simulator's real photo library, filled with the drawn pictures in
/// TestAssets. Run after the UI journey, which grants access and deletes one exact copy.
final class PhotoKitIntegrationTests: XCTestCase {
    func testServicesAgainstTheRealLibrary() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-integrationReport"]
        app.launch()
        // Vision runs on the CPU here and leaves little for screen queries, so let the scan finish first.
        sleep(75)
        let text = app.staticTexts["integrationReport"]
        let deadline = Date().addingTimeInterval(240)
        while !text.exists, Date() < deadline { sleep(5) }
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "40-integration"
        picture.lifetime = .keepAlways
        add(picture)
        guard text.exists else { return XCTFail("no report, stage: \(app.staticTexts.allElementsBoundByIndex.map(\.label))") }
        var r: [String: String] = [:]
        for line in text.label.split(separator: "\n") {
            print("INTEGRATION \(line)")
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            r[parts[0]] = parts.count > 1 ? parts[1] : ""
        }
        func n(_ k: String) -> Int { Int(r[k] ?? "") ?? -1 }
        func sizes(_ k: String) -> [Int] { (r[k] ?? "").split(separator: ",").compactMap { Int($0) } }

        XCTAssertEqual(r["access"], "full")
        XCTAssertGreaterThanOrEqual(n("photoKitCount"), 43)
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
        XCTAssertEqual((r["nearVideos"] ?? "").split(separator: ",").map { $0.prefix(2) }, ["2:"], "the re-saved video only, not the one that merely opens the same way")
        XCTAssertEqual(n("local"), n("photoKitCount"), "nothing here is in iCloud")
        XCTAssertEqual(r["slices"], "true")
        // The biggest picture is stored sideways, so its height must come out larger than its width.
        for (level, least) in [("grid", 380), ("review", 700), ("full", 2900)] {
            let v = (r["pixels_\(level)"] ?? "").split(separator: " ").first.map(String.init) ?? "", side = v.split(separator: "x").compactMap { Int($0) }
            XCTAssertEqual(side.count, 2, "\(level): \(v)")
            if side.count == 2 { XCTAssertGreaterThan(side[1], side[0], level); XCTAssertGreaterThanOrEqual(side[1], least, level) }
        }
        XCTAssertTrue((r["videoFrames"] ?? "").hasPrefix("5 at "))
        XCTAssertTrue(sizes("burst").contains(4))
        if r["similarModel"] == "true" { XCTAssertTrue(sizes("similar").contains { $0 >= 3 }, "four takes of one scene were planted") }
        XCTAssertTrue((2...6).contains(n("blurry")))
        XCTAssertEqual(r["missing"], "missing")
        XCTAssertEqual(n("missingExists"), 0)
    }
}
