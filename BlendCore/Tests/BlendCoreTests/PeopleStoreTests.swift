import XCTest
@testable import BlendCore

/// Identity, consent, retention and refresh (I, C and R rules).
final class PeopleStoreTests: XCTestCase {
    // MARK: Adding

    func testAddStoresReadyPersonWithNameOn() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam", as: "Sammy")
        assertEqual(sam.state, .ready)
        XCTAssertTrue(sam.preferences.showName)
        assertEqual(sam.channel?.expiresAt, phone.clock.now.addingTimeInterval(TasteProfile.lifetime))
        phone.restart()
        assertEqual(await phone.store.accounts(), [sam])
        assertEqual(await phone.store.members().map(\.displayName), ["Sammy"])
    }

    func testI2DuplicateUpdatesAfterConfirmationAndKeepsPreferences() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        try await phone.store.setShowName(false, for: sam.id)
        let files = phone.fileContents(), secrets = phone.secrets.all
        let asked = Locked<[PersonID]>([])
        let updated = try await phone.store.add(typedName: "Other", consent: phone.consent) { [phone] existing in
            asked.with { $0.append(existing.id) }
            XCTAssertEqual(phone.fileContents(), files, "Nothing is written before the answer")
            XCTAssertEqual(phone.secrets.all, secrets)
            return true
        }
        assertEqual(asked.with { $0 }, [sam.id])
        assertEqual(updated.id, sam.id)
        assertEqual(updated.typedName, "sam")
        XCTAssertFalse(updated.preferences.showName)
        assertEqual(await phone.store.accounts().count, 1)
    }

    func testI2DeclinedDuplicateChangesNothingAndDoesNotRevoke() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        let secrets = phone.secrets.all
        await assertThrows(.duplicateDeclined) {
            _ = try await phone.store.add(typedName: "Other", consent: phone.consent) { _ in false }
        }
        assertEqual(await phone.store.accounts(), [sam])
        assertEqual(phone.secrets.all, secrets)
        assertEqual(await phone.google.count(.revoke), 0)
    }

    func testI2HolderForgottenWhileConfirmingAddsNewRecordAndKeepsGrant() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        let added = try await phone.store.add(typedName: "Sam again", consent: phone.consent) { [phone] existing in
            _ = await phone.store.forget(existing.id)
            return true
        }
        XCTAssertNotEqual(added.id, sam.id)
        assertEqual(phone.secrets.pendingCount, 0)
        assertEqual(await phone.google.count(.revoke), 0)
        assertTrue(await phone.google.isValid(phone.token(added.id)))
    }

    func testI3ReconnectWithDifferentChannelIsRejected() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        let secrets = phone.secrets.all
        await assertThrows(.channelMismatch) { _ = try await phone.reconnect(sam.id, as: "jo") }
        assertEqual(await phone.store.accounts(), [sam])
        assertEqual(phone.secrets.all, secrets)
    }

    func testI4AccountWithoutChannelIsNotAdded() async throws {
        let phone = Phone()
        await assertThrows(.noChannel) { _ = try await phone.add("none") }
        assertEqual(await phone.store.accounts(), [])
        assertEqual(phone.secrets.all, [:])
    }

    func testSignInFailuresSaveNothing() async throws {
        let phone = Phone()
        await phone.google.set { $0.omitRefreshToken = true }
        await assertThrows(.auth(.other("Google sent no refresh token"))) { _ = try await phone.add("sam") }
        await phone.google.set { $0.omitRefreshToken = false; $0.signInError = .cancelled }
        await assertThrows(.auth(.cancelled)) { _ = try await phone.add("sam") }
        await phone.google.set { $0.signInError = nil; $0.snapshotError = .quotaExceeded }
        await assertThrows(.api(.quotaExceeded)) { _ = try await phone.add("sam") }
        assertEqual(await phone.store.accounts(), [])
        assertEqual(phone.secrets.all, [:])
    }

    func testFailedKeychainWriteSavesNothing() async throws {
        let phone = Phone()
        phone.secrets.fail([.write])
        do {
            _ = try await phone.add("sam")
            XCTFail("Expected an error")
        } catch {
            XCTAssertFalse("\(error)".contains("SECRET"))
        }
        assertEqual(await phone.store.accounts(), [])
        assertEqual(phone.fileContents().filter { $0.key != "people.json" }, [:])
    }

    func testInterruptedAddLeavesWholePersonOrNothing() async throws {
        let phone = Phone()
        let points = try await phone.crashPoints { _ = try await phone.add("sam") }
        XCTAssertGreaterThanOrEqual(points.count, 3)
        for point in points {
            let after = Phone(directory: point.directory, secrets: MemorySecrets(point.secrets), clock: phone.clock, google: phone.google)
            let accounts = await after.store.accounts()
            let members = await after.store.members()
            assertEqual(members.count, accounts.count)
            assertEqual(after.secrets.tokens.count, accounts.count)
            assertEqual(after.fileContents().keys.filter { $0 != "people.json" }.count, accounts.count)
        }
    }

    // MARK: Expiry and reset

    func testI5LaunchOnDay31WithValidTokenRebuilds() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        try await phone.store.setShowName(false, for: sam.id)
        phone.clock.advance(days: 31)
        phone.restart()
        let expired = await phone.record(sam.id)
        XCTAssertNil(expired?.channel)
        assertEqual(expired?.state, .refreshDue)
        assertNil(await phone.store.profile(for: sam.id))
        XCTAssertFalse(phone.fileContents().values.contains { $0.contains("UC-sam") || $0.contains("liked-sam") })

        await phone.store.maintain()
        let rebuilt = await phone.record(sam.id)
        assertEqual(rebuilt?.state, .ready)
        assertEqual(rebuilt?.channel?.id, "UC-sam")
        assertEqual(rebuilt?.consent, sam.consent)
        assertEqual(rebuilt?.preferences.showName, false)
        assertEqual(await phone.store.members().count, 1)
    }

    func testI5LaunchOnDay31WithRejectedTokenClearsConsentAndPreferences() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.google.invalidate("sam")
        phone.clock.advance(days: 31)
        phone.restart()
        await phone.store.maintain()
        let reset = await phone.record(sam.id)
        assertEqual(reset?.state, .needsSignIn)
        XCTAssertNil(reset?.channel)
        XCTAssertNil(reset?.consent)
        assertEqual(reset?.preferences.showName, false)
        XCTAssertGreaterThan(reset?.generation ?? 0, sam.generation)
        assertEqual(phone.secrets.all, [:])

        let again = try await phone.reconnect(sam.id, as: "jo")
        assertEqual(again.state, .ready)
        assertEqual(again.consent, phone.consent)
        XCTAssertFalse(again.preferences.showName)
    }

    func testI5RejectedTokenKeepsChannelAndPreferencesUntilExpiry() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        await phone.google.invalidate("sam")
        phone.clock.advance(days: 26)
        await phone.store.maintain()
        let lost = await phone.record(sam.id)
        assertEqual(lost?.state, .needsSignIn)
        assertEqual(lost?.channel?.id, "UC-sam")
        XCTAssertNotNil(lost?.consent)
        XCTAssertNil(phone.token(sam.id))
        assertNil(await phone.store.profile(for: sam.id))
        await assertThrows(.channelMismatch) { _ = try await phone.reconnect(sam.id, as: "jo") }
        let back = try await phone.reconnect(sam.id, as: "sam")
        XCTAssertTrue(back.preferences.showName)
    }

    func testI5RefreshCompletingAcrossExpiryKeepsConsent() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 29.9)
        await phone.google.hold(.snapshot)
        let maintenance = Task { await phone.store.maintain() }
        await phone.google.untilHeld(.snapshot)
        phone.clock.advance(days: 0.2)
        assertNil(await phone.record(sam.id)?.channel)
        await phone.google.release(.snapshot)
        await maintenance.value
        let record = await phone.record(sam.id)
        assertEqual(record?.state, .ready)
        assertEqual(record?.channel?.id, "UC-sam")
        assertEqual(record?.consent, sam.consent)
        assertEqual(record?.preferences.showName, true)
    }

    func testI5RefreshFailingAcrossExpiryIsUnavailable() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 29.9)
        await phone.offline(true)
        await phone.google.hold(.refresh)
        let maintenance = Task { await phone.store.maintain() }
        await phone.google.untilHeld(.refresh)
        phone.clock.advance(days: 0.2)
        await phone.google.release(.refresh)
        await maintenance.value
        assertEqual(await phone.record(sam.id)?.state, .temporarilyUnavailable)
        assertEqual(await phone.store.members(), [])
    }

    func testI6OlderDuplicateFoundByRefreshIsDiscardedWithoutRevoking() async throws {
        // Also I7's test: expired account with a failing refresh, added again, then the network recovers.
        let phone = Phone()
        let old = try await phone.add("sam", as: "Old")
        phone.clock.advance(days: 31)
        await phone.google.set { $0.snapshotError = .network }
        await phone.store.maintain()
        assertEqual(await phone.record(old.id)?.state, .temporarilyUnavailable)
        await phone.google.set { $0.snapshotError = nil }
        let new = try await phone.add("sam", as: "New")
        assertEqual(await phone.store.accounts().count, 2)
        await phone.store.maintain()
        assertEqual(await phone.store.accounts().map(\.id), [new.id])
        assertEqual(phone.secrets.tokens.count, 1)
        assertEqual(await phone.google.count(.revoke), 0)
        assertTrue(await phone.google.isValid(phone.token(new.id)))
    }

    func testI6NewerSignInWinsOnReconnect() async throws {
        let phone = Phone()
        let first = try await phone.add("sam", as: "First")
        phone.clock.advance(days: 31)
        let second = try await phone.add("sam", as: "Second")
        let kept = try await phone.reconnect(first.id, as: "sam")
        assertEqual(await phone.store.accounts().map(\.id), [first.id])
        XCTAssertNil(phone.token(second.id))
        XCTAssertFalse(kept.preferences.showName)
        assertEqual(await phone.google.count(.revoke), 0)
    }

    func testI7ReconnectWithoutChannelResetsConsentBeforeSignIn() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 31)
        await phone.google.set { $0.signInError = .cancelled }
        await assertThrows(.auth(.cancelled)) { _ = try await phone.reconnect(sam.id, as: "sam") }
        let reset = await phone.record(sam.id)
        assertEqual(reset?.state, .needsSignIn)
        XCTAssertNil(reset?.consent)
        assertEqual(reset?.preferences.showName, false)
        XCTAssertGreaterThan(reset?.generation ?? 0, sam.generation)
        XCTAssertNil(phone.token(sam.id))

        await phone.google.set { $0.signInError = nil }
        let back = try await phone.reconnect(sam.id, as: "jo")
        assertEqual(back.channel?.id, "UC-jo")
        XCTAssertFalse(back.preferences.showName)
        assertEqual(await phone.google.count(.revoke), 0)
    }

    // MARK: Consent

    func testC2OlderConsentTextIsExcludedUntilAgreedAgain() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.restart(requiredConsentVersion: 2)
        assertEqual(await phone.store.members(), [])
        _ = try await phone.store.reconnect(sam.id, consent: Consent(textVersion: 2, date: phone.clock.now))
        assertEqual(await phone.store.members().count, 1)
    }

    func testC3NameOffIsImmediateAndOnNeedsMatchingSignIn() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        try await phone.store.setShowName(false, for: sam.id)
        assertEqual(await phone.store.members().map(\.showName), [false])
        assertEqual(await phone.google.count(.signIn), 1, "Turning it off never signs in")

        await phone.google.set { $0.channel = "jo" }
        await assertThrows(.channelMismatch) { try await phone.store.setShowName(true, for: sam.id) }
        await phone.google.set { $0.channel = "sam"; $0.signInError = .cancelled }
        await assertThrows(.auth(.cancelled)) { try await phone.store.setShowName(true, for: sam.id) }
        phone.restart()
        assertEqual(await phone.record(sam.id)?.preferences.showName, false)

        await phone.google.set { $0.signInError = nil }
        try await phone.store.setShowName(true, for: sam.id)
        phone.restart()
        assertEqual(await phone.store.members().map(\.showName), [true])
    }

    func testC3OffDuringSignInWins() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        try await phone.store.setShowName(false, for: sam.id)
        await phone.google.hold(.signIn)
        let on = Task { try await phone.store.setShowName(true, for: sam.id) }
        await phone.google.untilHeld(.signIn)
        try await phone.store.setShowName(false, for: sam.id)
        await phone.google.release(.signIn)
        await assertThrows(.auth(.cancelled)) { try await on.value }
        assertEqual(await phone.record(sam.id)?.preferences.showName, false)
    }

    // MARK: Refresh

    func testR2RefreshesOnlyAfter25DaysAndKeepsStoredToken() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        let token = phone.token(sam.id)
        phone.clock.advance(days: 24)
        await phone.store.maintain()
        assertEqual(await phone.google.count(.refresh), 0)
        phone.clock.advance(days: 2)
        await phone.store.maintain()
        assertEqual(await phone.google.count(.refresh), 1)
        assertEqual(phone.token(sam.id), token, "Google sent no new refresh token")
        assertEqual(await phone.store.profile(for: sam.id)?.fetchedAt, phone.clock.now)
        await phone.google.set { $0.rotates = true }
        phone.clock.advance(days: 26)
        await phone.store.maintain()
        XCTAssertTrue(phone.token(sam.id)?.contains("rotated") ?? false)
    }

    func testR2FinishesDeletionsBeforeRefreshing() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        try await phone.add("jo")
        phone.clock.advance(days: 26)
        let points = try await phone.crashPoints { _ = await phone.store.forget(sam.id) }
        let google = FakeGoogle()
        await google.set { $0.offline = true }
        let after = Phone(directory: points[0].directory, secrets: MemorySecrets(points[0].secrets), clock: phone.clock, google: google)
        await google.hold(.refresh)
        let maintenance = Task { await after.store.maintain() }
        await google.untilHeld(.refresh)
        XCTAssertNil(after.token(sam.id), "The deletion is done while the first refresh still waits")
        assertEqual(await after.store.accounts().map(\.typedName), ["jo"])
        await google.release(.refresh)
        await maintenance.value
        assertEqual(await google.count(.refresh), 1, "Only the remaining person is refreshed")
    }

    func testR4NetworkErrorKeepsUnexpiredProfileInUse() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 26)
        await phone.offline(true)
        await phone.store.maintain()
        assertEqual(await phone.record(sam.id)?.state, .ready)
        assertEqual(await phone.store.members().count, 1)
        phone.clock.advance(days: 5)
        await phone.store.maintain()
        assertEqual(await phone.record(sam.id)?.state, .temporarilyUnavailable)
        XCTAssertNotNil(phone.token(sam.id))
        await phone.offline(false)
        await phone.store.maintain()
        assertEqual(await phone.record(sam.id)?.state, .ready)
    }

    func testR7ConcurrentRefreshesJoin() async throws {
        let phone = Phone()
        try await phone.add("sam")
        phone.clock.advance(days: 26)
        await phone.google.hold(.refresh)
        async let first: Void = phone.store.maintain()
        async let second: Void = phone.store.maintain()
        await phone.google.untilHeld(.refresh)
        for _ in 0..<100 { await Task.yield() }
        await phone.google.release(.refresh)
        _ = await (first, second)
        assertEqual(await phone.google.count(.refresh), 1)
    }

    func testR7OldInvalidGrantAfterReconnectChangesNothing() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 26)
        await phone.google.invalidate("sam")
        await phone.google.hold(.refresh)
        let maintenance = Task { await phone.store.maintain() }
        await phone.google.untilHeld(.refresh)
        let fresh = try await phone.reconnect(sam.id, as: "sam")
        let token = phone.token(sam.id)
        await phone.google.release(.refresh)
        await maintenance.value
        assertEqual(await phone.record(sam.id), fresh)
        assertEqual(phone.token(sam.id), token)
        assertEqual(await phone.store.members().count, 1)
    }

    func testR7OldSuccessAfterAuthorizationLossChangesNothing() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 26)
        await phone.google.hold(.snapshot)
        let maintenance = Task { await phone.store.maintain() }
        await phone.google.untilHeld(.snapshot)
        await phone.google.invalidate("sam")
        // The refreshed access token is already expired, so this call goes back to Google and is refused.
        await assertThrows(.auth(.invalidGrant)) { _ = try await phone.store.accessToken(for: sam.id) }
        let lost = await phone.record(sam.id)
        await phone.google.release(.snapshot)
        await maintenance.value
        assertEqual(lost?.state, .needsSignIn)
        assertEqual(await phone.record(sam.id), lost)
        assertNil(await phone.store.profile(for: sam.id))
        XCTAssertNil(phone.token(sam.id))
    }

    func testAccessTokenIsCachedInMemoryOnly() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        let token = try await phone.store.accessToken(for: sam.id)
        assertEqual(try await phone.store.accessToken(for: sam.id), token)
        assertEqual(await phone.google.count(.refresh), 0)
        XCTAssertFalse(phone.secrets.all.values.contains { $0.contains(token) })
        phone.restart()
        _ = try await phone.store.accessToken(for: sam.id)
        assertEqual(await phone.google.count(.refresh), 1)
    }

    func testLockedKeychainLosesNothing() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        phone.clock.advance(days: 31)
        phone.secrets.fail([.read, .write, .delete])
        phone.restart()
        await phone.store.maintain()
        assertEqual(await phone.record(sam.id)?.consent, sam.consent)
        phone.secrets.fail([])
        await phone.store.maintain()
        assertEqual(await phone.record(sam.id)?.state, .ready)
    }

    func testReinstallDropsTokensWithoutRecords() async throws {
        let phone = Phone()
        try await phone.add("sam")
        try FileManager.default.removeItem(at: phone.directory)
        phone.restart()
        assertEqual(await phone.store.accounts(), [])
        assertEqual(phone.secrets.all, [:])
    }

    // MARK: Live changes (R6)

    func testR6EveryStreamReceivesEveryEvent() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        let jo = try await phone.add("jo")
        let store = phone.store
        var first = await store.changes().makeAsyncIterator(), second = await store.changes().makeAsyncIterator()
        // A counting listener proves each kind of change fires, the two iterators prove neither stream loses one.
        let events = Locked(0)
        let counter = await store.changes()
        let counting = Task { for await _ in counter { events.with { $0 += 1 } } }
        func settle() async { for _ in 0..<200 { await Task.yield() } }

        var seen = 0
        func step(_ name: String, _ body: () async throws -> Void) async throws {
            try await body()
            await settle()
            let now = events.with { $0 }
            XCTAssertGreaterThan(now, seen, name)
            seen = now
        }
        try await step("name switch") { try await store.setShowName(false, for: sam.id) }
        assertEqual(await store.members().map(\.showName), [false, true])
        try await step("rename") { await store.rename(sam.id, to: "Samuel") }
        try await step("deletion") { _ = await store.forget(jo.id) }
        assertEqual(await store.members().map(\.id), [sam.id])
        try await step("authorization loss") {
            await phone.google.invalidate("sam")
            phone.clock.advance(days: 26)
            await store.maintain()
        }
        assertEqual(await store.members(), [])
        try await step("new sign-in") { _ = try await phone.reconnect(sam.id, as: "sam") }
        try await step("expiry") {
            phone.clock.advance(days: 31)
            _ = await store.members()
        }
        assertEqual(await store.members(), [])
        counting.cancel()
        for _ in 0..<seen {
            let a: Void? = await first.next(), b: Void? = await second.next()
            XCTAssertNotNil(a)
            XCTAssertNotNil(b)
        }
    }

    func testNoTokenInAnyFile() async throws {
        let phone = Phone()
        let sam = try await phone.add("sam")
        try await phone.add("jo")
        let points = try await phone.crashPoints {
            _ = try await phone.store.accessToken(for: sam.id)
            try await phone.store.setShowName(false, for: sam.id)
            phone.clock.advance(days: 26)
            await phone.google.set { $0.rotates = true }
            await phone.store.maintain()
            await phone.offline(true)
            _ = await phone.store.forget(sam.id)
            phone.clock.advance(days: 31)
            _ = await phone.store.deleteAll()
        }
        XCTAssertGreaterThan(points.count, 10)
        for point in points {
            let files = Phone(directory: point.directory).fileContents()
            XCTAssertFalse(files.isEmpty)
            for (name, text) in files { XCTAssertFalse(text.contains("SECRET"), name) }
        }
        let values = try phone.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        assertEqual(values.isExcludedFromBackup, true)
    }
}
