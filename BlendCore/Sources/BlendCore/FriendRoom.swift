import CryptoKit
import Foundation

struct FriendRoom: Decodable, Sendable {
    struct Guest: Decodable { let id: UUID; let box: Data }
    struct Roster: Decodable { let guests: [Guest] }
    enum Failure: Error { case expired, unavailable }
    let code: String
    let host: String
    let expiresAt: Double
    private let secret = P256.KeyAgreement.PrivateKey()
    private enum CodingKeys: CodingKey { case code, host, expiresAt }

    var url: URL {
        let pub = secret.publicKey.x963Representation.base64EncodedString()
        return URL(string: "https://vote.ryanhq.me/invite/\(code)#\(pub)")!
    }

    static func post(_ path: String, key: String? = nil, fields: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://vote.ryanhq.me/api/rooms" + path)!, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 404: throw Failure.expired
        default: throw Failure.unavailable
        }
    }

    func member(_ guest: Guest) throws -> Member {
        struct Summary: Decodable {
            let name: String
            let topics, likes: [String: Int]
            let channels: [String]
        }
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: guest.box.prefix(65))
        let shared = try secret.sharedSecretFromKeyAgreement(with: peer)
        let key = shared.withUnsafeBytes { SymmetricKey(data: SHA256.hash(data: Data($0))) }
        let box = try AES.GCM.SealedBox(combined: Data(guest.box.dropFirst(65)))
        let data = try AES.GCM.open(box, using: key, authenticating: Data(code.utf8))
        let summary = try JSONDecoder().decode(Summary.self, from: data)
        let name = summary.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let validChannel = { (id: String) in id.range(of: "^UC[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil }
        guard (1...24).contains(name.count), name.rangeOfCharacter(from: .controlCharacters) == nil,
              summary.channels.count <= 12, summary.likes.count <= 12,
              summary.channels.allSatisfy(validChannel), summary.likes.keys.allSatisfy(validChannel),
              summary.topics.keys.allSatisfy({ Explanation.categoryNames[$0] != nil }),
              summary.topics.values.allSatisfy({ (1...50).contains($0) }),
              summary.likes.values.allSatisfy({ (1...50).contains($0) }),
              !summary.topics.isEmpty || !summary.channels.isEmpty || !summary.likes.isEmpty else { throw Failure.unavailable }
        let topics = Dictionary(uniqueKeysWithValues: summary.topics.map { ("category:" + $0.key, Double($0.value)) })
        let profile = TasteProfile(personID: guest.id, fetchedAt: Date(timeIntervalSince1970: expiresAt/1000 - 14400),
                                   subscribedChannels: Set(summary.channels), channelLikeCounts: summary.likes,
                                   topics: topics, keywords: [], liked: [])
        return Member(id: guest.id, displayName: name, showName: false, profile: profile)
    }
}
