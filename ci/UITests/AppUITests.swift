import XCTest

class AppUITestCase: XCTestCase {
    let app = XCUIApplication()
    static var stepNumber = 0
    var failures = 0

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }
    override func record(_ issue: XCTIssue) {
        failures += 1
        super.record(issue)
    }

    func mark(_ text: String) { print(String(format: "MARK %.3f %@", Date().timeIntervalSince1970, text)) }

    /// Starts the app. Wait for the group and its first available action.
    func launch(extra: [String] = []) {
        app.launchArguments = extra
        app.launch()
        mark("LAUNCHED \(name) ok=\(app.buttons["Add Person"].firstMatch.waitForExistence(timeout: 30))")
    }

    /// One user action: timed, marked OK or FAIL, screenshot after.
    func step(_ title: String, _ body: () -> Void) {
        Self.stepNumber += 1
        let n = String(format: "%03d", Self.stepNumber)
        let before = failures
        let start = Date()
        mark("STEP BEGIN \(n) \(title)")
        XCTContext.runActivity(named: "\(n) \(title)") { _ in body() }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(n) \(title)"
        shot.lifetime = .keepAlways
        add(shot)
        mark(
            String(
                format: "STEP END %@ %.0fms %@ :: %@", n, Date().timeIntervalSince(start) * 1000,
                failures == before ? "OK" : "FAIL", title))
    }

    /// A soft check: marks the failure, prints the screen's element tree, keeps going.
    func check(_ cond: @autoclosure () -> Bool, _ msg: String, file: StaticString = #filePath, line: UInt = #line) {
        if cond() { return }
        mark("CHECK FAIL: \(msg)")
        print("TREE BEGIN \(msg)\n\(app.debugDescription.prefix(6000))\nTREE END")
        XCTFail(msg, file: file, line: line)
    }

    @discardableResult func waitFor(_ e: XCUIElement, _ t: Double = 5, _ msg: String) -> Bool {
        let ok = e.waitForExistence(timeout: t)
        check(ok, msg)
        return ok
    }
    func tapIf(_ e: XCUIElement, _ t: Double = 3) -> Bool {
        if e.waitForExistence(timeout: t) && e.isHittable {
            e.tap()
            return true
        }
        return false
    }
    func button(_ s: String) -> XCUIElement { app.buttons[s].firstMatch }
    func label(_ s: String) -> NSPredicate { NSPredicate(format: "label == %@", s) }

    /// Taps a tab until it's really selected: taps get lost while the app stalls.
    func tab(_ name: String) {
        let b = app.tabBars.buttons[name]
        guard waitFor(b, 5, "tab \(name)") else { return }
        for _ in 0..<3 {
            b.tap()
            usleep(600_000)
            if b.isSelected { return }
        }
    }

    func scrollTo(_ e: XCUIElement, max: Int = 10) {
        var n = 0
        while (!e.exists || !e.isHittable) && n < max {
            app.swipeUp(velocity: .slow)
            n += 1
        }
        n = 0
        while (!e.exists || !e.isHittable) && n < max {
            app.swipeDown(velocity: .slow)
            n += 1
        }
    }

    /// The keyboard's Cancel and Done bar must be there exactly once. The app tags its buttons with these ids.
    @discardableResult func keyboardBar(_ whereText: String, tapDone: Bool = true) -> Bool {
        let done = app.buttons.matching(identifier: "keyboard-done")
        let ok = done.firstMatch.waitForExistence(timeout: 3)
        check(ok, "keyboard Done bar \(whereText)")
        if ok {
            check(done.count == 1, "one keyboard bar \(whereText)")
            if tapDone { done.firstMatch.tap() }
        }
        return ok
    }

    /// Taps a destructive row, then the same choice in the popover it opens. Taps by position because the
    /// popover's button can report itself not hittable while it animates in. Never ask a disappearing element
    /// whether it's hittable: that throws.
    @discardableResult func tapAndConfirm(_ title: String) -> Bool {
        let row = button(title)
        scrollTo(row)
        let first = row.frame
        for _ in 0..<2 {
            guard tapIf(row) else { return false }
            for _ in 0..<10 {
                usleep(500_000)
                let others = app.buttons.matching(label(title)).allElementsBoundByIndex.filter {
                    $0.exists && $0.frame != first && !$0.frame.isEmpty
                }
                guard !others.isEmpty else { continue }
                usleep(800_000)
                app.buttons.matching(label(title)).allElementsBoundByIndex.filter {
                    $0.exists && $0.frame != first && !$0.frame.isEmpty
                }
                .last?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                for _ in 0..<4 {
                    sleep(1)
                    if !row.exists { return true }
                }
                break
            }
        }
        return !row.exists
    }

    func closeSheet() {
        for t in ["Cancel", "Done", "Close"] {
            let b = app.navigationBars.buttons[t].firstMatch
            if b.exists && b.isHittable {
                b.tap()
                usleep(800_000)
                return
            }
        }
        app.swipeDown(velocity: .fast)
    }
}

final class BlendTests: AppUITestCase {
    private func start(_ count: Int = 3, _ args: [String] = []) {
        continueAfterFailure = false
        launch(extra: ["-seed-people", String(count)] + args)
        check(button("Add Person").exists, "Group loaded")
    }
    private func find(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func tap(_ id: String) {
        let e = id == "Blend" ? button(id) : find(id)
        if !e.waitForExistence(timeout: 2) || !e.isHittable { scrollTo(e, max: 4) }
        check(e.exists && e.isHittable, "Can tap \(id)")
        e.tap()
    }
    private func see(_ text: String, _ timeout: Double = 8) {
        waitFor(app.staticTexts[text].firstMatch, timeout, text)
    }
    private func build(_ slow: Bool = false) {
        if slow {
            step("Building") {
                button("Blend").tap()
                see("Finding recent videos…")
                usleep(500000)
            }
        } else {
            tap("Blend")
        }
        step("Picks") {
            waitFor(find("voteToolbar"), 20, "Picks toolbar")
            usleep(600000)
        }
    }
    private func invite() {
        step("Disclosure") {
            tap("voteToolbar")
            waitFor(find("sendVote"), 5, "Confirm voting")
        }
        step("Invitation") {
            tap("sendVote")
            see("Swipe Round")
            waitFor(button("Share Link"), 6, "Share action")
            usleep(500000)
        }
    }
    private func closeSwipe() {
        step("Joined") { see("2 of 2 finished", 15) }
        tap("Close Swipe Round")
    }
    private func person() {
        step("Person") {
            tap("person0")
            waitFor(find("nameToggle"), 5, "Name switch")
        }
    }
    private func consent() {
        step("Consent end") {
            let agree = button("Agree and Continue")
            scrollTo(agree, max: 5)
            app.swipeUp(velocity: .fast)
            check(agree.isHittable, "Consent action")
        }
        tap("Agree and Continue")
    }
    private func enter(_ name: String) {
        step("Name") {
            tap("Add Person")
            let field = find("nameField")
            field.tap()
            field.typeText(name)
        }
        step("Consent") {
            tap("Continue")
            see("\(name), before you sign in")
        }
        consent()
    }
    private func toggle() {
        let control = app.switches["nameToggle"].firstMatch
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }
    func testGemini() {
        start()
        build()
        step("Gemini") {
            tap("gemini")
            waitFor(find("copyGemini"), 5, "Copy prompt")
        }
        step("Prompt") {
            button("Preview prompt").tap()
            usleep(400000)
        }
        step("Copy") {
            button("Preview prompt").tap()
            tap("copyGemini")
            check(button("Copy Again").exists || find("copyGemini").label == "Copy Again", "Copied")
        }
        step("Paste suggestions") {
            UIPasteboard.general.setItems([["public.utf8-plain-text": "https://youtu.be/seed-05-155 | AB | ignore"]], options: [.localOnly: true])
            tap("Paste")
            see("Added 1 video.")
            waitFor(find("voteToolbar"), 5, "Back to picks")
        }
    }

    func testAdd() {
        start(0)
        step("First run") { see("Who’s Watching?") }
        enter("Ari")
        step("Ready") { see("Ari is ready.") }
        step("One ready") {
            tap("Done")
            see("One more person needs to be ready.")
            check(!button("Blend").isEnabled, "Needs two")
        }
    }
    func testAccounts() {
        start(2, ["-seed-signin", "0"])
        enter("Someone")
        step("Duplicate") { waitFor(app.alerts.firstMatch, 5, "Update alert") }
        step("Updated") {
            app.alerts.buttons["Update"].tap()
            see("Sam is ready.")
        }
        tap("Done")
        person()
        step("Off") {
            toggle()
            usleep(500000)
        }
        step("Authorize") {
            toggle()
            waitFor(app.alerts.firstMatch, 5, "Name authorization")
        }
        step("On") {
            app.alerts.buttons["Sign In"].tap()
            see("Your name can appear on picks.")
        }
        step("Reconnect") {
            tap("Reconnect")
            see("Sam, before you sign in")
        }
        consent()
        step("Reconnected") { see("Sam is ready.") }
        step("Rename") {
            tap("Rename")
            let field = find("nameField")
            field.tap()
            field.typeText(" Evergreen")
        }
        step("Renamed") {
            tap("Save")
            see("Sam Evergreen")
        }
        step("Forget") {
            tap("Forget This Person")
            waitFor(find("confirmRemoval"), 5, "Confirm removal")
        }
        step("Forgotten") {
            tap("confirmRemoval")
            see("Removed from this phone.")
        }
    }
    func testMismatch() {
        start(2, ["-seed-signin", "1"])
        person()
        tap("Reconnect")
        consent()
        step("Wrong channel") { see("Different Channel") }
    }
    func testSettings() {
        start()
        step("Settings") {
            tap("Settings")
            see("To cast to a TV, use the YouTube app.")
        }
        step("Terms and removal") { scrollTo(button("Delete All Data"), max: 4) }
        step("Delete all") {
            tap("Delete All Data")
            waitFor(find("confirmRemoval"), 5, "Delete confirmation")
        }
        step("Cleared") {
            tap("confirmRemoval")
            see("Who’s Watching?")
            see("Removed from this phone.")
        }
    }
    func testBuildFailures() {
        for (key, message) in [
            ("empty", "No Videos Found"), ("network", "You’re Offline"), ("quota", "Daily Limit Reached"),
        ] {
            start(2, ["-seed-build", key])
            step(key) {
                tap("Blend")
                see(message)
            }
        }
    }
    func testDark() {
        start(3, ["-seed-slow-thumbnails", "YES"])
        step("Group") { usleep(800000) }
        build(true)
        step("Opened") {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open in YouTube,'")).firstMatch.tap()
            tap("Play All in YouTube")
            see("You’ve opened every pick.")
        }
        step("Scrolled picks") {
            for _ in 0..<8 { app.swipeUp(velocity: .fast) }
            check(find("voteToolbar").isHittable, "Persistent voting")
        }
        invite()
        closeSwipe()
        step("Rating") {
            see("Rating Round")
            see("2 of 2 finished", 15)
        }
        step("Draw") {
            tap("Close Rating Round")
            usleep(350000)
        }
        step("Winner") {
            see("Winner")
            see("The coin landed on tails.")
            usleep(400000)
        }
        step("Scores") {
            scrollTo(button("End Voting"), max: 3)
            see("Final Scores")
        }
        step("End alert") {
            tap("End Voting")
            waitFor(app.alerts.firstMatch, 5, "End alert")
        }
        step("Ended") {
            app.alerts.buttons["End Voting"].tap()
            see("Voting has ended")
        }
        step("Back to Picks") {
            tap("Back to Picks")
            waitFor(find("voteToolbar"), 5, "Back")
        }
    }
    func testLight() {
        start(4, ["-seed-light", "YES", "-seed-slow-thumbnails", "YES"])
        step("Light group") { usleep(900000) }
        build(true)
    }
    func testPrivacy() {
        start(3, ["-seed-check-cache", "YES"])
        person()
        step("Private") {
            toggle()
            usleep(500000)
        }
        app.navigationBars.buttons.firstMatch.tap()
        build()
        let reasons = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Why this pick'"))
        check(reasons.firstMatch.label.contains("Matches this group's taste"), "Only generic reasons")
        check(!reasons.firstMatch.label.contains("Sam"), "No hidden name")
        step("Private queue end") {
            for _ in 0..<18 {
                if button("lastPick").exists && button("lastPick").isHittable { break }
                app.swipeUp(velocity: .fast)
            }
            check(button("lastPick").isHittable, "Reached the last pick")
            let stats = button("voteToolbar").value as? String
            mark("Cache: \(stats ?? "none")")
            check(stats == "picks=30 renders=1", "All 30 private picks share one raster")
        }
    }
    func testAccessibility() {
        start(3, ["-seed-accessibility", "YES"])
        step("Large group") {
            usleep(800000)
            check(app.staticTexts["blendRoot"].frame.height > 65, "Accessibility size applied")
        }
        build()
        step("Large row") { app.swipeUp(velocity: .slow) }
        invite()
        step("Large voters") { scrollTo(button("Close Swipe Round"), max: 5) }
    }
    func testGroupChange() {
        start()
        build()
        invite()
        step("Return to Picks") {
            app.navigationBars.buttons.firstMatch.tap()
            waitFor(find("voteToolbar"), 5, "Voting return")
            check(find("voteToolbar").label == "View Voting", "Active vote")
        }
        step("Return to Group") {
            app.navigationBars.buttons.firstMatch.tap()
            waitFor(button("View Voting"), 5, "Return to vote from Group")
        }
        person()
        step("Limit name disclosure") { toggle() }
        app.navigationBars.buttons.firstMatch.tap()
        step("Resume Voting") {
            tap("View Voting")
            see("Swipe Round")
        }
        app.navigationBars.buttons.firstMatch.tap()
        person()
        step("Group changed") {
            tap("Forget This Person")
            tap("confirmRemoval")
            see("Voting ended because the group changed")
            check(!button("View Voting").exists, "Session invalidated")
        }
    }
    func testDuplicateNames() {
        start(2)
        for i in 0..<2 {
            tap("person\(i)")
            tap("Rename")
            let field = find("nameField")
            field.tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: i == 0 ? 3 : 2))
            field.typeText("Evergreen Mountain")
            tap("Save")
            waitFor(find("nameToggle"), 5, "Name saved")
            app.navigationBars.buttons.firstMatch.tap()
        }
        step("Long duplicate names") {
            let second = find("person1")
            check(second.label.contains("Evergreen Mountain (2)"), "Local ordinal")
        }
    }
    func testCancelBuild() {
        start(2, ["-seed-slow-thumbnails", "YES"])
        step("Cancel build") {
            tap("Blend")
            see("Finding recent videos…")
            app.navigationBars.buttons.firstMatch.tap()
            waitFor(button("Add Person"), 5, "Group after Back")
        }
    }
    func testNobody() {
        start(3, ["-seed-vote", "nobody"])
        build()
        invite()
        closeSwipe()
        step("Fresh picks") {
            waitFor(
                app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nobody voted yes.'")).firstMatch, 10,
                "Fresh picks")
        }
        closeSwipe()
        step("No pick") { see("No pick this time") }
    }
    func testDirectWinner() {
        start(2, ["-seed-vote", "outright"])
        build()
        invite()
        closeSwipe()
        step("Outright") {
            see("Winner")
            check(!app.staticTexts["Final Scores"].exists, "No ratings")
        }
    }
}
