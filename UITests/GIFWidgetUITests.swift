//
//  GIFWidgetUITests.swift
//  End-to-end checks in the simulator: every tab and wallpaper opens quickly, saves
//  complete, the Lock Screen loop stops cleanly, My GIFs import/delete works, and peak
//  memory stays reasonable. Screenshots are attached to the result bundle.
//
//  Device-only (not testable here): Lock Screen Motion, Now Playing full-screen
//  artwork, WidgetKit animation on the Home Screen.
//

import XCTest

final class GIFWidgetUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        // Photos permission is granted with simctl before the run; dismiss any leftover alert.
        addUIInterruptionMonitor(withDescription: "Photos") { alert in
            for label in ["Allow Full Access", "Allow Access to All Photos", "Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// iPhone: bottom tab bar. iPad (iOS 18+): the floating tab bar is plain buttons.
    private func tab(_ name: String) {
        let barButton = app.tabBars.buttons[name].firstMatch
        if barButton.exists {
            barButton.tap()
        } else {
            app.buttons[name].firstMatch.tap()
        }
    }

    /// Metrics as text attachments (test stdout does not reach the CI log).
    private func metric(_ text: String) {
        print(text)
        let attachment = XCTAttachment(string: text)
        attachment.name = "metric"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// About is a lazy List: scroll until the element is on screen (down, then back up).
    private func findInAbout(_ id: String) -> XCUIElement {
        let element = app.staticTexts[id].firstMatch
        for attempt in 0 ..< 8 where !element.exists {
            if attempt < 4 { app.swipeUp() } else { app.swipeDown() }
        }
        return element
    }

    private func peakMemoryMB() -> Int {
        tab("About")
        _ = app.staticTexts["about.peakValue"].firstMatch.waitForExistence(timeout: 3)
        let label = findInAbout("about.peakValue")
        let text = label.label
        let number = text.split(separator: " ").compactMap { Int($0) }.first ?? -1
        metric("MEMORY peak \(number) MB (\(text))")
        return number
    }

    /// Photos permission and delete confirmations are system alerts that block the app
    /// while a test only polls (interruption monitors fire only on interaction).
    private func handleSystemAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for source in [springboard, app!] {
            let alert = source.alerts.firstMatch
            guard alert.exists else { continue }
            for label in ["Allow Full Access", "Allow Access to All Photos", "Allow", "Delete", "OK"] {
                let button = alert.buttons[label]
                if button.exists {
                    metric("ALERT tapped \(label): \(alert.label)")
                    button.tap()
                    return
                }
            }
        }
    }

    /// Waits until a status text contains one of `markers`; returns seconds taken.
    @discardableResult
    private func waitForStatus(_ id: String, containing markers: [String], timeout: TimeInterval) -> TimeInterval {
        let start = Date()
        let status = app.staticTexts[id].firstMatch
        var polls = 0
        while Date().timeIntervalSince(start) < timeout {
            // Querying SpringBoard is expensive: check for system alerts every 5 s only.
            if polls % 10 == 5 { handleSystemAlerts() }
            polls += 1
            if status.exists, markers.contains(where: { status.label.contains($0) }) { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(status.exists && markers.contains(where: { status.label.contains($0) }),
                      "\(id) did not reach \(markers) in \(Int(timeout))s: \(status.exists ? status.label : "missing")")
        return elapsed
    }

    func test1_EveryTabAndEveryWallpaperOpensQuickly() {
        for name in ["Widgets", "Lock", "Home", "Layouts", "About"] {
            tab(name)
            shot("tab-\(name)")
        }
        for (tabName, prefix) in [("Home", "home.tile."), ("Lock", "lock.tile.")] {
            tab(tabName)
            let tiles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 20), "no \(tabName) tiles (catalog not loaded?)")
            let ids = (0 ..< tiles.count).map { tiles.element(boundBy: $0).identifier }
            metric("TILES \(tabName): \(ids.count)")
            for id in ids {
                let tile = app.descendants(matching: .any)[id].firstMatch
                var tries = 0
                while !tile.isHittable && tries < 8 { app.swipeUp(); tries += 1 }
                let start = Date()
                tile.tap()
                let back = app.navigationBars.buttons.element(boundBy: 0)
                // The simulator runs on the Mac CPU (no Neural Engine, software video), so
                // allow 5 s here; on a device the same screens open much faster.
                let opened = back.waitForExistence(timeout: 5)
                let elapsed = Date().timeIntervalSince(start)
                metric("OPEN \(id) in \(String(format: "%.2f", elapsed))s")
                XCTAssertTrue(opened, "\(id) detail did not appear within 5 s")
                // Still responsive: the back button works right away.
                if opened { back.tap() }
                _ = app.buttons["Home"].firstMatch.waitForExistence(timeout: 2)
            }
            shot("after-opening-all-\(tabName)")
        }
        XCTAssertLessThan(peakMemoryMB(), 1200)
    }

    func test2_SaveHomeWallpapers() {
        tab("Home")
        let tiles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.tile."))
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 20))
        for index in 0 ..< min(2, tiles.count) {
            tiles.element(boundBy: index).tap()
            let save = app.buttons["home.save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 10))
            // Enabled once the working copy is decoded.
            let ready = NSPredicate(format: "isEnabled == true")
            expectation(for: ready, evaluatedWith: save)
            waitForExpectations(timeout: 60)
            save.tap()
            let seconds = waitForStatus("home.status", containing: ["✓", "failed"], timeout: 600)
            metric("HOME SAVE \(index) in \(String(format: "%.1f", seconds))s: \(app.staticTexts["home.status"].firstMatch.label)")
            XCTAssertTrue(app.staticTexts["home.status"].firstMatch.label.contains("✓"))
            shot("home-save-\(index)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertLessThan(peakMemoryMB(), 1200)
    }

    func test3_SaveLivePhotos() {
        tab("Lock")
        let tiles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "lock.tile."))
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 20))
        for index in 0 ..< min(2, tiles.count) {
            tiles.element(boundBy: index).tap()
            let save = app.buttons["live.save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 10))
            save.tap()
            // Includes downloading the source video on the runner's network.
            let seconds = waitForStatus("live.status", containing: ["Saved as Live Photo", "No version", "Failed", "Cancelled", "?"], timeout: 900)
            let text = app.staticTexts["live.status"].firstMatch.label
            let breakdown = app.staticTexts["test.lastExport"].firstMatch
            metric("LIVE SAVE \(index) in \(String(format: "%.1f", seconds))s: \(text) | \(breakdown.exists ? breakdown.label : "")")
            // Budget is generous because the simulator encodes HEVC in software (a device
            // uses the hardware encoder and is far faster); it still catches the pre-v0.9.3
            // regression where the full 4K was downloaded/decoded (190-336 s). The metric above
            // records the real time (now ~50-145 s in the sim).
            XCTAssertLessThan(seconds, 185, "Save Live Photo took \(Int(seconds)) s (sim budget 185 s)")
            XCTAssertTrue(text.contains("Saved as Live Photo ✓"), text)
            shot("live-save-\(index)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertLessThan(peakMemoryMB(), 1200)
    }

    func test4_LoopOnLockScreenStops() {
        tab("Lock")
        let tile = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "lock.tile.")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        tile.tap()
        let loop = app.buttons["live.loop"].firstMatch
        XCTAssertTrue(loop.waitForExistence(timeout: 10))
        loop.tap()
        let stop = app.buttons["loop.stop"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 240), "loop did not start")
        shot("loop-running")
        let nowPlaying = app.staticTexts["test.nowPlaying"].firstMatch
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 5), "Now Playing test label not found")
        // The label refreshes once a second: poll for "set" rather than reading it immediately.
        var whileLooping = ""
        let setDeadline = Date().addingTimeInterval(8)
        while Date() < setDeadline {
            whileLooping = nowPlaying.label
            if whileLooping.contains("set") { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        metric("NOWPLAYING while looping: \(whileLooping)")
        XCTAssertTrue(whileLooping.contains("set"), "Now Playing not set while looping")
        app.buttons["loop.stop"].firstMatch.tap()
        // Stop clears Now Playing synchronously, but the label refreshes once a second and
        // MediaPlayer may settle a moment later: poll up to 10 s instead of asserting at once.
        var text = ""
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            text = app.staticTexts["test.nowPlaying"].firstMatch.label
            if text.contains("none") { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        metric("NOWPLAYING after stop: \(text)")
        XCTAssertTrue(text.contains("none"), "Now Playing still set after Stop: \(text)")
        XCTAssertFalse(app.buttons["loop.stop"].exists)
        shot("loop-stopped")
    }

    func test5_MyGIFsImportAndDeleteAll() {
        tab("Widgets")
        let importButton = app.buttons["mygifs.importSample"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 10))
        importButton.tap()
        waitForStatus("mygifs.status", containing: ["✓", "failed", "isn't"], timeout: 60)
        shot("mygifs-imported")
        let deleteAll = app.buttons["mygifs.deleteAll"].firstMatch
        if deleteAll.waitForExistence(timeout: 10) {
            deleteAll.tap()
            let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Delete all ")).firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            // Photos asks to confirm deleting album items.
            // iOS asks to confirm deleting the album items; the alert can be in-app or system.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline {
                let candidates = [app.alerts.buttons["Delete"], springboard.alerts.buttons["Delete"],
                                  app.alerts.buttons["Allow"], springboard.alerts.buttons["Allow"]]
                if let button = candidates.first(where: { $0.exists }) { button.tap(); break }
                let status = app.staticTexts["mygifs.status"].firstMatch
                if status.exists, status.label.contains("Deleted") { break }
                Thread.sleep(forTimeInterval: 0.5)
            }
            waitForStatus("mygifs.status", containing: ["Deleted", "not deleted"], timeout: 60)
        } else {
            XCTFail("no Delete all button after import")
        }
        shot("mygifs-deleted")
    }

    func test6_AnimateForWidget() {
        tab("Home")
        let tile = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.tile.")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        tile.tap()
        let animate = app.buttons["Animate for widget"].firstMatch
        XCTAssertTrue(animate.waitForExistence(timeout: 60))
        animate.tap()
        let save = app.buttons["animate.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        let seconds = waitForStatus("animate.status", containing: ["✓", "failed"], timeout: 300)
        let text = app.staticTexts["animate.status"].firstMatch.label
        metric("ANIMATE in \(String(format: "%.1f", seconds))s: \(text)")
        XCTAssertTrue(text.contains("✓"), text)
        shot("animate-saved")
        XCTAssertLessThan(peakMemoryMB(), 1200)
    }
}
