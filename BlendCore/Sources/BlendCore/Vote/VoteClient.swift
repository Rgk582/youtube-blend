import Foundation

public struct VoteClient: VoteService {
    public static let defaultBaseURL = URL(string: "https://vote.ryanhq.me")!

    private let baseURL: URL
    private let urlSession: URLSession

    /// The default session is ephemeral, so nothing about a vote is cached on disk.
    public init(baseURL: URL = VoteClient.defaultBaseURL, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.baseURL = baseURL; urlSession = session
    }

    public func create(_ candidates: [VoteCandidate]) async throws -> VoteSession {
        try decode(try await send("POST", body: HostBody(candidates: candidates)))
    }

    public func state(_ session: VoteSession, since: Int?) async throws -> VoteView? {
        let query = since.map { [URLQueryItem(name: "since", value: String($0))] } ?? []
        let (status, data) = try await send("GET", session, "state", query: query)
        return status == 204 ? nil : try decode((status, data))
    }

    public func closeRound(_ session: VoteSession, round: Int) async throws -> VoteView {
        try decode(try await send("POST", session, "close-round", body: HostBody(round: round)))
    }

    public func addCandidates(_ session: VoteSession, round: Int, candidates: [VoteCandidate]) async throws -> VoteView {
        try decode(try await send("POST", session, "candidates", body: HostBody(round: round, candidates: candidates)))
    }

    public func end(_ session: VoteSession) async throws {
        _ = try await send("POST", session, "end")
    }

    private struct HostBody: Encodable {
        var round: Int?
        var candidates: [VoteCandidate]?
    }

    private struct ErrorBody: Decodable { var error: String? }

    private func send(_ method: String, _ session: VoteSession? = nil, _ action: String = "",
                      query: [URLQueryItem] = [], body: HostBody? = nil) async throws -> (Int, Data) {
        var url = baseURL.appending(path: "api/sessions")
        if let session { url.append(path: "\(session.code)/\(action)") }
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method
        if let session { request.setValue("Bearer \(session.hostKey)", forHTTPHeaderField: "Authorization") }
        if let body {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data, response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            // The underlying error holds the URL, and with it the session code.
            throw VoteError.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw VoteError.http(status: status, code: (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error)
        }
        return (status, data)
    }

    private func decode<T: Decodable>(_ reply: (status: Int, data: Data)) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        do { return try decoder.decode(T.self, from: reply.data) } catch { throw VoteError.badResponse }
    }
}
