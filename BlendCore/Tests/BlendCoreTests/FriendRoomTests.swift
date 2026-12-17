import CryptoKit
import XCTest
@testable import BlendCore

final class FriendRoomTests: XCTestCase {
    private func box(for url: URL, name: String = "Sam") throws -> Data {
        let pub = try P256.KeyAgreement.PublicKey(x963Representation: XCTUnwrap(Data(base64Encoded: url.fragment ?? "")))
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: pub)
        let key = shared.withUnsafeBytes { SymmetricKey(data: SHA256.hash(data: Data($0))) }
        let data = try JSONSerialization.data(withJSONObject: ["name": name, "channels": [], "likes": [:], "topics": ["28": 1]])
        let sealed = try AES.GCM.seal(data, using: key, authenticating: Data(url.lastPathComponent.utf8))
        return ephemeral.publicKey.x963Representation + (try XCTUnwrap(sealed.combined))
    }

    func testInviteKeyAndPayloadValidation() throws {
        let data = Data(#"{"code":"room","host":"host","expiresAt":4102444800000}"#.utf8)
        let a = try JSONDecoder().decode(FriendRoom.self, from: data)
        let b = try JSONDecoder().decode(FriendRoom.self, from: data)
        let sealed = try box(for: a.url)
        let guest = FriendRoom.Guest(id: UUID(), box: sealed)
        XCTAssertEqual(try a.member(guest).profile.topics, ["category:28":1])
        XCTAssertThrowsError(try b.member(guest))
        XCTAssertThrowsError(try a.member(.init(id: UUID(), box: sealed.dropLast())))
        XCTAssertThrowsError(try a.member(.init(id: UUID(), box: box(for: a.url, name: ""))))
    }

    @MainActor func testJoinBuildAndEnd() async throws {
        let seed = Seed(people: 1)
        let model = seed.makeModel()
        await seed.addPeople(to: model)
        await model.start()
        await model.invite()
        let url = try XCTUnwrap(model.inviteURL)
        let sealed = try box(for: url, name: "Taylor")
        let id = UUID()
        let payload = try JSONSerialization.data(withJSONObject: ["guests":[["box":sealed.base64EncodedString(),"id":id.uuidString]]])
        model.roomRequest = { _, _, _ in payload }
        await model.refreshInvites()
        XCTAssertEqual(model.members.count, 2)
        XCTAssertTrue(model.members.last?.isVisitor == true)
        XCTAssertEqual(model.people.count, 1)
        await model.build().value
        XCTAssertFalse(model.picks.isEmpty)
        XCTAssertTrue(model.picks.allSatisfy { $0.named.isEmpty && $0.affinities[id] != nil })
        let late = UUID()
        let updated = try JSONSerialization.data(withJSONObject: ["guests": [
            ["box": sealed.base64EncodedString(), "id": id.uuidString],
            ["box": try box(for: url, name: "Jordan").base64EncodedString(), "id": late.uuidString]
        ]])
        model.roomRequest = { _, _, _ in updated }
        await model.refreshInvites()
        for _ in 0..<200 {
            if !model.picks.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(model.picksFollowGroupChange)
        XCTAssertNotNil(model.picks.first?.affinities[late])
        await model.endInvites()
        XCTAssertTrue(model.visitors.isEmpty)
        XCTAssertEqual(model.members.count, 1)
        XCTAssertTrue(model.picks.isEmpty)
        XCTAssertNil(model.inviteURL)
    }
}
