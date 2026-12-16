import Foundation
import Observation

/// Owns one group vote from Start Voting until it ends (VC1 to VC5). Keep one for the app's lifetime.
/// Actions run to completion even if the screen that called them goes away. Awaiting the returned task is optional.
@MainActor @Observable
public final class VoteSessionController {
    public enum Phase: Sendable {
        case idle, starting, swipe, needsCandidates, rating, result, noPick, ended
    }
    public enum EndReason: Sendable {
        case host, groupChanged
        /// Past 24 hours, or the server no longer has the session.
        case expired
    }
    public enum Request: Sendable { case start, closeRound, sendPicks, endVoting }
    public enum ConnectionProblem: Sendable { case offline, server, rateLimited }
    public enum WinnerStatus: Sendable {
        /// Waiting for a fresh server read, also while the app is inactive.
        case checking
        /// Show the coin flip or dice roll now. Moves to `confirmed` by itself.
        case drawing
        case confirmed
        /// The winner is not one of this vote's picks. Nothing can be opened.
        case unverified
    }

    static let pollInterval = Duration.seconds(2)
    static let drawTime = Duration.seconds(3)
    static let endAttempts = 8

    public private(set) var phase = Phase.idle
    public private(set) var endReason: EndReason?
    public private(set) var pendingRequest: Request?
    /// A request that failed and waits for `retry()`.
    public private(set) var failedRequest: Request?
    public private(set) var connectionProblem: ConnectionProblem?
    /// The last close was refused because nobody has answered yet.
    public private(set) var closeRefused = false
    /// Non-nil only in phase `result`.
    public private(set) var winnerStatus: WinnerStatus?
    private var view: VoteView?
    private var session: VoteSession?
    private var snapshot: Snapshot?

    /// The page voters open. Nil when there is no live session.
    public var linkURL: URL? { session?.url }
    public var expiresAt: Date? { session?.expiresAt }
    /// Candidates in `swipe`, finalists in `rating` and `result`, otherwise empty.
    public var items: [VoteItem] {
        switch phase {
        case .swipe: view?.candidates ?? []
        case .rating: view?.finalists ?? []
        case .result: result == nil ? [] : view?.finalists ?? []
        default: []
        }
    }
    public var voters: [Voter] { view?.voters ?? [] }
    public var counts: VoteCounts { view?.counts ?? VoteCounts() }
    public var isFull: Bool { view?.full ?? false }
    /// 1, or 2 once fresh picks are in play.
    public var candidateSet: Int { view?.set ?? 1 }
    /// How many picks the second set has. 0 means none are left.
    public var freshPickCount: Int { snapshot?.second.count ?? 0 }
    /// Nil until the winner passed its checks, so an unverified winner can't be shown.
    public var result: VoteResult? {
        winnerStatus == .drawing || winnerStatus == .confirmed ? view?.result : nil
    }
    public var canCloseRound: Bool {
        (phase == .swipe || phase == .rating) && pendingRequest == nil
            && (connectionProblem == nil || connectionProblem == .rateLimited)
    }

    private struct Snapshot {
        var candidates: [VoteCandidate]
        var generation: Int
        var first: [VoteCandidate] { Array(candidates.prefix(15)) }
        var second: [VoteCandidate] { Array(candidates.dropFirst(15)) }
    }

    @ObservationIgnored private let service: any VoteService
    @ObservationIgnored private let clock: any Clock
    @ObservationIgnored private let sleep: @Sendable (Duration) async -> Void
    @ObservationIgnored private let maintain: @MainActor () async -> Void
    @ObservationIgnored private let changes: @MainActor () async -> AsyncStream<Void>
    @ObservationIgnored private let currentGeneration: @MainActor () -> Int
    @ObservationIgnored private let readyMemberCount: @MainActor () async -> Int
    @ObservationIgnored private let openURL: @MainActor (URL) async -> Bool

    /// Goes up whenever a vote is replaced or ended. Work from an older epoch must not touch state.
    @ObservationIgnored private var epoch = 0
    /// Polls and acts. Cancelled when the app goes inactive, so a cancelled loop must not send or open.
    @ObservationIgnored private(set) var loop: Task<Void, Never>?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var undeliveredEnd: VoteSession?
    @ObservationIgnored private var isActive = true
    /// Set on leaving the foreground, cleared once `maintain` has finished after coming back.
    @ObservationIgnored private var needsMaintenance = false
    @ObservationIgnored private var winnerHandled = false
    @ObservationIgnored private var drawShown = false

    /// `sleep` must return early when its task is cancelled, as `Task.sleep` does.
    public init(service: any VoteService, clock: any Clock = SystemClock(),
                sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
                maintain: @escaping @MainActor () async -> Void,
                changes: @escaping @MainActor () async -> AsyncStream<Void>,
                currentGeneration: @escaping @MainActor () -> Int,
                readyMemberCount: @escaping @MainActor () async -> Int,
                openURL: @escaping @MainActor (URL) async -> Bool) {
        self.service = service; self.clock = clock; self.sleep = sleep; self.maintain = maintain
        self.changes = changes; self.currentGeneration = currentGeneration
        self.readyMemberCount = readyMemberCount; self.openURL = openURL
    }

    // MARK: Actions

    /// Freezes the queue and creates the session. Ignored while a vote is starting or live, or with no picks.
    /// `generation` is the one `queue` was built with.
    @discardableResult
    public func start(queue: [QueueItem], generation: Int) -> Task<Void, Never> {
        guard phase == .idle || phase == .ended, !queue.isEmpty else { return Task {} }
        reset()
        snapshot = Snapshot(candidates: queue.prefix(30).enumerated().map { VoteCandidate($1, position: $0 + 1) },
                            generation: generation)
        return create()
    }

    /// Closes the round on screen. Confirm first when `counts.finished < counts.joined`.
    @discardableResult
    public func closeRound() -> Task<Void, Never> {
        guard canCloseRound else { return Task {} }
        return close(readFirst: false)
    }

    /// Stops the vote on this phone at once. `pendingRequest` stays `endVoting` until the server confirms.
    @discardableResult
    public func endVoting() -> Task<Void, Never> {
        guard phase != .idle, phase != .ended else { return Task {} }
        return finish(.host)
    }

    /// Repeats `failedRequest`.
    @discardableResult
    public func retry() -> Task<Void, Never> {
        switch failedRequest {
        case .start: return create()
        case .closeRound: return close(readFirst: true)
        case .sendPicks:
            failedRequest = nil
            startLoop()
        case .endVoting:
            if let undeliveredEnd { return deliverEnd(undeliveredEnd, report: true) }
        case nil: break
        }
        return Task {}
    }

    /// Opens the confirmed winner, any number of times. False when it did not open.
    @discardableResult
    public func openWinner() -> Task<Bool, Never> {
        let epoch = epoch
        return Task {
            guard winnerStatus == .confirmed, !endIfExpired(), await groupIsUnchanged(epoch),
                  let id = result?.winner.id else { return false }
            return await openWinner(id)
        }
    }

    /// The app calls this when it enters and leaves the foreground.
    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            startLoop()
        } else {
            needsMaintenance = true
            loop?.cancel()
            if winnerStatus == .drawing { winnerStatus = .checking }
        }
    }

    // MARK: Starting and ending

    private func create() -> Task<Void, Never> {
        phase = .starting
        pendingRequest = .start
        failedRequest = nil
        let epoch = epoch
        return Task {
            let stream = await changes()
            guard epoch == self.epoch, let snapshot else { return }
            listener = Task {
                for await _ in stream {
                    guard await groupIsUnchanged(epoch) else { return }
                }
            }
            do {
                let created = try await repeatingWhenLimited(epoch) {
                    guard await self.groupIsUnchanged(epoch) else { throw CancellationError() }
                    return try await self.service.create(snapshot.first)
                }
                guard epoch == self.epoch else {
                    deliverEnd(created, report: false)
                    return
                }
                session = created
                view = VoteView(version: 0, round: 1, phase: .swipe, expiresAt: created.expiresAt, set: 1,
                                candidates: snapshot.first.map {
                                    VoteItem(id: $0.id, title: $0.title, channel: $0.channel, thumb: $0.thumb)
                                })
                phase = .swipe
                pendingRequest = nil
                connectionProblem = nil
                startLoop()
            } catch {
                guard epoch == self.epoch else { return }
                listener?.cancel()
                phase = .idle
                pendingRequest = nil
                connectionProblem = nil
                failedRequest = .start
            }
        }
    }

    private func reset() {
        epoch += 1
        loop?.cancel()
        listener?.cancel()
        loop = nil; listener = nil
        phase = .idle; endReason = nil
        pendingRequest = nil; failedRequest = nil; connectionProblem = nil
        closeRefused = false; winnerStatus = nil
        view = nil; session = nil; snapshot = nil; undeliveredEnd = nil
        winnerHandled = false; drawShown = false
    }

    @discardableResult
    private func finish(_ reason: EndReason) -> Task<Void, Never> {
        let ended = session
        reset()
        phase = .ended
        endReason = reason
        guard let ended, reason != .expired else { return Task {} }
        return deliverEnd(ended, report: reason == .host)
    }

    /// Best effort and bounded: a session that can't be ended expires on the server after 24 hours.
    @discardableResult
    private func deliverEnd(_ ended: VoteSession, report: Bool) -> Task<Void, Never> {
        if report {
            undeliveredEnd = ended
            pendingRequest = .endVoting
            failedRequest = nil
        }
        let epoch = epoch
        return Task {
            var delivered = false
            for attempt in 0..<Self.endAttempts where !delivered {
                if attempt > 0 { await sleep(Self.backoff(attempt - 1)) }
                do {
                    try await service.end(ended)
                    delivered = true
                } catch VoteError.http(status: 404, _) {
                    delivered = true
                } catch {}
            }
            guard report, epoch == self.epoch else { return }
            pendingRequest = nil
            if delivered { undeliveredEnd = nil } else { failedRequest = .endVoting }
        }
    }

    // MARK: Checks

    /// VC4 and VC5. Ends the vote when the queue was rebuilt or fewer than two people are ready.
    private func groupIsUnchanged(_ epoch: Int) async -> Bool {
        let ready = await readyMemberCount()
        guard epoch == self.epoch, let snapshot else { return false }
        if ready >= 2, currentGeneration() == snapshot.generation { return true }
        finish(.groupChanged)
        return false
    }

    private func endIfExpired() -> Bool {
        guard let session, clock.now >= session.expiresAt else { return false }
        finish(.expired)
        return true
    }

    // MARK: Polling

    private func startLoop() {
        loop?.cancel()
        guard isActive, session != nil else { return }
        let epoch = epoch
        loop = Task {
            if needsMaintenance {
                // Its own task, so leaving the app again doesn't cancel maintenance halfway.
                await Task { await maintain() }.value
                guard !Task.isCancelled else { return }
                needsMaintenance = false
            }
            var failures = 0
            while !Task.isCancelled {
                do {
                    guard !endIfExpired(), await groupIsUnchanged(epoch), !Task.isCancelled,
                          let session, let view else { return }
                    let fresh = try await service.state(session, since: view.version)
                    guard epoch == self.epoch else { return }
                    if let fresh { apply(fresh) }
                    guard !Task.isCancelled else { return }
                    connectionProblem = nil
                    failures = 0
                    try await advance(epoch)
                    guard !Task.isCancelled else { return }
                    await sleep(Self.pollInterval)
                } catch {
                    guard !Task.isCancelled, epoch == self.epoch else { return }
                    if Self.isGone(error) { finish(.expired); return }
                    connectionProblem = Self.problem(error)
                    await sleep(Self.backoff(failures))
                    failures += 1
                }
            }
        }
    }

    /// Returns whether the view was newer than the one on screen (VC3).
    @discardableResult
    private func apply(_ fresh: VoteView) -> Bool {
        guard let view, fresh.version > view.version else { return false }
        if fresh.round != view.round {
            failedRequest = nil
            closeRefused = false
            if pendingRequest == .closeRound { pendingRequest = nil }
        }
        if (fresh.counts?.answered ?? 0) > 0 { closeRefused = false }
        self.view = fresh
        switch fresh.phase {
        case .swipe: phase = .swipe
        case .needsCandidates: phase = .needsCandidates
        case .rating: phase = .rating
        case .result: phase = .result
        case .noPick: phase = .noPick
        case .ended: finish(.expired); return true
        }
        if phase != .result {
            winnerStatus = nil
        } else if !isInSnapshot(fresh.result?.winner.id) {
            winnerStatus = .unverified
        } else if winnerStatus == nil {
            winnerStatus = .checking
        }
        return true
    }

    private func isInSnapshot(_ id: String?) -> Bool {
        snapshot?.candidates.contains { $0.id == id } ?? false
    }

    /// What the app does by itself in the current phase. Runs only inside the loop, after a successful read.
    private func advance(_ epoch: Int) async throws {
        if phase == .needsCandidates, failedRequest != .sendPicks {
            await sendFreshPicks(epoch)
        }
        if phase == .result, !winnerHandled, winnerStatus != .unverified {
            try await releaseWinner(epoch)
        }
    }

    private func sendFreshPicks(_ epoch: Int) async {
        guard let session, let snapshot, let round = view?.round else { return }
        pendingRequest = .sendPicks
        do {
            let fresh = try await repeatingWhenLimited(epoch) {
                guard await self.groupIsUnchanged(epoch), !Task.isCancelled else { throw CancellationError() }
                return try await self.service.addCandidates(session, round: round, candidates: snapshot.second)
            }
            guard epoch == self.epoch else { return }
            clearPending(.sendPicks)
            apply(fresh)
        } catch {
            guard epoch == self.epoch else { return }
            clearPending(.sendPicks)
            if !Task.isCancelled { fail(.sendPicks, error) }
        }
    }

    /// VC4. Each pass reads the server again, so neither a pending result nor a finished draw is trusted.
    private func releaseWinner(_ epoch: Int) async throws {
        while let session, let view {
            let fresh = try await service.state(session, since: nil)
            guard epoch == self.epoch, !Task.isCancelled, let fresh, fresh.version >= view.version else { return }
            apply(fresh)
            guard epoch == self.epoch, phase == .result, let result = fresh.result,
                  isInSnapshot(result.winner.id) else { return }
            if result.tiebreak != nil, !drawShown {
                winnerStatus = .drawing
                await sleep(Self.drawTime)
                guard !Task.isCancelled, !endIfExpired() else { return }
                drawShown = true
                continue
            }
            guard await groupIsUnchanged(epoch), !Task.isCancelled, !endIfExpired() else { return }
            winnerHandled = true
            winnerStatus = .confirmed
            _ = await openWinner(result.winner.id)
            return
        }
    }

    private func openWinner(_ id: String) async -> Bool {
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(id)") else { return false }
        return await openURL(url)
    }

    // MARK: Round changes

    private func close(readFirst: Bool) -> Task<Void, Never> {
        guard let session, let round = view?.round else { return Task {} }
        pendingRequest = .closeRound
        failedRequest = nil
        closeRefused = false
        let epoch = epoch
        return Task {
            do {
                let fresh = try await repeatingWhenLimited(epoch) {
                    if readFirst, let now = try await self.service.state(session, since: nil), now.round != round {
                        return now
                    }
                    guard epoch == self.epoch else { throw CancellationError() }
                    return try await self.service.closeRound(session, round: round)
                }
                guard epoch == self.epoch else { return }
                clearPending(.closeRound)
                connectionProblem = nil
                // During maintenance the loop picks the new phase up by itself afterwards (VC1).
                if apply(fresh), !needsMaintenance { startLoop() }
            } catch {
                guard epoch == self.epoch else { return }
                clearPending(.closeRound)
                // The round may already have moved on if a poll overtook this answer.
                if view?.round == round { fail(.closeRound, error) }
            }
        }
    }

    private func clearPending(_ request: Request) {
        if pendingRequest == request { pendingRequest = nil }
    }

    private func fail(_ request: Request, _ error: any Error) {
        switch error as? VoteError {
        case .http(status: 409, code: "no_answers"): closeRefused = true
        case .http(status: 409, _): break // The session moved on, and the next poll shows where.
        case let error? where Self.isGone(error): finish(.expired)
        default: failedRequest = request
        }
    }

    /// A 429 means the server did nothing, so the same request is safe to send again.
    private func repeatingWhenLimited<T: Sendable>(_ epoch: Int, _ request: @MainActor () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            do {
                return try await request()
            } catch VoteError.http(status: 429, _) {
                guard epoch == self.epoch, !Task.isCancelled else { throw CancellationError() }
                connectionProblem = .rateLimited
                await sleep(Self.backoff(attempt))
                attempt += 1
                guard epoch == self.epoch, !Task.isCancelled else { throw CancellationError() }
            }
        }
    }

    /// 2 s, doubling up to 30 s.
    static func backoff(_ attempt: Int) -> Duration { .seconds(min(30, 2 << min(attempt, 4))) }

    /// 401 can't recover either: the server doesn't know this host key.
    private static func isGone(_ error: any Error) -> Bool {
        switch error as? VoteError {
        case .http(status: 404, _), .http(status: 401, _): true
        default: false
        }
    }

    private static func problem(_ error: any Error) -> ConnectionProblem {
        switch error as? VoteError {
        case .network: .offline
        case .http(status: 429, _): .rateLimited
        default: .server
        }
    }
}
