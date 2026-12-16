import XCTest
@testable import BlendCore

/// Separate from `StubProtocol`, whose session is built for `YouTubeClient`.
final class VoteStubProtocol: URLProtocol {
    nonisolated(unsafe) private static var reply: (status: Int, body: String)? = nil
    nonisolated(unsafe) private static var last: (request: URLRequest, body: Data)?
    private static let lock = NSLock()

    /// A nil reply fails like a dropped connection.
    static func client(_ status: Int?, _ body: String = "", baseURL: URL = VoteClient.defaultBaseURL) -> VoteClient {
        lock.withLock { reply = status.map { ($0, body) }; last = nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [VoteStubProtocol.self]
        return VoteClient(baseURL: baseURL, session: URLSession(configuration: config))
    }

    static var sent: (request: URLRequest, body: Data)? { lock.withLock { last } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            stream.close()
        }
        let reply = Self.lock.withLock { Self.last = (request, body); return Self.reply }
        guard let reply else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class VoteClientTests: XCTestCase {
    private let session = VoteSession(code: "CODE", hostKey: "HOSTKEY", url: URL(string: "https://vote.ryanhq.me/s/CODE")!,
                                      expiresAt: Date(timeIntervalSince1970: 1))

    private static let a = #"{"id":"video000001","title":"Title 1","channel":"Chan 1","thumb":"https://i.ytimg.com/vi/x/mqdefault.jpg"}"#
    private static let b = #"{"id":"video000002","title":"Title 2","channel":"Chan 2","thumb":null}"#
    private static let c = #"{"id":"video000003","title":"Title 3","channel":"Chan 3","thumb":null}"#
    private static let host = #""voters":[{"name":"Sam","finished":true},{"name":"Sam (2)","finished":false}],"counts":{"joined":2,"finished":1,"answered":2}"#
    private static let itemA = VoteItem(id: "video000001", title: "Title 1", channel: "Chan 1", thumb: "https://i.ytimg.com/vi/x/mqdefault.jpg")
    private static let itemB = VoteItem(id: "video000002", title: "Title 2", channel: "Chan 2")

    private static func json(_ phase: String, _ extra: String = "") -> String {
        #"{"version":7,"round":3,"phase":"\#(phase)","expiresAt":1797538691553,"set":1,"full":false,\#(extra)\#(host)}"#
    }

    private func read(_ json: String) async throws -> VoteView {
        let view = try await VoteStubProtocol.client(200, json).state(session, since: nil)
        return try XCTUnwrap(view)
    }

    private func body() throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(VoteStubProtocol.sent).body) as? NSDictionary)
    }

    private func item(title: String = "Title", channel: String = "Chan", thumb: String? = "https://i.ytimg.com/a.jpg") -> QueueItem {
        QueueItem(video: Video(id: "video000001", channelID: "UCsecret", channelTitle: channel, title: title, thumbnailURL: thumb,
                               tags: ["tag"], durationSeconds: 60, publishedAt: .distantPast),
                  reason: [ReasonPart("Sam follows this")], affinities: [UUID(): 1], groupScore: 1)
    }

    // MARK: Views

    func testSwipeView() async throws {
        let view = try await read(Self.json("swipe", #""candidates":[\#(Self.a),\#(Self.b)],"#))
        XCTAssertEqual(view.phase, .swipe)
        XCTAssertEqual(view.version, 7)
        XCTAssertEqual(view.round, 3)
        XCTAssertEqual(view.set, 1)
        XCTAssertEqual(view.full, false)
        XCTAssertEqual(view.expiresAt.timeIntervalSince1970, 1_797_538_691.553, accuracy: 0.001)
        XCTAssertEqual(view.candidates, [Self.itemA, Self.itemB])
        XCTAssertEqual(view.voters, [Voter(name: "Sam", finished: true), Voter(name: "Sam (2)", finished: false)])
        XCTAssertEqual(view.counts, VoteCounts(joined: 2, finished: 1, answered: 2))
    }

    func testPhasesWithoutItems() async throws {
        for phase in [VotePhase.needsCandidates, .noPick] {
            let view = try await read(Self.json(phase.rawValue))
            XCTAssertEqual(view.phase, phase)
            XCTAssertNil(view.candidates)
            XCTAssertNil(view.result)
            XCTAssertEqual(view.counts?.joined, 2)
        }
    }

    func testRatingView() async throws {
        let view = try await read(Self.json("rating", #""finalists":[\#(Self.a),\#(Self.b)],"#))
        XCTAssertEqual(view.phase, .rating)
        XCTAssertEqual(view.finalists, [Self.itemA, Self.itemB])
    }

    func testOutrightWin() async throws {
        let view = try await read(Self.json("result", #""finalists":[\#(Self.b)],"result":{"winner":\#(Self.b),"totals":null,"tiebreak":null},"#))
        XCTAssertEqual(view.result, VoteResult(winner: Self.itemB))
    }

    func testCoinResult() async throws {
        let view = try await read(Self.json("result", #"""
        "finalists":[\#(Self.a),\#(Self.b)],"result":{"winner":\#(Self.b),
        "totals":[{"id":"video000001","total":24},{"id":"video000002","total":24}],
        "tiebreak":{"kind":"coin","face":"tails","options":["video000001","video000002"]}},
        """#))
        XCTAssertEqual(view.result?.totals, [VoteTotal(id: "video000001", total: 24), VoteTotal(id: "video000002", total: 24)])
        XCTAssertEqual(view.result?.tiebreak, VoteTiebreak(kind: .coin, face: .tails, options: ["video000001", "video000002"]))
    }

    func testDiceResult() async throws {
        let view = try await read(Self.json("result", #"""
        "finalists":[\#(Self.a),\#(Self.b),\#(Self.c)],"result":{"winner":\#(Self.b),
        "totals":[{"id":"video000001","total":5},{"id":"video000002","total":5},{"id":"video000003","total":5}],
        "tiebreak":{"kind":"dice","roll":3,"options":["video000001","video000002","video000003"]}},
        """#))
        XCTAssertEqual(view.finalists?.count, 3)
        XCTAssertEqual(view.result?.tiebreak,
                       VoteTiebreak(kind: .dice, roll: 3, options: ["video000001", "video000002", "video000003"]))
    }

    func testEndedViewHasOnlyFourFields() async throws {
        let view = try await read(#"{"version":8,"round":4,"phase":"ended","expiresAt":1000}"#)
        XCTAssertEqual(view, VoteView(version: 8, round: 4, phase: .ended, expiresAt: Date(timeIntervalSince1970: 1)))
    }

    func testUnknownPhaseAndBrokenBodyAreErrors() async {
        for body in [Self.json("finale"), "<html>", ""] {
            await assertThrows(.badResponse) { _ = try await VoteStubProtocol.client(200, body).state(self.session, since: 1) }
        }
    }

    // MARK: Requests

    func testCreateRequest() async throws {
        let client = VoteStubProtocol.client(200, #"{"code":"NEW","hostKey":"KEY","url":"https://vote.ryanhq.me/s/NEW","expiresAt":2000}"#)
        let created = try await client.create([VoteCandidate(item(), position: 1)])
        XCTAssertEqual(created, VoteSession(code: "NEW", hostKey: "KEY", url: URL(string: "https://vote.ryanhq.me/s/NEW")!,
                                            expiresAt: Date(timeIntervalSince1970: 2)))
        let request = try XCTUnwrap(VoteStubProtocol.sent).request
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://vote.ryanhq.me/api/sessions")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(try body(), ["candidates": [["id": "video000001", "title": "Title", "channel": "Chan",
                                                     "thumb": "https://i.ytimg.com/a.jpg", "rank": 1] as [String: Any]]])
    }

    func testStateRequest() async throws {
        let unchanged = try await VoteStubProtocol.client(204).state(session, since: 12)
        XCTAssertNil(unchanged)
        try assertHostRequest("GET", "https://vote.ryanhq.me/api/sessions/CODE/state?since=12")
        _ = try await read(Self.json("noPick"))
        try assertHostRequest("GET", "https://vote.ryanhq.me/api/sessions/CODE/state")
    }

    func testCloseRequest() async throws {
        _ = try await VoteStubProtocol.client(200, Self.json("noPick")).closeRound(session, round: 3)
        try assertHostRequest("POST", "https://vote.ryanhq.me/api/sessions/CODE/close-round")
        XCTAssertEqual(try body(), ["round": 3])
    }

    func testCandidatesRequest() async throws {
        let client = VoteStubProtocol.client(200, Self.json("noPick"))
        _ = try await client.addCandidates(session, round: 2, candidates: [VoteCandidate(item(thumb: nil), position: 16)])
        try assertHostRequest("POST", "https://vote.ryanhq.me/api/sessions/CODE/candidates")
        XCTAssertEqual(try body(), ["round": 2, "candidates": [["id": "video000001", "title": "Title", "channel": "Chan",
                                                                 "rank": 16] as [String: Any]]])
        _ = try await client.addCandidates(session, round: 2, candidates: [])
        XCTAssertEqual(try body(), ["round": 2, "candidates": [Any]()])
    }

    func testEndRequestAndOtherBaseURL() async throws {
        let client = VoteStubProtocol.client(200, "{}", baseURL: URL(string: "http://localhost:8787")!)
        try await client.end(session)
        try assertHostRequest("POST", "http://localhost:8787/api/sessions/CODE/end")
    }

    func testErrorsKeepTheStableCode() async {
        let closed = VoteStubProtocol.client(409, #"{"error":"no_answers","message":"Nobody has answered yet."}"#)
        await assertThrows(.http(status: 409, code: "no_answers")) { _ = try await closed.closeRound(self.session, round: 1) }
        let broken = VoteStubProtocol.client(502, "<html>")
        await assertThrows(.http(status: 502, code: nil)) { try await broken.end(self.session) }
        let offline = VoteStubProtocol.client(nil)
        await assertThrows(.network) { try await offline.end(self.session) }
    }

    func testSessionNeverPrintsItsSecrets() {
        var dumped = ""
        dump(session, to: &dumped)
        for text in ["\(session)", String(reflecting: session), dumped, "\([session])"] {
            XCTAssertFalse(text.contains("HOSTKEY") || text.contains("CODE"), text)
        }
    }

    // MARK: Outbound candidate (V1)

    private func keys(_ candidate: VoteCandidate) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(candidate))
        return Set(try XCTUnwrap(object as? [String: Any]).keys)
    }

    func testCandidateHasExactlyTheAgreedKeys() throws {
        XCTAssertEqual(try keys(VoteCandidate(item(), position: 1)), ["id", "title", "channel", "thumb", "rank"])
        XCTAssertEqual(try keys(VoteCandidate(item(thumb: nil), position: 1)), ["id", "title", "channel", "rank"])
        XCTAssertEqual(Set(Mirror(reflecting: VoteCandidate(item(), position: 1)).children.compactMap(\.label)),
                       ["id", "title", "channel", "thumb", "rank"])
    }

    func testCandidateTextLimits() {
        func title(_ text: String) -> String { VoteCandidate(item(title: text), position: 1).title }
        let exact = String(repeating: "a", count: 200)
        XCTAssertEqual(title(exact), exact)
        XCTAssertEqual(title(exact + "b"), exact)
        let family = "👨‍👩‍👧‍👦"
        XCTAssertEqual(family.utf16.count, 11)
        XCTAssertEqual(title(String(repeating: "a", count: 189) + family), String(repeating: "a", count: 189) + family)
        XCTAssertEqual(title(String(repeating: "a", count: 190) + family + "b"), String(repeating: "a", count: 190))
        XCTAssertEqual(title(""), "Untitled")
        XCTAssertEqual(VoteCandidate(item(channel: ""), position: 1).channel, "Unknown")
        XCTAssertEqual(VoteCandidate(item(channel: exact + "b"), position: 1).channel, exact)
    }

    // MARK: Helpers

    private func assertHostRequest(_ method: String, _ url: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let request = try XCTUnwrap(VoteStubProtocol.sent).request
        XCTAssertEqual(request.httpMethod, method, file: file, line: line)
        XCTAssertEqual(request.url?.absoluteString, url, file: file, line: line)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer HOSTKEY", file: file, line: line)
    }

    private func assertThrows(_ expected: VoteError, file: StaticString = #filePath, line: UInt = #line,
                              _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? VoteError, expected, file: file, line: line)
        }
    }
}
