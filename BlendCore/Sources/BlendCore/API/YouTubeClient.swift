import Foundation

/// YouTube Data API v3 over HTTPS with the user's bearer token. No API key, nothing logged or stored.
public actor YouTubeClient: YouTubeAPI {
    static let base = URL(string: "https://www.googleapis.com/youtube/v3")!
    static let videoParts = "snippet,topicDetails,contentDetails,status"
    static let pageSize = 50
    static let maxConcurrent = 6

    private let session: URLSession
    private let retryDelay: Duration
    /// Every call this client makes costs 1 unit, retries included.
    public private(set) var unitsUsed = 0

    /// The default session is ephemeral: a disk cache would keep account data out of reach of Forget and the 30 day expiry.
    public init(session: URLSession = URLSession(configuration: .ephemeral), retryDelay: Duration = .milliseconds(500)) {
        self.session = session
        self.retryDelay = retryDelay
    }

    public func snapshot(accessToken token: String) async throws -> Snapshot {
        let channels: Page<ChannelItem> = try await get("channels", ["mine": "true", "part": "snippet"], token: token)
        guard let channel = channels.items?.first, let channelID = channel.id else { throw APIError.noChannel }
        async let liked: [VideoItem] = pages("videos", ["myRating": "like", "part": Self.videoParts], limit: 500, token: token)
        async let subscriptions: [SubscriptionItem] = pages("subscriptions", ["mine": "true", "part": "snippet"], limit: 500, token: token)
        async let playlistVideos = ownPlaylistVideos(token: token)
        return try await Snapshot(channelID: channelID, channelTitle: channel.snippet?.title ?? "",
                                  likedVideos: liked.compactMap(\.video),
                                  subscribedChannelIDs: subscriptions.compactMap(\.snippet?.resourceId?.channelId),
                                  playlistVideos: playlistVideos)
    }

    public func latestUploads(channelIDs: [String], perChannel: Int, accessToken token: String) async throws -> [String] {
        let channelIDs = Self.unique(channelIDs)
        var uploads: [String: String] = [:]
        for batch in Self.batches(channelIDs) {
            let page: Page<ChannelItem> = try await get("channels", ["part": "contentDetails", "id": batch.joined(separator: ",")], token: token)
            for item in page.items ?? [] {
                if let id = item.id, let playlist = item.contentDetails?.relatedPlaylists?["uploads"] { uploads[id] = playlist }
            }
        }
        let playlists = channelIDs.compactMap { uploads[$0] }
        let count = min(perChannel, Self.pageSize)
        guard count > 0 else { return [] }

        var found = [[PlaylistEntry]](repeating: [], count: playlists.count)
        try await withThrowingTaskGroup(of: (Int, [PlaylistEntry]).self) { group in
            var next = 0
            func start() {
                let index = next
                next += 1
                group.addTask { (index, try await self.entries(playlistID: playlists[index], count: count, token: token)) }
            }
            while next < min(Self.maxConcurrent, playlists.count) { start() }
            while let (index, entries) = try await group.next() {
                found[index] = entries
                if next < playlists.count { start() }
            }
        }
        // Newest first across channels; ties and undated items keep channel order.
        let ordered = found.joined().enumerated().sorted { a, b in
            let (da, db) = (VideoItem.date(a.element.contentDetails?.videoPublishedAt) ?? .distantPast,
                            VideoItem.date(b.element.contentDetails?.videoPublishedAt) ?? .distantPast)
            return da != db ? da > db : a.offset < b.offset
        }
        return Self.unique(ordered.compactMap(\.element.contentDetails?.videoId))
    }

    public func search(_ query: String, after: Date, region: String, accessToken: String) async throws -> [String] {
        struct Hit: Decodable {
            struct ID: Decodable { let videoId: String? }
            let id: ID?
        }
        let page: Page<Hit> = try await get("search", [
            "part": "snippet", "type": "video", "q": query, "regionCode": region,
            "publishedAfter": after.ISO8601Format(), "maxResults": "24", "fields": "items(id/videoId)"
        ], token: accessToken)
        return (page.items ?? []).compactMap { $0.id?.videoId }
    }

    public func videos(ids: [String], accessToken token: String) async throws -> [Video] {
        var result: [Video] = []
        for batch in Self.batches(Self.unique(ids)) {
            let page: Page<VideoItem> = try await get("videos", ["part": Self.videoParts, "id": batch.joined(separator: ",")], token: token)
            result += (page.items ?? []).compactMap(\.video)
        }
        return result
    }

    /// One page from each of the 5 newest own playlists, then their metadata.
    private func ownPlaylistVideos(token: String) async throws -> [Video] {
        let page: Page<PlaylistItem> = try await get("playlists", ["mine": "true", "part": "snippet", "maxResults": "50"], token: token)
        let newest = (page.items ?? []).sorted {
            (VideoItem.date($0.snippet?.publishedAt) ?? .distantPast) > (VideoItem.date($1.snippet?.publishedAt) ?? .distantPast)
        }.prefix(5)
        var ids: [String] = []
        for playlist in newest {
            guard let id = playlist.id else { continue }
            ids += try await entries(playlistID: id, count: Self.pageSize, token: token).compactMap(\.contentDetails?.videoId)
        }
        return try await videos(ids: ids, accessToken: token)
    }

    /// One page of a playlist. A missing playlist (404) reads as empty.
    private func entries(playlistID: String, count: Int, token: String) async throws -> [PlaylistEntry] {
        do {
            let page: Page<PlaylistEntry> = try await get("playlistItems", ["playlistId": playlistID, "part": "contentDetails",
                                                                             "maxResults": String(count)], token: token)
            return page.items ?? []
        } catch APIError.server(404) {
            return []
        }
    }

    private func pages<Item: Decodable & Sendable>(_ path: String, _ query: [String: String], limit: Int, token: String) async throws -> [Item] {
        var items: [Item] = []
        var pageToken: String?
        repeat {
            var query = query
            query["maxResults"] = String(Self.pageSize)
            query["pageToken"] = pageToken
            let page: Page<Item> = try await get(path, query, token: token)
            items += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil && items.count < limit
        return Array(items.prefix(limit))
    }

    /// One retry after a short delay for transport errors and 5xx, none for anything else.
    private func get<T: Decodable>(_ path: String, _ query: [String: String], token: String) async throws -> T {
        var components = URLComponents(url: Self.base.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        var retried = path == "search" // Search has its own small quota. Never retry automatically.
        while true {
            unitsUsed += 1
            let data: Data, response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                guard !retried else { throw APIError.network }
                retried = true
                try await Task.sleep(for: retryDelay)
                continue
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) {
                guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw APIError.server(code) }
                return value
            }
            if (500..<600).contains(code), !retried {
                retried = true
                try await Task.sleep(for: retryDelay)
                continue
            }
            throw Self.error(status: code, body: data)
        }
    }

    static func error(status: Int, body: Data) -> APIError {
        let reasons = Set((try? JSONDecoder().decode(ErrorBody.self, from: body))?.error?.errors?.compactMap(\.reason) ?? [])
        if status == 401 || status == 403, !reasons.isDisjoint(with: ["youtubeSignupRequired", "authenticatedUserNotChannel"]) {
            return .noChannel
        }
        if status == 401 { return .unauthorized }
        if status == 403, !reasons.isDisjoint(with: ["quotaExceeded", "dailyLimitExceeded", "rateLimitExceeded"]) {
            return .quotaExceeded
        }
        return .server(status)
    }

    static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    static func batches(_ ids: [String]) -> [[String]] {
        stride(from: 0, to: ids.count, by: pageSize).map { Array(ids[$0..<min($0 + pageSize, ids.count)]) }
    }
}
