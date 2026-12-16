import XCTest
@testable import BlendCore

final class PlannerTests: XCTestCase {
    typealias F = Fixture

    func testProfileBuilder() {
        let likes = [
            F.video("l1", channel: "c1", title: "The Best Guitar Solo", tags: ["rock guitar"], topics: ["Rock_music"], category: "10"),
            F.video("l2", channel: "c1", title: "Guitar for you", topics: ["Rock_music"], category: "10"),
        ]
        let playlist = [F.video("p1", channel: "c2", title: "Pasta night", topics: ["Food"], category: nil)]
        let id = F.personID("ana")
        let profile = ProfileBuilder.build(
            from: Snapshot(channelID: "me", channelTitle: "Ana", likedVideos: likes, subscribedChannelIDs: ["s1", "s1"], playlistVideos: playlist),
            personID: id, now: F.now)
        XCTAssertEqual(profile.personID, id)
        XCTAssertEqual(profile.fetchedAt, F.now)
        XCTAssertEqual(profile.subscribedChannels, ["s1"])
        XCTAssertEqual(profile.channelLikeCounts, ["c1": 2])
        XCTAssertEqual(profile.keywords, ["best", "guitar", "solo", "rock", "pasta", "night"])
        XCTAssertEqual(profile.liked, likes.map { LikedVideo(id: $0.id, publishedAt: $0.publishedAt) })
        // Likes count 1 each, the playlist video 0.5: rock 2, category 10 2, food 0.5, total 4.5.
        XCTAssertEqual(profile.topics[F.topic("Rock_music")]!, 2 / 4.5, accuracy: 1e-12)
        XCTAssertEqual(profile.topics[F.topic("Food")]!, 0.5 / 4.5, accuracy: 1e-12)
        XCTAssertEqual(profile.topics.values.reduce(0, +), 1, accuracy: 1e-12)
    }

    func testKeywordsCappedAtTwoHundred() {
        let likes = (0..<300).map { F.video("v\($0)", channel: "c", title: "word\($0) common") }
        let profile = F.member("ana", likes: likes).profile
        XCTAssertEqual(profile.keywords.count, 200)
        XCTAssertTrue(profile.keywords.contains("common"))
        XCTAssertTrue(profile.keywords.allSatisfy { $0 == $0.lowercased() && $0.count >= 3 })
    }

    func testChannelsGuaranteeSixPerMemberAndCapAtForty() {
        let shared = (0..<50).map { "shared\($0)" }
        let members = [
            F.member("ana", subs: shared, filler: 0),
            F.member("ben", subs: shared, filler: 0),
            F.member("cyd", subs: (0..<10).map { "cyd\($0)" }, filler: 0),
        ]
        let channels = CandidatePlanner.channels(for: members)
        XCTAssertEqual(channels.count, CandidatePlanner.channelCount)
        XCTAssertGreaterThanOrEqual(channels.filter { $0.hasPrefix("cyd") }.count, 6)
        XCTAssertEqual(Array(channels.prefix(2)), ["shared0", "shared1"], "summed affinity order")
    }

    func testChannelCapHoldsWithManyMembers() {
        let members = (0..<9).map { i in F.member("m\(i)", subs: (0..<10).map { "m\(i)c\($0)" }, filler: 0) }
        let channels = CandidatePlanner.channels(for: members)
        XCTAssertEqual(channels.count, 40)
        XCTAssertEqual(Set(channels).count, 40)
    }

    func testThousandCoLikedIDsAreBoundedToNewestHundred() {
        let likes = (0..<1000).map { F.video(String(format: "v%04d", $0), channel: "c", daysAgo: Double($0)) }
        let members = [F.member("ana", likes: likes), F.member("ben", likes: likes), F.member("cyd", likes: [likes[999]])]
        let ids = CandidatePlanner.coLikedVideoIDs(for: members)
        XCTAssertEqual(ids.count, CandidatePlanner.coLikedCap)
        XCTAssertEqual(ids, likes.prefix(100).map(\.id))
        XCTAssertLessThanOrEqual(CandidatePlanner.channelCount * CandidatePlanner.uploadsPerChannel + ids.count,
                                 CandidatePlanner.totalCap)
    }

    func testCoLikedNeedsTwoMembers() {
        let a = F.video("a", channel: "c"), b = F.video("b", channel: "c")
        let members = [F.member("ana", likes: [a, a, b]), F.member("ben", likes: [b])]
        XCTAssertEqual(CandidatePlanner.coLikedVideoIDs(for: members), ["b"])
    }

    func testPlayableFilters() {
        func make(_ id: String, _ change: (inout Video) -> Void) -> Video {
            var video = F.video(id, channel: "c"); change(&video); return video
        }
        let videos = [
            make("ok") { _ in },
            make("allowed") { $0.allowedRegions = ["US", "GB"] },
            make("short") { $0.durationSeconds = 59 },
            make("exactly60") { $0.durationSeconds = 60 },
            make("embed") { $0.embeddable = false },
            make("private") { $0.isPublic = false },
            make("unprocessed") { $0.isProcessed = false },
            make("age") { $0.ageRestricted = true },
            make("live") { $0.isLiveOrUpcoming = true },
            make("blocked") { $0.blockedRegions = ["us"] },
            make("notAllowed") { $0.allowedRegions = ["GB"] },
        ]
        XCTAssertEqual(CandidatePlanner.playable(videos, region: "US").map(\.id), ["ok", "allowed", "exactly60", "embed", "age"])
    }

    func testOpenInAppVideosReachTheQueue() {
        func make(_ id: String, _ change: (inout Video) -> Void) -> Video {
            var video = F.video(id, channel: "together"); change(&video); return video
        }
        let members = F.overlappingFour().members
        let special = [
            make("embed") { $0.embeddable = false },
            make("age") { $0.ageRestricted = true },
            make("private") { $0.isPublic = false },
            make("unprocessed") { $0.isProcessed = false },
            make("live") { $0.isLiveOrUpcoming = true },
            make("short") { $0.durationSeconds = 30 },
            make("blocked") { $0.blockedRegions = ["US"] },
        ]
        let playable = CandidatePlanner.playable(special, region: "US")
        XCTAssertEqual(playable.map(\.id), ["embed", "age"])
        guard let queue = F.queue(Blender.blend(members: members, candidates: playable, now: F.now)) else {
            return XCTFail("expected a queue")
        }
        XCTAssertEqual(Set(queue.items.map(\.id)), ["embed", "age"])
        // The blender's own check also keeps both and drops the rest, region aside.
        let direct = F.queue(Blender.blend(members: members, candidates: special, now: F.now))?.items.map(\.id)
        XCTAssertEqual(Set(direct ?? []), ["embed", "age", "blocked"])
    }
}
