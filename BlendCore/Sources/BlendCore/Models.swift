import Foundation

// Shared data types. Rule numbers (I1, R1, B5...) refer to the build plan's binding rules.

public typealias PersonID = UUID

public enum AccountState: String, Codable, Sendable {
    case ready, refreshDue, temporarilyUnavailable, needsSignIn
}

public struct Consent: Codable, Sendable, Equatable {
    public var textVersion: Int
    public var date: Date
    public init(textVersion: Int, date: Date) { self.textVersion = textVersion; self.date = date }
}

public struct Preferences: Codable, Sendable, Equatable {
    /// On for a new person, off after a consent reset (I5, I7).
    public var showName: Bool
    public init(showName: Bool = true) { self.showName = showName }
}

/// YouTube API data inside an account record. Deleted at `expiresAt` unless refreshed (I5).
public struct ChannelIdentity: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var expiresAt: Date
    public init(id: String, title: String, expiresAt: Date) { self.id = id; self.title = title; self.expiresAt = expiresAt }
}

/// One person on this phone, keyed by a local UUID (I1). Holds no API data except `channel`.
public struct AccountRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: PersonID
    public var typedName: String
    public var channel: ChannelIdentity?
    public var consent: Consent?
    public var preferences: Preferences
    public var state: AccountState
    /// Bumped on deletion, credential replacement and authorization loss (R7).
    public var generation: Int
    public init(id: PersonID = UUID(), typedName: String, channel: ChannelIdentity? = nil, consent: Consent? = nil,
                preferences: Preferences = Preferences(), state: AccountState = .needsSignIn, generation: Int = 0) {
        self.id = id; self.typedName = typedName; self.channel = channel; self.consent = consent
        self.preferences = preferences; self.state = state; self.generation = generation
    }
    public var displayName: String { typedName.isEmpty ? (channel?.title ?? "") : typedName }
}

public struct LikedVideo: Codable, Sendable, Hashable {
    public var id: String
    public var publishedAt: Date
    public init(id: String, publishedAt: Date) { self.id = id; self.publishedAt = publishedAt }
}

/// The only stored form of a person's YouTube data. Never shown on screen (C5).
public struct TasteProfile: Codable, Sendable, Equatable {
    public static let lifetime: TimeInterval = 30 * 86_400
    public static let refreshAfter: TimeInterval = 25 * 86_400

    public var personID: PersonID
    public var fetchedAt: Date
    public var subscribedChannels: Set<String>
    /// Channel ID to number of liked videos from that channel.
    public var channelLikeCounts: [String: Int]
    /// Normalized counts of topic categories and category IDs.
    public var topics: [String: Double]
    /// Top 200 lowercase tokens from tags and titles.
    public var keywords: Set<String>
    /// Liked videos with publish dates, used for exclusion and the co-liked cap (B5).
    public var liked: [LikedVideo]

    public var expiresAt: Date { fetchedAt.addingTimeInterval(Self.lifetime) }
    public var refreshDueAt: Date { fetchedAt.addingTimeInterval(Self.refreshAfter) }

    public init(personID: PersonID, fetchedAt: Date, subscribedChannels: Set<String>, channelLikeCounts: [String: Int],
                topics: [String: Double], keywords: Set<String>, liked: [LikedVideo]) {
        self.personID = personID; self.fetchedAt = fetchedAt; self.subscribedChannels = subscribedChannels
        self.channelLikeCounts = channelLikeCounts; self.topics = topics; self.keywords = keywords; self.liked = liked
    }
}

/// Video metadata from `videos.list` (snippet, topicDetails, contentDetails, status). Kept in memory only.
/// Videos open in the YouTube app, so `embeddable` and `ageRestricted` no longer filter anything.
public struct Video: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var channelID: String
    public var channelTitle: String
    public var title: String
    /// From `snippet.thumbnails` (medium, else default). Never built by hand.
    public var thumbnailURL: String?
    public var tags: [String]
    public var topics: [String]
    public var categoryID: String?
    public var durationSeconds: Int
    public var publishedAt: Date
    public var isLiveOrUpcoming: Bool
    public var embeddable: Bool
    public var isPublic: Bool
    public var isProcessed: Bool
    public var ageRestricted: Bool
    /// Region codes where playback is blocked. Empty when `allowedRegions` is used instead.
    public var blockedRegions: Set<String>
    /// When set, playback is allowed only in these regions.
    public var allowedRegions: Set<String>?

    public init(id: String, channelID: String, channelTitle: String, title: String, thumbnailURL: String? = nil, tags: [String] = [], topics: [String] = [],
                categoryID: String? = nil, durationSeconds: Int, publishedAt: Date, isLiveOrUpcoming: Bool = false,
                embeddable: Bool = true, isPublic: Bool = true, isProcessed: Bool = true, ageRestricted: Bool = false,
                blockedRegions: Set<String> = [], allowedRegions: Set<String>? = nil) {
        self.id = id; self.channelID = channelID; self.channelTitle = channelTitle; self.title = title
        self.thumbnailURL = thumbnailURL; self.tags = tags
        self.topics = topics; self.categoryID = categoryID; self.durationSeconds = durationSeconds; self.publishedAt = publishedAt
        self.isLiveOrUpcoming = isLiveOrUpcoming; self.embeddable = embeddable; self.isPublic = isPublic
        self.isProcessed = isProcessed; self.ageRestricted = ageRestricted; self.blockedRegions = blockedRegions
        self.allowedRegions = allowedRegions
    }
}

/// Everything read for one person in one sign-in or refresh.
public struct Snapshot: Sendable, Equatable {
    public var channelID: String
    public var channelTitle: String
    public var likedVideos: [Video]
    public var subscribedChannelIDs: [String]
    public var playlistVideos: [Video]
    public init(channelID: String, channelTitle: String, likedVideos: [Video], subscribedChannelIDs: [String], playlistVideos: [Video]) {
        self.channelID = channelID; self.channelTitle = channelTitle; self.likedVideos = likedVideos
        self.subscribedChannelIDs = subscribedChannelIDs; self.playlistVideos = playlistVideos
    }
}

/// A person as the blender sees them: only `ready` people with an unexpired profile (R5).
public struct Member: Sendable, Equatable {
    public var id: PersonID
    public var displayName: String
    public var showName: Bool
    public var profile: TasteProfile
    var isVisitor = false
    public init(id: PersonID, displayName: String, showName: Bool, profile: TasteProfile) {
        self.id = id; self.displayName = displayName; self.showName = showName; self.profile = profile
    }
}

/// A piece of a "why this pick" line. `person` is set when the piece is that person's name.
public struct ReasonPart: Sendable, Equatable {
    public var text: String
    public var person: PersonID?
    public init(_ text: String, person: PersonID? = nil) { self.text = text; self.person = person }
}

public struct QueueItem: Sendable, Identifiable, Equatable {
    public var video: Video
    /// The "why this pick" line. Names a channel or broad topic only (C4).
    public var reason: [ReasonPart]
    /// Per-member affinity after the sparse shrink, each in 0...1. Not shown on screen.
    public var affinities: [PersonID: Double]
    var discovery = false
    public var groupScore: Double
    public var id: String { video.id }
    public var explanation: String { reason.map(\.text).joined() }
    /// The people the reason names, in the order they appear. Empty when it names nobody.
    public var named: [PersonID] { reason.compactMap(\.person) }
    public init(video: Video, reason: [ReasonPart], affinities: [PersonID: Double], groupScore: Double) {
        self.video = video; self.reason = reason; self.affinities = affinities; self.groupScore = groupScore
    }
}

public enum BlendOutcome: Sendable, Equatable {
    /// Fewer than two ready members (B0).
    case needsMoreMembers
    /// No eligible candidates at all (B7).
    case empty
    /// Up to `Blender.targetLength` items. `relaxation` is the B6 step used, 0 for none.
    case queue([QueueItem], relaxation: Int)
}
