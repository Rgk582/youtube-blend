import Foundation

/// App display name. Never contains "YouTube".
public func appTitle() -> String { "Blend" }

// Entry points owned by B. Bodies are placeholders until phase 5.

public enum ProfileBuilder {
    /// Builds the stored taste profile from a snapshot. Pure.
    public static func build(from snapshot: Snapshot, personID: PersonID, now: Date) -> TasteProfile {
        TasteProfile(personID: personID, fetchedAt: now, subscribedChannels: [], channelLikeCounts: [:],
                     topics: [:], keywords: [], liked: [])
    }
}

public enum CandidatePlanner {
    public static let channelCount = 40
    public static let uploadsPerChannel = 15
    public static let coLikedCap = 100
    public static let totalCap = 700

    /// Top channels by summed affinity, with at least 6 of each member's own top channels.
    public static func channels(for members: [Member]) -> [String] { [] }
    /// Videos liked by two or more members, newest first, capped (B5). Uses stored dates only.
    public static func coLikedVideoIDs(for members: [Member]) -> [String] { [] }
    /// Drops unplayable videos before queueing: not embeddable, private, unprocessed, region blocked,
    /// age restricted, live or upcoming, under 60 seconds. Never relaxed (B8).
    public static func playable(_ videos: [Video], region: String) -> [Video] { videos }
}

public enum Blender {
    public static let targetLength = 30
    /// Scores and orders candidates for the group. Pure and deterministic (B0 to B8).
    public static func blend(members: [Member], candidates: [Video], now: Date) -> BlendOutcome {
        members.count < 2 ? .needsMoreMembers : .empty
    }
}
