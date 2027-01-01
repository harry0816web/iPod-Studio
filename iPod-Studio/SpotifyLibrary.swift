import Foundation

enum SpotifyLibrary {
    struct Artwork: Decodable, Equatable {
        let url: URL
        let width: Int?
    }

    struct Playlist: Decodable, Equatable {
        let name: String
        let uri: String
        let images: [Artwork]?

        init(name: String, uri: String, images: [Artwork]? = nil) {
            self.name = name
            self.uri = uri
            self.images = images
        }
    }

    struct Track: Decodable {
        struct Artist: Decodable { let name: String }
        struct Album: Decodable { let images: [Artwork]? }
        let uri: String?
        let name: String?
        let artists: [Artist]?
        let album: Album?
        let images: [Artwork]?
        let durationMS: Int?
        let isPlayable: Bool?

        private enum CodingKeys: String, CodingKey {
            case uri, name, artists, album, images
            case durationMS = "duration_ms"
            case isPlayable = "is_playable"
        }
    }

    static func coverURL(from images: [Artwork]?) -> URL? {
        let covers = (images ?? []).filter { $0.url.scheme == "https" }
        // Pick the smallest artwork that still looks sharp on a Retina screen.
        return covers.first(where: { ($0.width ?? 0) >= 240 && ($0.width ?? 0) <= 400 })?.url
            ?? covers.first?.url
    }

    enum Failure: Error {
        case authorization
        case playbackForbidden(String)
        case unavailable(Int)
        case invalidResponse
    }

    struct Playback: Decodable {
        struct Device: Decodable {
            let id: String?
            let name: String
            let type: String
            let is_restricted: Bool
            let is_active: Bool?

            func matches(phoneName: String) -> Bool {
                guard type.lowercased() == "smartphone", !is_restricted,
                      let id, !id.isEmpty else { return false }
                return name == phoneName ||
                    (phoneName == "iPhone" && name.localizedCaseInsensitiveContains("iPhone"))
            }
        }

        struct Item: Decodable { let uri: String }
        let device: Device
        let item: Item?
        let is_playing: Bool
        let progress_ms: Int?

        // iOS 16+ may return the generic name "iPhone" instead of the user's device name.
        func matches(phoneName: String, trackURI: String) -> Bool {
            item?.uri == trackURI && device.matches(phoneName: phoneName)
        }
    }

    private struct Devices: Decodable {
        let devices: [Playback.Device]
    }

    static func playback(token: String) async throws -> Playback? {
        let data = try await playerRequest(token: token)
        guard !data.isEmpty else { return nil }
        return try JSONDecoder().decode(Playback.self, from: data)
    }

    // A paused phone may still be listed even when there is no active playback.
    static func pausedDeviceID(token: String, phoneName: String, knownID: String?) async throws -> String? {
        let data = try await playerRequest(token: token, path: "/devices")
        let devices = try JSONDecoder().decode(Devices.self, from: data).devices
        guard !devices.contains(where: { $0.is_active == true }) else { return nil }
        let matches = devices.filter { $0.matches(phoneName: phoneName) }
        if let knownID { return matches.first(where: { $0.id == knownID })?.id }
        guard matches.count == 1, matches.first?.name == phoneName else { return nil }
        return matches.first?.id
    }

    static func setPlaying(_ playing: Bool, deviceID: String, token: String) async throws {
        try Task.checkCancellation()
        let command = playing ? "play" : "pause"
        _ = try await playerRequest(token: token, path: "/" + command, deviceID: deviceID)
    }

    static func playPlaylist(_ uri: String, trackURI: String?, deviceID: String, token: String) async throws {
        var body: [String: Any] = ["context_uri": uri]
        if let trackURI { body["offset"] = ["uri": trackURI] }
        let data = try JSONSerialization.data(withJSONObject: body)
        _ = try await playerRequest(token: token, path: "/play", deviceID: deviceID, body: data)
    }

    private struct PlaybackError: Decodable {
        struct Detail: Decodable {
            let reason: String?
            let message: String?
        }
        let error: Detail
    }

    private static func forbiddenReason(data: Data, response: HTTPURLResponse, path: String) -> String {
        let detail = try? JSONDecoder().decode(PlaybackError.self, from: data).error
        let reason = (detail?.reason ?? "").uppercased()
        let message = (detail?.message ?? "").lowercased()
        let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate")?.lowercased() ?? ""
        if challenge.contains("insufficient_scope") || message.contains("insufficient client scope") ||
            reason == "INSUFFICIENT_SCOPE" {
            return path == "/play" || path == "/pause" ? "缺少播放控制權限" : "缺少讀取播放狀態權限"
        }
        if reason == "PREMIUM_REQUIRED" || message.contains("premium required") { return "需要 Spotify Premium" }
        if reason == "DEVICE_NOT_CONTROLLABLE" || reason == "RESTRICTION_VIOLATED" { return "裝置或播放操作受限" }
        if message.contains("not registered") || message.contains("allowlist") { return "請確認帳號已加入 App 的使用者清單" }
        return "Spotify 拒絕存取，請確認權限、帳號和 Premium"
    }

    private static func playerRequest(token: String, path: String = "", deviceID: String? = nil,
                                      body: Data? = nil) async throws -> Data {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.spotify.com"
        components.path = "/v1/me/player" + path
        if let deviceID {
            components.queryItems = [URLQueryItem(name: "device_id", value: deviceID)]
        }
        guard let url = components.url else { throw Failure.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = deviceID == nil ? "GET" : "PUT"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if path.isEmpty && response.statusCode == 204 { return Data() }
        if response.statusCode == 403 {
            throw Failure.playbackForbidden(forbiddenReason(data: data, response: response, path: path))
        }
        let expectedStatus = deviceID == nil ? 200 : 204
        guard response.statusCode == expectedStatus else { throw Failure.unavailable(response.statusCode) }
        return data
    }

    private struct Entry: Decodable {
        // Spotify's older response uses "track" instead of "item".
        let item: Track?
        let track: Track?
    }

    private struct Page<Element: Decodable>: Decodable {
        let items: [Element?]
        let next: String?
    }

    static func playlists(token: String) async throws -> [Playlist] {
        let playlists: [Playlist?] = try await pages(path: "/v1/me/playlists", limit: 50, token: token)
        return playlists.compactMap { $0 }
    }

    static func tracks(uri: String, token: String) async throws -> [Track?] {
        guard let playlist = SpotifyPlaylist.uri(from: uri), let id = playlist.split(separator: ":").last else {
            throw Failure.invalidResponse
        }
        let entries: [Entry?] = try await pages(path: "/v1/playlists/\(id)/items", limit: 100, token: token)
        // Keep unavailable entries in place so the Spotify track index is preserved.
        return entries.map { $0?.item ?? $0?.track }
    }

    private static func pages<Element: Decodable>(
        path: String, limit: Int, token: String
    ) async throws -> [Element?] {
        var items: [Element?] = []
        var offset = 0
        let decoder = JSONDecoder()
        repeat {
            try Task.checkCancellation()
            var components = URLComponents()
            components.scheme = "https"
            components.host = "api.spotify.com"
            components.path = path
            components.queryItems = [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset))
            ]
            guard let url = components.url else { throw Failure.invalidResponse }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw Failure.invalidResponse }
            switch response.statusCode {
            case 200: break
            case 401, 403: throw Failure.authorization
            default: throw Failure.unavailable(response.statusCode)
            }
            let page = try decoder.decode(Page<Element>.self, from: data)
            items.append(contentsOf: page.items)
            guard page.next != nil else { return items }
            guard !page.items.isEmpty else { throw Failure.invalidResponse }
            offset += page.items.count
        } while offset <= 100_000
        throw Failure.invalidResponse
    }
}
