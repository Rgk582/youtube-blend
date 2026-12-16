import Foundation

// Response shapes. Every field is optional so a missing one never fails the decode.

struct Page<Item: Decodable>: Decodable {
    var items: [Item]?
    var nextPageToken: String?
}

struct ErrorBody: Decodable {
    struct Detail: Decodable { var errors: [Reason]? }
    struct Reason: Decodable { var reason: String? }
    var error: Detail?
}

struct ChannelItem: Decodable {
    struct Snippet: Decodable { var title: String? }
    struct ContentDetails: Decodable { var relatedPlaylists: [String: String]? }
    var id: String?
    var snippet: Snippet?
    var contentDetails: ContentDetails?
}

struct SubscriptionItem: Decodable {
    struct Snippet: Decodable { var resourceId: ResourceID? }
    struct ResourceID: Decodable { var channelId: String? }
    var snippet: Snippet?
}

struct PlaylistItem: Decodable {
    struct Snippet: Decodable { var publishedAt: String? }
    var id: String?
    var snippet: Snippet?
}

struct PlaylistEntry: Decodable {
    struct ContentDetails: Decodable { var videoId: String?; var videoPublishedAt: String? }
    var contentDetails: ContentDetails?
}

struct VideoItem: Decodable {
    struct Snippet: Decodable {
        var publishedAt, channelId, channelTitle, title, categoryId, liveBroadcastContent: String?
        var tags: [String]?
        var thumbnails: [String: Thumbnail]?
    }
    struct Thumbnail: Decodable { var url: String? }
    struct TopicDetails: Decodable { var topicCategories: [String]? }
    struct ContentDetails: Decodable {
        var duration: String?
        var contentRating: ContentRating?
        var regionRestriction: RegionRestriction?
    }
    struct ContentRating: Decodable { var ytRating: String? }
    struct RegionRestriction: Decodable { var allowed, blocked: [String]? }
    struct Status: Decodable {
        var uploadStatus, privacyStatus: String?
        var embeddable: Bool?
    }

    var id: String?
    var snippet: Snippet?
    var topicDetails: TopicDetails?
    var contentDetails: ContentDetails?
    var status: Status?

    var video: Video? {
        guard let id else { return nil }
        let region = contentDetails?.regionRestriction
        return Video(id: id, channelID: snippet?.channelId ?? "", channelTitle: snippet?.channelTitle ?? "",
                     title: snippet?.title ?? "",
                     thumbnailURL: snippet?.thumbnails?["medium"]?.url ?? snippet?.thumbnails?["default"]?.url,
                     tags: snippet?.tags ?? [],
                     // Kept as full Wikipedia URLs: Explanation.readable only labels keys containing wikipedia.org.
                     topics: topicDetails?.topicCategories ?? [],
                     categoryID: snippet?.categoryId,
                     durationSeconds: Self.seconds(contentDetails?.duration),
                     publishedAt: Self.date(snippet?.publishedAt) ?? .distantPast,
                     isLiveOrUpcoming: (snippet?.liveBroadcastContent ?? "none") != "none",
                     embeddable: status?.embeddable ?? true,
                     isPublic: status?.privacyStatus == "public",
                     isProcessed: status?.uploadStatus == "processed",
                     ageRestricted: contentDetails?.contentRating?.ytRating == "ytAgeRestricted",
                     blockedRegions: Set(region?.blocked ?? []),
                     allowedRegions: region?.allowed.map(Set.init))
    }

    /// ISO 8601 duration such as PT1H2M3S or P1DT2H. Unparseable or missing reads as 0.
    static func seconds(_ text: String?) -> Int {
        guard let text, text.hasPrefix("P") else { return 0 }
        var total = 0, number = 0, inTime = false
        for character in text.dropFirst() {
            if let digit = character.wholeNumberValue { number = number * 10 + digit; continue }
            switch character {
            case "T": inTime = true
            case "W": total += number * 604_800
            case "D": total += number * 86_400
            case "H": total += number * 3_600
            case "M" where inTime: total += number * 60
            case "S": total += number
            default: return 0
            }
            number = 0
        }
        return total
    }

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        // Fractional first: the plain style accepts fractions but drops them.
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
