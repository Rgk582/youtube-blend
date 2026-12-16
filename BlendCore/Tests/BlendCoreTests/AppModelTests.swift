import XCTest
@testable import BlendCore

@MainActor private final class AppHarness {
    let google = FakeGoogle()
    let clock = TestClock()
    let sleeper = VoteSleeper()
    let votes = FakeVoteService(log: VoteLog(), expiresAt: Fixture.now + 86_400)
    var links: [String] = []
    var opens: @MainActor (String) -> Bool = { _ in true }
    private(set) var model: AppModel!

    init() {
        model = AppModel(auth: google, api: google, secrets: MemorySecrets(), voteService: votes,
                         directory: Phone.newDirectory(), region: "US", clock: clock,
                         sleep: { [sleeper] in await sleeper.sleep($0) },
                         openURL: { [unowned self] url in
                             links.append(url.absoluteString)
                             return opens(url.absoluteString)
                         })
    }

    @discardableResult
    func add(_ name: String) async throws -> PersonID {
        await google.set { $0.channel = name }
        return try await model.add(name: name) { _ in true }.id
    }

    /// A phone with these people, started, with picks on screen.
    static func withPicks(_ names: String...) async throws -> (AppHarness, [PersonID]) {
        let h = AppHarness()
        await h.google.set { $0.sharesChannel = true }
        var ids: [PersonID] = []
        for name in names { ids.append(try await h.add(name)) }
        await h.model.start()
        await h.model.build().value
        XCTAssertFalse(h.model.picks.isEmpty)
        return (h, ids)
    }

    var reasons: String { model.picks.map(\.explanation).joined(separator: "\n") }
}

@MainActor final class AppModelTests: XCTestCase {
    // MARK: Building

    func testBuildNeedsTwoReadyPeople() async throws {
        let h = AppHarness()
        await h.model.start()
        XCTAssertTrue(h.model.isLoaded)
        try await h.add("sam")
        await h.model.build().value
        XCTAssertEqual(h.model.buildState, .needsMembers)
        assertEqual(await h.google.count(.uploads), 0)
    }

    func testBuildFailuresKeepValidPicks() async throws {
        let (h, _) = try await AppHarness.withPicks("sam", "jo")
        let picks = h.model.picks
        for (error, failure) in [(APIError.network, AppModel.BuildFailure.network), (.quotaExceeded, .quota), (.server(500), .other)] {
            await h.google.set { $0.uploadsError = error }
            await h.model.build().value
            XCTAssertEqual(h.model.buildState, .failed(failure))
            XCTAssertEqual(h.model.picks, picks)
        }
        await h.google.set { $0.uploadsError = nil; $0.hasUploads = false }
        await h.model.build().value
        XCTAssertEqual(h.model.buildState, .empty)
        XCTAssertTrue(h.model.picks.isEmpty)
    }

    func testARefusedSignInFallsBackToTheNextPerson() async throws {
        let (h, _) = try await AppHarness.withPicks("sam", "jo")
        let before = await h.google.count(.uploads)
        await h.google.set { $0.refusedAccount = "sam" }
        await h.model.build().value
        XCTAssertEqual(h.model.buildState, .idle)
        assertEqual(await h.google.count(.uploads), before + 2)
    }

    func testCancelledBuildIsIgnored() async throws {
        let h = AppHarness()
        try await h.add("sam")
        try await h.add("jo")
        await h.google.hold(.uploads)
        let build = h.model.build()
        await h.google.untilHeld(.uploads)
        XCTAssertEqual(h.model.buildState, .running(.findingVideos))
        h.model.cancelBuild()
        await h.google.release(.uploads)
        await build.value
        XCTAssertEqual(h.model.buildState, .idle)
        XCTAssertTrue(h.model.picks.isEmpty)
    }

    func testSomeoneLeavingDuringABuildIsNotInTheResult() async throws {
        let h = AppHarness()
        for name in ["sam", "jo"] { try await h.add(name) }
        let lee = try await h.add("lee")
        await h.model.start()
        await h.google.hold(.uploads)
        let build = h.model.build()
        await h.google.untilHeld(.uploads)
        await h.model.forget(lee)
        await h.google.release(.uploads)
        await build.value
        XCTAssertFalse(h.model.picks.isEmpty)
        XCTAssertTrue(h.model.picks.allSatisfy { $0.affinities.count == 2 && $0.affinities[lee] == nil })
    }

    // MARK: Group changes

    func testForgettingSomeoneReplacesPicksAndEndsTheVote() async throws {
        let (h, ids) = try await AppHarness.withPicks("sam", "jo", "lee")
        await h.model.open(h.model.picks[0].id)
        await h.model.startVoting()
        await observed { h.model.vote.phase == .swipe }
        await h.google.hold(.uploads)

        await h.model.forget(ids[2])
        XCTAssertFalse(h.model.people.contains { $0.id == ids[2] })
        XCTAssertTrue(h.model.picks.isEmpty, "Old picks must be gone before the confirmation closes (D3)")

        await h.google.untilHeld(.uploads)
        await h.google.release(.uploads)
        await observed { !h.model.picks.isEmpty }
        XCTAssertTrue(h.model.picksFollowGroupChange)
        XCTAssertFalse(h.reasons.contains("lee"))
        XCTAssertTrue(h.model.picks.allSatisfy { $0.affinities[ids[2]] == nil })
        XCTAssertEqual(h.model.opened.count, 1, "Opened marks survive")
        await observed { h.model.vote.phase == .ended }
        XCTAssertEqual(h.model.vote.endReason, .groupChanged)
    }

    func testFewerThanTwoClearsThePicks() async throws {
        let (h, _) = try await AppHarness.withPicks("sam", "jo")
        await h.model.deleteAll()
        XCTAssertTrue(h.model.people.isEmpty)
        await observed { h.model.buildState == .needsMembers }
        XCTAssertTrue(h.model.picks.isEmpty)
    }

    func testNameSwitchAndRenameOnlyRewriteReasons() async throws {
        let (h, ids) = try await AppHarness.withPicks("sam", "jo")
        XCTAssertTrue(h.reasons.contains("sam and jo both follow"))
        await h.model.startVoting()
        await observed { h.model.vote.phase == .swipe }
        let order = h.model.picks.map(\.id)

        await h.model.rename(ids[0], to: "Samantha")
        XCTAssertTrue(h.reasons.contains("Samantha and jo both follow"))
        try await h.model.setShowName(false, for: ids[1])
        XCTAssertEqual(Set(h.model.picks.map(\.explanation)), [Explanation.fallback])
        XCTAssertTrue(h.model.picks.allSatisfy(\.named.isEmpty))

        XCTAssertEqual(h.model.picks.map(\.id), order)
        XCTAssertEqual(h.model.vote.phase, .swipe)
    }

    func testExpiryWhileAwayIsAppliedOnReturn() async throws {
        let (h, ids) = try await AppHarness.withPicks("sam", "jo", "lee")
        h.model.setActive(false)
        h.clock.advance(days: 31)
        await h.google.invalidate("lee")
        h.model.setActive(true)
        await observed { h.model.people.first { $0.id == ids[2] }?.state == .needsSignIn }
        await observed { !h.model.picks.isEmpty && h.model.members.count == 2 && h.model.buildState == .idle }
        XCTAssertTrue(h.model.picks.allSatisfy { $0.affinities[ids[2]] == nil })
    }

    // MARK: Removal and sign-in

    func testForgetDoesNotWaitForGoogle() async throws {
        let (h, ids) = try await AppHarness.withPicks("sam", "jo", "lee")
        await h.google.hold(.revoke)
        await h.model.forget(ids[0])
        XCTAssertEqual(h.model.people.map(\.id), [ids[1], ids[2]])
        XCTAssertEqual(h.model.removalNotice, .removed)
        await h.google.set { $0.offline = true }
        await h.google.untilHeld(.revoke)
        await h.google.release(.revoke)
        await observed { h.model.removalNotice == .pending }
        h.model.dismissRemovalNotice()
        XCTAssertNil(h.model.removalNotice)
    }

    func testSignInReportsItsSteps() async throws {
        let h = AppHarness()
        await h.google.hold(.signIn)
        await h.google.hold(.snapshot)
        let adding = Task { try await h.add("sam") }
        await h.google.untilHeld(.signIn)
        XCTAssertEqual(h.model.signInStep, .waitingForGoogle)
        await h.google.release(.signIn)
        await h.google.untilHeld(.snapshot)
        XCTAssertEqual(h.model.signInStep, .makingSummary)
        await h.google.release(.snapshot)
        _ = try await adding.value
        XCTAssertNil(h.model.signInStep)
        XCTAssertEqual(h.model.people.map(\.typedName), ["sam"])
    }

    // MARK: Opening

    func testPlayAllSendsThePlaylistFromTheFirstUnopenedPick() async throws {
        let (h, _) = try await AppHarness.withPicks("sam", "jo")
        let ids = h.model.picks.map(\.id)
        await h.model.open(ids[0])
        await h.model.playAll()
        XCTAssertEqual(h.links, ["https://www.youtube.com/watch?v=\(ids[0])",
                                 "https://www.youtube.com/watch_videos?video_ids=" + ids.dropFirst().joined(separator: ",")])
        XCTAssertNil(h.model.nextPick)
        await h.model.playAll()
        await h.model.open("gone")
        XCTAssertEqual(h.links.count, 2)
    }

    func testAFailedPlaylistOpensOneAtATime() async throws {
        let (h, _) = try await AppHarness.withPicks("sam", "jo")
        let ids = h.model.picks.map(\.id)
        h.opens = { !$0.contains("watch_videos") }
        await h.model.playAll()
        XCTAssertTrue(h.model.playsOneAtATime)
        XCTAssertEqual(h.model.opened, [ids[0]])
        await h.model.playAll()
        XCTAssertEqual(h.model.opened, [ids[0], ids[1]])
        h.opens = { _ in false }
        await h.model.playAll()
        XCTAssertEqual(h.model.failedToOpen, ids[2])
        XCTAssertEqual(h.model.nextPick?.id, ids[2])
        XCTAssertEqual(h.links.filter { $0.contains("watch_videos") }.count, 1)
    }

    // MARK: Seeded mode

    private func seeded(_ seed: Seed) async -> AppModel {
        let model = seed.makeModel(sleep: { _ in try? await Task.sleep(for: .milliseconds(1)) })
        await seed.addPeople(to: model)
        await model.start()
        return model
    }

    func testSeededRunFromPeopleToWinner() async throws {
        let model = await seeded(Seed(people: 3))
        XCTAssertEqual(model.people.map(\.displayName), ["Sam", "Jo", "Lee"])
        let ana = try await model.add(name: "Ana") { _ in false }
        XCTAssertEqual(ana.channel?.title, "Ana")
        await model.build().value
        XCTAssertGreaterThan(model.picks.count, 15)
        XCTAssertTrue(model.picks.allSatisfy { $0.id.count == 11 })
        XCTAssertTrue(model.picks.contains { $0.explanation.contains("Sam") })

        await model.startVoting()
        await observed { model.vote.counts.finished == 2 }
        model.vote.closeRound()
        await observed { model.vote.phase == .rating && model.vote.counts.finished == 2 }
        model.vote.closeRound()
        await observed { model.vote.winnerStatus == .confirmed }
        let winner = try XCTUnwrap(model.vote.result?.winner.id)
        await observed { model.opened.contains(winner) }
        await model.vote.endVoting().value
        XCTAssertEqual(model.vote.phase, .ended)
    }

    func testSeededVoteWithNoWinnerAndBuildFailures() async throws {
        let model = await seeded(Seed(people: 2, vote: .nobody))
        await model.build().value
        await model.startVoting()
        await observed { model.vote.counts.finished == 2 }
        model.vote.closeRound()
        await observed { model.vote.phase == .noPick || (model.vote.candidateSet == 2 && model.vote.counts.finished == 2) }
        if model.vote.phase != .noPick { model.vote.closeRound() }
        await observed { model.vote.phase == .noPick }

        for (build, state) in [(Seed.Build.network, AppModel.BuildState.failed(.network)), (.quota, .failed(.quota)), (.empty, .empty)] {
            let model = await seeded(Seed(people: 2, build: build))
            await model.build().value
            XCTAssertEqual(model.buildState, state)
        }
    }

    func testSeedReadsLaunchArguments() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "seed-test"))
        defer { defaults.removePersistentDomain(forName: "seed-test") }
        defaults.removePersistentDomain(forName: "seed-test")
        XCTAssertNil(Seed(defaults))
        defaults.set("2", forKey: "seed-people")
        defaults.set("0", forKey: "seed-signin")
        defaults.set("quota", forKey: "seed-build")
        let seed = try XCTUnwrap(Seed(defaults))
        XCTAssertEqual([seed.people, seed.signIn], [2, 0])
        XCTAssertEqual(seed.build, .quota)
        XCTAssertEqual(seed.vote, .tie)
    }
}

extension AppModelTests {
    func testGeminiFullQueueAndVoting() async throws {
        let model = await seeded(Seed(people: 3))
        await model.build().value
        let original = model.picks
        let prompt = try XCTUnwrap(model.geminiPrompt)
        XCTAssertTrue(prompt.contains("astronomy"))
        let reply = """
        https://youtu.be/seed-05-155 | ABC | discovery
        https://youtu.be/seed-05-156 | AB | same channel
        https://youtu.be/seed-99-159 | A | missing
        """
        let count = try await model.importGemini(reply, prompt: prompt)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.picks.count, 30)
        XCTAssertEqual(Array(model.picks.dropFirst()), Array(original.prefix(29)))
        let first = try XCTUnwrap(model.picks.first)
        XCTAssertEqual(first.video.channelID, "UC-5")
        await model.startVoting()
        await observed { model.vote.counts.finished == 2 }
        XCTAssertTrue(model.vote.items.contains { $0.id == first.id })
        await model.vote.endVoting().value
    }

    func testGeminiParserLimitsAndHosts() {
        let reply = """
        ```
        https://www.youtube.com/watch?v=Ab_12345-67&t=3 | A, B | ignored
        https://youtu.be/12345678901 | b | ignored
        https://youtube.com.evil/watch?v=abcdefghijk | AB | bad host
        https://youtu.be/abcdefghijk | C | bad member
        https://youtu.be/short | A | bad id
        ```
        """
        XCTAssertEqual(Gemini.parse(reply, count: 2), ["Ab_12345-67": [0, 1], "12345678901": [1]])
        XCTAssertTrue(Gemini.parse(String(repeating: reply, count: 200), count: 2).isEmpty)
        let many = (10000000000...10000000030).map { "https://youtu.be/\($0) | AB" }.joined(separator: "\n")
        XCTAssertEqual(Gemini.parse(many, count: 2).count, 15)
    }

    func testGeminiImportPrivacyAndRepeats() async throws {
        let (h, ids) = try await AppHarness.withPicks("account1", "account2")
        let model = try XCTUnwrap(h.model)
        await model.rename(ids[0], to: "Alice")
        let prompt = try XCTUnwrap(model.geminiPrompt)
        XCTAssertFalse(prompt.contains("Alice"))
        XCTAssertTrue(prompt.contains("last 12 months"))
        let reply = "https://youtu.be/abcdefghijk | AB | untrusted text"
        let count = try await model.importGemini(reply, prompt: prompt)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.picks.first?.id, "abcdefghijk")
        XCTAssertEqual(model.picks.first?.named, ids)
        XCTAssertFalse(h.reasons.contains("untrusted"))
        try await model.setShowName(false, for: ids[1])
        XCTAssertTrue(model.picks.allSatisfy { $0.named.isEmpty })
        let next = try XCTUnwrap(model.geminiPrompt)
        XCTAssertTrue(next.contains("abcdefghijk"))
        do {
            _ = try await model.importGemini(reply, prompt: next)
            XCTFail("Duplicate accepted")
        } catch AppModel.ImportError.noNewVideos {}
        await model.startVoting()
        XCTAssertNil(model.geminiPrompt)
    }
}
