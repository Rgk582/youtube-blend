import Foundation

// Interfaces between the owners. Only the integrator changes this file after phase 2.

public protocol Clock: Sendable {
    var now: Date { get }
}

public struct SystemClock: Clock {
    public init() {}
    public var now: Date { Date() }
}

// MARK: YouTube Data API (owner A)

public enum APIError: Error, Sendable, Equatable {
    case unauthorized
    /// The account has no YouTube channel (I4).
    case noChannel
    case quotaExceeded
    case network
    case server(Int)
}

public protocol YouTubeAPI: Sendable {
    /// Channel, up to 500 newest likes, up to 500 subscriptions, 5 newest own playlists (one page each).
    func snapshot(accessToken: String) async throws -> Snapshot
    /// Video IDs of the newest uploads for each channel, read from uploads playlists. Never uses search.
    func latestUploads(channelIDs: [String], perChannel: Int, accessToken: String) async throws -> [String]
    func search(_ query: String, after: Date, region: String, accessToken: String) async throws -> [String]
    /// Full metadata in batches of 50. IDs missing from the response are simply absent from the result.
    func videos(ids: [String], accessToken: String) async throws -> [Video]
    /// Quota units used since this instance was created, for the debug log.
    var unitsUsed: Int { get async }
}

// MARK: Google sign-in (owner C, implemented in the app target)

public struct Grant: Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.expiresAt = expiresAt
    }
}

public enum AuthError: Error, Sendable, Equatable {
    case cancelled
    /// The refresh token is no longer valid (R4).
    case invalidGrant
    case network
    case other(String)
}

public enum RevokeOutcome: Sendable, Equatable {
    case revoked
    case alreadyInvalid
    /// Any other rejection: the item is dropped and the manual-removal link is shown (D4).
    case rejected
}

public protocol AuthService: Sendable {
    /// Interactive sign-in in an ephemeral browser session, PKCE, scope youtube.readonly, offline access.
    func signIn() async throws -> Grant
    /// Throws `AuthError.invalidGrant` or `.network`.
    func refresh(refreshToken: String) async throws -> Grant
    /// Throws `AuthError.network` for transient failures.
    func revoke(token: String) async throws -> RevokeOutcome
}

/// Keychain wrapper. Values never go to files, defaults or logs (P1).
public protocol SecretStore: Sendable {
    func read(_ key: String) throws -> String?
    func write(_ value: String, for key: String) throws
    func delete(_ key: String) throws
    func allKeys() throws -> [String]
}

// MARK: People, retention and deletion (owner C)

public enum PeopleError: Error, Sendable, Equatable {
    /// Re-sign-in returned a different channel (I3).
    case channelMismatch
    case noChannel
    /// The person chose not to update the record that already holds this channel.
    case duplicateDeclined
    case auth(AuthError)
    case api(APIError)
}

public struct RevocationNotice: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case pending, removeManually }
    public var kind: Kind
    public init(kind: Kind) { self.kind = kind }
}

/// The single owner of account records, profiles, tokens and deletion operations.
public protocol PeopleStoring: Actor {
    func accounts() -> [AccountRecord]
    /// The only way to read a profile. Deletes and returns nil when expired (R1).
    func profile(for id: PersonID) -> TasteProfile?
    /// Ready members with unexpired profiles, for the blender (R5).
    func members() -> [Member]
    /// Replays unfinished deletions, purges expired data, then refreshes what is due (R2, D6).
    func maintain() async
    /// Signs in and adds a person, or updates the existing record with the same channel (I2, I6).
    /// `confirmUpdate` gets that existing record before anything is written. False throws `duplicateDeclined`.
    func add(typedName: String, consent: Consent, confirmUpdate: @Sendable (AccountRecord) async -> Bool) async throws -> AccountRecord
    /// Re-sign-in for an existing record. Full consent reset when it has no channel ID (I3, I7).
    func reconnect(_ id: PersonID, consent: Consent) async throws -> AccountRecord
    /// Turning the name on needs a fresh matching sign-in (C3). Turning it off never does.
    func setShowName(_ on: Bool, for id: PersonID) async throws
    func rename(_ id: PersonID, to name: String)
    func forget(_ id: PersonID) async -> RevocationNotice?
    func deleteAll() async -> RevocationNotice?
    /// `.removeManually` once, after `maintain()` dropped a token Google never confirmed as removed (D4).
    /// Ask after each `maintain()`.
    func takeNotice() -> RevocationNotice?
    /// A valid access token for API calls on behalf of a ready member, refreshed if needed.
    func accessToken(for id: PersonID) async throws -> String
    /// Fires after any change that affects the queue: expiry, authorization loss, name switch, deletion (R6).
    /// Each call returns its own stream, and every stream gets every event.
    func changes() -> AsyncStream<Void>
}
