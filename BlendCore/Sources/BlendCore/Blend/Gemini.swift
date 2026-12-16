import Foundation

public struct DiscoveryRequest: Encodable, Sendable {
    public struct Candidate: Encodable, Sendable {
        let id: String
        let title: String
        let newChannel: Bool
        let days: Int
    }
    let topics: [String]
    let candidates: [Candidate]?

    static func interests(_ members: [Member]) -> [String] {
        var weights = [String: Double]()
        for member in members {
            for (key, weight) in member.profile.topics {
                guard let topic = Explanation.readable(key), !topic.isEmpty, topic.utf8.count <= 64 else { continue }
                weights[topic, default: 0] += weight
            }
        }
        return Array(weights.keys.sorted {
            let a = weights[$0]!, b = weights[$1]!
            return a == b ? $0 < $1 : a > b
        }.prefix(10))
    }

    public func send(access: String) async throws -> [String] {
        var request = URLRequest(url: URL(string: "https://vote.ryanhq.me/api/discovery")!, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(self)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try JSONDecoder().decode([String].self, from: data)
        case 401: throw DiscoveryError.access
        case 429: throw DiscoveryError.limit
        default: throw DiscoveryError.unavailable
        }
    }
}

public enum DiscoveryError: Error { case changed, noResults, unavailable, access, limit }
