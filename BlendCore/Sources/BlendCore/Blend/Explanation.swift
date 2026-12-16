import Foundation

/// "Why this pick" lines (C4). They name only a channel title or a broad topic, never a score.
enum Explanation {
    static let fallback = "Matches this group's taste"
    static let categoryNames = [
        "1": "film and animation", "2": "cars", "10": "music", "15": "pets and animals", "17": "sports",
        "19": "travel", "20": "gaming", "22": "vlogs", "23": "comedy", "24": "entertainment", "25": "news",
        "26": "how-to and style", "27": "education", "28": "science and tech", "29": "activism",
    ]

    /// `named` lists who the text names, in order.
    static func line(for item: Blender.Scored, members: [Member]) -> (text: String, named: [PersonID]) {
        let video = item.video
        let channel = video.channelTitle
        let contributors = members.indices.filter { item.shrunk[$0] > Blender.servedThreshold }
        guard !contributors.isEmpty else { return (fallback, []) }
        let followers = contributors.filter { members[$0].profile.subscribedChannels.contains(video.channelID) }
        let topicFans = contributors.filter { Scoring.topicCosine(item.topicKeys, members[$0].profile.topics) > 0 }
        let topic = label(item.topicKeys, fans: topicFans.map { members[$0] })

        if members.contains(where: { !$0.showName }) {
            // Naming only the others would show which picks are about the hidden person, so this covers every pick.
            // In small groups even a count would single them out.
            guard members.count > 3 else { return (fallback, []) }
            if followers.count >= 2 { return ("\(followers.count) of you follow \(channel)", []) }
            if let topic, topicFans.count >= 2 { return ("\(topicFans.count) of you are into \(topic)", []) }
            return (fallback, [])
        }

        let name = { (i: Int) in members[i].displayName }
        let id = { (i: Int) in members[i].id }
        if followers.count >= 2 {
            let names = followers.map(name)
            let text = followers.count == 2 ? "\(names[0]) and \(names[1]) both follow \(channel)"
                : "\(names.dropLast().joined(separator: ", ")) and \(names.last!) follow \(channel)"
            return (text, followers.map(id))
        }
        if let follower = followers.first {
            if let topic, let other = topicFans.first(where: { $0 != follower }) {
                return ("From \(name(follower))'s subscriptions, matches \(name(other))'s \(topic) likes", [id(follower), id(other)])
            }
            return ("\(name(follower)) follows \(channel)", [id(follower)])
        }
        if let topic, let first = topicFans.first {
            guard topicFans.count > 1 else { return ("Matches \(name(first))'s \(topic) likes", [id(first)]) }
            let second = topicFans[1]
            return ("Matches \(name(first)) and \(name(second))'s \(topic) likes", [id(first), id(second)])
        }
        return (fallback, [])
    }

    /// The video topic the topic fans weight most, as a readable label.
    static func label(_ keys: Set<String>, fans: [Member]) -> String? {
        let named = keys.compactMap { key in readable(key).map { (key, $0) } }
        let best = named.max { a, b in
            let (wa, wb) = (fans.reduce(0) { $0 + ($1.profile.topics[a.0] ?? 0) }, fans.reduce(0) { $0 + ($1.profile.topics[b.0] ?? 0) })
            return wa != wb ? wa < wb : a.0 > b.0
        }
        return best?.1
    }

    static func readable(_ key: String) -> String? {
        if key.hasPrefix("category:") { return categoryNames[String(key.dropFirst(9))] }
        guard let last = key.split(separator: "/").last, key.contains("wikipedia.org") else { return nil }
        let text = (String(last).removingPercentEncoding ?? String(last)).replacingOccurrences(of: "_", with: " ").lowercased()
        return text.contains(where: \.isNumber) ? nil : text
    }
}
