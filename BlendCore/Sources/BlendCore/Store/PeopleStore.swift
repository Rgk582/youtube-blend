import Foundation

/// Account records, profiles, tokens and deletions. State can change across every `await`, so each one is
/// followed by a fresh read of the record or a generation check (R7, D2).
public actor PeopleStore: PeopleStoring {
    private struct CachedAccess {
        var generation: Int
        var token: String
        var expiresAt: Date
    }

    private struct SignIn {
        var refreshToken: String
        var access: Grant
        var snapshot: Snapshot
        var fetchedAt: Date
    }

    private let auth: any AuthService
    private let api: any YouTubeAPI
    private let secrets: any SecretStore
    private let clock: any Clock
    private let requiredConsentVersion: Int
    var files: PeopleFiles

    private var state = PeopleState()
    private var loaded = false
    private var access: [PersonID: CachedAccess] = [:]
    private var minting: [PersonID: (generation: Int, task: Task<String, any Error>)] = [:]
    private var refreshes: [PersonID: Task<Void, Never>] = [:]
    private var revocations: Task<Void, Never>?
    /// No revocation is sent while a sign-in is open, because it could cancel the grant being made (D5).
    private var openSignIns = 0
    /// People whose access Google did not confirm removed and whose token is gone from this phone.
    private var removeManually: Set<PersonID> = []
    private var nameSwitches: [PersonID: Int] = [:]
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    /// People who agreed to a consent text older than `requiredConsentVersion` are left out of blends (C2).
    public init(auth: any AuthService, api: any YouTubeAPI, secrets: any SecretStore, clock: any Clock = SystemClock(),
                directory: URL, requiredConsentVersion: Int = 1) {
        self.auth = auth; self.api = api; self.secrets = secrets; self.clock = clock
        self.requiredConsentVersion = requiredConsentVersion
        files = PeopleFiles(directory: directory)
    }

    // MARK: Reading

    public func accounts() -> [AccountRecord] {
        guard load() else { return [] }
        expire()
        return visible.map(\.record)
    }

    public func profile(for id: PersonID) -> TasteProfile? {
        guard load() else { return nil }
        expire()
        guard var account = account(id), account.fetchedAt != nil else { return nil }
        if let profile = files.profile(id), clock.now < profile.expiresAt { return profile }
        try? files.deleteProfile(id)
        account.fetchedAt = nil
        if account.record.state == .ready { account.record.state = .refreshDue }
        put(account)
        try? files.save(state)
        notify()
        return nil
    }

    public func members() -> [Member] {
        accounts().compactMap { record in
            guard record.state == .ready, hasCurrentConsent(record), let profile = profile(for: record.id) else { return nil }
            return Member(id: record.id, displayName: record.displayName, showName: record.preferences.showName, profile: profile)
        }
    }

    public func changes() -> AsyncStream<Void> {
        let key = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        listeners[key] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.removeListener(key) } }
        return stream
    }

    /// `.removeManually` once after a token was dropped without Google confirming removal, for example at the
    /// ID deadline during `maintain()` (D4). Kept in memory only.
    public func takeNotice() -> RevocationNotice? {
        guard !removeManually.isEmpty else { return nil }
        removeManually = []
        return RevocationNotice(kind: .removeManually)
    }

    // MARK: Maintenance

    public func maintain() async {
        guard load() else { return }
        runDeletions()
        reconcile()
        expire()
        await retryRevocations()
        let due = visible.filter { account in
            let profileIsFresh = account.fetchedAt.map { clock.now < $0.addingTimeInterval(TasteProfile.refreshAfter) } ?? false
            return !profileIsFresh && account.record.consent != nil && !tokenIsMissing(account.id)
        }
        await withTaskGroup(of: Void.self) { group in
            for account in due { group.addTask { await self.refresh(account.id) } }
        }
    }

    private func refresh(_ id: PersonID) async {
        if let running = refreshes[id] { return await running.value }
        let task = Task {
            await performRefresh(id)
            refreshes[id] = nil
        }
        refreshes[id] = task
        await task.value
    }

    private func performRefresh(_ id: PersonID) async {
        guard var account = account(id), account.record.consent != nil else { return }
        let generation = account.record.generation
        let startedAt = clock.now
        if account.fetchedAt == nil, account.record.state != .refreshDue {
            account.record.state = .refreshDue
            put(account)
            notify()
        }
        do {
            let token = try await mint(id)
            let snapshot = try await api.snapshot(accessToken: token)
            guard isCurrent(id, generation) else { return }
            expire()
            try commitRefresh(snapshot, for: id, fetchedAt: startedAt)
        } catch {
            guard isCurrent(id, generation) else { return }
            expire()
            guard var account = self.account(id), account.fetchedAt == nil else { return }
            account.record.state = .temporarilyUnavailable
            put(account)
            try? files.save(state)
            notify()
        }
    }

    private func commitRefresh(_ snapshot: Snapshot, for id: PersonID, fetchedAt: Date) throws {
        guard var account = account(id) else { return }
        let rivals = holders(of: snapshot.channelID, except: id)
        if rivals.contains(where: { $0.signInOrder > account.signInOrder }) {
            delete([id], mode: .discardOnly)
            return
        }
        let wasReady = account.record.state == .ready
        let before = state
        apply(snapshot, fetchedAt: fetchedAt, to: &account)
        put(account)
        mark(rivals.map(\.id), mode: .discardOnly)
        do {
            try files.saveProfile(ProfileBuilder.build(from: snapshot, personID: id, now: fetchedAt))
            try files.save(state)
        } catch {
            state = before
            throw error
        }
        runDeletions()
        if !wasReady || !rivals.isEmpty { notify() }
    }

    // MARK: Access tokens

    public func accessToken(for id: PersonID) async throws -> String {
        guard load() else { throw Self.storageError }
        expire()
        guard let account = account(id), account.record.state == .ready, hasCurrentConsent(account.record) else {
            throw PeopleError.auth(.other("This person is not ready"))
        }
        let generation = account.record.generation
        if let cached = access[id], cached.generation == generation, clock.now.addingTimeInterval(60) < cached.expiresAt {
            return cached.token
        }
        do {
            let token = try await mint(id)
            guard isCurrent(id, generation) else { throw CancellationError() }
            return token
        } catch {
            throw Self.peopleError(error)
        }
    }

    /// Exchanges the stored refresh token, shared by everyone waiting for the same person and generation.
    private func mint(_ id: PersonID) async throws -> String {
        guard let generation = account(id)?.record.generation else { throw CancellationError() }
        if let running = minting[id], running.generation == generation { return try await running.task.value }
        guard let refreshToken = try secrets.read(Self.tokenKey(id)) else { throw AuthError.invalidGrant }
        let task = Task {
            defer { if minting[id]?.generation == generation { minting[id] = nil } }
            do {
                let grant = try await auth.refresh(refreshToken: refreshToken)
                guard isCurrent(id, generation) else { throw CancellationError() }
                // Google usually sends no new refresh token. If saving one fails, the old one still works.
                if let rotated = grant.refreshToken { try? secrets.write(rotated, for: Self.tokenKey(id)) }
                access[id] = CachedAccess(generation: generation, token: grant.accessToken, expiresAt: grant.expiresAt)
                return grant.accessToken
            } catch AuthError.invalidGrant {
                if isCurrent(id, generation) { loseAuthorization(id) }
                throw AuthError.invalidGrant
            }
        }
        minting[id] = (generation, task)
        return try await task.value
    }

    /// The channel ID stays until it expires, so the same account can reconnect with its settings (R4, I5).
    private func loseAuthorization(_ id: PersonID) {
        guard var account = account(id) else { return }
        try? secrets.delete(Self.tokenKey(id))
        try? files.deleteProfile(id)
        access[id] = nil
        account.fetchedAt = nil
        account.record.state = .needsSignIn
        account.record.generation += 1
        put(account)
        try? files.save(state)
        expire()
        notify()
    }

    // MARK: Sign-in

    public func add(typedName: String, consent: Consent,
                    confirmUpdate: @Sendable (AccountRecord) async -> Bool) async throws -> AccountRecord {
        guard load() else { throw Self.storageError }
        await openSignIn()
        defer { openSignIns -= 1 }
        let signIn = try await signIn()
        // The holder can be forgotten or expire while the question is on screen.
        var confirmed: PersonID?
        while let holder = holders(of: signIn.snapshot.channelID).first {
            if holder.id == confirmed { return try commit(signIn, to: holder, consent: consent) }
            guard await confirmUpdate(holder.record) else { throw PeopleError.duplicateDeclined }
            if Task.isCancelled { throw PeopleError.auth(.cancelled) }
            confirmed = holder.id
            expire()
        }
        return try commit(signIn, to: StoredAccount(record: AccountRecord(typedName: typedName), signInOrder: 0), consent: consent)
    }

    public func reconnect(_ id: PersonID, consent: Consent) async throws -> AccountRecord {
        guard load() else { throw Self.storageError }
        expire()
        guard let account = account(id) else { throw PeopleError.auth(.cancelled) }
        if account.record.channel == nil { try resetConsent(id) }
        await openSignIn()
        defer { openSignIns -= 1 }
        let signIn = try await signIn()
        guard var account = self.account(id) else { throw PeopleError.auth(.cancelled) }
        if let channel = account.record.channel {
            guard channel.id == signIn.snapshot.channelID else { throw PeopleError.channelMismatch }
        } else if account.record.consent != nil {
            // The channel ID expired while Google was open.
            try resetConsent(id)
            account = self.account(id) ?? account
        }
        return try commit(signIn, to: account, consent: consent)
    }

    public func setShowName(_ on: Bool, for id: PersonID) async throws {
        guard load() else { throw Self.storageError }
        expire()
        guard var account = account(id), account.record.preferences.showName != on else {
            if !on { nameSwitches[id, default: 0] += 1 }
            return
        }
        nameSwitches[id, default: 0] += 1
        guard on else {
            account.record.preferences.showName = false
            put(account)
            notify()
            do { try files.save(state) } catch { throw Self.storageError }
            return
        }
        guard account.record.channel != nil else { throw PeopleError.channelMismatch }
        let request = nameSwitches[id]
        await openSignIn()
        defer { openSignIns -= 1 }
        let signIn = try await signIn()
        guard var account = self.account(id), nameSwitches[id] == request else { throw PeopleError.auth(.cancelled) }
        guard account.record.channel?.id == signIn.snapshot.channelID else { throw PeopleError.channelMismatch }
        account.record.preferences.showName = true
        _ = try commit(signIn, to: account, consent: account.record.consent)
    }

    public func rename(_ id: PersonID, to name: String) {
        guard load(), var account = account(id) else { return }
        account.record.typedName = name
        put(account)
        try? files.save(state)
        notify()
    }

    private func openSignIn() async {
        await retryRevocations()
        while let running = revocations { await running.value }
        openSignIns += 1
    }

    private func signIn() async throws -> SignIn {
        do {
            let startedAt = clock.now
            let grant = try await auth.signIn()
            guard let refreshToken = grant.refreshToken else { throw AuthError.other("Google sent no refresh token") }
            let snapshot = try await api.snapshot(accessToken: grant.accessToken)
            try Task.checkCancellation()
            expire()
            return SignIn(refreshToken: refreshToken, access: grant, snapshot: snapshot, fetchedAt: startedAt)
        } catch {
            throw Self.peopleError(error)
        }
    }

    /// Writes the token first: a token whose record was never saved is removed by `reconcile()`.
    private func commit(_ signIn: SignIn, to account: StoredAccount, consent: Consent?) throws -> AccountRecord {
        var account = account
        let id = account.id, key = Self.tokenKey(id), before = state
        let isNew = !state.accounts.contains { $0.id == id }
        state.lastSignIn += 1
        account.signInOrder = state.lastSignIn
        account.record.consent = consent
        account.record.generation += 1
        apply(signIn.snapshot, fetchedAt: signIn.fetchedAt, to: &account)
        put(account)
        mark(holders(of: signIn.snapshot.channelID, except: id).map(\.id), mode: .discardOnly)
        do {
            let oldToken = try secrets.read(key)
            do {
                try secrets.write(signIn.refreshToken, for: key)
                try files.saveProfile(ProfileBuilder.build(from: signIn.snapshot, personID: id, now: signIn.fetchedAt))
                try files.save(state)
            } catch {
                if let oldToken { try? secrets.write(oldToken, for: key) } else { try? secrets.delete(key) }
                if isNew { try? files.deleteProfile(id) }
                throw error
            }
        } catch {
            state = before
            throw Self.storageError
        }
        access[id] = CachedAccess(generation: account.record.generation, token: signIn.access.accessToken,
                                  expiresAt: signIn.access.expiresAt)
        // Sending these would cancel the grant just made (D5).
        for person in pendingIDs() where pending(person)?.channelID == signIn.snapshot.channelID {
            try? secrets.delete(Self.pendingKey(person))
        }
        runDeletions()
        notify()
        return account.record
    }

    /// Without a channel ID nothing proves the next sign-in is the same person (I5, I7).
    private func resetConsent(_ id: PersonID) throws {
        guard var account = account(id) else { return }
        do { try secrets.delete(Self.tokenKey(id)) } catch { throw Self.storageError }
        try? files.deleteProfile(id)
        access[id] = nil
        account.fetchedAt = nil
        account.record.consent = nil
        account.record.preferences = Preferences(showName: false)
        account.record.state = .needsSignIn
        account.record.generation += 1
        put(account)
        try? files.save(state)
        notify()
    }

    // MARK: Deletion

    public func forget(_ id: PersonID) async -> RevocationNotice? {
        guard load() else { return RevocationNotice(kind: .removeManually) }
        guard account(id) != nil else { return nil }
        delete([id], mode: .revoke)
        return await settleRevocations([id])
    }

    public func deleteAll() async -> RevocationNotice? {
        guard load() else { return RevocationNotice(kind: .removeManually) }
        delete(visible.map(\.id), mode: .revoke)
        return await settleRevocations(Set(state.deletions.map(\.id)).union(pendingIDs()))
    }

    private func settleRevocations(_ ids: Set<PersonID>) async -> RevocationNotice? {
        await retryRevocations(only: ids)
        let manual = !removeManually.isDisjoint(with: ids)
        removeManually.subtract(ids)
        if manual { return RevocationNotice(kind: .removeManually) }
        let open = Set(pendingIDs()).union(state.deletions.map(\.id))
        return open.isDisjoint(with: ids) ? nil : RevocationNotice(kind: .pending)
    }

    private func delete(_ ids: [PersonID], mode: DeletionTarget.Mode) {
        mark(ids, mode: mode)
        try? files.save(state)
        runDeletions()
        notify()
    }

    /// Adds deletion targets to the state. The caller saves it. Marked people are hidden at once.
    private func mark(_ ids: [PersonID], mode: DeletionTarget.Mode) {
        for id in ids {
            guard var account = account(id) else { continue }
            account.record.generation += 1
            put(account)
            state.deletions.append(DeletionTarget(id: id, mode: mode, createdAt: clock.now))
        }
    }

    /// D1's local steps for every open target. Each step can run again, and a failed target stays listed.
    private func runDeletions() {
        for target in state.deletions {
            let id = target.id
            access[id] = nil
            do {
                var needsAttempt = false
                if let token = try secrets.read(Self.tokenKey(id)) {
                    let channel = state.accounts.first { $0.id == id }?.record.channel
                    if target.mode == .revoke, try secrets.read(Self.pendingKey(id)) == nil {
                        if let channel, clock.now < channel.expiresAt {
                            let deadline = min(channel.expiresAt, target.createdAt.addingTimeInterval(PendingRevocation.keepFor))
                            let item = PendingRevocation(token: token, channelID: channel.id, deadline: deadline)
                            try secrets.write(String(decoding: JSONEncoder().encode(item), as: UTF8.self), for: Self.pendingKey(id))
                        } else {
                            needsAttempt = true
                        }
                    }
                    if !needsAttempt { try secrets.delete(Self.tokenKey(id)) }
                }
                try files.deleteProfile(id)
                state.accounts.removeAll { $0.id == id }
                if !needsAttempt { state.deletions.removeAll { $0.id == id } }
                try files.save(state)
            } catch {
                continue
            }
        }
    }

    /// Runs one at a time, so a sign-in can wait for whatever is already on its way to Google.
    private func retryRevocations(only ids: Set<PersonID>? = nil) async {
        while let running = revocations { await running.value }
        guard openSignIns == 0 else { return }
        let task = Task {
            await sendRevocations(only: ids)
            revocations = nil
        }
        revocations = task
        await task.value
    }

    private func sendRevocations(only ids: Set<PersonID>?) async {
        func included(_ id: PersonID) -> Bool { ids?.contains(id) ?? true }

        for id in pendingIDs() where included(id) {
            guard let item = pending(id) else { continue }
            if clock.now >= item.deadline {
                dropPending(id)
            } else if !holders(of: item.channelID).isEmpty {
                // Added again before the item was cleared. Both tokens belong to one grant.
                try? secrets.delete(Self.pendingKey(id))
            } else {
                do {
                    switch try await auth.revoke(token: item.token) {
                    case .revoked, .alreadyInvalid: try? secrets.delete(Self.pendingKey(id))
                    case .rejected: dropPending(id)
                    }
                } catch {
                    if clock.now >= item.deadline { dropPending(id) }
                }
            }
        }

        // Records without a channel ID get one attempt, and the token goes whatever the answer is (D1a).
        for target in state.deletions where target.mode == .revoke && included(target.id) {
            let id = target.id
            guard !state.accounts.contains(where: { $0.id == id }),
                  let token = try? secrets.read(Self.tokenKey(id)) else { continue }
            var outcome: RevokeOutcome?
            if !target.attempted {
                if let index = state.deletions.firstIndex(where: { $0.id == id }) { state.deletions[index].attempted = true }
                try? files.save(state)
                outcome = try? await auth.revoke(token: token)
            }
            if outcome != .revoked && outcome != .alreadyInvalid { removeManually.insert(id) }
            try? secrets.delete(Self.tokenKey(id))
        }
        runDeletions()
    }

    private func dropPending(_ id: PersonID) {
        try? secrets.delete(Self.pendingKey(id))
        removeManually.insert(id)
    }

    // MARK: Keeping state consistent

    /// Reads the files on first use and replays unfinished deletions before anything is shown (D6).
    /// Returns false while the files are unreadable, so locked data is never mistaken for no data.
    private func load() -> Bool {
        if loaded { return true }
        guard let saved = try? files.loadState() else { return false }
        state = saved
        loaded = true
        runDeletions()
        reconcile()
        expire()
        return true
    }

    /// Cleans up what an interrupted write, a lost Keychain or a reinstall leaves behind.
    private func reconcile() {
        let targets = Set(state.deletions.map(\.id))
        for id in ids(withPrefix: Self.tokenPrefix) where !targets.contains(id) && account(id)?.record.consent == nil {
            try? secrets.delete(Self.tokenKey(id))
        }
        for id in files.profileIDs() where account(id)?.fetchedAt == nil { try? files.deleteProfile(id) }
        for account in visible where account.record.state != .needsSignIn && tokenIsMissing(account.id) {
            loseAuthorization(account.id)
        }
    }

    /// Deletes API data that reached its expiry, and permissions nobody can be matched to any more (I5, R1).
    private func expire() {
        let now = clock.now
        var changed = false
        for var account in visible {
            var touched = false
            if let fetchedAt = account.fetchedAt, now >= fetchedAt.addingTimeInterval(TasteProfile.lifetime) {
                try? files.deleteProfile(account.id)
                account.fetchedAt = nil
                if account.record.state == .ready { account.record.state = .refreshDue }
                touched = true
            }
            if let channel = account.record.channel, now >= channel.expiresAt {
                account.record.channel = nil
                touched = true
            }
            if account.record.channel == nil, account.record.consent != nil, tokenIsMissing(account.id) {
                account.record.consent = nil
                account.record.preferences = Preferences(showName: false)
                account.record.state = .needsSignIn
                account.record.generation += 1
                touched = true
            }
            if touched {
                put(account)
                changed = true
            }
        }
        if changed {
            try? files.save(state)
            notify()
        }
    }

    // MARK: Helpers

    /// Everyone except people whose deletion has started.
    private var visible: [StoredAccount] {
        state.accounts.filter { account in !state.deletions.contains { $0.id == account.id } }
    }

    private func account(_ id: PersonID) -> StoredAccount? { visible.first { $0.id == id } }

    private func holders(of channelID: String, except id: PersonID? = nil) -> [StoredAccount] {
        visible.filter { $0.record.channel?.id == channelID && $0.id != id }
    }

    private func isCurrent(_ id: PersonID, _ generation: Int) -> Bool { account(id)?.record.generation == generation }

    private func hasCurrentConsent(_ record: AccountRecord) -> Bool {
        (record.consent?.textVersion ?? 0) >= requiredConsentVersion
    }

    private func put(_ account: StoredAccount) {
        if let index = state.accounts.firstIndex(where: { $0.id == account.id }) {
            state.accounts[index] = account
        } else {
            state.accounts.append(account)
        }
    }

    private func apply(_ snapshot: Snapshot, fetchedAt: Date, to account: inout StoredAccount) {
        account.fetchedAt = fetchedAt
        account.record.channel = ChannelIdentity(id: snapshot.channelID, title: snapshot.channelTitle,
                                                 expiresAt: fetchedAt.addingTimeInterval(TasteProfile.lifetime))
        account.record.state = .ready
    }

    private func notify() { for listener in listeners.values { listener.yield() } }

    private func removeListener(_ key: UUID) { listeners[key] = nil }

    /// False when the secret store cannot answer, so a locked Keychain never counts as a lost sign-in.
    private func tokenIsMissing(_ id: PersonID) -> Bool {
        do { return try secrets.read(Self.tokenKey(id)) == nil } catch { return false }
    }

    private func pending(_ id: PersonID) -> PendingRevocation? {
        guard let text = try? secrets.read(Self.pendingKey(id)) else { return nil }
        return try? JSONDecoder().decode(PendingRevocation.self, from: Data(text.utf8))
    }

    private func pendingIDs() -> [PersonID] { ids(withPrefix: Self.pendingPrefix) }

    private func ids(withPrefix prefix: String) -> [PersonID] {
        ((try? secrets.allKeys()) ?? []).filter { $0.hasPrefix(prefix) }.compactMap { UUID(uuidString: String($0.dropFirst(prefix.count))) }
    }

    static let tokenPrefix = "token."
    static let pendingPrefix = "pending."
    static func tokenKey(_ id: PersonID) -> String { tokenPrefix + id.uuidString }
    static func pendingKey(_ id: PersonID) -> String { pendingPrefix + id.uuidString }

    private static let storageError = PeopleError.auth(.other("Blend could not save to this phone"))

    private static func peopleError(_ error: any Error) -> PeopleError {
        switch error {
        case let error as PeopleError: error
        case let error as AuthError: .auth(error)
        case APIError.noChannel: .noChannel
        case let error as APIError: .api(error)
        case is CancellationError: .auth(.cancelled)
        default: storageError
        }
    }
}
