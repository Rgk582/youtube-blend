import Foundation

public enum ProfileBuilder {
    static let keywordLimit = 200
    static let playlistWeight = 0.5
    static let stopwords: Set<String> = [
        "the", "and", "for", "with", "you", "your", "this", "that", "from", "are", "was", "were", "but", "not",
        "all", "how", "what", "why", "who", "when", "out", "our", "its", "has", "have", "had", "can", "will",
        "just", "get", "got", "into", "about", "more", "than", "then", "they", "them", "their", "his", "her",
        "she", "him", "one", "off", "too", "very", "official", "video", "ft", "feat",
    ]

    /// Builds the stored taste profile from a snapshot. Pure.
    public static func build(from snapshot: Snapshot, personID: PersonID, now: Date) -> TasteProfile {
        var channelLikeCounts: [String: Int] = [:]
        for video in snapshot.likedVideos { channelLikeCounts[video.channelID, default: 0] += 1 }

        var topics: [String: Double] = [:]
        var keywordCounts: [String: Double] = [:]
        let weighted = snapshot.likedVideos.map { ($0, 1.0) } + snapshot.playlistVideos.map { ($0, playlistWeight) }
        for (video, weight) in weighted {
            for key in topicKeys(of: video) { topics[key, default: 0] += weight }
            for token in tokens(of: video) { keywordCounts[token, default: 0] += weight }
        }
        let topicTotal = topics.values.reduce(0, +)
        if topicTotal > 0 { topics = topics.mapValues { $0 / topicTotal } }

        let keywords = keywordCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(keywordLimit).map(\.key)

        return TasteProfile(personID: personID, fetchedAt: now, subscribedChannels: Set(snapshot.subscribedChannelIDs),
                            channelLikeCounts: channelLikeCounts, topics: topics, keywords: Set(keywords),
                            liked: snapshot.likedVideos.map { LikedVideo(id: $0.id, publishedAt: $0.publishedAt) })
    }

    /// Topic categories plus the category ID, which share one vector.
    static func topicKeys(of video: Video) -> Set<String> {
        var keys = Set(video.topics)
        if let category = video.categoryID { keys.insert("category:" + category) }
        return keys
    }

    static func tokens(of video: Video) -> Set<String> {
        Set(([video.title] + video.tags).flatMap { text in
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
                .filter { $0.count >= 3 && !stopwords.contains($0) }
        })
    }
}
