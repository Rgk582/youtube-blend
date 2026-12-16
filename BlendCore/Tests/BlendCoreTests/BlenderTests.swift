import XCTest
@testable import BlendCore

final class BlenderTests: XCTestCase {
    typealias F = Fixture

    private func blend(_ members: [Member], _ candidates: [Video]) -> (items: [QueueItem], relaxation: Int) {
        let outcome = Blender.blend(members: members, candidates: candidates, now: F.now)
        guard let queue = F.queue(outcome) else { XCTFail("expected a queue, got \(outcome)"); return ([], -1) }
        assertValid(queue.items, members)
        return queue
    }

    private func assertValid(_ items: [QueueItem], _ members: [Member], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(items.map(\.id)).count, items.count, "duplicate video", file: file, line: line)
        for item in items {
            XCTAssertTrue((0...1).contains(item.groupScore), "group score \(item.groupScore)", file: file, line: line)
            XCTAssertEqual(Set(item.affinities.keys), Set(members.map(\.id)), file: file, line: line)
            for value in item.affinities.values {
                XCTAssertTrue((0...1).contains(value), "affinity \(value)", file: file, line: line)
            }
            XCTAssertFalse(item.explanation.isEmpty, file: file, line: line)
            XCTAssertFalse(item.explanation.contains("\u{2014}") || item.explanation.contains("\u{2013}"), file: file, line: line)
        }
    }

    // MARK: B0

    func testNeedsTwoMembers() {
        let (members, candidates) = F.overlappingFour()
        XCTAssertEqual(Blender.blend(members: [], candidates: candidates, now: F.now), .needsMoreMembers)
        XCTAssertEqual(Blender.blend(members: [members[0]], candidates: candidates, now: F.now), .needsMoreMembers)
    }

    // MARK: B9 fixtures

    func testOverlappingFourIsFair() {
        let (members, candidates) = F.overlappingFour()
        let queue = blend(members, candidates)
        XCTAssertEqual(queue.items.count, Blender.targetLength)
        XCTAssertEqual(queue.relaxation, 0)
        for member in members where Scoring.confidence(member.profile) >= 0.5 {
            XCTAssertGreaterThanOrEqual(F.fairnessShare(queue.items, member), 0.25, member.displayName)
        }
    }

    func testCapsHoldWithoutRelaxation() {
        let (members, candidates) = F.overlappingFour()
        let long = F.uploads("together", 4, minutes: 45).map { video in
            var v = video; v.id = "long-" + v.id; return v
        }
        let queue = blend(members, candidates + long)
        XCTAssertEqual(queue.relaxation, 0)
        let items = queue.items.map(\.video)
        for end in items.indices {
            let window10 = items[max(0, end - 9)...end]
            XCTAssertLessThanOrEqual(window10.filter { $0.channelID == items[end].channelID }.count, 2)
            XCTAssertLessThanOrEqual(items[max(0, end - 4)...end].filter { $0.durationSeconds > 1800 }.count, 1)
        }
    }

    func testDisjointFourTakesTurns() {
        let names = ["ana", "ben", "cyd", "dee"]
        let topics = ["Music", "Food", "Sport", "Physics"]
        let members = names.indices.map { i in
            F.member(names[i], subs: ["own\(names[i])"],
                     likes: F.uploads("liked\(names[i])", 4, topics: [topics[i]], category: nil))
        }
        let candidates = names.indices.flatMap { F.uploads("own\(names[$0])", 10, topics: [topics[$0]], category: nil) }
        let queue = blend(members, candidates)
        XCTAssertEqual(queue.relaxation, 5, "misery filter drops every video, so only round-robin can fill")
        XCTAssertEqual(queue.items.count, 30)
        for member in members { XCTAssertGreaterThanOrEqual(F.fairnessShare(queue.items, member), 0.25) }
    }

    func testSparseMemberNeitherVetoesNorIsIgnored() {
        var (members, candidates) = F.overlappingFour()
        members[3] = F.member("dee", likes: F.uploads("likedsparse", 3, topics: ["Physics"], category: "28"), filler: 0)
        XCTAssertLessThan(Scoring.confidence(members[3].profile), 0.5)
        let queue = blend(members, candidates)
        XCTAssertEqual(queue.relaxation, 0)
        XCTAssertEqual(queue.items.count, 30)
        XCTAssertTrue(queue.items.allSatisfy { $0.affinities[members[3].id]! > 0 }, "shrunk toward the group")
    }

    func testFewerThanThirtyCandidatesGivesEveryEligible() {
        let (members, candidates) = F.overlappingFour()
        let few = Array(candidates.filter { $0.channelID == "anaben" || $0.channelID == "solocyd" }.prefix(10))
        let queue = blend(members, few)
        XCTAssertEqual(Set(queue.items.map(\.id)), Set(few.map(\.id)))
    }

    func testZeroCandidatesIsEmpty() {
        let (members, candidates) = F.overlappingFour()
        XCTAssertEqual(Blender.blend(members: members, candidates: [], now: F.now), .empty)
        let unplayable = candidates.map { video -> Video in var v = video; v.durationSeconds = 30; return v }
        XCTAssertEqual(Blender.blend(members: members, candidates: unplayable, now: F.now), .empty)
    }

    func testVideoWithNoTokensOrTopics() {
        let (members, _) = F.overlappingFour()
        let bare = F.video("bare", channel: "nowhere", title: "a !", category: nil)
        XCTAssertTrue(ProfileBuilder.tokens(of: bare).isEmpty)
        XCTAssertEqual(Scoring.keywordMatch([], members[0].profile.keywords), 0)
        XCTAssertEqual(Scoring.topicCosine([], members[0].profile.topics), 0)
        XCTAssertEqual(Scoring.topicCosine(["x"], [:]), 0)
        let queue = blend(members, [bare])
        XCTAssertEqual(queue.items.map(\.id), ["bare"])
        XCTAssertEqual(queue.items[0].explanation, Explanation.fallback)
    }

    func testThirtyVideosFromTwoChannelsDropsTheChannelCap() {
        let members = [F.member("ana", subs: ["one", "two"]), F.member("ben", subs: ["one", "two"])]
        let queue = blend(members, F.uploads("one", 15) + F.uploads("two", 15))
        XCTAssertEqual(queue.items.count, 30)
        XCTAssertEqual(queue.relaxation, 4)
    }

    func testAllGroupFavoritesDropsTheFavoritesCap() {
        let favorites = (0..<30).map { F.video("fav\($0)", channel: "chan\(Character(UnicodeScalar(97 + $0 % 26)!))\($0)") }
        let members = [F.member("ana", likes: favorites), F.member("ben", likes: favorites)]
        let queue = blend(members, favorites)
        XCTAssertEqual(queue.items.count, 30)
        XCTAssertEqual(queue.relaxation, 1)
    }

    func testMixedPoolWhereSomeCandidatesServeNobody() {
        let (members, candidates) = F.overlappingFour()
        let strangers = F.uploads("stranger", 6, topics: ["Knitting"], category: "29")
        let queue = blend(members, candidates + strangers)
        XCTAssertEqual(queue.items.count, 30)
        XCTAssertFalse(queue.items.contains { $0.video.channelID == "stranger" }, "misery filter drops them")

        XCTAssertEqual(Blender.fairnessBonus([0.2, 0.3, 0.1], sums: [1, 2, 3]), 0, "nobody above 0.3")
        XCTAssertEqual(Blender.fairnessBonus([0.9, 0.9, 0.9], sums: [0, 0, 0]), 0, "all sums zero")
        XCTAssertEqual(Blender.fairnessBonus([0.9, 0.2, 0.5], sums: [4, 0, 1]), 0.15 * (1 - 1.0 / 4), accuracy: 1e-12)
    }

    // MARK: Exclusion, determinism, ties

    func testLikedVideosExcludedUnlessCoLiked() {
        let solo = F.video("solo", channel: "x")
        let shared = F.video("shared", channel: "y")
        let members = [F.member("ana", subs: ["x", "y"], likes: [solo, shared]), F.member("ben", subs: ["x", "y"], likes: [shared])]
        XCTAssertEqual(blend(members, [solo, shared]).items.map(\.id), ["shared"])
    }

    func testDeterministic() {
        let (members, candidates) = F.overlappingFour()
        let first = Blender.blend(members: members, candidates: candidates, now: F.now)
        XCTAssertEqual(first, Blender.blend(members: members, candidates: candidates, now: F.now))
    }

    func testTiesBreakByNewestThenID() {
        let members = [F.member("ana", subs: ["c"]), F.member("ben", subs: ["c"])]
        let older = F.video("a-old", channel: "c", title: "same", daysAgo: 5)
        let newer = F.video("z-new", channel: "c", title: "same", daysAgo: 4)
        let twinB = F.video("b", channel: "c", title: "same", daysAgo: 6)
        let twinA = F.video("a", channel: "c", title: "same", daysAgo: 6)
        XCTAssertEqual(blend(members, [older, twinB, newer, twinA]).items.map(\.id), ["z-new", "a-old", "a", "b"])
    }

    // MARK: Explanations (C4)

    func testNamedFollowersAreNamed() {
        let (members, candidates) = F.overlappingFour()
        let item = blend(members, candidates).items.first { $0.video.channelID == "anaben" }!
        XCTAssertEqual(item.explanation, "ana and ben both follow Anaben")
    }

    func testHiddenMemberInSmallGroupGetsExactFallback() {
        let (four, candidates) = F.overlappingFour(showNames: [false, true, true, true])
        let members = Array(four.prefix(3))
        for item in blend(members, candidates).items {
            XCTAssertEqual(item.explanation, "Matches this group's taste")
            XCTAssertTrue(item.named.isEmpty)
        }
    }

    func testHiddenMemberInLargeGroupUsesCounts() {
        let (members, candidates) = F.overlappingFour(showNames: [false, true, true, true])
        let items = blend(members, candidates).items
        XCTAssertEqual(items.first { $0.video.channelID == "anaben" }!.explanation, "2 of you follow Anaben")
        XCTAssertEqual(items.first { $0.video.channelID == "together" }!.explanation, "4 of you follow Together")
        for item in items {
            let digits = item.explanation.filter(\.isNumber)
            XCTAssertTrue(item.named.isEmpty)
            XCTAssertTrue(item.explanation == Explanation.fallback || (!digits.isEmpty && item.explanation.hasPrefix(digits + " of you")),
                          item.explanation)
        }
    }

    func testNamedListsExactlyThePeopleInTheTextInOrder() {
        let (members, candidates) = F.overlappingFour()
        var counts = Set<Int>()
        for item in blend(members, candidates).items {
            let words = item.explanation.components(separatedBy: CharacterSet.letters.inverted)
            let expected = words.compactMap { word in members.first { $0.displayName == word }?.id }
            XCTAssertEqual(item.named, expected, item.explanation)
            for part in item.reason {
                XCTAssertEqual(members.first { $0.id == part.person }?.displayName, part.person == nil ? nil : part.text)
            }
            counts.insert(item.named.count)
        }
        XCTAssertTrue(counts.isSuperset(of: [2, 4]), "\(counts)")
    }

    func testNamedLinesCarryNoNumbers() {
        let (members, candidates) = F.overlappingFour()
        for item in blend(members, candidates).items {
            XCTAssertFalse(item.explanation.contains(where: \.isNumber), item.explanation)
        }
    }

    func testSubscriptionAndTopicTemplate() {
        let music = F.uploads("likedben", 4, topics: ["Rock_music"], tags: ["rock"], category: nil)
        let members = [F.member("ana", subs: ["band"]), F.member("ben", likes: music)]
        let video = F.video("gig", channel: "band", title: "Rock", tags: ["rock"], topics: ["Rock_music"], category: nil)
        let item = blend(members, [video]).items[0]
        XCTAssertEqual(item.explanation, "From ana's subscriptions, matches ben's rock music likes")
        XCTAssertEqual(item.named, members.map(\.id))
    }

    func testTopicLabels() {
        XCTAssertEqual(Explanation.readable("https://en.wikipedia.org/wiki/Video_game_culture"), "video game culture")
        XCTAssertEqual(Explanation.readable("category:20"), "gaming")
        XCTAssertNil(Explanation.readable("category:999"))
        XCTAssertNil(Explanation.readable("https://en.wikipedia.org/wiki/2020s"))
    }
}
