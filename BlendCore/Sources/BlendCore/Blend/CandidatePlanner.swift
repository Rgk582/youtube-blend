import Foundation

public enum CandidatePlanner {
    public static let channelCount = 40
    public static let uploadsPerChannel = 15
    public static let coLikedCap = 100
    public static let totalCap = 700
    static let guaranteedPerMember = 6

    /// Top channels by summed affinity, with at least 6 of each member's own top channels.
    public static func channels(for members: [Member]) -> [String] {
        var total: [String: Double] = [:]
        let perMember = members.map { member in
            let profile = member.profile
            let own = Dictionary(uniqueKeysWithValues: Set(profile.subscribedChannels).union(profile.channelLikeCounts.keys)
                .map { ($0, Scoring.channelAffinity($0, profile)) })
            for (channel, affinity) in own { total[channel, default: 0] += affinity }
            return own.sorted { ranked($0.value, $1.value, $0.key, $1.key, profile) }.map(\.key)
        }
        let global = total.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)

        // Guarantees are dealt round-robin so the 40 cap holds even past six members.
        var chosen: [String] = []
        var seen = Set<String>()
        func take(_ channel: String) { if chosen.count < channelCount, seen.insert(channel).inserted { chosen.append(channel) } }
        for rank in 0..<guaranteedPerMember { for own in perMember where rank < own.count { take(own[rank]) } }
        global.forEach(take)
        let order = Dictionary(uniqueKeysWithValues: global.enumerated().map { ($1, $0) })
        return chosen.sorted { order[$0]! < order[$1]! }
    }

    /// Videos liked by two or more members, newest first, capped (B5). Uses stored dates only.
    public static func coLikedVideoIDs(for members: [Member]) -> [String] {
        var count: [String: Int] = [:]
        var date: [String: Date] = [:]
        for member in members {
            for liked in Set(member.profile.liked.map(\.id)) { count[liked, default: 0] += 1 }
            for liked in member.profile.liked { date[liked.id] = max(date[liked.id] ?? .distantPast, liked.publishedAt) }
        }
        return count.filter { $0.value >= 2 }.keys
            .sorted { date[$0]! != date[$1]! ? date[$0]! > date[$1]! : $0 < $1 }
            .prefix(coLikedCap).map { $0 }
    }

    /// Drops unplayable videos before queueing: not embeddable, private, unprocessed, region blocked,
    /// age restricted, live or upcoming, under 60 seconds. Never relaxed (B8).
    public static func playable(_ videos: [Video], region: String) -> [Video] {
        let region = region.uppercased()
        return videos.filter { video in
            isPlayableAnywhere(video) && !video.blockedRegions.contains { $0.uppercased() == region }
                && (video.allowedRegions.map { $0.contains { $0.uppercased() == region } } ?? true)
        }
    }

    static func isPlayableAnywhere(_ video: Video) -> Bool {
        video.embeddable && video.isPublic && video.isProcessed && !video.ageRestricted && !video.isLiveOrUpcoming
            && video.durationSeconds >= 60
    }

    private static func ranked(_ a: Double, _ b: Double, _ x: String, _ y: String, _ profile: TasteProfile) -> Bool {
        if a != b { return a > b }
        let (lx, ly) = (profile.channelLikeCounts[x] ?? 0, profile.channelLikeCounts[y] ?? 0)
        return lx != ly ? lx > ly : x < y
    }
}
