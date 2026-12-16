import Foundation
import XCTest
@testable import BlendCore

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<T>(_ body: (inout Value) throws -> T) rethrows -> T { try lock.withLock { try body(&value) } }
}

final class TestClock: Clock {
    private let time = Locked(Fixture.now)
    var now: Date { time.with { $0 } }
    func advance(days: Double) { time.with { $0 += days * Fixture.day } }
}

final class MemorySecrets: SecretStore {
    enum Call { case read, write, delete }
    struct Unavailable: Error {}

    private let items: Locked<[String: String]>
    private let failing = Locked<Set<Call>>([])
    private let observer = Locked<@Sendable () -> Void>({})

    init(_ items: [String: String] = [:]) { self.items = Locked(items) }

    var all: [String: String] { items.with { $0 } }
    var tokens: [String] { all.filter { $0.key.hasPrefix(PeopleStore.tokenPrefix) }.map(\.value) }
    var pendingCount: Int { all.keys.filter { $0.hasPrefix(PeopleStore.pendingPrefix) }.count }
    func fail(_ calls: Set<Call>) { failing.with { $0 = calls } }
    func afterWrite(_ body: @escaping @Sendable () -> Void) { observer.with { $0 = body } }

    private func check(_ call: Call) throws { if failing.with({ $0.contains(call) }) { throw Unavailable() } }

    func read(_ key: String) throws -> String? {
        try check(.read)
        return all[key]
    }
    func write(_ value: String, for key: String) throws {
        try check(.write)
        items.with { $0[key] = value }
        observer.with { $0 }()
    }
    func delete(_ key: String) throws {
        try check(.delete)
        items.with { $0[key] = nil }
        observer.with { $0 }()
    }
    func allKeys() throws -> [String] {
        try check(.read)
        return Array(all.keys)
    }
}

/// Google as the store sees it: revoking any token cancels every token of that account's grant.
actor FakeGoogle: AuthService, YouTubeAPI {
    enum Point: Hashable { case signIn, refresh, snapshot, revoke, uploads }
    enum RevokeMode { case normal, rejected, losesResponse }

    private(set) var calls: [Point] = []
    private(set) var valid: [String: String] = [:]
    private var channels: [String: String] = [:]
    private var issued = 0
    private var held: Set<Point> = []
    private var waiting: [Point: [CheckedContinuation<Void, Never>]] = [:]

    var offline = false
    var channel: String? = "sam"
    var signInError: AuthError?
    var snapshotError: APIError?
    var uploadsError: APIError?
    /// Accounts whose access token YouTube turns down when it reads uploads.
    var refusedAccount: String?
    var hasUploads = true
    /// Everyone also follows `sub-shared`, so reasons name people.
    var sharesChannel = false
    var omitRefreshToken = false
    var rotates = false
    var revokeMode = RevokeMode.normal
    var unitsUsed: Int { 0 }

    func set(_ change: @Sendable (isolated FakeGoogle) -> Void) { change(self) }
    func count(_ point: Point) -> Int { calls.filter { $0 == point }.count }
    func isValid(_ token: String?) -> Bool { token.map { valid[$0] != nil } ?? false }
    func invalidate(_ channel: String) { valid = valid.filter { $0.value != channel } }

    /// Every later call to `point` stops until `release`. What it returns is decided before it stops.
    func hold(_ point: Point) { held.insert(point) }
    func release(_ point: Point) {
        held.remove(point)
        waiting.removeValue(forKey: point)?.forEach { $0.resume() }
    }
    func untilHeld(_ point: Point) async { while waiting[point, default: []].isEmpty { await Task.yield() } }

    private func pass(_ point: Point) async {
        if held.contains(point) { await withCheckedContinuation { waiting[point, default: []].append($0) } }
    }

    private func access(for channel: String) -> String {
        issued += 1
        let token = "SECRET-access-\(issued)"
        channels[token] = channel
        return token
    }

    func signIn() async throws -> Grant {
        calls.append(.signIn)
        await pass(.signIn)
        if let signInError { throw signInError }
        if offline { throw AuthError.network }
        let account = channel ?? "none"
        let token = access(for: account)
        let refresh = "SECRET-refresh-\(issued)"
        valid[refresh] = account
        return Grant(accessToken: token, refreshToken: omitRefreshToken ? nil : refresh, expiresAt: Fixture.now.addingTimeInterval(1e9))
    }

    func refresh(refreshToken: String) async throws -> Grant {
        calls.append(.refresh)
        let account = valid[refreshToken], offline = offline
        await pass(.refresh)
        if offline { throw AuthError.network }
        guard let account else { throw AuthError.invalidGrant }
        var rotated: String?
        if rotates {
            issued += 1
            rotated = "SECRET-rotated-\(issued)"
            valid[rotated!] = account
        }
        return Grant(accessToken: access(for: account), refreshToken: rotated, expiresAt: .distantPast)
    }

    func revoke(token: String) async throws -> RevokeOutcome {
        calls.append(.revoke)
        await pass(.revoke)
        if offline { throw AuthError.network }
        if revokeMode == .rejected { return .rejected }
        guard let account = valid[token] else { return .alreadyInvalid }
        invalidate(account)
        if revokeMode == .losesResponse { throw AuthError.network }
        return .revoked
    }

    func snapshot(accessToken: String) async throws -> Snapshot {
        calls.append(.snapshot)
        let account = channels[accessToken] ?? "none"
        await pass(.snapshot)
        if let snapshotError { throw snapshotError }
        if offline { throw APIError.network }
        if account == "none" { throw APIError.noChannel }
        return Snapshot(channelID: "UC-\(account)", channelTitle: account.capitalized,
                        likedVideos: Fixture.uploads("liked-\(account)", 3, topics: ["Music"], tags: ["tag"]),
                        subscribedChannelIDs: ["sub-\(account)"] + (sharesChannel ? ["sub-shared"] : []), playlistVideos: [])
    }

    func latestUploads(channelIDs: [String], perChannel: Int, accessToken: String) async throws -> [String] {
        calls.append(.uploads)
        await pass(.uploads)
        if let uploadsError { throw uploadsError }
        if let refusedAccount, channels[accessToken] == refusedAccount { throw APIError.unauthorized }
        return hasUploads ? channelIDs.flatMap { Fixture.uploads($0, 5).map(\.id) } : []
    }

    func search(_ query: String, after: Date, region: String, accessToken: String) async throws -> [String] {
        ["abcdefghijk"]
    }

    func videos(ids: [String], accessToken: String) async throws -> [Video] {
        ids.map { Fixture.video($0, channel: $0.components(separatedBy: "-v")[0]) }
    }
}

extension PeopleStore {
    func setAfterWrite(_ body: @escaping @Sendable () -> Void) { files.afterWrite = body }
}

/// One phone: a directory, its secrets, a clock and Google.
final class Phone: @unchecked Sendable {
    let directory: URL
    let secrets: MemorySecrets
    let clock: TestClock
    let google: FakeGoogle
    private(set) var store: PeopleStore

    init(directory: URL = Phone.newDirectory(), secrets: MemorySecrets = MemorySecrets(),
         clock: TestClock = TestClock(), google: FakeGoogle = FakeGoogle()) {
        self.directory = directory; self.secrets = secrets; self.clock = clock; self.google = google
        store = PeopleStore(auth: google, api: google, secrets: secrets, clock: clock, directory: directory)
    }

    static func newDirectory() -> URL { FileManager.default.temporaryDirectory.appending(path: "people-\(UUID().uuidString)") }

    func restart(requiredConsentVersion: Int = 1) {
        store = PeopleStore(auth: google, api: google, secrets: secrets, clock: clock, directory: directory,
                            requiredConsentVersion: requiredConsentVersion)
    }

    var consent: Consent { Consent(textVersion: 1, date: clock.now) }

    @discardableResult
    func add(_ channel: String, as name: String? = nil) async throws -> AccountRecord {
        await google.set { $0.channel = channel }
        return try await store.add(typedName: name ?? channel, consent: consent) { _ in true }
    }

    func reconnect(_ id: PersonID, as channel: String) async throws -> AccountRecord {
        await google.set { $0.channel = channel }
        return try await store.reconnect(id, consent: consent)
    }

    func offline(_ value: Bool) async { await google.set { $0.offline = value } }

    func record(_ id: PersonID) async -> AccountRecord? { await store.accounts().first { $0.id == id } }
    func token(_ id: PersonID) -> String? { secrets.all[PeopleStore.tokenKey(id)] }

    /// Every file under the directory, by name.
    func fileContents() -> [String: String] {
        var contents: [String: String] = [:]
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            if let data = try? Data(contentsOf: url) { contents[url.lastPathComponent] = String(decoding: data, as: UTF8.self) }
        }
        return contents
    }

    /// The files and secrets after every single write `body` makes, as a crash at that point would leave them.
    func crashPoints(during body: () async throws -> Void) async throws -> [(directory: URL, secrets: [String: String])] {
        let points = Locked<[(directory: URL, secrets: [String: String])]>([])
        let directory = directory, secrets = secrets
        let capture: @Sendable () -> Void = {
            let copy = Phone.newDirectory()
            try? FileManager.default.copyItem(at: directory, to: copy)
            points.with { $0.append((copy, secrets.all)) }
        }
        _ = await store.accounts()
        await store.setAfterWrite(capture)
        secrets.afterWrite(capture)
        try await body()
        await store.setAfterWrite {}
        secrets.afterWrite {}
        return points.with { $0 }
    }
}

func assertThrows(_ expected: PeopleError, file: StaticString = #filePath, line: UInt = #line,
                  _ body: () async throws -> Void) async {
    do {
        try await body()
        XCTFail("Expected \(expected)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? PeopleError, expected, file: file, line: line)
    }
}

/// Plain parameters, because XCTest autoclosures cannot contain `await`.
func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(actual, expected, message, file: file, line: line)
}

func assertTrue(_ value: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(value, message, file: file, line: line)
}

func assertFalse(_ value: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertFalse(value, message, file: file, line: line)
}

func assertNil<T>(_ value: T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertNil(value, message, file: file, line: line)
}
