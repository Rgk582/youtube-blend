import SwiftUI
import AuthenticationServices
import CryptoKit
import Security

struct AuthSpike: View {
    @StateObject private var model = AuthModel()

    var body: some View {
        List {
            Section {
                Button("Add account") { Task { await model.addAccount() } }
            }
            Section("Accounts") {
                ForEach(model.accounts) { account in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(account.title)
                        Button("Refresh token and re-fetch") { Task { await model.refresh(account) } }
                        Button("Revoke") { Task { await model.revoke(account) } }
                    }
                    .buttonStyle(.borderless)
                }
            }
            Section("Log") { SpikeLog(lines: model.log, id: "auth-log") }
        }
        .navigationTitle("Sign-in spike")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SpikeAccount: Codable, Identifiable {
    let id: UUID
    var title: String
}

@MainActor
final class AuthModel: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let clientID = "368907719584-o3i44a37qj71vtr40gq30al496nadovp.apps.googleusercontent.com"
    static let scheme = "com.googleusercontent.apps.368907719584-o3i44a37qj71vtr40gq30al496nadovp"
    static let redirectURI = scheme + ":/oauth2redirect"
    static let defaultsKey = "spike.accounts"

    @Published var log = [SpikeLog.stamp("log started")]
    // shortcut: account list lives in UserDefaults because this is throwaway spike code. Tokens never go here.
    @Published var accounts: [SpikeAccount] = {
        guard let data = UserDefaults.standard.data(forKey: AuthModel.defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([SpikeAccount].self, from: data)) ?? []
    }() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.defaultsKey) }
    }
    private var session: ASWebAuthenticationSession?

    private func add(_ s: String) { log.append(SpikeLog.stamp(s)) }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }

    // MARK: Sign-in

    func addAccount() async {
        let verifier = Self.randomString()
        let challenge = Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomString()
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: Self.clientID),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "https://www.googleapis.com/auth/youtube.readonly"),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent select_account"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]
        add("sign-in started")
        let callback: URL
        do {
            callback = try await withCheckedThrowingContinuation { cont in
                let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: Self.scheme) { url, error in
                    if let url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? URLError(.unknown)) }
                }
                s.prefersEphemeralWebBrowserSession = true
                s.presentationContextProvider = self
                session = s
                if !s.start() { add("session failed to start") }
            }
        } catch {
            add("sign-in ended: \(error.localizedDescription)")
            return
        }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ n: String) -> String? { items.first { $0.name == n }?.value }
        if let e = item("error") { add("sign-in error: \(e)"); return }
        guard item("state") == state else { add("state mismatch, stopped"); return }
        guard let code = item("code") else { add("no code in redirect"); return }
        add("state checked, code received")

        guard let token = await tokenRequest([
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "client_id": Self.clientID, "redirect_uri": Self.redirectURI,
        ]) else { return }
        let id = UUID()
        if let refresh = token["refresh_token"] as? String {
            add("Keychain save: \(Keychain.save(refresh, account: id.uuidString) == errSecSuccess ? "ok" : "failed")")
        }
        let title = await fetchChannel(token["access_token"] as? String)
        accounts.append(SpikeAccount(id: id, title: title))
    }

    func refresh(_ account: SpikeAccount) async {
        add("refresh \(account.title)")
        guard let refresh = Keychain.read(account: account.id.uuidString) else { add("no refresh token in Keychain"); return }
        guard let token = await tokenRequest([
            "grant_type": "refresh_token", "refresh_token": refresh, "client_id": Self.clientID,
        ]) else { return }
        let title = await fetchChannel(token["access_token"] as? String)
        if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i].title = title }
    }

    func revoke(_ account: SpikeAccount) async {
        add("revoke \(account.title)")
        guard let refresh = Keychain.read(account: account.id.uuidString) else { add("no refresh token in Keychain"); return }
        do {
            let (_, status) = try await post("https://oauth2.googleapis.com/revoke", ["token": refresh])
            add("revoke HTTP \(status)")
            if status == 200 {
                add("Keychain delete: \(Keychain.delete(account: account.id.uuidString) == errSecSuccess ? "ok" : "failed")")
            }
        } catch {
            add("revoke failed: \(error.localizedDescription)")
        }
    }

    // MARK: Network. Never log tokens or codes: only status, error fields and lifetimes.

    private func tokenRequest(_ form: [String: String]) async -> [String: Any]? {
        do {
            let (data, status) = try await post("https://oauth2.googleapis.com/token", form)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            guard status == 200, json["access_token"] is String else {
                add("token endpoint HTTP \(status): \(json["error"] ?? "?") \(json["error_description"] ?? "")")
                return nil
            }
            add("token ok, refresh token: \(json["refresh_token"] is String ? "yes" : "no"), access token lifetime: \(json["expires_in"] ?? "?") s")
            return json
        } catch {
            add("token request failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Returns the channel title, or a short reason when there is none.
    private func fetchChannel(_ accessToken: String?) async -> String {
        guard let accessToken else { return "(no access token)" }
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/youtube/v3/channels?part=snippet&mine=true")!)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if let items = json["items"] as? [[String: Any]], let snippet = items.first?["snippet"] as? [String: Any],
               let title = snippet["title"] as? String {
                add("channels HTTP \(status): \(title)")
                return title
            }
            let err = json["error"] as? [String: Any]
            let reason = ((err?["errors"] as? [[String: Any]])?.first?["reason"] as? String) ?? (err?["message"] as? String)
            let text = reason ?? (status == 200 ? "no channel on this account" : "unknown")
            add("channels HTTP \(status): \(text)")
            return "(\(text))"
        } catch {
            add("channels request failed: \(error.localizedDescription)")
            return "(request failed)"
        }
    }

    private func post(_ url: String, _ form: [String: String]) async throws -> (Data, Int) {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func randomString() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64url(Data(bytes))
    }

    private static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// One generic-password item per account, keyed by the local UUID.
enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "blend.refresh-token",
         kSecAttrAccount as String: account]
    }

    static func save(_ value: String, account: String) -> OSStatus {
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil)
    }

    static func read(account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) -> OSStatus { SecItemDelete(query(account) as CFDictionary) }
}
