import Foundation
import AuthenticationServices
import CryptoKit
import UIKit

// MARK: - Spotify OAuth 2.0 Authorization Code + PKCE (no client secret)
//
// Setup (one time, free):
//   1. https://developer.spotify.com/dashboard -> Create app
//   2. Redirect URI:  carplaylyrics://callback
//   3. Paste the app's Client ID below.
// No client secret is used or stored anywhere - PKCE replaces it.

enum SpotifyConfig {
    static let clientID = "" // <-- paste your Spotify Client ID here
    static let redirectURI = "carplaylyrics://callback"
    static let scopes = "user-read-currently-playing user-read-playback-state"
}

final class SpotifyService: NSObject {
    static let shared = SpotifyService()

    private let defaults = UserDefaults.standard
    private let kAccess = "spotify.access_token"
    private let kRefresh = "spotify.refresh_token"
    private let kExpiry = "spotify.expiry"

    private var verifier: String?
    private var authSession: ASWebAuthenticationSession?
    private var connectContinuation: CheckedContinuation<Bool, Never>?

    var hasClientID: Bool { !SpotifyConfig.clientID.isEmpty }
    var isConnected: Bool { accessToken != nil }

    private var accessToken: String? {
        guard let t = defaults.string(forKey: kAccess) else { return nil }
        return t
    }

    private var expiry: Date {
        Date(timeIntervalSince1970: defaults.double(forKey: kExpiry))
    }

    // MARK: - Connect / disconnect

    /// Starts the browser auth flow. Returns true when connected.
    @MainActor
    func connect() async -> Bool {
        guard hasClientID else { return false }
        let v = Self.randomVerifier()
        verifier = v
        let challenge = Self.challenge(for: v)

        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: SpotifyConfig.clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: SpotifyConfig.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: SpotifyConfig.scopes),
        ]
        guard let authURL = comps.url else { return false }

        return await withCheckedContinuation { continuation in
            connectContinuation = continuation
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: "carplaylyrics"
            ) { [weak self] callbackURL, _ in
                guard let self else { return }
                let code = callbackURL.flatMap {
                    URLComponents(url: $0, resolvingAgainstBaseURL: false)?
                        .queryItems?.first(where: { $0.name == "code" })?.value
                }
                Task { @MainActor in
                    guard let code else {
                        self.finishConnect(false)
                        return
                    }
                    let ok = await self.exchangeCode(code)
                    self.finishConnect(ok)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            session.start()
        }
    }

    @MainActor
    private func finishConnect(_ ok: Bool) {
        if let continuation = connectContinuation {
            connectContinuation = nil
            continuation.resume(returning: ok)
        }
    }

    func disconnect() {
        defaults.removeObject(forKey: kAccess)
        defaults.removeObject(forKey: kRefresh)
        defaults.removeObject(forKey: kExpiry)
    }

    // MARK: - Currently playing

    struct Snapshot {
        let track: String
        let artist: String
        let elapsed: TimeInterval   // seconds
        let isPlaying: Bool
        let artworkURL: String?     // album cover (free Web API field)
    }

    private struct PlayerResponse: Decodable {
        struct Item: Decodable {
            struct Artist: Decodable { let name: String }
            struct Album: Decodable {
                struct Image: Decodable { let url: String }
                let images: [Image]?
            }
            let name: String
            let artists: [Artist]
            let album: Album?
        }
        let item: Item?
        let is_playing: Bool
        let progress_ms: Int?
    }

    /// GET /v1/me/player/currently-playing -> nil when nothing is available.
    func currentlyPlaying() async -> Snapshot? {
        guard let token = await validAccessToken() else { return nil }
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 401, await refreshAccessToken() {
                return await currentlyPlaying()
            }
            guard http.statusCode == 200, !data.isEmpty else { return nil }
            let decoded = try JSONDecoder().decode(PlayerResponse.self, from: data)
            guard let item = decoded.item else { return nil }
            return Snapshot(
                track: item.name,
                artist: item.artists.first?.name ?? "",
                elapsed: TimeInterval(decoded.progress_ms ?? 0) / 1000.0,
                isPlaying: decoded.is_playing,
                artworkURL: item.album?.images?.first?.url
            )
        } catch {
            return nil
        }
    }

    // MARK: - Token plumbing

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Int
    }

    private func exchangeCode(_ code: String) async -> Bool {
        guard let verifier else { return false }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": SpotifyConfig.redirectURI,
            "client_id": SpotifyConfig.clientID,
            "code_verifier": verifier,
        ]
        request.httpBody = Self.formEncode(body).data(using: .utf8)
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let tokens = try JSONDecoder().decode(TokenResponse.self, from: data)
            store(tokens)
            return true
        } catch {
            return false
        }
    }

    private func refreshAccessToken() async -> Bool {
        guard let refresh = defaults.string(forKey: kRefresh) else { return false }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": SpotifyConfig.clientID,
        ]
        request.httpBody = Self.formEncode(body).data(using: .utf8)
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let tokens = try JSONDecoder().decode(TokenResponse.self, from: data)
            store(tokens)
            return true
        } catch {
            return false
        }
    }

    private func validAccessToken() async -> String? {
        guard let token = accessToken else { return nil }
        if expiry.timeIntervalSinceNow < 60, await refreshAccessToken() {
            return defaults.string(forKey: kAccess) ?? token
        }
        return token
    }

    private func store(_ tokens: TokenResponse) {
        defaults.set(tokens.access_token, forKey: kAccess)
        if let r = tokens.refresh_token {
            defaults.set(r, forKey: kRefresh)
        }
        defaults.set(Date().addingTimeInterval(TimeInterval(tokens.expires_in)).timeIntervalSince1970, forKey: kExpiry)
    }

    // MARK: - PKCE helpers

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
    }
}

// MARK: - ASWebAuthenticationSession anchor

extension SpotifyService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            if let window = scene.windows.first(where: { $0.isKeyWindow }) {
                return window
            }
            return scene.windows.first ?? ASPresentationAnchor()
        }
        return ASPresentationAnchor()
    }
}
