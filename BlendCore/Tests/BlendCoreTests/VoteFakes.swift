import XCTest
import Observation
@testable import BlendCore

/// Records events and lets a test wait for one, so no test needs a timeout.
@MainActor final class VoteLog {
    private(set) var entries: [String] = []
    private var waiters: [(entry: String, count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func add(_ entry: String) {
        entries.append(entry)
        let ready = waiters.filter { count($0.entry) >= $0.count }
        waiters.removeAll { count($0.entry) >= $0.count }
        ready.forEach { $0.continuation.resume() }
    }

    func count(_ entry: String) -> Int { entries.filter { $0 == entry }.count }

    func wait(_ entry: String, count wanted: Int) async {
        if count(entry) >= wanted { return }
        await withCheckedContinuation { waiters.append((entry, wanted, $0)) }
    }
}

/// Parks one call until the test opens it.
@MainActor final class VoteGate {
    private var parked: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?
    private var hasArrived = false

    func pass() async {
        await withCheckedContinuation {
            parked = $0
            hasArrived = true
            arrival?.resume()
            arrival = nil
        }
    }

    func arrived() async {
        if hasArrived { return }
        await withCheckedContinuation { arrival = $0 }
    }

    func open() { parked?.resume(); parked = nil }
}

/// A sleep that lasts until the test releases it or its task is cancelled, like `Task.sleep`.
final class VoteSleeper: @unchecked Sendable {
    private struct Sleep { let id: UUID; let duration: Duration; let continuation: CheckedContinuation<Void, Never> }
    private let lock = NSLock()
    private var sleeping: [Sleep] = []
    private var cancelled: Set<UUID> = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var history: [Duration] = []

    var durations: [Duration] { lock.withLock { history } }

    func sleep(_ duration: Duration) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let wake: [CheckedContinuation<Void, Never>] = lock.withLock {
                    if cancelled.contains(id) { return [continuation] }
                    history.append(duration)
                    sleeping.append(Sleep(id: id, duration: duration, continuation: continuation))
                    defer { waiters = [] }
                    return waiters
                }
                wake.forEach { $0.resume() }
            }
        } onCancel: {
            let woken: Sleep? = lock.withLock {
                cancelled.insert(id)
                return sleeping.firstIndex { $0.id == id }.map { sleeping.remove(at: $0) }
            }
            woken?.continuation.resume()
        }
    }

    /// Waits until `count` sleeps are going on at once.
    func sleepers(_ count: Int) async {
        while lock.withLock({ sleeping.count < count }) {
            await withCheckedContinuation { continuation in
                let resumeNow = lock.withLock {
                    if sleeping.count < count { waiters.append(continuation); return false }
                    return true
                }
                if resumeNow { continuation.resume() }
            }
        }
    }

    /// Waits until the loop, or whatever else is running, has gone to sleep.
    func settled() async { await sleepers(1) }

    /// Ends the oldest sleep and returns how long it would have lasted.
    @discardableResult
    func release() async -> Duration {
        await settled()
        let first = lock.withLock { sleeping.removeFirst() }
        first.continuation.resume()
        return first.duration
    }
}

final class VoteClock: Clock, @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_797_500_000)
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
}

/// Follows the server's round rules. Failures and gates are used once each, per route.
@MainActor final class FakeVoteService: VoteService {
    let log: VoteLog
    var view: VoteView
    var afterClose = VotePhase.rating
    var winner = "v1"
    var tiebreak: VoteTiebreak?
    var failures: [String: [VoteError]] = [:]
    var gates: [String: VoteGate] = [:]
    private(set) var sent: [[VoteCandidate]] = []
    private(set) var ended: [String] = []
    private(set) var closedRounds: [Int] = []
    private let expiresAt: Date
    private var created = 0

    init(log: VoteLog, expiresAt: Date) {
        self.log = log; self.expiresAt = expiresAt
        view = VoteView(version: 1, round: 1, phase: .swipe, expiresAt: expiresAt)
    }

    static func item(_ id: String) -> VoteItem { VoteItem(id: id, title: "T", channel: "C") }

    func move(to phase: VotePhase) {
        view = VoteView(version: view.version + 1, round: view.round + 1, phase: phase, expiresAt: expiresAt,
                        set: view.set ?? 1, full: false, voters: view.voters, counts: VoteCounts(joined: 1))
        switch phase {
        case .swipe: view.candidates = sent.last?.map { Self.item($0.id) }
        case .rating: view.finalists = [Self.item("v1"), Self.item("v2")]
        case .result:
            view.finalists = [Self.item("v1"), Self.item("v2")]
            view.result = VoteResult(winner: Self.item(winner), tiebreak: tiebreak)
        case .ended:
            view = VoteView(version: view.version, round: view.round, phase: .ended, expiresAt: expiresAt)
        case .needsCandidates, .noPick: break
        }
    }

    /// The reply is fixed before the gate, so a held call delivers old data late. Like a real server,
    /// it applies a request even when the caller has gone.
    private func reply<T>(_ route: String, _ make: () throws -> T) async throws -> T {
        log.add(route)
        let failure = failures[route]?.isEmpty == false ? failures[route]?.removeFirst() : nil
        let value = Result { () throws -> T in
            if let failure { throw failure }
            return try make()
        }
        if let gate = gates.removeValue(forKey: route) { await gate.pass() }
        return try value.get()
    }

    func create(_ candidates: [VoteCandidate]) async throws -> VoteSession {
        try await reply("create") {
            sent.append(candidates)
            created += 1
            view = VoteView(version: 1, round: 1, phase: .swipe, expiresAt: expiresAt, set: 1, full: false,
                            candidates: candidates.map { Self.item($0.id) }, voters: [], counts: VoteCounts())
            return VoteSession(code: "code\(created)", hostKey: "key", url: URL(string: "https://vote.ryanhq.me/s/code\(created)")!,
                               expiresAt: expiresAt)
        }
    }

    func state(_ session: VoteSession, since: Int?) async throws -> VoteView? {
        try await reply(since == nil ? "read" : "poll") { since == view.version ? nil : view }
    }

    func closeRound(_ session: VoteSession, round: Int) async throws -> VoteView {
        try await reply("close") {
            closedRounds.append(round)
            if round == view.round { move(to: afterClose) }
            return view
        }
    }

    func addCandidates(_ session: VoteSession, round: Int, candidates: [VoteCandidate]) async throws -> VoteView {
        try await reply("candidates") {
            guard round == view.round else { return view }
            sent.append(candidates)
            if candidates.isEmpty { move(to: .noPick) } else { view.set = 2; move(to: .swipe) }
            return view
        }
    }

    func end(_ session: VoteSession) async throws {
        try await reply("end") { ended.append(session.code) }
    }
}

@MainActor final class VoteHarness {
    let log = VoteLog()
    let clock = VoteClock()
    let sleeper = VoteSleeper()
    let service: FakeVoteService
    var generation = 7
    var ready = 2
    var opened: [String] = []
    var openSucceeds = true
    var onMaintain: @MainActor () async -> Void = {}
    private var changes: AsyncStream<Void>.Continuation?
    private(set) var controller: VoteSessionController!

    init() {
        service = FakeVoteService(log: log, expiresAt: clock.now + 86_400)
        controller = VoteSessionController(
            service: service, clock: clock, sleep: { [sleeper] in await sleeper.sleep($0) },
            maintain: { [unowned self] in log.add("maintain"); await onMaintain() },
            changes: { [unowned self] in
                let (stream, continuation) = AsyncStream<Void>.makeStream()
                changes = continuation
                return stream
            },
            currentGeneration: { [unowned self] in generation },
            readyMemberCount: { [unowned self] in log.add("ready"); return ready },
            openURL: { [unowned self] in log.add("open"); opened.append($0.absoluteString); return openSucceeds })
    }

    func groupChanged() { changes?.yield() }

    static func queue(_ count: Int) -> [QueueItem] {
        (0..<count).map {
            QueueItem(video: Fixture.video("v\($0 + 1)", channel: "c\($0)"), reason: [ReasonPart("Sam likes this")],
                      affinities: [:], groupScore: 1)
        }
    }

    /// Starts a vote and waits until the first poll is done.
    func start(_ count: Int = 30) async {
        await controller.start(queue: Self.queue(count), generation: generation).value
        await sleeper.settled()
    }

    /// Runs the loop from one sleep to the next.
    func tick() async {
        await sleeper.release()
        await sleeper.settled()
    }

    func close(to phase: VotePhase) async {
        service.afterClose = phase
        await controller.closeRound().value
        await sleeper.settled()
    }

    func foreground() async {
        controller.setActive(true)
        await sleeper.settled()
    }

    /// Waits for a state change made by a task the test has no handle on.
    func until(_ condition: @MainActor () -> Bool) async { await observed(condition) }
}

/// Waits until `condition`, which reads observable state, is true.
@MainActor func observed(_ condition: @MainActor () -> Bool) async {
    while !condition() {
        await withCheckedContinuation { continuation in
            withObservationTracking { _ = condition() } onChange: { continuation.resume() }
        }
    }
}
