import Foundation

/// Per-member scoring terms (synthesis step 5, B1, B2). Every term is clamped to 0...1.
enum Scoring {
    static func channelAffinity(_ channel: String, _ profile: TasteProfile) -> Double {
        if profile.subscribedChannels.contains(channel) { return 1 }
        return clamp(Double(profile.channelLikeCounts[channel] ?? 0) / 3)
    }

    static func confidence(_ profile: TasteProfile) -> Double {
        clamp(Double(profile.liked.count + profile.subscribedChannels.count) / 60)
    }

    /// Cosine of a 0/1 video topic vector against the profile's topic weights; 0 against a zero vector.
    static func topicCosine(_ keys: Set<String>, _ topics: [String: Double]) -> Double {
        let norm = topics.values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard !keys.isEmpty, norm > 0 else { return 0 }
        return clamp(keys.reduce(0) { $0 + (topics[$1] ?? 0) } / (Double(keys.count).squareRoot() * norm))
    }

    static func keywordMatch(_ tokens: Set<String>, _ keywords: Set<String>) -> Double {
        guard !tokens.isEmpty else { return 0 }
        return clamp(Double(tokens.intersection(keywords).count) / Double(max(1, min(10, tokens.count))))
    }

    static func clamp(_ x: Double) -> Double { x.isNaN ? 0 : min(1, max(0, x)) }
}

public enum Blender {
    public static let targetLength = 30
    static let fairnessWeight = 0.15
    static let servedThreshold = 0.3
    static let miseryThreshold = 0.05
    static let lastRelaxation = 5

    struct Scored {
        var video: Video
        var raw: [Double]
        var shrunk: [Double]
        var group: Double
        var coLiked: Bool
        var topicKeys: Set<String>
    }

    /// Scores and orders candidates for the group. Pure and deterministic (B0 to B8).
    public static func blend(members: [Member], candidates: [Video], now: Date) -> BlendOutcome {
        guard members.count >= 2 else { return .needsMoreMembers }
        let likedSets = members.map { Set($0.profile.liked.map(\.id)) }
        let confidence = members.map { Scoring.confidence($0.profile) }

        var seen = Set<String>()
        let scored: [Scored] = candidates.compactMap { video in
            guard seen.insert(video.id).inserted, CandidatePlanner.isPlayableAnywhere(video) else { return nil }
            let likers = likedSets.filter { $0.contains(video.id) }.count
            if likers == 1 { return nil }
            return score(video, members: members, confidence: confidence, likedSets: likedSets, coLiked: likers >= 2, now: now)
        }
        guard !scored.isEmpty else { return .empty }

        var step = 0
        var queue = build(scored, members: members, confidence: confidence, step: step)
        while queue.count < targetLength, queue.count < scored.count, step < lastRelaxation {
            step += 1
            queue = build(scored, members: members, confidence: confidence, step: step)
        }
        let items = queue.map { item in
            let reason = Explanation.line(for: item, members: members)
            return QueueItem(video: item.video, explanation: reason.text, named: reason.named,
                             affinities: Dictionary(uniqueKeysWithValues: zip(members.map(\.id), item.shrunk)),
                             groupScore: Scoring.clamp(item.group))
        }
        return .queue(items, relaxation: step)
    }

    /// New "why this pick" lines for an unchanged queue after a rename or a name switch (R6).
    /// `members` are the people the queue was built for.
    public static func rewriteReasons(_ items: [QueueItem], members: [Member]) -> [QueueItem] {
        items.map { item in
            let scored = Scored(video: item.video, raw: [], shrunk: members.map { item.affinities[$0.id] ?? 0 },
                                group: item.groupScore, coLiked: false, topicKeys: ProfileBuilder.topicKeys(of: item.video))
            var item = item
            (item.explanation, item.named) = Explanation.line(for: scored, members: members)
            return item
        }
    }

    static func score(_ video: Video, members: [Member], confidence: [Double], likedSets: [Set<String>],
                      coLiked: Bool, now: Date) -> Scored {
        let keys = ProfileBuilder.topicKeys(of: video)
        let tokens = ProfileBuilder.tokens(of: video)
        let raw = members.indices.map { i in
            let profile = members[i].profile
            return Scoring.clamp(0.45 * Scoring.channelAffinity(video.channelID, profile)
                + 0.25 * Scoring.topicCosine(keys, profile.topics)
                + 0.15 * Scoring.keywordMatch(tokens, profile.keywords)
                + 0.15 * (likedSets[i].contains(video.id) ? 1 : 0))
        }
        let total = raw.reduce(0, +)
        let shrunk = raw.indices.map { i in
            let othersMean = (total - raw[i]) / Double(raw.count - 1)
            return Scoring.clamp(confidence[i] * raw[i] + (1 - confidence[i]) * othersMean)
        }
        let mean = shrunk.reduce(0, +) / Double(shrunk.count)
        let recent = now.timeIntervalSince(video.publishedAt) <= 30 * 86_400
        // Raw G can reach 1.1 with both bonuses; it is clamped only in the output.
        let group = 0.7 * mean + 0.3 * (shrunk.min() ?? 0) + (recent ? 0.05 : 0) + (coLiked ? 0.05 : 0)
        return Scored(video: video, raw: raw, shrunk: shrunk, group: group, coLiked: coLiked, topicKeys: keys)
    }

    /// B3: 0 when no member scores above 0.3 on the candidate or while every running sum is 0.
    static func fairnessBonus(_ shrunk: [Double], sums: [Double]) -> Double {
        let maxSum = sums.max() ?? 0
        let served = shrunk.indices.filter { shrunk[$0] > servedThreshold }
        guard maxSum > 0, let least = served.map({ sums[$0] }).min() else { return 0 }
        return fairnessWeight * (1 - least / maxSum)
    }

    /// B4: newest upload first, then video ID.
    static func breaksTie(_ a: Video, _ b: Video) -> Bool {
        a.publishedAt != b.publishedAt ? a.publishedAt > b.publishedAt : a.id < b.id
    }

    /// One queue for a B6 relaxation step. Steps are cumulative; step 5 is round-robin with no misery filter.
    static func build(_ scored: [Scored], members: [Member], confidence: [Double], step: Int) -> [Scored] {
        if step >= lastRelaxation { return roundRobin(scored, memberCount: members.count) }
        var pool = scored.filter { item in
            !item.shrunk.indices.contains { confidence[$0] >= 0.5 && item.shrunk[$0] < miseryThreshold }
        }
        let channelCap: Int? = step < 3 ? 2 : step < 4 ? 4 : nil
        var queue: [Scored] = []
        var sums = [Double](repeating: 0, count: members.count)

        func fits(_ item: Scored) -> Bool {
            let last9 = queue.suffix(9)
            if let cap = channelCap, last9.filter({ $0.video.channelID == item.video.channelID }).count >= cap { return false }
            if step < 1, item.coLiked, last9.filter(\.coLiked).count >= 2 { return false }
            if step < 2, item.video.durationSeconds > 1800, queue.suffix(4).contains(where: { $0.video.durationSeconds > 1800 }) {
                return false
            }
            return true
        }

        while queue.count < targetLength {
            var best: (index: Int, score: Double)?
            for (index, item) in pool.enumerated() where fits(item) {
                let score = item.group + fairnessBonus(item.shrunk, sums: sums)
                if let b = best, score < b.score || (score == b.score && !breaksTie(item.video, pool[b.index].video)) { continue }
                best = (index, score)
            }
            guard let pick = best else { break }
            let item = pool.remove(at: pick.index)
            queue.append(item)
            for i in sums.indices { sums[i] += item.shrunk[i] }
        }
        return queue
    }

    /// Each slot goes to the next member in turn, who gets their best remaining video.
    static func roundRobin(_ scored: [Scored], memberCount: Int) -> [Scored] {
        var pool = scored
        var queue: [Scored] = []
        while queue.count < targetLength, !pool.isEmpty {
            let m = queue.count % memberCount
            let pick = pool.indices.min { a, b in
                let (x, y) = (pool[a], pool[b])
                if x.shrunk[m] != y.shrunk[m] { return x.shrunk[m] > y.shrunk[m] }
                if x.group != y.group { return x.group > y.group }
                return breaksTie(x.video, y.video)
            }!
            queue.append(pool.remove(at: pick))
        }
        return queue
    }
}
