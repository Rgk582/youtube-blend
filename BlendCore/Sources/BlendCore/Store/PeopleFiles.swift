import Foundation

/// An account record plus what the store needs to order sign-ins (I6) and expire the profile (R1).
struct StoredAccount: Codable, Identifiable {
    var record: AccountRecord
    /// Higher means a later sign-in. A counter, so clock changes cannot reorder sign-ins.
    var signInOrder: Int
    /// `fetchedAt` of the usable profile file, nil when there is none.
    var fetchedAt: Date?
    var id: PersonID { record.id }
}

/// One target of an unfinished deletion operation (D1).
struct DeletionTarget: Codable {
    enum Mode: String, Codable { case revoke, discardOnly }
    var id: PersonID
    var mode: Mode
    var createdAt: Date
    /// Set before the single revocation attempt of a record without a channel ID (D1a).
    var attempted = false
}

/// Accounts and deletions share one file, so a commit and the deletion it causes are one atomic write.
struct PeopleState: Codable {
    var accounts: [StoredAccount] = []
    var deletions: [DeletionTarget] = []
    var lastSignIn = 0
}

/// A forgotten person's token waiting for Google. Stored only in the secret store (D4).
struct PendingRevocation: Codable {
    static let keepFor: TimeInterval = 7 * 86_400
    var token: String
    var channelID: String
    var deadline: Date
}

/// `people.json` and `profiles/<uuid>.json` under one directory.
struct PeopleFiles: Sendable {
    let directory: URL
    /// Called after every write or delete. Tests use it to capture the state a crash would leave.
    var afterWrite: @Sendable () -> Void = {}

    private var stateURL: URL { directory.appending(path: "people.json") }
    private var profilesURL: URL { directory.appending(path: "profiles") }
    private func profileURL(_ id: PersonID) -> URL { profilesURL.appending(path: "\(id.uuidString).json") }

    /// Throws when the file exists but cannot be read, as before the first unlock after a restart.
    func loadState() throws -> PeopleState {
        try FileManager.default.createDirectory(at: profilesURL, withIntermediateDirectories: true)
        var directory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        guard let data = try contents(of: stateURL) else { return PeopleState() }
        return (try? JSONDecoder().decode(PeopleState.self, from: data)) ?? PeopleState()
    }

    func save(_ state: PeopleState) throws { try write(state, to: stateURL) }

    func profile(_ id: PersonID) -> TasteProfile? {
        guard let data = try? contents(of: profileURL(id)) else { return nil }
        return try? JSONDecoder().decode(TasteProfile.self, from: data)
    }

    func saveProfile(_ profile: TasteProfile) throws { try write(profile, to: profileURL(profile.personID)) }

    func deleteProfile(_ id: PersonID) throws {
        do {
            try FileManager.default.removeItem(at: profileURL(id))
        } catch CocoaError.fileNoSuchFile {
            return
        }
        afterWrite()
    }

    func profileIDs() -> [PersonID] {
        let files = (try? FileManager.default.contentsOfDirectory(at: profilesURL, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    private func contents(of url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        var options: Data.WritingOptions = .atomic
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(value).write(to: url, options: options)
        afterWrite()
    }
}
