import Foundation
@testable import BlendCore

/// Compact builders for members and videos. Members go through ProfileBuilder like real ones.
enum Fixture {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let day: TimeInterval = 86_400

    static func topic(_ name: String) -> String { "https://en.wikipedia.org/wiki/\(name)" }

    static func video(_ id: String, channel: String, title: String? = nil, tags: [String] = [], topics: [String] = [],
                      category: String? = "24", minutes: Double = 10, daysAgo: Double = 3) -> Video {
        Video(id: id, channelID: channel, channelTitle: channel.capitalized, title: title ?? "\(channel) \(id)",
              tags: tags, topics: topics.map(topic), categoryID: category, durationSeconds: Int(minutes * 60),
              publishedAt: now.addingTimeInterval(-daysAgo * day))
    }

    /// `count` uploads from one channel, one day apart, sharing topics and tags.
    static func uploads(_ channel: String, _ count: Int, topics: [String] = [], tags: [String] = [],
                        category: String? = "24", minutes: Double = 10) -> [Video] {
        (0..<count).map { video("\(channel)-v\($0)", channel: channel, tags: tags, topics: topics, category: category,
                                 minutes: minutes, daysAgo: Double($0 + 1)) }
    }

    /// `filler` adds that many extra subscriptions to private channels to raise confidence.
    static func member(_ name: String, subs: [String] = [], likes: [Video] = [], playlist: [Video] = [],
                       filler: Int = 60, showName: Bool = true) -> Member {
        let id = personID(name)
        let snapshot = Snapshot(channelID: "self-\(name)", channelTitle: name, likedVideos: likes,
                                subscribedChannelIDs: subs + (0..<filler).map { "filler-\(name)-\($0)" },
                                playlistVideos: playlist)
        return Member(id: id, displayName: name, showName: showName,
                      profile: ProfileBuilder.build(from: snapshot, personID: id, now: now))
    }

    static func personID(_ name: String) -> PersonID {
        var bytes = Array(name.utf8.prefix(16))
        bytes += [UInt8](repeating: 0, count: 16 - bytes.count)
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Four members with pairwise shared channels, one channel all share, and one own channel each.
    static func overlappingFour(showNames: [Bool] = [true, true, true, true]) -> (members: [Member], candidates: [Video]) {
        let names = ["ana", "ben", "cyd", "dee"]
        let pairs = ["anaben", "bencyd", "cyddee", "deeana"]
        let likedTopics = ["Music", "Video_game_culture", "Food", "Sport"]
        let members = names.indices.map { i in
            let own = "solo\(names[i])"
            let shared = [pairs[i], pairs[(i + 3) % 4], "together"]
            let likes = uploads("liked\(names[i])", 6, topics: [likedTopics[i]], tags: ["\(names[i]) stuff"])
            return member(names[i], subs: [own] + shared, likes: likes, showName: showNames[i])
        }
        let candidates = names.indices.flatMap { uploads("solo\(names[$0])", 6, topics: [likedTopics[$0]], tags: ["\(names[$0]) stuff"]) }
            + pairs.indices.flatMap { uploads(pairs[$0], 6, topics: [likedTopics[$0], likedTopics[($0 + 1) % 4]]) }
            + uploads("together", 6, topics: likedTopics)
        return (members, candidates)
    }

    /// Share of the first 20 slots (or the whole queue) where the member's affinity is 0.3 or more (check 4).
    static func fairnessShare(_ queue: [QueueItem], _ member: Member) -> Double {
        let slots = queue.prefix(20)
        guard !slots.isEmpty else { return 0 }
        return Double(slots.filter { ($0.affinities[member.id] ?? 0) >= 0.3 }.count) / Double(slots.count)
    }

    static func queue(_ outcome: BlendOutcome) -> (items: [QueueItem], relaxation: Int)? {
        if case let .queue(items, relaxation) = outcome { return (items, relaxation) }
        return nil
    }
}
