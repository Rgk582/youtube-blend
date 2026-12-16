import XCTest
@testable import BlendCore

@MainActor
final class VoteSessionControllerTests: XCTestCase {
    private let watchV1 = "https://www.youtube.com/watch?v=v1"
    private let coin = VoteTiebreak(kind: .coin, face: .heads, options: ["v1", "v2"])

    // MARK: Starting and candidate sets (VC2)

    func testStartShowsTheLinkAndPicks() async {
        let h = VoteHarness(), c = h.controller!
        let start = c.start(queue: VoteHarness.queue(30), generation: 7)
        XCTAssertEqual(c.phase, .starting)
        XCTAssertEqual(c.pendingRequest, .start)
        c.start(queue: VoteHarness.queue(30), generation: 7)
        await start.value
        await h.sleeper.settled()
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertNil(c.pendingRequest)
        XCTAssertEqual(c.linkURL?.absoluteString, "https://vote.ryanhq.me/s/code1")
        XCTAssertEqual(c.items.count, 15)
        XCTAssertEqual(h.log.count("create"), 1, "a second tap is ignored")
    }

    func testStartWithNoPicksDoesNothing() async {
        let h = VoteHarness()
        await h.controller.start(queue: [], generation: 7).value
        XCTAssertEqual(h.controller.phase, .idle)
        XCTAssertEqual(h.log.entries, [])
    }

    func testBothSetsComeFromTheSnapshot() async {
        for count in [1, 12, 15, 16, 29, 30] {
            let h = VoteHarness(), c = h.controller!
            await h.start(count)
            XCTAssertEqual(h.service.sent[0].map(\.rank), Array(1...min(count, 15)), "\(count)")
            XCTAssertEqual(c.freshPickCount, max(0, count - 15), "\(count)")

            await h.close(to: .needsCandidates)
            let expected = count > 15 ? Array(16...count) : []
            XCTAssertEqual(h.service.sent.count, 2, "\(count)")
            XCTAssertEqual(h.service.sent[1].map(\.rank), expected, "\(count)")
            XCTAssertEqual(h.service.sent[1].map(\.id), expected.map { "v\($0)" }, "\(count)")
            XCTAssertEqual(c.phase, count > 15 ? .swipe : .noPick, "\(count)")
            XCTAssertEqual(c.candidateSet, count > 15 ? 2 : 1, "\(count)")
            XCTAssertEqual(h.opened, [], "\(count)")
        }
    }

    func testPicksPastThirtyAreNeverSent() async {
        let h = VoteHarness()
        await h.start(31)
        await h.close(to: .needsCandidates)
        XCTAssertEqual(h.service.sent[1].last?.rank, 30)
    }

    func testFreshPicksArePendingWhileSent() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        let gate = VoteGate()
        h.service.gates["candidates"] = gate
        h.service.afterClose = .needsCandidates
        await c.closeRound().value
        await gate.arrived()
        XCTAssertEqual(c.phase, .needsCandidates)
        XCTAssertEqual(c.pendingRequest, .sendPicks)
        gate.open()
        await h.sleeper.settled()
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertNil(c.pendingRequest)
    }

    func testFailedStartCanBeRetried() async {
        let h = VoteHarness(), c = h.controller!
        h.service.failures["create"] = [.network]
        await c.start(queue: VoteHarness.queue(3), generation: 7).value
        XCTAssertEqual(c.phase, .idle)
        XCTAssertEqual(c.failedRequest, .start)
        await c.retry().value
        await h.sleeper.settled()
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertNil(c.failedRequest)
    }

    func testRateLimitedStartRetriesByItself() async {
        let h = VoteHarness(), c = h.controller!
        h.service.failures["create"] = [.http(status: 429, code: "rate_limited")]
        let start = c.start(queue: VoteHarness.queue(3), generation: 7)
        await h.sleeper.settled()
        XCTAssertEqual(c.phase, .starting)
        XCTAssertEqual(c.connectionProblem, .rateLimited)
        await h.sleeper.release()
        await start.value
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertNil(c.connectionProblem)
    }

    // MARK: Polling (VC1)

    func testPollsEveryTwoSecondsAndShowsVoters() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.view.version += 1
        h.service.view.voters = [Voter(name: "Sam", finished: true)]
        h.service.view.counts = VoteCounts(joined: 1, finished: 1, answered: 1)
        h.service.view.full = true
        await h.tick()
        XCTAssertEqual(c.voters, [Voter(name: "Sam", finished: true)])
        XCTAssertEqual(c.counts, VoteCounts(joined: 1, finished: 1, answered: 1))
        XCTAssertTrue(c.isFull)
        await h.tick()
        XCTAssertEqual(h.log.count("poll"), 3)
        XCTAssertEqual(h.sleeper.durations, Array(repeating: .seconds(2), count: 3))
    }

    func testPollBacksOffAndRecovers() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        let limited = VoteError.http(status: 429, code: "rate_limited")
        h.service.failures["poll"] = [limited, .network, .http(status: 503, code: nil), .badResponse, .network, .network]
        var problems: [VoteSessionController.ConnectionProblem?] = []
        for _ in 0..<6 {
            await h.tick()
            problems.append(c.connectionProblem)
        }
        XCTAssertEqual(problems, [.rateLimited, .offline, .server, .server, .offline, .offline])
        XCTAssertFalse(c.canCloseRound)
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertEqual(c.items.count, 15, "the last confirmed view stays")
        await h.tick()
        XCTAssertNil(c.connectionProblem)
        XCTAssertTrue(c.canCloseRound)
        XCTAssertEqual(h.sleeper.durations.suffix(7), [2, 4, 8, 16, 30, 30, 2].map { .seconds($0) })
    }

    func testNoPollingWhileInactiveAndMaintenanceRunsFirst() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        c.setActive(false)
        await c.loop?.value
        XCTAssertEqual(h.log.count("poll"), 1)

        let gate = VoteGate()
        h.onMaintain = { await gate.pass() }
        c.setActive(true)
        await gate.arrived()
        XCTAssertEqual(h.log.count("poll"), 1, "no poll during maintenance")
        gate.open()
        await h.sleeper.settled()
        XCTAssertEqual(h.log.count("maintain"), 1)
        XCTAssertEqual(h.log.count("poll"), 2)
    }

    func testPollFinishingAfterBackgroundingKeepsTheResultPending() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.move(to: .result)
        let gate = VoteGate()
        h.service.gates["poll"] = gate
        await h.sleeper.release()
        await gate.arrived()
        let loop = c.loop
        c.setActive(false)
        gate.open()
        await loop?.value
        XCTAssertEqual(c.phase, .result)
        XCTAssertEqual(c.winnerStatus, .checking)
        XCTAssertNil(c.result, "an unchecked winner is not shown")
        XCTAssertEqual(h.opened, [])

        await h.foreground()
        XCTAssertEqual(c.winnerStatus, .confirmed)
        XCTAssertEqual(h.opened, [watchV1])
        XCTAssertEqual(h.log.entries.filter { ["maintain", "read", "open"].contains($0) }, ["maintain", "read", "open"])
    }

    func testCreateFinishingWhileInactiveWaitsForTheForeground() async {
        let h = VoteHarness(), c = h.controller!
        let gate = VoteGate()
        h.service.gates["create"] = gate
        let start = c.start(queue: VoteHarness.queue(3), generation: 7)
        await gate.arrived()
        c.setActive(false)
        gate.open()
        await start.value
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertNil(c.loop)
        await h.foreground()
        XCTAssertEqual(h.log.count("maintain"), 1)
        XCTAssertEqual(h.log.count("poll"), 1)
    }

    // MARK: Versions and replaced sessions (VC3)

    func testOlderResponseArrivingLateIsIgnored() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.view.version += 1
        let gate = VoteGate()
        h.service.gates["poll"] = gate
        await h.sleeper.release()
        await gate.arrived()
        let stale = c.loop
        await h.close(to: .rating)
        gate.open()
        await stale?.value
        XCTAssertEqual(c.phase, .rating)
        XCTAssertEqual(c.items.map(\.id), ["v1", "v2"])
    }

    func testResultAfterTheHostEndedIsIgnored() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.move(to: .result)
        let gate = VoteGate()
        h.service.gates["poll"] = gate
        await h.sleeper.release()
        await gate.arrived()
        let loop = c.loop
        await c.endVoting().value
        gate.open()
        await loop?.value
        XCTAssertEqual(c.phase, .ended)
        XCTAssertEqual(c.endReason, .host)
        XCTAssertEqual(h.opened, [])
    }

    func testLateAnswerFromAReplacedSessionIsIgnored() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.move(to: .result)
        let gate = VoteGate()
        h.service.gates["poll"] = gate
        await h.sleeper.release()
        await gate.arrived()
        let old = c.loop
        await c.endVoting().value
        await h.start()
        gate.open()
        await old?.value
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertEqual(c.linkURL?.lastPathComponent, "code2")
        XCTAssertEqual(h.opened, [])
    }

    func testSessionCreatedAfterEndingIsEndedOnTheServer() async {
        let h = VoteHarness(), c = h.controller!
        let gate = VoteGate()
        h.service.gates["create"] = gate
        let start = c.start(queue: VoteHarness.queue(3), generation: 7)
        await gate.arrived()
        c.endVoting()
        gate.open()
        await start.value
        await h.log.wait("end", count: 1)
        XCTAssertEqual(h.service.ended, ["code1"])
        XCTAssertEqual(c.phase, .ended)
        XCTAssertNil(c.linkURL)
    }

    // MARK: Opening the winner (VC4)

    func testWinnerOpensOnceAfterAFreshRead() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        await h.close(to: .result)
        XCTAssertEqual(h.opened, [watchV1])
        XCTAssertEqual(c.winnerStatus, .confirmed)
        XCTAssertEqual(c.result?.winner.id, "v1")
        XCTAssertEqual(h.log.entries.filter { ["close", "read", "open"].contains($0) }, ["close", "read", "open"])

        h.service.view.version += 1
        await h.tick()
        c.setActive(false)
        await h.foreground()
        XCTAssertEqual(h.opened, [watchV1], "a repeated result never opens again")

        let first = await c.openWinner().value, second = await c.openWinner().value
        XCTAssertTrue(first && second)
        XCTAssertEqual(h.opened.count, 3)
    }

    func testFailedOpenIsNotRepeated() async {
        let h = VoteHarness(), c = h.controller!
        h.openSucceeds = false
        await h.start()
        await h.close(to: .result)
        await h.tick()
        XCTAssertEqual(h.opened.count, 1)
        let opened = await c.openWinner().value
        XCTAssertFalse(opened)
    }

    func testWinnerOutsideTheSnapshotOpensNothing() async {
        let h = VoteHarness(), c = h.controller!
        h.service.winner = "intruder"
        await h.start()
        await h.close(to: .result)
        await h.tick()
        XCTAssertEqual(c.winnerStatus, .unverified)
        XCTAssertNil(c.result)
        XCTAssertEqual(c.items, [])
        let opened = await c.openWinner().value
        XCTAssertFalse(opened)
        XCTAssertEqual(h.opened, [])
        await c.endVoting().value
        XCTAssertEqual(h.service.ended, ["code1"])
    }

    func testWinnerWaitsForTheFreshRead() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["read"] = [.network]
        await h.close(to: .result)
        XCTAssertEqual(c.winnerStatus, .checking)
        XCTAssertEqual(c.connectionProblem, .offline)
        XCTAssertEqual(h.opened, [])
        await h.tick()
        XCTAssertEqual(h.opened, [watchV1])
    }

    func testFreshReadSayingEndedOpensNothing() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        let gate = VoteGate()
        h.service.gates["poll"] = gate
        h.service.afterClose = .result
        await c.closeRound().value
        await gate.arrived()
        let loop = c.loop
        h.service.move(to: .ended)
        gate.open()
        await loop?.value
        XCTAssertEqual(c.phase, .ended)
        XCTAssertEqual(c.endReason, .expired)
        XCTAssertEqual(h.opened, [])
    }

    func testTieShowsTheDrawBeforeOpening() async {
        let h = VoteHarness(), c = h.controller!
        h.service.tiebreak = coin
        await h.start()
        await h.close(to: .result)
        XCTAssertEqual(c.winnerStatus, .drawing)
        XCTAssertEqual(c.result?.tiebreak, coin)
        XCTAssertEqual(h.opened, [])
        let draw = await h.sleeper.release()
        XCTAssertEqual(draw, VoteSessionController.drawTime)
        await h.sleeper.settled()
        XCTAssertEqual(c.winnerStatus, .confirmed)
        XCTAssertEqual(h.opened, [watchV1])
        XCTAssertEqual(h.log.count("read"), 2, "checked again after the draw")
    }

    func testDrawInterruptedByBackgroundingRunsAgain() async {
        let h = VoteHarness(), c = h.controller!
        h.service.tiebreak = coin
        await h.start()
        await h.close(to: .result)
        let loop = c.loop
        c.setActive(false)
        await loop?.value
        XCTAssertEqual(c.winnerStatus, .checking)
        XCTAssertEqual(h.opened, [])
        await h.foreground()
        XCTAssertEqual(c.winnerStatus, .drawing)
        await h.tick()
        XCTAssertEqual(h.opened, [watchV1])
    }

    func testGroupChangeDuringTheDrawOpensNothing() async {
        let h = VoteHarness(), c = h.controller!
        h.service.tiebreak = coin
        await h.start()
        await h.close(to: .result)
        h.generation += 1
        h.groupChanged()
        await h.until { c.phase == .ended }
        XCTAssertEqual(c.endReason, .groupChanged)
        XCTAssertNil(c.result)
        XCTAssertEqual(h.opened, [])
    }

    func testExpiryWhileInactiveDiscardsAPendingResult() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        c.setActive(false)
        h.service.move(to: .result)
        h.clock.advance(86_400)
        c.setActive(true)
        await h.until { c.phase == .ended }
        XCTAssertEqual(c.endReason, .expired)
        XCTAssertNil(c.linkURL)
        XCTAssertEqual(h.opened, [])
        XCTAssertEqual(h.log.count("poll"), 1, "nothing is read after expiry")
        XCTAssertEqual(h.log.count("end"), 0)
    }

    func testManualOpenChecksExpiryAndGroup() async {
        for expire in [true, false] {
            let h = VoteHarness(), c = h.controller!
            await h.start()
            await h.close(to: .result)
            if expire { h.clock.advance(86_400) } else { h.ready = 1 }
            let opened = await c.openWinner().value
            XCTAssertFalse(opened)
            XCTAssertEqual(h.opened.count, 1)
            XCTAssertEqual(c.endReason, expire ? .expired : .groupChanged)
        }
    }

    // MARK: Group changes (VC5)

    func testGroupChangeEndsTheVoteInEveryPhase() async {
        for phase in [VotePhase.swipe, .rating, .result, .noPick] {
            for membersLeft in [1, 2] {
                let h = VoteHarness(), c = h.controller!
                await h.start()
                if phase != .swipe { await h.close(to: phase) }
                let opened = h.opened
                h.ready = membersLeft
                if membersLeft == 2 { h.generation += 1 }
                h.groupChanged()
                await h.until { c.phase == .ended }
                await h.log.wait("end", count: 1)
                XCTAssertEqual(c.endReason, .groupChanged, "\(phase)")
                XCTAssertEqual(h.service.ended, ["code1"], "\(phase)")
                XCTAssertNil(c.linkURL)
                XCTAssertEqual(c.freshPickCount, 0, "the snapshot is dropped")
                XCTAssertEqual(h.opened, opened, "\(phase)")
            }
        }
    }

    func testGroupChangeWhileFreshPicksAreRateLimitedSendsNothing() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["candidates"] = [.http(status: 429, code: "rate_limited")]
        await h.close(to: .needsCandidates)
        XCTAssertEqual(c.connectionProblem, .rateLimited)
        h.ready = 1
        await h.sleeper.release()
        await h.until { c.phase == .ended }
        XCTAssertEqual(c.endReason, .groupChanged)
        XCTAssertEqual(h.service.sent.count, 1)
    }

    func testGroupChangeBeforeOrDuringCreation() async {
        let before = VoteHarness()
        await before.controller.start(queue: VoteHarness.queue(3), generation: 6).value
        XCTAssertEqual(before.controller.endReason, .groupChanged)
        XCTAssertEqual(before.log.count("create"), 0)

        let h = VoteHarness(), c = h.controller!
        let gate = VoteGate()
        h.service.gates["create"] = gate
        let start = c.start(queue: VoteHarness.queue(3), generation: 7)
        await gate.arrived()
        h.ready = 1
        h.groupChanged()
        await h.until { c.phase == .ended }
        gate.open()
        await start.value
        await h.log.wait("end", count: 1)
        XCTAssertEqual(c.endReason, .groupChanged)
        XCTAssertEqual(h.service.ended, ["code1"])
    }

    func testNameSwitchKeepsTheVote() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        let checks = h.log.count("ready")
        h.groupChanged()
        await h.log.wait("ready", count: checks + 1)
        await h.tick()
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertEqual(h.log.count("end"), 0)
    }

    func testMaintenanceThatChangesTheGroupBeatsAWaitingResult() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        c.setActive(false)
        h.service.move(to: .result)
        h.onMaintain = { [unowned h] in h.ready = 1 }
        c.setActive(true)
        await h.until { c.phase == .ended }
        XCTAssertEqual(c.endReason, .groupChanged)
        XCTAssertEqual(h.log.count("poll"), 1)
        XCTAssertEqual(h.opened, [])
    }

    func testGenerationBumpWithoutASignalIsCaughtByTheNextPoll() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.generation += 1
        await h.sleeper.release()
        await h.until { c.phase == .ended }
        XCTAssertEqual(c.endReason, .groupChanged)
    }

    // MARK: Closing rounds

    func testCloseIsPendingUntilAcknowledged() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        let gate = VoteGate()
        h.service.gates["close"] = gate
        let close = c.closeRound()
        XCTAssertEqual(c.pendingRequest, .closeRound)
        XCTAssertFalse(c.canCloseRound)
        await c.closeRound().value
        await gate.arrived()
        gate.open()
        await close.value
        XCTAssertEqual(c.phase, .rating)
        XCTAssertNil(c.pendingRequest)
        XCTAssertEqual(h.service.closedRounds, [1])
    }

    func testCloseWithNoAnswersIsRefused() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["close"] = [.http(status: 409, code: "no_answers")]
        await c.closeRound().value
        XCTAssertTrue(c.closeRefused)
        XCTAssertNil(c.failedRequest)
        XCTAssertEqual(c.phase, .swipe)
        h.service.view.version += 1
        h.service.view.counts = VoteCounts(joined: 1, finished: 0, answered: 1)
        await h.tick()
        XCTAssertFalse(c.closeRefused)
    }

    func testRetriedCloseReadsStateAndNeverClosesTheNextRound() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["close"] = [.network]
        await c.closeRound().value
        XCTAssertEqual(c.failedRequest, .closeRound)
        h.service.move(to: .rating)
        await c.retry().value
        XCTAssertEqual(c.phase, .rating)
        XCTAssertNil(c.failedRequest)
        XCTAssertEqual(h.service.closedRounds, [], "the round had already moved on")
    }

    func testRetriedCloseRepeatsForTheSameRound() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["close"] = [.http(status: 503, code: nil)]
        await c.closeRound().value
        await c.retry().value
        XCTAssertEqual(h.service.closedRounds, [1])
        XCTAssertEqual(c.phase, .rating)
    }

    func testRateLimitedCloseRecovers() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["close"] = [.http(status: 429, code: "rate_limited")]
        let close = c.closeRound()
        await h.until { c.connectionProblem == .rateLimited }
        XCTAssertEqual(c.pendingRequest, .closeRound)
        // The poll was asleep first, then the close.
        await h.sleeper.sleepers(2)
        await h.sleeper.release()
        await h.sleeper.release()
        await close.value
        XCTAssertEqual(c.phase, .rating)
        XCTAssertNil(c.connectionProblem)
        XCTAssertEqual(h.service.closedRounds, [1])
    }

    func testFailedFreshPicksWaitForRetry() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["candidates"] = [.network]
        await h.close(to: .needsCandidates)
        XCTAssertEqual(c.failedRequest, .sendPicks)
        await h.tick()
        XCTAssertEqual(h.log.count("candidates"), 1)
        c.retry()
        await h.sleeper.settled()
        XCTAssertEqual(c.phase, .swipe)
        XCTAssertNil(c.failedRequest)
        XCTAssertEqual(h.service.sent[1].count, 15)
    }

    // MARK: Ending

    func testEndStopsAtOnceAndRetriesInTheBackground() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        h.service.failures["end"] = [.network, .http(status: 500, code: nil)]
        let end = c.endVoting()
        XCTAssertEqual(c.phase, .ended)
        XCTAssertEqual(c.endReason, .host)
        XCTAssertEqual(c.pendingRequest, .endVoting)
        XCTAssertNil(c.linkURL)
        let first = await h.sleeper.release(), second = await h.sleeper.release()
        await end.value
        XCTAssertEqual([first, second], [.seconds(2), .seconds(4)])
        XCTAssertNil(c.pendingRequest)
        XCTAssertNil(c.failedRequest)
        XCTAssertEqual(h.service.ended, ["code1"])
    }

    func testEndGivesUpAfterABoundedNumberOfTries() async {
        let h = VoteHarness(), c = h.controller!
        await h.start()
        let attempts = VoteSessionController.endAttempts
        h.service.failures["end"] = Array(repeating: .network, count: attempts)
        let end = c.endVoting()
        for _ in 1..<attempts { await h.sleeper.release() }
        await end.value
        XCTAssertEqual(h.log.count("end"), attempts)
        XCTAssertNil(c.pendingRequest)
        XCTAssertEqual(c.failedRequest, .endVoting)
        await c.retry().value
        XCTAssertNil(c.failedRequest)
        XCTAssertEqual(h.service.ended, ["code1"])
    }

    func testSessionGoneFromTheServerEnds() async {
        for error in [VoteError.http(status: 404, code: "not_found"), .http(status: 401, code: "bad_key")] {
            let h = VoteHarness(), c = h.controller!
            await h.start()
            h.service.failures["poll"] = [error]
            await h.sleeper.release()
            await h.until { c.phase == .ended }
            XCTAssertEqual(c.endReason, .expired)
            XCTAssertEqual(h.log.count("end"), 0)
        }
    }
}
