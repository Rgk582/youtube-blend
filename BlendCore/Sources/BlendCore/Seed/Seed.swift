#if DEBUG
import Foundation
import ImageIO
import CoreGraphics

/// Made-up people, videos and voters for UI tests and screenshots. Never touches Google, YouTube or the vote server,
/// and isn't compiled into release builds. Launch arguments, where only the first is required:
/// `-seed-people 0...4`, `-seed-signin 0...3`, `-seed-build network|quota|empty`, `-seed-vote tie|outright|nobody`.
public struct Seed: Sendable {
    public enum Build: String, Sendable { case works, network, quota, empty }
    public enum Vote: String, Sendable { case tie, outright, nobody }

    /// How many people are already on the phone.
    public var people: Int
    /// Whose Google Account every later sign-in returns. Nil takes the next person who isn't on the phone yet.
    public var signIn: Int?
    public var build = Build.works
    public var vote = Vote.tie

    public init(people: Int, signIn: Int? = nil, build: Build = .works, vote: Vote = .tie) {
        self.people = people; self.signIn = signIn; self.build = build; self.vote = vote
    }

    /// Nil when the app was started normally.
    public init?(_ arguments: UserDefaults) {
        guard arguments.object(forKey: "seed-people") != nil else { return nil }
        self.init(people: arguments.integer(forKey: "seed-people"),
                  signIn: arguments.object(forKey: "seed-signin").map { _ in arguments.integer(forKey: "seed-signin") },
                  build: arguments.string(forKey: "seed-build").flatMap(Build.init) ?? .works,
                  vote: arguments.string(forKey: "seed-vote").flatMap(Vote.init) ?? .tie)
    }

    /// Links count as opened without leaving the app.
    @MainActor
    public func makeModel(sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
                          openURL: @escaping @MainActor (URL) async -> Bool = { _ in true }) -> AppModel {
        let google = SeedGoogle(seed: self)
        let model = AppModel(auth: google, api: google, secrets: SeedSecrets(), voteService: SeedVotes(outcome: vote),
                        directory: .temporaryDirectory.appending(path: "seed-\(UUID().uuidString)"), region: "US",
                        sleep: sleep, discovery: { request, _ in request.candidates?.map(\.id) ?? ["astronomy", "food"] }, openURL: openURL)
        model.roomRequest = { path, _, _ in
            if path.isEmpty {
                return Data(#"{"code":"testInvitation000000000000000000","host":"test","expiresAt":4102444800000}"#.utf8)
            }
            return Data(#"{"guests":[]}"#.utf8)
        }
        return model
    }

    /// Call before `AppModel.start()`.
    @MainActor
    public func addPeople(to model: AppModel) async {
        for person in SeedGoogle.people.prefix(people) {
            _ = try? await model.add(name: person.name) { _ in true }
        }
    }
}

private actor SeedGoogle: AuthService, YouTubeAPI {
    static let people: [(name: String, channels: [Int])] = [
        ("Sam", [0, 1, 2]), ("Jo", [0, 1, 3]), ("Lee", [2, 3, 4]), ("Ana", [0, 4, 5]),
    ]
    static let channels = [
        ("Night Sky", "Astronomy"), ("Weeknight Pan", "Food"), ("Slow Rail", "Tourism"),
        ("Bench Built", "Hobby"), ("Deep Field Notes", "Knowledge"), ("Rainy Day Games", "Video_game_culture"),
    ]
    static let titles = [
        "A Night at the Observatory", "How It Started", "Everything We Got Wrong", "The Quiet Version",
        "Ten Small Improvements", "One Long Afternoon, Start to Finish, With Nothing Cut", "Back to Basics", "What Comes Next",
    ]

    let seed: Seed
    private var signIns = 0
    var unitsUsed: Int { 0 }

    init(seed: Seed) { self.seed = seed }

    func signIn() async throws -> Grant {
        let person = signIns < seed.people ? signIns : seed.signIn ?? signIns
        signIns += 1
        return grant(person % Self.people.count)
    }

    func refresh(refreshToken: String) async throws -> Grant {
        guard let person = Int(refreshToken) else { throw AuthError.invalidGrant }
        return grant(person)
    }

    func revoke(token: String) async throws -> RevokeOutcome { .revoked }

    private func grant(_ person: Int) -> Grant {
        Grant(accessToken: String(person), refreshToken: String(person), expiresAt: .distantFuture)
    }

    func snapshot(accessToken: String) async throws -> Snapshot {
        guard let index = Int(accessToken) else { throw APIError.unauthorized }
        let person = Self.people[index]
        return Snapshot(channelID: "UC-person-\(index)", channelTitle: person.name,
                        likedVideos: person.channels.map { Self.video($0, 90 + index) },
                        subscribedChannelIDs: person.channels.map { "UC-\($0)" }, playlistVideos: [])
    }

    func latestUploads(channelIDs: [String], perChannel: Int, accessToken: String) async throws -> [String] {
        switch seed.build {
        case .network: throw APIError.network
        case .quota: throw APIError.quotaExceeded
        case .empty: return []
        case .works:
            return Self.channels.indices.filter { channelIDs.contains("UC-\($0)") }.flatMap { channel in
                Self.titles.indices.map { Self.video(channel, $0).id }
            }
        }
    }

    func search(_ query: String, after: Date, region: String, accessToken: String) async throws -> [String] {
        ["seed-05-155", "seed-05-156", "seed-99-159"]
    }

    func videos(ids: [String], accessToken: String) async throws -> [Video] {
        // Let simulator tests capture the real findingVideos step before the local images arrive.
        if UserDefaults.standard.bool(forKey: "seed-slow-thumbnails") { try await Task.sleep(for: .seconds(5)) }
        return ids.compactMap { id -> Video? in
            let parts = id.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2, Self.channels.indices.contains(parts[0]), (0...999).contains(parts[1]) else { return nil }
            var video = Self.video(parts[0], parts[1])
            video.id = id
            video.thumbnailURL = Self.thumbnail(parts[0], parts[1])
            return video
        }
    }

    // Small, local landscape stills for the seeded queue. No remote artwork or account data.
    private static func thumbnail(_ channel: Int, _ number: Int) -> String? {
        let url = FileManager.default.temporaryDirectory.appending(path: "sky-\(channel)-\(number).png")
        if FileManager.default.fileExists(atPath: url.path) { return url.absoluteString }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let canvas = CGContext(data: nil, width: 480, height: 270, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let phase = Double(channel * 9 + number)
        let horizon = [0xF7A372, 0xB188EA, 0x64CBC8, 0xEF7783, 0x799BEF, 0xECD299][channel]
        func color(_ rgb: Int) -> CGColor {
            CGColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        let sky = [color(horizon), color(0x293D69), color(0x080F29)] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: sky, locations: nil) {
            canvas.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 55), end: CGPoint(x: 0, y: 270), options: [])
        }
        canvas.setFillColor(color(0xFFF8DE))
        for i in 0..<400 {
            let x = (sin(Double(i) * 297.7 + phase) + 1) * 240
            let y = (cos(Double(i) * 79.9 + phase) + 1) * 90 + 90
            let r = i.isMultiple(of: 12) ? 1.8 : 0.85
            canvas.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
        }
        canvas.fillEllipse(in: CGRect(x: 200 + 138 * cos(phase), y: 140 + 34 * sin(phase), width: 54, height: 54))
        for (layer, shade) in [0x46517F, 0x252F56, 0x0C142E].enumerated() {
            canvas.setFillColor(color(shade))
            canvas.move(to: .zero)
            for x in 0...480 {
                let t = Double(x) * 0.018 + phase + Double(layer) * 3
                let y = Double(108 - 33 * layer) + 22 * sin(t) + 9 * cos(t * 3.2) + 3 * sin(t * 19) + sin(t * 92)
                canvas.addLine(to: CGPoint(x: Double(x), y: y))
            }
            canvas.addLine(to: CGPoint(x: 480, y: 0))
            canvas.fillPath()
        }
        guard let image = canvas.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? url.absoluteString : nil
    }

    /// IDs have YouTube's 11 characters.
    private static func video(_ channel: Int, _ number: Int) -> Video {
        Video(id: "seed-0\(channel)-\(100 + number)", channelID: "UC-\(channel)", channelTitle: channels[channel].0,
              title: titles[number % titles.count], topics: ["https://en.wikipedia.org/wiki/\(channels[channel].1)"],
              durationSeconds: 600, publishedAt: .now.addingTimeInterval(Double(-number) * 86_400))
    }
}

private final class SeedSecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String] = [:]
    func read(_ key: String) throws -> String? { lock.withLock { items[key] } }
    func write(_ value: String, for key: String) throws { lock.withLock { items[key] = value } }
    func delete(_ key: String) throws { lock.withLock { items[key] = nil } }
    func allKeys() throws -> [String] { lock.withLock { Array(items.keys) } }
}

/// Follows the server's phases. Two voters join and finish a step per poll.
private actor SeedVotes: VoteService {
    let outcome: Seed.Vote
    private var view = VoteView(version: 0, round: 0, phase: .ended, expiresAt: .distantPast)
    private var polls = 0

    init(outcome: Seed.Vote) { self.outcome = outcome }

    private func move(to phase: VotePhase, _ change: (inout VoteView) -> Void = { _ in }) -> VoteView {
        polls = 0
        view.version += 1
        view.round += 1
        view.phase = phase
        view.voters = view.voters?.map { Voter(name: $0.name, finished: false) }
        view.counts = VoteCounts(joined: view.voters?.count ?? 0)
        change(&view)
        return view
    }

    func create(_ candidates: [VoteCandidate]) async throws -> VoteSession {
        let expiresAt = Date.now.addingTimeInterval(86_400)
        view = VoteView(version: 0, round: 0, phase: .swipe, expiresAt: expiresAt, set: 1, full: false, voters: [])
        _ = move(to: .swipe) { $0.candidates = Self.items(candidates) }
        return VoteSession(code: "seed", hostKey: "seed", url: URL(string: "https://vote.ryanhq.me/s/seed")!, expiresAt: expiresAt)
    }

    func state(_ session: VoteSession, since: Int?) async throws -> VoteView? {
        if view.phase == .swipe || view.phase == .rating, polls < 3 {
            polls += 1
            view.version += 1
            view.voters = [Voter(name: "Sam", finished: polls >= 2), Voter(name: "Sam (2)", finished: polls >= 3)]
            view.counts = VoteCounts(joined: 2, finished: polls - 1, answered: polls - 1)
        }
        return since == view.version ? nil : view
    }

    func closeRound(_ session: VoteSession, round: Int) async throws -> VoteView {
        guard round == view.round else { return view }
        if view.phase == .swipe {
            guard (view.counts?.answered ?? 0) > 0 else { throw VoteError.http(status: 409, code: "no_answers") }
            let leaders = Array((view.candidates ?? []).prefix(3))
            switch outcome {
            case .nobody: return move(to: view.set == 1 ? .needsCandidates : .noPick)
            case .tie where leaders.count > 1: return move(to: .rating) { $0.finalists = leaders }
            case .tie, .outright:
                return move(to: .result) {
                    $0.finalists = [leaders[0]]
                    $0.result = VoteResult(winner: leaders[0])
                }
            }
        }
        let finalists = view.finalists ?? []
        return move(to: .result) {
            $0.result = VoteResult(winner: finalists[1],
                                   totals: finalists.enumerated().map { VoteTotal(id: $1.id, total: $0 < 2 ? 15 : 9) },
                                   tiebreak: VoteTiebreak(kind: .coin, face: .tails, options: finalists.prefix(2).map(\.id)))
        }
    }

    func addCandidates(_ session: VoteSession, round: Int, candidates: [VoteCandidate]) async throws -> VoteView {
        guard round == view.round else { return view }
        if candidates.isEmpty { return move(to: .noPick) }
        return move(to: .swipe) { $0.set = 2; $0.candidates = Self.items(candidates) }
    }

    func end(_ session: VoteSession) async throws { _ = move(to: .ended) }

    private static func items(_ candidates: [VoteCandidate]) -> [VoteItem] {
        candidates.map { VoteItem(id: $0.id, title: $0.title, channel: $0.channel, thumb: $0.thumb) }
    }
}
#endif
