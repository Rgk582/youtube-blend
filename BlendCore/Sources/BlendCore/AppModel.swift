import Foundation
import Observation

/// Joins the people store, YouTube, the blender and voting into the one state the screens read.
/// Every read of the store goes through `sync()`, so picks never outlive the group they were made for (R6, A9).
@MainActor @Observable
public final class AppModel {
    public enum BuildStep: Sendable { case updatingSummaries, findingVideos, choosing }
    public enum BuildFailure: Sendable { case network, quota, other }
    public enum BuildState: Sendable, Equatable {
        case idle, running(BuildStep), needsMembers, empty, failed(BuildFailure)
    }
    public enum RemovalNotice: Sendable { case removed, pending, removeManually }
    public enum SignInStep: Sendable { case waitingForGoogle, makingSummary }

    /// The version of the consent text on screen (C2).
    public static let consentVersion = 1
    static let playlistLimit = 50

    /// False until unfinished deletions were replayed, so a removed person is never shown.
    public private(set) var isLoaded = false
    public private(set) var people: [AccountRecord] = []
    /// The people a blend would use, in saved order.
    public private(set) var members: [Member] = []
    @ObservationIgnored var roomRequest: @Sendable (String, String?, [String:String]) async throws -> Data = FriendRoom.post
    private var room: FriendRoom?
    public private(set) var visitors: [Member] = []
    public private(set) var inviteMessage: String?
    public private(set) var inviting = false
    public var inviteURL: URL? { room?.url }
    public var canInvite: Bool { members.count > visitors.count }
    private var roomRevision = 0
    private let secrets: any SecretStore
    private static let discoveryKey = "discovery.access"
    public var hasDiscoveryAccess: Bool { (try? secrets.read(Self.discoveryKey)) != nil }
    private let discovery: @Sendable (DiscoveryRequest, String) async throws -> [String]
    public private(set) var discovering = false
    private var previousSuggestions: Set<String> = []
    public private(set) var picks: [QueueItem] = []
    public private(set) var buildState = BuildState.idle
    /// The picks on screen replaced earlier ones because the group changed.
    public private(set) var picksFollowGroupChange = false
    /// Picks YouTube accepted since the last `build()`.
    public private(set) var opened: Set<String> = []
    public private(set) var failedToOpen: String?
    /// The playlist link failed, so `playAll()` opens one pick per call.
    public private(set) var playsOneAtATime = false
    public private(set) var removalNotice: RemovalNotice?
    public var signInStep: SignInStep? { signInProgress.step }
    public var nextPick: QueueItem? { picks.first { !opened.contains($0.id) } }

    @ObservationIgnored public let store: PeopleStore
    @ObservationIgnored public private(set) lazy var vote = makeVote()

    /// Goes up when someone leaves or a visitor joins. Picks and votes from an older generation are invalid (VC4).
    @ObservationIgnored private(set) var generation = 0
    /// Each member's channel, which tells a reconnected person from a different one.
    @ObservationIgnored private var group: [PersonID: String] = [:]
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var maintaining: Task<Void, Never>?
    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isActive = true

    private let signInProgress: SignInProgress
    @ObservationIgnored private let api: any YouTubeAPI
    @ObservationIgnored private let voteService: any VoteService
    @ObservationIgnored private let clock: any Clock
    @ObservationIgnored private let region: String
    @ObservationIgnored private let sleep: @Sendable (Duration) async -> Void
    @ObservationIgnored private let openURL: @MainActor (URL) async -> Bool

    public init(auth: any AuthService, api: any YouTubeAPI, secrets: any SecretStore, voteService: any VoteService,
                directory: URL, region: String, clock: any Clock = SystemClock(),
                sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
                discovery: @escaping @Sendable (DiscoveryRequest, String) async throws -> [String] = { try await $0.send(access: $1) },
                openURL: @escaping @MainActor (URL) async -> Bool) {
        let progress = SignInProgress()
        signInProgress = progress
        store = PeopleStore(auth: ReportingAuth(base: auth, progress: progress), api: api, secrets: secrets, clock: clock,
                            directory: directory, requiredConsentVersion: Self.consentVersion)
        self.secrets = secrets
        self.discovery = discovery
        self.api = api; self.voteService = voteService; self.clock = clock; self.region = region
        self.sleep = sleep; self.openURL = openURL
    }

    private func makeVote() -> VoteSessionController {
        VoteSessionController(
            service: voteService, clock: clock, sleep: sleep,
            maintain: { [weak self] in await self?.maintain() },
            changes: { [store] in await store.changes() },
            currentGeneration: { [weak self] in self?.generation ?? -1 },
            readyMemberCount: { [weak self] in
                // The controller reads the generation right after this, so it must be current.
                await self?.sync()
                return self?.members.count ?? 0
            },
            openURL: { [weak self] url in
                guard let self, await openURL(url) else { return false }
                if let winner = vote.result?.winner.id { opened.insert(winner) }
                return true
            })
    }

    // MARK: Lifecycle

    /// Call once when the first screen appears.
    public func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        let changes = await store.changes()
        Task { [weak self] in
            for await _ in changes { await self?.sync() }
        }
        await sync()
        isLoaded = true
        await maintain()
    }

    /// Call when the app enters and leaves the foreground.
    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        vote.setActive(active)
        if active { Task { await maintain() } }
    }

    /// Callers share one run, because the vote controller also asks for one on returning to the foreground.
    public func maintain() async {
        if let maintaining { return await maintaining.value }
        let task = Task {
            await store.maintain()
            if await store.takeNotice() != nil { removalNotice = .removeManually }
            await sync()
            maintaining = nil
        }
        maintaining = task
        await task.value
    }

    /// Reads the store and drops or rewrites whatever no longer fits. Runs one at a time, so an older read never wins.
    private func sync() async {
        let previous = syncing
        let task = Task {
            await previous?.value
            let members = await store.members()
            apply(await store.accounts(), members)
        }
        syncing = task
        await task.value
    }

    private func apply(_ accounts: [AccountRecord], _ candidates: [Member]) {
        // Someone can leave between the two reads.
        let ready = Dictionary(uniqueKeysWithValues: accounts.filter { $0.state == .ready }.map { ($0.id, $0) })
        people = accounts
        members = candidates.filter { ready[$0.id] != nil }
        if members.isEmpty, let old = room {
            room = nil
            visitors = []
            roomRevision += 1
            Task { _ = try? await roomRequest("/\(old.code)/end", old.host, [:]) }
        }
        members += visitors
        let previous = group
        group = Dictionary(uniqueKeysWithValues: members.map { ($0.id, ready[$0.id]?.channel?.id ?? "") })
        let visitorJoined = visitors.contains { previous[$0.id] == nil }
        if visitorJoined || previous.contains(where: { group[$0.key] != $0.value }) {
            generation += 1
            previousSuggestions = []
            guard !picks.isEmpty else { return }
            picks = []
            // A build that is already running sees the new generation and starts over by itself.
            if case .running = buildState { return }
            run(afterGroupChange: true)
        } else {
            let current = withCurrentNames(picks)
            if current != picks { picks = current }
        }
    }

    private func withCurrentNames(_ items: [QueueItem]) -> [QueueItem] {
        guard let first = items.first else { return [] }
        return Blender.rewriteReasons(items, members: members.filter { first.affinities[$0.id] != nil })
    }

    // MARK: People

    public func add(name: String, confirmUpdate: @Sendable (AccountRecord) async -> Bool) async throws -> AccountRecord {
        try await signingIn { try await store.add(typedName: name, consent: consent, confirmUpdate: confirmUpdate) }
    }

    public func reconnect(_ id: PersonID) async throws -> AccountRecord {
        try await signingIn { try await store.reconnect(id, consent: consent) }
    }

    /// Turning the name on opens Google. Turning it off has rewritten every reason when this returns.
    public func setShowName(_ on: Bool, for id: PersonID) async throws {
        if on { return try await signingIn { try await store.setShowName(true, for: id) } }
        // The switch holds even if saving it failed, so the reasons must follow before the error is shown.
        let result: (any Error)?
        do { try await store.setShowName(false, for: id); result = nil } catch { result = error }
        await sync()
        if let result { throw result }
    }

    public func rename(_ id: PersonID, to name: String) async {
        await store.rename(id, to: name)
        await sync()
    }

    /// Returns once the person is gone from this phone. Google's answer updates `removalNotice` later.
    public func forget(_ id: PersonID) async {
        await remove({ [store] in await store.forget(id) }, isDone: { !self.people.contains { $0.id == id } })
    }

    public func deleteAll() async {
        await endInvites()
        try? secrets.delete(Self.discoveryKey)
        await remove({ [store] in await store.deleteAll() }, isDone: { self.people.isEmpty })
    }

    public func dismissRemovalNotice() { removalNotice = nil }

    private func remove(_ work: @escaping @Sendable () async -> RevocationNotice?, isDone: () -> Bool) async {
        var hasAnswer = false
        Task {
            removalNotice = switch await work()?.kind {
            case nil: .removed
            case .pending: .pending
            case .removeManually: .removeManually
            }
            hasAnswer = true
        }
        // The store deletes before it contacts Google, so this takes a read or two.
        repeat { await sync() } while !isDone() && !hasAnswer
        if !hasAnswer { removalNotice = .removed }
    }

    private var consent: Consent { Consent(textVersion: Self.consentVersion, date: clock.now) }

    private func signingIn<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        signInProgress.step = .waitingForGoogle
        defer { signInProgress.step = nil }
        do {
            let value = try await body()
            await sync()
            return value
        } catch {
            // A failed reconnect can still have reset the old permission (I7).
            await sync()
            throw error
        }
    }

    // MARK: Picks

    /// Builds new picks. The ones on screen stay until it succeeds.
    @discardableResult
    public func build() -> Task<Void, Never> { run(afterGroupChange: false) }

    /// For Back on the build screen. A late result is ignored.
    public func cancelBuild() {
        building?.cancel()
        buildState = .idle
    }

    @discardableResult
    private func run(afterGroupChange: Bool) -> Task<Void, Never> {
        building?.cancel()
        buildState = .running(.updatingSummaries)
        picksFollowGroupChange = false
        let task = Task {
            while !Task.isCancelled {
                // Expired people are missing only until their refresh is done. This can't loop on the store's
                // change events, because refreshing a saved account does not change the visitor roster.
                await maintain()
                guard !Task.isCancelled else { return }
                let generation = generation, members = members
                guard members.count >= 2 else {
                    picks = []
                    buildState = .needsMembers
                    return
                }
                buildState = .running(.findingVideos)
                let result: Result<BlendOutcome, any Error>
                do {
                    let candidates = try await candidates(for: members)
                    try Task.checkCancellation()
                    buildState = .running(.choosing)
                    result = .success(await Self.blend(members, candidates, now: clock.now))
                } catch {
                    result = .failure(error)
                }
                await sync()
                guard !Task.isCancelled else { return }
                guard generation == self.generation else { continue }
                finish(result, afterGroupChange: afterGroupChange)
                return
            }
        }
        building = task
        return task
    }

    private func finish(_ result: Result<BlendOutcome, any Error>, afterGroupChange: Bool) {
        switch result {
        case let .success(.queue(items, _)):
            if !afterGroupChange {
                opened = []
                playsOneAtATime = false
            }
            failedToOpen = nil
            previousSuggestions = []
            picks = withCurrentNames(items)
            picksFollowGroupChange = afterGroupChange
            buildState = .idle
        case .success(.empty):
            picks = []
            buildState = .empty
        case .success(.needsMoreMembers):
            picks = []
            buildState = .needsMembers
        case let .failure(error):
            let failure: BuildFailure = switch error {
            case PeopleError.auth(.network), APIError.network: .network
            case APIError.quotaExceeded: .quota
            default: .other
            }
            buildState = .failed(failure)
        }
    }

    /// Uploads are public, so any member's sign-in can read them. The next one is tried when it is rejected.
    private func candidates(for members: [Member]) async throws -> [Video] {
        try await fetchVideos(for: members, ids: nil)
    }

    private func fetchVideos(for members: [Member], ids requested: [String]?) async throws -> [Video] {
        var rejection: any Error = PeopleError.auth(.invalidGrant)
        for member in members where !member.isVisitor {
            do {
                let token = try await store.accessToken(for: member.id)
                if let requested {
                    let videos = try await api.videos(ids: requested, accessToken: token)
                    return CandidatePlanner.playable(videos, region: region)
                }
                let uploads = try await api.latestUploads(channelIDs: CandidatePlanner.channels(for: members),
                                                          perChannel: CandidatePlanner.uploadsPerChannel, accessToken: token)
                let ids = (CandidatePlanner.coLikedVideoIDs(for: members) + uploads).prefix(CandidatePlanner.totalCap)
                return CandidatePlanner.playable(try await api.videos(ids: Array(ids), accessToken: token), region: region)
            } catch let error as PeopleError {
                rejection = error
            } catch APIError.unauthorized {
                rejection = APIError.unauthorized
            }
            try Task.checkCancellation()
        }
        throw rejection
    }

    /// Off the main actor: it scores up to 700 videos for each of 30 places.
    private nonisolated static func blend(_ members: [Member], _ candidates: [Video], now: Date) async -> BlendOutcome {
        Blender.blend(members: members, candidates: candidates, now: now)
    }

    // MARK: Opening in YouTube

    public func open(_ id: String) async {
        await sync()
        guard picks.contains(where: { $0.id == id }) else { return }
        let didOpen = await openLink("https://www.youtube.com/watch?v=\(id)")
        failedToOpen = didOpen ? nil : id
        if didOpen { opened.insert(id) }
    }

    /// Opens every pick from the first unopened one as a playlist, or only that one once `playsOneAtATime` is set.
    public func playAll() async {
        await sync()
        guard let first = picks.firstIndex(where: { !opened.contains($0.id) }) else { return }
        let ids = picks[first...].prefix(Self.playlistLimit).map(\.id)
        if !playsOneAtATime {
            if await openLink("https://www.youtube.com/watch_videos?video_ids=" + ids.joined(separator: ",")) {
                opened.formUnion(ids)
                failedToOpen = nil
                return
            }
            playsOneAtATime = true
        }
        await open(ids[0])
    }

    private func openLink(_ link: String) async -> Bool {
        guard let url = URL(string: link) else { return false }
        return await openURL(url)
    }

    // MARK: Voting

    public func startVoting() async {
        await sync()
        vote.start(queue: picks, generation: generation)
    }
}

@MainActor @Observable
private final class SignInProgress {
    var step: AppModel.SignInStep?
    nonisolated init() {}
}

/// The store's sign-in is one long call. This tells the screen when Google is done and YouTube is next.
private struct ReportingAuth: AuthService {
    let base: any AuthService
    let progress: SignInProgress

    func signIn() async throws -> Grant {
        let grant = try await base.signIn()
        await MainActor.run { progress.step = .makingSummary }
        return grant
    }
    func refresh(refreshToken: String) async throws -> Grant { try await base.refresh(refreshToken: refreshToken) }
    func revoke(token: String) async throws -> RevokeOutcome { try await base.revoke(token: token) }
}

extension AppModel {
    private var blendMembers: [Member] {
        members.filter { picks.first?.affinities[$0.id] != nil }
    }

    public var discoveryTopics: [String] { DiscoveryRequest.interests(blendMembers) }

    public func discover(access supplied: String = "", approvedTopics: [String]) async throws -> Int {
        guard !discovering else { throw DiscoveryError.unavailable }
        let access = supplied.isEmpty ? try secrets.read(Self.discoveryKey) ?? "" : supplied
        guard !access.isEmpty else { throw DiscoveryError.access }
        discovering = true
        defer { discovering = false }
        let roster = blendMembers, original = picks, version = generation
        func validate() async throws {
            await sync()
            try Task.checkCancellation()
            guard roster.count >= 2, roster == blendMembers, original == picks, version == generation,
                  approvedTopics == discoveryTopics, !approvedTopics.isEmpty, buildState == .idle,
                  vote.phase == .idle || vote.phase == .ended, vote.pendingRequest == nil,
                  vote.failedRequest != .endVoting else { throw DiscoveryError.changed }
        }
        await maintain()
        try await validate()
        let queries: [String]
        do {
            queries = try await discovery(DiscoveryRequest(topics: approvedTopics, candidates: nil), access)
        } catch DiscoveryError.access {
            try? secrets.delete(Self.discoveryKey)
            throw DiscoveryError.access
        }
        try await validate()
        if !supplied.isEmpty { try secrets.write(access, for: Self.discoveryKey) }
        let now = clock.now, cutoff = clock.now.addingTimeInterval(-365 * 86400)
        var seen = previousSuggestions.union(picks.map(\.id)).union(opened).union(roster.flatMap { $0.profile.liked.map(\.id) })
        var ids = [String]()
        for query in queries.prefix(2) where !query.isEmpty && query.count <= 96 {
            try await validate()
            let token = try await store.accessToken(for: roster[0].id)
            let hits = try await api.search(query, after: cutoff, region: region, accessToken: token)
            for id in hits.prefix(24) where seen.insert(id).inserted { ids.append(id) }
        }
        guard !ids.isEmpty else { throw DiscoveryError.noResults }
        try await validate()
        let videos = try await fetchVideos(for: roster, ids: ids)
        let known = Set(roster.flatMap { $0.profile.subscribedChannels.union($0.profile.channelLikeCounts.keys) })
        var channels = Set(picks.filter { $0.discovery }.map { $0.video.channelID })
        let eligible = videos.filter { ids.contains($0.id) && (cutoff...now).contains($0.publishedAt) && !$0.title.isEmpty }
            .sorted { a, b in
                let x = known.contains(a.channelID), y = known.contains(b.channelID)
                return x == y ? a.publishedAt > b.publishedAt : !x
            }.filter { channels.insert($0.channelID).inserted }.prefix(24)
        guard case let .queue(items, _) = Blender.blend(members: roster, candidates: Array(eligible), now: now)
        else { throw DiscoveryError.noResults }
        let options = eligible.map {
            DiscoveryRequest.Candidate(id: $0.id, title: String($0.title.prefix(60)), newChannel: !known.contains($0.channelID),
                                       days: Int(now.timeIntervalSince($0.publishedAt) / 86400))
        }
        try await validate()
        let ranked = try await discovery(DiscoveryRequest(topics: approvedTopics, candidates: options), access)
        try await validate()
        var allowed = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var fresh = [QueueItem]()
        for id in ranked.prefix(15) {
            guard var item = allowed.removeValue(forKey: id) else { continue }
            item.discovery = true
            fresh.append(item)
        }
        guard !fresh.isEmpty else { throw DiscoveryError.noResults }
        previousSuggestions.formUnion(picks.map(\.id))
        previousSuggestions.formUnion(fresh.map(\.id))
        let originals = picks.filter { !$0.discovery }
        let discoveries = fresh + picks.filter(\.discovery).prefix(15 - fresh.count)
        var queue = [QueueItem]()
        for i in 0..<max(originals.count, discoveries.count) {
            if discoveries.indices.contains(i) { queue.append(discoveries[i]) }
            if originals.indices.contains(i) { queue.append(originals[i]) }
        }
        picks = withCurrentNames(Array(queue.prefix(Blender.targetLength)))
        if !picks.contains(where: { $0.id == failedToOpen }) { failedToOpen = nil }
        return fresh.count
    }
}

extension AppModel {
    public func invite() async {
        guard room == nil, canInvite, !inviting else { return }
        inviting = true
        inviteMessage = nil
        defer { inviting = false }
        do {
            let data = try await roomRequest("", nil, [:])
            let created = try JSONDecoder().decode(FriendRoom.self, from: data)
            guard canInvite else { return }
            room = created
        } catch { inviteMessage = "Couldn’t create the invite. Try again." }
    }

    public func watchInvites() async {
        guard let room else { return }
        while !Task.isCancelled && self.room?.code == room.code {
            if clock.now.timeIntervalSince1970 * 1000 >= room.expiresAt {
                await endInvites()
                return
            }
            if isActive { await refreshInvites() }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    public func refreshInvites(removing id: UUID? = nil) async {
        guard let room else { return }
        let revision = roomRevision
        let voteCode = vote.phase == .ended ? nil : vote.linkURL?.lastPathComponent
        let fields = id.map { ["id": $0.uuidString.lowercased()] } ?? voteCode.map { ["vote": $0] } ?? [:]
        do {
            let action = id == nil ? "sync" : "remove"
            let data = try await roomRequest("/\(room.code)/\(action)", room.host, fields)
            guard revision == roomRevision, self.room?.code == room.code else { return }
            let roster = try JSONDecoder().decode(FriendRoom.Roster.self, from: data)
            let next = roster.guests.compactMap { guest -> Member? in
                if let existing = visitors.first(where: { $0.id == guest.id }) { return existing }
                guard var member = try? room.member(guest) else { return nil }
                member.isVisitor = true
                return member
            }
            inviteMessage = next.count == roster.guests.count ? nil : "A friend couldn’t join. Share the full link again."
            if next != visitors {
                roomRevision += 1
                visitors = next
                await sync()
            }
        } catch FriendRoom.Failure.expired {
            if self.room?.code == room.code { await endInvites() }
        } catch {
            if self.room?.code == room.code { inviteMessage = "Couldn’t update the group. Retrying…" }
        }
    }

    public func endInvites() async {
        guard let room else { return }
        self.room = nil
        roomRevision += 1
        inviteMessage = nil
        visitors = []
        await sync()
        do { _ = try await roomRequest("/\(room.code)/end", room.host, [:]) }
        catch FriendRoom.Failure.expired {}
        catch { inviteMessage = "Removed here. The link may stay open until it expires." }
    }
}
