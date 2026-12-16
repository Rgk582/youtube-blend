import AuthenticationServices
import BlendCore
import CryptoKit
import Security
import UIKit

/// Google OAuth for an installed app. Tokens and codes never reach a log or an error.
final class GoogleAuthService: AuthService {
    static let clientID = "368907719584-o3i44a37qj71vtr40gq30al496nadovp.apps.googleusercontent.com"
    /// Also registered in `project.yml`.
    static let scheme = "com.googleusercontent.apps.368907719584-o3i44a37qj71vtr40gq30al496nadovp"
    static let redirectURI = scheme + ":/oauth2redirect"
    static let scope = "https://www.googleapis.com/auth/youtube.readonly"

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // Sign-in waits for pending revocations, so a dead connection must give up quickly.
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    func signIn() async throws -> Grant {
        let verifier = try Self.randomString(), state = try Self.randomString()
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            .init(name: "client_id", value: Self.clientID),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scope),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent select_account"),
            .init(name: "code_challenge", value: Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]
        let callback = try await WebSignIn().run(url: components.url!, scheme: Self.scheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw AuthError.other("The sign-in response did not match the request") }
        if let error = value("error") {
            throw error == "access_denied" ? AuthError.cancelled : AuthError.other("Google refused the sign-in")
        }
        guard let code = value("code") else { throw AuthError.other("Google sent no sign-in code") }
        do {
            return try await token([
                "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
                "client_id": Self.clientID, "redirect_uri": Self.redirectURI,
            ])
        } catch AuthError.invalidGrant {
            throw AuthError.other("Google refused the sign-in code")
        }
    }

    func refresh(refreshToken: String) async throws -> Grant {
        try await token(["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": Self.clientID])
    }

    func revoke(token: String) async throws -> RevokeOutcome {
        let (data, status) = try await post("https://oauth2.googleapis.com/revoke", ["token": token])
        switch status {
        case 200: return .revoked
        case 400 where Self.errorCode(data) == "invalid_token": return .alreadyInvalid
        case 400..<500: return .rejected
        default: throw AuthError.network
        }
    }

    private func token(_ form: [String: String]) async throws -> Grant {
        let requestedAt = Date()
        let (data, status) = try await post("https://oauth2.googleapis.com/token", form)
        switch status {
        case 200:
            guard let body = try? JSONDecoder().decode(TokenBody.self, from: data) else {
                throw AuthError.other("Google sent an unreadable token response")
            }
            return Grant(accessToken: body.access_token, refreshToken: body.refresh_token,
                         expiresAt: requestedAt.addingTimeInterval(body.expires_in))
        case 400..<500:
            throw Self.errorCode(data) == "invalid_grant" ? AuthError.invalidGrant : AuthError.other("Google token error, HTTP \(status)")
        default:
            throw AuthError.network
        }
    }

    private func post(_ url: String, _ form: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&").utf8)
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw AuthError.network
        }
    }

    private struct TokenBody: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Double
    }

    private static func errorCode(_ data: Data) -> String? {
        struct Body: Decodable { let error: String }
        return (try? JSONDecoder().decode(Body.self, from: data))?.error
    }

    private static func randomString() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw AuthError.other("No secure random numbers")
        }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// One ephemeral browser session. Cancelling the surrounding task closes it.
@MainActor
private final class WebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, any Error>?

    func run(url: URL, scheme: String) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { @Sendable url, error in
                    let result: Result<URL, any Error>
                    if let url {
                        result = .success(url)
                    } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                        result = .failure(AuthError.cancelled)
                    } else {
                        result = .failure(AuthError.other("The sign-in page could not open"))
                    }
                    Task { @MainActor in self.finish(result) }
                }
                session.prefersEphemeralWebBrowserSession = true
                session.presentationContextProvider = self
                self.session = session
                if Task.isCancelled {
                    finish(.failure(AuthError.cancelled))
                } else if !session.start() {
                    finish(.failure(AuthError.other("The sign-in page could not open")))
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.session?.cancel()
                self.finish(.failure(AuthError.cancelled))
            }
        }
    }

    private func finish(_ result: Result<URL, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
        session = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}
