import XCTest

class AppUITestCase: XCTestCase {
    let app = XCUIApplication()
    static var stepNumber = 0
    var failures = 0

    override func setUp() { super.setUp(); continueAfterFailure = true }
    override func record(_ issue: XCTIssue) { failures += 1; super.record(issue) }

    func mark(_ text: String) { print(String(format: "MARK %.3f %@", Date().timeIntervalSince1970, text)) }

    /// Starts the app. The root is the temporary Spikes list, so it waits for that title.
    func launch(extra: [String] = []) {
        app.launchArguments = extra
        app.launch()
        mark("LAUNCHED \(name) ok=\(app.navigationBars["Spikes"].waitForExistence(timeout: 30))")
    }

    /// One user action: timed, marked OK or FAIL, screenshot after.
    func step(_ title: String, _ body: () -> Void) {
        Self.stepNumber += 1
        let n = String(format: "%03d", Self.stepNumber), before = failures, start = Date()
        mark("STEP BEGIN \(n) \(title)")
        XCTContext.runActivity(named: "\(n) \(title)") { _ in body() }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "\(n) \(title)"; shot.lifetime = .keepAlways; add(shot)
        mark(String(format: "STEP END %@ %.0fms %@ :: %@", n, Date().timeIntervalSince(start) * 1000, failures == before ? "OK" : "FAIL", title))
    }

    /// A soft check: marks the failure, prints the screen's element tree, keeps going.
    func check(_ cond: @autoclosure () -> Bool, _ msg: String, file: StaticString = #filePath, line: UInt = #line) {
        if cond() { return }
        mark("CHECK FAIL: \(msg)")
        print("TREE BEGIN \(msg)\n\(app.debugDescription.prefix(6000))\nTREE END")
        XCTFail(msg, file: file, line: line)
    }

    @discardableResult func waitFor(_ e: XCUIElement, _ t: Double = 5, _ msg: String) -> Bool {
        let ok = e.waitForExistence(timeout: t); check(ok, msg); return ok
    }
    func tapIf(_ e: XCUIElement, _ t: Double = 3) -> Bool {
        if e.waitForExistence(timeout: t) && e.isHittable { e.tap(); return true }; return false
    }
    func button(_ s: String) -> XCUIElement { app.buttons[s].firstMatch }
    func label(_ s: String) -> NSPredicate { NSPredicate(format: "label == %@", s) }

    /// Taps a tab until it's really selected: taps get lost while the app stalls.
    func tab(_ name: String) {
        let b = app.tabBars.buttons[name]
        guard waitFor(b, 5, "tab \(name)") else { return }
        for _ in 0..<3 { b.tap(); usleep(600_000); if b.isSelected { return } }
    }

    func scrollTo(_ e: XCUIElement, max: Int = 10) {
        var n = 0
        while (!e.exists || !e.isHittable) && n < max { app.swipeUp(velocity: .slow); n += 1 }
        n = 0
        while (!e.exists || !e.isHittable) && n < max { app.swipeDown(velocity: .slow); n += 1 }
    }

    /// The keyboard's Cancel and Done bar must be there exactly once. The app tags its buttons with these ids.
    @discardableResult func keyboardBar(_ whereText: String, tapDone: Bool = true) -> Bool {
        let done = app.buttons.matching(identifier: "keyboard-done")
        let ok = done.firstMatch.waitForExistence(timeout: 3)
        check(ok, "keyboard Done bar \(whereText)")
        if ok { check(done.count == 1, "one keyboard bar \(whereText)"); if tapDone { done.firstMatch.tap() } }
        return ok
    }

    /// Taps a destructive row, then the same choice in the popover it opens. Taps by position because the
    /// popover's button can report itself not hittable while it animates in. Never ask a disappearing element
    /// whether it's hittable: that throws.
    @discardableResult func tapAndConfirm(_ title: String) -> Bool {
        let row = button(title); scrollTo(row)
        let first = row.frame
        for _ in 0..<2 {
            guard tapIf(row) else { return false }
            for _ in 0..<10 {
                usleep(500_000)
                let others = app.buttons.matching(label(title)).allElementsBoundByIndex.filter { $0.exists && $0.frame != first && !$0.frame.isEmpty }
                guard !others.isEmpty else { continue }
                usleep(800_000)
                app.buttons.matching(label(title)).allElementsBoundByIndex.filter { $0.exists && $0.frame != first && !$0.frame.isEmpty }
                    .last?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                for _ in 0..<4 { sleep(1); if !row.exists { return true } }
                break
            }
        }
        return !row.exists
    }

    func closeSheet() {
        for t in ["Cancel", "Done", "Close"] {
            let b = app.navigationBars.buttons[t].firstMatch
            if b.exists && b.isHittable { b.tap(); usleep(800_000); return }
        }
        app.swipeDown(velocity: .fast)
    }
}

final class A_SmokeTests: AppUITestCase {
    func test01_Launch() {
        launch()
        step("Root shows the spikes list") {
            waitFor(app.navigationBars["Spikes"], 10, "Spikes title")
            waitFor(button("Player spike"), 5, "Player spike row")
            waitFor(button("Sign-in spike"), 5, "Sign-in spike row")
        }
    }

    /// Checks the player page loads with the bundle-id origin. Playback is only recorded, never asserted:
    /// the CI simulator may not play video.
    func test02_PlayerSpike() {
        launch()
        let log = app.staticTexts["player-log"]
        step("Player page loads") {
            _ = tapIf(button("Player spike"))
            let origin = NSPredicate(format: "label CONTAINS %@", "origin=https://com.rgk582.blend")
            let ok = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: origin, object: log)], timeout: 30) == .completed
            check(ok, "player log shows the page origin line")
            let f = app.webViews["player"].frame
            mark("PLAYER FRAME \(f.width)x\(f.height)")
            check(f.width >= 200 && f.height >= 200, "player at least 200 by 200")
        }
        step("Start, then record what happened") {
            _ = tapIf(button("Start"))
            sleep(15)
            mark("PLAYER LOG AFTER START\n\(log.label)")
        }
        step("Skip to the end, then record sequencing") {
            _ = tapIf(button("Skip to last 10 seconds"))
            sleep(20)
            mark("PLAYER LOG AFTER SKIP\n\(log.label)")
        }
    }

    func test03_AuthSpike() {
        launch()
        step("Sign-in screen renders") {
            _ = tapIf(button("Sign-in spike"))
            waitFor(button("Add account"), 10, "Add account button")
            waitFor(app.staticTexts["auth-log"], 5, "auth log")
        }
    }
}
