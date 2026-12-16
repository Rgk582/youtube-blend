import XCTest
@testable import BlendCore

/// Forget, Delete all, revocation and duplicate cleanup (D rules).
final class PeopleDeletionTests: XCTestCase {
    private let pending = RevocationNotice(kind: .pending)
    private let manual = RevocationNotice(kind: .removeManually)

    private func assertNoTrace(_ phone: Phone, file: StaticString = #filePath, line: UInt = #line) async {
        assertEqual(await phone.store.accounts(), [], file: file, line: line)
        assertEqual(phone.secrets.tokens, [], file: file, line: line)
        let files = phone.fileContents()
        XCTAssertEqual(files.keys.filter { $0 != "people.json" }, [], file: file, line: line)
        XCTAssertFalse(files.values.contains { $0.contains("UC-") }, file: file, line: line)
    }

    func testForgetRevokesAndLeavesNothing() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        let token = phone.token(sam.id)
        assertNil(await phone.store.forget(sam.id))
        await assertNoTrace(phone)
        assertEqual(phone.secrets.all, [:])
        assertFalse(await phone.google.isValid(token))
    }

    func testD2ForgetDuringInFlightRefresh() async throws {
        for point in [FakeGoogle.Point.refresh, .snapshot] {
            let phone = Phone()
            let sam = try await phone.add("sam")
            phone.clock.advance(days: 26)
            await phone.google.set { $0.rotates = true }
            await phone.google.hold(point)
            let maintenance = Task { await phone.store.maintain() }
            await phone.google.untilHeld(point)
            assertNil(await phone.store.forget(sam.id))
            await phone.google.release(point)
            await maintenance.value
            await assertNoTrace(phone)
            assertEqual(phone.secrets.all, [:])
        }
    }

    func testD2ForgetDuringReconnect() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.google.hold(.signIn)
        let reconnect = Task { try await phone.reconnect(sam.id, as: "sam") }
        await phone.google.untilHeld(.signIn)
        assertEqual(await phone.store.forget(sam.id), pending, "No revocation is sent while a sign-in is open")
        await phone.google.release(.signIn)
        await assertThrows(.auth(.cancelled)) { _ = try await reconnect.value }
        await phone.store.maintain()
        await assertNoTrace(phone)
        assertEqual(await phone.google.valid, [:])
    }

    func testD3DeletionIsVisibleBeforeRevocationFinishes() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        try await phone.add("jo")
        try await phone.add("lee")
        let changes = await phone.store.changes()
        await phone.google.hold(.revoke)
        let forget = Task { await phone.store.forget(sam.id) }
        var events = changes.makeAsyncIterator()
        let event: Void? = await events.next()
        XCTAssertNotNil(event)
        assertEqual(await phone.store.members().map(\.displayName), ["jo", "lee"])
        await phone.google.release(.revoke)
        assertNil(await forget.value)
    }

    func testDeleteAllWithOpenQueueFiresOnEveryStream() async throws {
        let phone = Phone()
        try await phone.add("sam")
        try await phone.add("jo")
        var queue = await phone.store.changes().makeAsyncIterator(), vote = await phone.store.changes().makeAsyncIterator()
        assertNil(await phone.store.deleteAll())
        let a: Void? = await queue.next(), b: Void? = await vote.next()
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)
        assertEqual(await phone.store.members(), [])
        await assertNoTrace(phone)
        assertEqual(await phone.google.valid, [:])
    }

    func testD4ForgetOfflineIsRetriedAtNextLaunch() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.offline(true)
        assertEqual(await phone.store.forget(sam.id), pending)
        await assertNoTrace(phone)
        assertEqual(phone.secrets.pendingCount, 1)
        await phone.offline(false)
        phone.restart()
        await phone.store.maintain()
        assertEqual(phone.secrets.all, [:])
        assertEqual(await phone.google.valid, [:])
        assertNil(await phone.store.takeNotice())
    }

    func testD4RejectedRevocationAsksForManualRemoval() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.google.set { $0.revokeMode = .rejected }
        assertEqual(await phone.store.forget(sam.id), manual)
        assertEqual(phone.secrets.all, [:])
        assertNil(await phone.store.takeNotice(), "The same removal is not reported twice")
    }

    func testD4LostSuccessResponseEndsAsAlreadyInvalid() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.google.set { $0.revokeMode = .losesResponse }
        assertEqual(await phone.store.forget(sam.id), pending)
        await phone.store.maintain()
        assertEqual(phone.secrets.all, [:])
        assertEqual(await phone.google.count(.revoke), 2)
        assertNil(await phone.store.takeNotice())
    }

    func testD4IDDeadlineIsSevenDaysOrChannelExpiry() async throws {
        for (age, kept) in [(0.0, 7.0), (29.0, 1.0)] {
            let phone = Phone()
            let sam = try await phone.add("sam")
            phone.clock.advance(days: age)
            await phone.offline(true)
            _ = await phone.store.forget(sam.id)
            phone.clock.advance(days: kept - 0.01)
            await phone.store.maintain()
            assertEqual(phone.secrets.pendingCount, 1)
            phone.clock.advance(days: 0.02)
            phone.restart()
            let sent = await phone.google.count(.revoke)
            await phone.store.maintain()
            assertEqual(phone.secrets.all, [:])
            assertEqual(await phone.google.count(.revoke), sent, "Nothing is sent after the deadline")
            assertEqual(await phone.store.takeNotice(), manual)
            assertNil(await phone.store.takeNotice())
        }
    }

    func testD5ForgetOfflineThenReaddAtOnceKeepsNewGrant() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.google.hold(.signIn)
        await phone.offline(true)
        _ = await phone.store.forget(sam.id)
        let add = Task { try await phone.add("sam") }
        await phone.google.untilHeld(.signIn)
        assertEqual(await phone.google.count(.revoke), 2, "Once at Forget, once before the sign-in")
        await phone.offline(false)
        await phone.store.maintain()
        assertEqual(await phone.google.count(.revoke), 2, "Maintenance during a sign-in sends nothing")
        await phone.google.release(.signIn)
        let again = try await add.value
        assertEqual(phone.secrets.pendingCount, 0)
        await phone.store.maintain()
        assertEqual(await phone.google.count(.revoke), 2)
        assertTrue(await phone.google.isValid(phone.token(again.id)))
    }

    func testD5SignInWaitsForRevocationAlreadyInFlight() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.google.hold(.revoke)
        let forget = Task { await phone.store.forget(sam.id) }
        await phone.google.untilHeld(.revoke)
        let add = Task { try await phone.add("sam") }
        for _ in 0..<200 { await Task.yield() }
        assertEqual(await phone.google.count(.signIn), 1)
        await phone.google.release(.revoke)
        assertNil(await forget.value)
        let again = try await add.value
        assertTrue(await phone.google.isValid(phone.token(again.id)))
    }

    func testD5InterruptedReaddNeverRevokesNewGrant() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.offline(true)
        _ = await phone.store.forget(sam.id)
        await phone.google.hold(.signIn)
        let points = try await phone.crashPoints {
            let add = Task { try await phone.add("sam") }
            await phone.google.untilHeld(.signIn)
            await phone.offline(false)
            await phone.google.release(.signIn)
            _ = try await add.value
        }
        var committed = 0
        for point in points {
            let after = Phone(directory: point.directory, secrets: MemorySecrets(point.secrets), clock: phone.clock, google: phone.google)
            guard let record = await after.store.accounts().first else { continue }
            committed += 1
            await after.store.maintain()
            assertEqual(after.secrets.pendingCount, 0)
            assertTrue(await after.google.isValid(after.token(record.id)))
        }
        XCTAssertGreaterThan(committed, 0)
    }

    func testD5ForgetOfflineDayBeforeExpiryThenReaddAfterDeadline() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 29)
        await phone.offline(true)
        _ = await phone.store.forget(sam.id)
        phone.clock.advance(days: 1.5)
        await phone.offline(false)
        let sent = await phone.google.count(.revoke)
        let again = try await phone.add("sam")
        assertEqual(await phone.google.count(.revoke), sent)
        assertEqual(phone.secrets.pendingCount, 0)
        assertEqual(await phone.store.accounts().map(\.id), [again.id])
        assertTrue(await phone.google.isValid(phone.token(again.id)))
    }

    func testD1aOfflineForgetAndDeleteAllWithExpiredChannel() async throws {
        for all in [false, true] {
            let phone = Phone()
            let sam = try await phone.add("sam")
            phone.clock.advance(days: 31)
            await phone.offline(true)
            let sent = await phone.google.count(.revoke)
            let notice = all ? await phone.store.deleteAll() : await phone.store.forget(sam.id)
            assertEqual(notice, manual)
            assertEqual(phone.secrets.all, [:])
            await assertNoTrace(phone)
            await phone.offline(false)
            phone.restart()
            await phone.store.maintain()
            assertEqual(await phone.google.count(.revoke), sent + 1, "One attempt only")
        }
    }

    func testD1aInterruptedAttemptDeletesTokenAndNeverRepeats() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 31)
        let points = try await phone.crashPoints { assertNil(await phone.store.forget(sam.id)) }
        for point in points.dropFirst() {
            let google = FakeGoogle()
            let after = Phone(directory: point.directory, secrets: MemorySecrets(point.secrets), clock: phone.clock, google: google)
            await after.store.maintain()
            guard await after.store.accounts().isEmpty else { continue }
            assertEqual(after.secrets.all, [:])
            assertTrue(await google.count(.revoke) <= 1)
            let sent = await google.count(.revoke)
            await after.store.maintain()
            assertEqual(await google.count(.revoke), sent)
        }
    }

    func testD6InterruptedForgetAndDeleteAllFinishAfterRestart() async throws {
        for all in [false, true] {
            let phone = Phone()
            let sam = try await phone.add("sam")
            if all {
                try await phone.add("jo")
                try await phone.add("lee")
            }
            await phone.offline(true)
            let points = try await phone.crashPoints {
                _ = all ? await phone.store.deleteAll() : await phone.store.forget(sam.id)
            }
            XCTAssertGreaterThanOrEqual(points.count, all ? 13 : 5, "The operation, then four writes per person")
            for (index, point) in points.enumerated() {
                let google = FakeGoogle()
                let after = Phone(directory: point.directory, secrets: MemorySecrets(point.secrets), clock: phone.clock, google: google)
                // Reading accounts is enough to finish the local steps.
                await assertNoTrace(after)
                assertEqual(after.secrets.pendingCount, all ? 3 : 1, "Crash point \(index)")
                await after.store.maintain()
                assertEqual(after.secrets.all, [:])
                assertEqual(await google.count(.refresh), 0)
                assertEqual(await google.count(.revoke), all ? 3 : 1)
            }
        }
    }

    func testD6FailedKeychainStepIsRetriedAndPersonStaysHidden() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.secrets.fail([.write])
        assertEqual(await phone.store.forget(sam.id), pending)
        assertEqual(await phone.store.accounts(), [])
        assertNil(await phone.store.profile(for: sam.id))
        phone.secrets.fail([])
        phone.restart()
        await phone.store.maintain()
        await assertNoTrace(phone)
        assertEqual(await phone.google.valid, [:])
    }

    func testI6InterruptedDuplicateCleanupKeepsSurvivorAuthorized() async throws {
        let phone = Phone()
        try await phone.add("sam", as: "Old")
        phone.clock.advance(days: 31)
        let new = try await phone.add("sam", as: "New")
        let points = try await phone.crashPoints { await phone.store.maintain() }
        XCTAssertGreaterThanOrEqual(points.count, 3)
        for point in points {
            let after = Phone(directory: point.directory, secrets: MemorySecrets(point.secrets), clock: phone.clock, google: phone.google)
            await after.store.maintain()
            assertEqual(await after.store.accounts().map(\.id), [new.id])
            assertEqual(after.secrets.all.count, 1, "No pending revocation is ever created")
            assertEqual(await after.google.count(.revoke), 0)
            assertTrue(await after.google.isValid(after.token(new.id)))
            assertEqual(await after.store.members().count, 1)
        }
    }

    func testI6InterruptedReconnectOverDuplicateKeepsOneAuthorized() async throws {
        let phone = Phone()
        let first = try await phone.add("sam", as: "First")
        phone.clock.advance(days: 31)
        try await phone.add("sam", as: "Second")
        let points = try await phone.crashPoints { _ = try await phone.reconnect(first.id, as: "sam") }
        for point in points {
            let after = Phone(directory: point.directory, secrets: MemorySecrets(point.secrets), clock: phone.clock, google: phone.google)
            await after.store.maintain()
            let members = await after.store.members()
            assertEqual(members.count, 1)
            assertTrue(await after.google.isValid(members.first.flatMap { after.token($0.id) }))
            assertEqual(await after.google.count(.revoke), 0)
        }
    }
}
