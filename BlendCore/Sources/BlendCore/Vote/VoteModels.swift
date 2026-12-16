import Foundation

// Wire types for the vote server. `vote/API.md` is the authority for the JSON.

/// The one thing the app sends about a pick (V1). Adding a field here widens what leaves the phone.
public struct VoteCandidate: Encodable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let channel: String
    public let thumb: String?
    public let rank: Int

    /// `position` is the pick's place in the group's order, starting at 1.
    public init(_ item: QueueItem, position: Int) {
        id = item.video.id
        title = Self.field(item.video.title, fallback: "Untitled")
        channel = Self.field(item.video.channelTitle, fallback: "Unknown")
        thumb = item.video.thumbnailURL
        rank = position
    }

    /// The server counts UTF-16 units and rejects empty text.
    private static func field(_ text: String, fallback: String) -> String {
        var units = 0
        let cut = String(text.prefix { units += $0.utf16.count; return units <= 200 })
        return cut.isEmpty ? fallback : cut
    }
}

/// A created session. The host key lives only here, in memory, and is hidden from printing.
public struct VoteSession: Decodable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let code: String
    let hostKey: String
    public let url: URL
    public let expiresAt: Date
    public init(code: String, hostKey: String, url: URL, expiresAt: Date) {
        self.code = code; self.hostKey = hostKey; self.url = url; self.expiresAt = expiresAt
    }
    public var description: String { "VoteSession(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

public enum VotePhase: String, Codable, Sendable {
    case swipe, needsCandidates, rating, result, noPick, ended
}

public struct VoteItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var channel: String
    public var thumb: String?
    public init(id: String, title: String, channel: String, thumb: String? = nil) {
        self.id = id; self.title = title; self.channel = channel; self.thumb = thumb
    }
}

public struct Voter: Codable, Sendable, Equatable {
    /// Unique within a session: the server numbers repeats as "Sam (2)".
    public var name: String
    public var finished: Bool
    public init(name: String, finished: Bool) { self.name = name; self.finished = finished }
}

public struct VoteCounts: Codable, Sendable, Equatable {
    public var joined: Int
    public var finished: Int
    /// Voters with at least one answer in this round.
    public var answered: Int
    public init(joined: Int = 0, finished: Int = 0, answered: Int = 0) {
        self.joined = joined; self.finished = finished; self.answered = answered
    }
}

public struct VoteTotal: Codable, Sendable, Equatable {
    public var id: String
    public var total: Int
    public init(id: String, total: Int) { self.id = id; self.total = total }
}

public struct VoteTiebreak: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case coin, dice }
    public enum Face: String, Codable, Sendable { case heads, tails }
    public var kind: Kind
    /// Coin only. Heads is `options[0]`, tails is `options[1]`.
    public var face: Face?
    /// Dice only. 1 or 2 is `options[0]`, 3 or 4 is `options[1]`, 5 or 6 is `options[2]`.
    public var roll: Int?
    /// Tied video IDs in rank order.
    public var options: [String]
    public init(kind: Kind, face: Face? = nil, roll: Int? = nil, options: [String]) {
        self.kind = kind; self.face = face; self.roll = roll; self.options = options
    }
}

public struct VoteResult: Codable, Sendable, Equatable {
    public var winner: VoteItem
    /// Nil for an outright win in the swipe round.
    public var totals: [VoteTotal]?
    public var tiebreak: VoteTiebreak?
    public init(winner: VoteItem, totals: [VoteTotal]? = nil, tiebreak: VoteTiebreak? = nil) {
        self.winner = winner; self.totals = totals; self.tiebreak = tiebreak
    }
}

/// The host's view. An `ended` view carries only the first four fields.
public struct VoteView: Codable, Sendable, Equatable {
    public var version: Int
    public var round: Int
    public var phase: VotePhase
    public var expiresAt: Date
    public var set: Int?
    public var full: Bool?
    public var candidates: [VoteItem]?
    public var finalists: [VoteItem]?
    public var result: VoteResult?
    public var voters: [Voter]?
    public var counts: VoteCounts?
    public init(version: Int, round: Int, phase: VotePhase, expiresAt: Date, set: Int? = nil, full: Bool? = nil,
                candidates: [VoteItem]? = nil, finalists: [VoteItem]? = nil, result: VoteResult? = nil,
                voters: [Voter]? = nil, counts: VoteCounts? = nil) {
        self.version = version; self.round = round; self.phase = phase; self.expiresAt = expiresAt
        self.set = set; self.full = full; self.candidates = candidates; self.finalists = finalists
        self.result = result; self.voters = voters; self.counts = counts
    }
}

public enum VoteError: Error, Sendable, Equatable {
    /// No answer arrived, so the request may or may not have been applied.
    case network
    /// `code` is the stable `error` value from API.md, nil when the body had none.
    case http(status: Int, code: String?)
    /// A success status with a body this app can't read.
    case badResponse
}

public protocol VoteService: Sendable {
    /// 1 to 15 candidates.
    func create(_ candidates: [VoteCandidate]) async throws -> VoteSession
    /// Nil when nothing changed after version `since`.
    func state(_ session: VoteSession, since: Int?) async throws -> VoteView?
    func closeRound(_ session: VoteSession, round: Int) async throws -> VoteView
    /// 0 to 15 candidates. An empty list tells the server no picks are left.
    func addCandidates(_ session: VoteSession, round: Int, candidates: [VoteCandidate]) async throws -> VoteView
    func end(_ session: VoteSession) async throws
}
