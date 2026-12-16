import XCTest
@testable import BlendCore

/// Answers every request from a handler and records it. Tests run serially, so one shared handler is enough.
final class StubProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, String)
    nonisolated(unsafe) private static var handler: Handler = { _ in (404, "") }
    nonisolated(unsafe) private static var log: [URLRequest] = []
    private static let lock = NSLock()

    static func client(_ handler: @escaping Handler) -> YouTubeClient {
        lock.withLock { self.handler = handler; log = [] }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return YouTubeClient(session: URLSession(configuration: config), retryDelay: .zero)
    }

    static var requests: [URLRequest] { lock.withLock { log } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let handler = Self.lock.withLock { Self.log.append(request); return Self.handler }
        do {
            let (status, body) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

extension URLRequest {
    var path: String { url!.lastPathComponent }
    var query: [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url!, resolvingAgainstBaseURL: false)!.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
    }
}

final class YouTubeClientTests: XCTestCase {
    static func page(_ items: [String], next: String? = nil) -> String {
        "{\"items\":[\(items.joined(separator: ","))]" + (next.map { ",\"nextPageToken\":\"\($0)\"" } ?? "") + "}"
    }

    static func video(_ id: String, published: String = "2026-01-02T03:04:05Z") -> String {
        """
        {"id":"\(id)","snippet":{"publishedAt":"\(published)","channelId":"UCx","channelTitle":"Chan","title":"T \(id)",
        "categoryId":"10","liveBroadcastContent":"none"},"contentDetails":{"duration":"PT4M"},
        "status":{"uploadStatus":"processed","privacyStatus":"public","embeddable":true}}
        """
    }

    static func error(_ code: Int, _ reason: String) -> String {
        "{\"error\":{\"code\":\(code),\"errors\":[{\"reason\":\"\(reason)\"}]}}"
    }

    /// A small account: 2 likes, 3 subscriptions, 6 playlists (5 used), 1 video per playlist.
    static func smallAccount(_ request: URLRequest) -> (Int, String) {
        let q = request.query
        switch request.path {
        case "channels": return (200, page(["{\"id\":\"UCme\",\"snippet\":{\"title\":\"Me\"}}"]))
        case "videos" where q["myRating"] == "like": return (200, page([video("l1"), video("l2")]))
        case "videos":
            return (200, page(q["id"]!.split(separator: ",").map { video(String($0)) }))
        case "subscriptions":
            return (200, page(["a", "b", "c"].map { "{\"snippet\":{\"resourceId\":{\"channelId\":\"UC\($0)\"}}}" }))
        case "playlists":
            return (200, page((1...6).map { "{\"id\":\"PL\($0)\",\"snippet\":{\"publishedAt\":\"2026-0\($0)-01T00:00:00Z\"}}" }))
        case "playlistItems":
            return (200, page(["{\"contentDetails\":{\"videoId\":\"v-\(q["playlistId"]!)\"}}"]))
        default: return (500, "")
        }
    }

    func testSnapshotOfSmallAccount() async throws {
        let client = StubProtocol.client { Self.smallAccount($0) }
        let snapshot = try await client.snapshot(accessToken: "tok")
        XCTAssertEqual(snapshot.channelID, "UCme")
        XCTAssertEqual(snapshot.channelTitle, "Me")
        XCTAssertEqual(snapshot.likedVideos.map(\.id), ["l1", "l2"])
        XCTAssertEqual(snapshot.subscribedChannelIDs, ["UCa", "UCb", "UCc"])
        XCTAssertEqual(Set(snapshot.playlistVideos.map(\.id)), Set((2...6).map { "v-PL\($0)" }), "5 newest playlists")

        let requests = StubProtocol.requests
        // channels, likes, subscriptions, playlists, 5 playlistItems, 1 videos batch.
        XCTAssertEqual(requests.count, 10)
        let units = await client.unitsUsed
        XCTAssertEqual(units, 10)
        for request in requests {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
            XCTAssertNil(request.query["key"])
            XCTAssertEqual(request.url!.host, "www.googleapis.com")
            XCTAssertTrue(request.url!.path.hasPrefix("/youtube/v3/"))
            XCTAssertFalse(request.url!.path.contains("search"))
        }
        let liked = requests.first { $0.query["myRating"] == "like" }!.query
        XCTAssertEqual(liked["part"], "snippet,topicDetails,contentDetails,status")
        XCTAssertEqual(liked["maxResults"], "50")
        XCTAssertEqual(requests.first { $0.path == "channels" }!.query, ["mine": "true", "part": "snippet"])
    }

    func testNoChannel() async {
        let client = StubProtocol.client { _ in (200, "{\"items\":[]}") }
        await assertThrows(.noChannel) { _ = try await client.snapshot(accessToken: "tok") }
        let client2 = StubProtocol.client { _ in (200, "{}") }
        await assertThrows(.noChannel) { _ = try await client2.snapshot(accessToken: "tok") }
    }

    func testPagingStopsAtFiveHundred() async throws {
        let client = StubProtocol.client { request in
            let q = request.query
            let n = Int(q["pageToken"] ?? "0")!
            switch request.path {
            case "videos" where q["myRating"] == "like":
                return (200, Self.page((0..<50).map { Self.video("l\(n)-\($0)") }, next: String(n + 1)))
            case "subscriptions":
                return (200, Self.page((0..<50).map { "{\"snippet\":{\"resourceId\":{\"channelId\":\"s\(n)-\($0)\"}}}" }, next: String(n + 1)))
            case "channels": return (200, Self.page(["{\"id\":\"UCme\"}"]))
            default: return (200, Self.page([]))
            }
        }
        let snapshot = try await client.snapshot(accessToken: "tok")
        XCTAssertEqual(snapshot.likedVideos.count, 500)
        XCTAssertEqual(snapshot.subscribedChannelIDs.count, 500)
        XCTAssertEqual(snapshot.likedVideos.first?.id, "l0-0")
        let requests = StubProtocol.requests
        XCTAssertEqual(requests.filter { $0.query["myRating"] == "like" }.count, 10)
        XCTAssertEqual(requests.filter { $0.path == "subscriptions" }.count, 10)
        XCTAssertEqual(requests.filter { $0.query["pageToken"] == "9" }.count, 2)
    }

    func testDecodesEveryField() async throws {
        let full = """
        {"id":"full","snippet":{"publishedAt":"2026-03-04T05:06:07.250Z","channelId":"UCc","channelTitle":"Chan",
        "title":"Title","tags":["a","b"],"categoryId":"20","liveBroadcastContent":"upcoming",
        "thumbnails":{"default":{"url":"https://i/d.jpg"},"medium":{"url":"https://i/m.jpg","width":320,"height":180}}},
        "topicDetails":{"topicCategories":["https://en.wikipedia.org/wiki/Rock_music"]},
        "contentDetails":{"duration":"PT1H2M3S","contentRating":{"ytRating":"ytAgeRestricted"},
        "regionRestriction":{"allowed":["US","GB"],"blocked":["DE"]}},
        "status":{"uploadStatus":"processed","privacyStatus":"public","embeddable":false}}
        """
        let thumbOnlyDefault = """
        {"id":"def","snippet":{"publishedAt":"2026-03-04T05:06:07Z","liveBroadcastContent":"none",
        "thumbnails":{"default":{"url":"https://i/d.jpg"}}},
        "status":{"uploadStatus":"uploaded","privacyStatus":"unlisted"}}
        """
        let sparse = "{\"id\":\"sparse\"}"
        let emptyParts = "{\"id\":\"empty\",\"snippet\":{},\"contentDetails\":{},\"status\":{},\"topicDetails\":{}}"
        let client = StubProtocol.client { _ in (200, Self.page([full, thumbOnlyDefault, sparse, emptyParts])) }
        let videos = try await client.videos(ids: ["full", "def", "sparse", "empty"], accessToken: "tok")
        XCTAssertEqual(videos.map(\.id), ["full", "def", "sparse", "empty"])

        let v = videos[0]
        XCTAssertEqual(v.channelID, "UCc")
        XCTAssertEqual(v.channelTitle, "Chan")
        XCTAssertEqual(v.title, "Title")
        XCTAssertEqual(v.thumbnailURL, "https://i/m.jpg")
        XCTAssertEqual(v.tags, ["a", "b"])
        XCTAssertEqual(v.topics, ["https://en.wikipedia.org/wiki/Rock_music"])
        XCTAssertEqual(v.categoryID, "20")
        XCTAssertEqual(v.durationSeconds, 3723)
        XCTAssertEqual(v.publishedAt.timeIntervalSince1970, 1_772_600_767.25, accuracy: 0.001)
        XCTAssertTrue(v.isLiveOrUpcoming)
        XCTAssertFalse(v.embeddable)
        XCTAssertTrue(v.isPublic)
        XCTAssertTrue(v.isProcessed)
        XCTAssertTrue(v.ageRestricted)
        XCTAssertEqual(v.allowedRegions, ["US", "GB"])
        XCTAssertEqual(v.blockedRegions, ["DE"])

        let d = videos[1]
        XCTAssertEqual(d.thumbnailURL, "https://i/d.jpg")
        XCTAssertEqual(d.publishedAt.timeIntervalSince1970, 1_772_600_767, accuracy: 0.001)
        XCTAssertFalse(d.isLiveOrUpcoming)
        XCTAssertFalse(d.isPublic)
        XCTAssertFalse(d.isProcessed)
        XCTAssertFalse(d.ageRestricted)
        XCTAssertNil(d.allowedRegions)

        for s in videos[2...] {
            XCTAssertEqual(s.channelID, "")
            XCTAssertNil(s.thumbnailURL)
            XCTAssertEqual(s.tags, [])
            XCTAssertEqual(s.topics, [])
            XCTAssertNil(s.categoryID)
            XCTAssertEqual(s.durationSeconds, 0)
            XCTAssertEqual(s.publishedAt, .distantPast)
            XCTAssertFalse(s.isLiveOrUpcoming)
            XCTAssertFalse(s.isPublic)
            XCTAssertFalse(s.isProcessed)
            XCTAssertFalse(s.ageRestricted)
            XCTAssertEqual(s.blockedRegions, [])
            XCTAssertNil(s.allowedRegions)
        }
    }

    func testDurations() {
        let cases: [(String?, Int)] = [("PT15M51S", 951), ("PT1H", 3600), ("P1DT2H3S", 93_603), ("PT59S", 59),
                                       ("P0D", 0), ("PT0S", 0), ("P1W", 604_800), ("junk", 0), ("PT1.5S", 0), (nil, 0)]
        for (text, seconds) in cases { XCTAssertEqual(VideoItem.seconds(text), seconds, text ?? "nil") }
    }

    func testErrorMappingAndRetries() async {
        let cases: [(Int, String, APIError, Int)] = [
            (401, "", .unauthorized, 1),
            (401, Self.error(401, "authError"), .unauthorized, 1),
            (401, Self.error(401, "youtubeSignupRequired"), .noChannel, 1),
            (403, Self.error(403, "youtubeSignupRequired"), .noChannel, 1),
            (403, Self.error(403, "quotaExceeded"), .quotaExceeded, 1),
            (403, Self.error(403, "dailyLimitExceeded"), .quotaExceeded, 1),
            (403, Self.error(403, "rateLimitExceeded"), .quotaExceeded, 1),
            (403, Self.error(403, "forbidden"), .server(403), 1),
            (400, Self.error(400, "invalidParameter"), .server(400), 1),
            (404, "", .server(404), 1),
            (500, "", .server(500), 2),
            (503, "", .server(503), 2),
        ]
        for (status, body, expected, attempts) in cases {
            let client = StubProtocol.client { _ in (status, body) }
            await assertThrows(expected, "\(status) \(body)") { _ = try await client.videos(ids: ["a"], accessToken: "tok") }
            XCTAssertEqual(StubProtocol.requests.count, attempts, "\(status) \(body)")
            let units = await client.unitsUsed
            XCTAssertEqual(units, attempts)
        }

        let offline = StubProtocol.client { _ in throw URLError(.notConnectedToInternet) }
        await assertThrows(.network) { _ = try await offline.videos(ids: ["a"], accessToken: "tok") }
        XCTAssertEqual(StubProtocol.requests.count, 2)
    }

    func testOneRetryRecovers() async throws {
        for failure in [503, 0] {
            let calls = Counter()
            let client = StubProtocol.client { _ in
                if calls.next() == 1 {
                    if failure == 0 { throw URLError(.timedOut) }
                    return (failure, "")
                }
                return (200, Self.page([Self.video("a")]))
            }
            let videos = try await client.videos(ids: ["a"], accessToken: "tok")
            XCTAssertEqual(videos.map(\.id), ["a"])
            XCTAssertEqual(StubProtocol.requests.count, 2)
        }
    }

    func testLatestUploads() async throws {
        let client = StubProtocol.client { request in
            let q = request.query
            switch request.path {
            case "channels":
                let known = ["c1": "UU1", "c2": "UU2", "c3": "UU3", "c5": "UU5"]
                let items = q["id"]!.split(separator: ",").compactMap { id in
                    known[String(id)].map { "{\"id\":\"\(id)\",\"contentDetails\":{\"relatedPlaylists\":{\"uploads\":\"\($0)\"}}}" }
                }
                return (200, Self.page(items))
            case "playlistItems":
                func entry(_ id: String, _ day: Int) -> String {
                    "{\"contentDetails\":{\"videoId\":\"\(id)\",\"videoPublishedAt\":\"2026-05-\(String(format: "%02d", day))T00:00:00Z\"}}"
                }
                switch q["playlistId"] {
                case "UU1": return (200, Self.page([entry("a2", 20), entry("a1", 10)]))
                case "UU2": return (404, Self.error(404, "playlistNotFound"))
                case "UU5": return (200, Self.page([entry("e1", 15), entry("a1", 10)]))
                default: return (200, Self.page([]))
                }
            default: return (500, "")
            }
        }
        let ids = try await client.latestUploads(channelIDs: ["c1", "c2", "c3", "c4", "c5", "c1"], perChannel: 15, accessToken: "tok")
        XCTAssertEqual(ids, ["a2", "e1", "a1"])
        let requests = StubProtocol.requests
        XCTAssertEqual(requests.filter { $0.path == "channels" }.map { $0.query["id"] }, ["c1,c2,c3,c4,c5"])
        XCTAssertEqual(requests.first { $0.path == "channels" }!.query["part"], "contentDetails")
        let playlistCalls = requests.filter { $0.path == "playlistItems" }
        XCTAssertEqual(Set(playlistCalls.compactMap { $0.query["playlistId"] }), ["UU1", "UU2", "UU3", "UU5"])
        XCTAssertTrue(playlistCalls.allSatisfy { $0.query["maxResults"] == "15" })
        let units = await client.unitsUsed
        XCTAssertEqual(units, 5)
    }

    func testLatestUploadsBatchesChannelsAndPropagatesOtherErrors() async {
        let client = StubProtocol.client { request in
            request.path == "channels"
                ? (200, Self.page(request.query["id"]!.split(separator: ",").map {
                    "{\"id\":\"\($0)\",\"contentDetails\":{\"relatedPlaylists\":{\"uploads\":\"UU\($0)\"}}}" }))
                : (403, Self.error(403, "quotaExceeded"))
        }
        await assertThrows(.quotaExceeded) {
            _ = try await client.latestUploads(channelIDs: (0..<60).map { "c\($0)" }, perChannel: 15, accessToken: "tok")
        }
        XCTAssertEqual(StubProtocol.requests.filter { $0.path == "channels" }.count, 2)
    }

    func testVideosDeduplicateAndBatch() async throws {
        let ids = (0..<120).map { "v\($0)" }
        let client = StubProtocol.client { request in
            // The API leaves out IDs it cannot return; drop every tenth.
            let asked = request.query["id"]!.split(separator: ",").map(String.init)
            return (200, Self.page(asked.filter { !$0.hasSuffix("0") }.map { Self.video($0) }))
        }
        let videos = try await client.videos(ids: ids + ids.prefix(30), accessToken: "tok")
        let requests = StubProtocol.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests.map { $0.query["id"]!.split(separator: ",").count }, [50, 50, 20])
        XCTAssertEqual(requests.flatMap { $0.query["id"]!.split(separator: ",").map(String.init) }, ids)
        XCTAssertTrue(requests.allSatisfy { $0.query["part"] == "snippet,topicDetails,contentDetails,status" })
        XCTAssertEqual(videos.map(\.id), ids.filter { !$0.hasSuffix("0") })
        let empty = try await client.videos(ids: [], accessToken: "tok")
        XCTAssertEqual(empty, [])
        XCTAssertEqual(StubProtocol.requests.count, 3)
    }

    private func assertThrows(_ expected: APIError, _ message: String = "", file: StaticString = #filePath, line: UInt = #line,
                              _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected) \(message)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? APIError, expected, message, file: file, line: line)
        }
    }
}

final class Counter: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()
    func next() -> Int { lock.withLock { value += 1; return value } }
}

extension YouTubeClientTests {
    func testDiscoverySearchOnlyRequestsVideoIDs() async throws {
        let client = StubProtocol.client { _ in
            (200, #"{"items":[{"id":{"videoId":"abcdef12345"}},{"id":{}}]}"#)
        }
        let hits = try await client.search("night sky & food", after: Fixture.now, region: "US", accessToken: "token")
        XCTAssertEqual(hits, ["abcdef12345"])
        let request = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(request.path, "search")
        XCTAssertEqual(request.query["type"], "video")
        XCTAssertEqual(request.query["q"], "night sky & food")
        XCTAssertEqual(request.query["publishedAfter"], Fixture.now.ISO8601Format())
        XCTAssertEqual(request.query["maxResults"], "24")
        XCTAssertEqual(request.query["fields"], "items(id/videoId)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
    }

    func testDiscoveryDoesNotRetrySearch() async {
        let client = StubProtocol.client { _ in (503, "{}") }
        do {
            _ = try await client.search("sky", after: Fixture.now, region: "US", accessToken: "token")
            XCTFail("Expected search failure")
        } catch {}
        XCTAssertEqual(StubProtocol.requests.count, 1)
    }
}
