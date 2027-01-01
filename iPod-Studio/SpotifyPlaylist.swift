import Foundation

enum SpotifyPlaylist {
    // Spotify can report an older user-scoped playlist URI, an album, or a library collection.
    static func playbackContext(from input: String) -> String? {
        if let playlist = uri(from: input) { return playlist }
        let parts = input.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 5, parts[0] == "spotify", parts[1] == "user",
           !parts[2].isEmpty, parts[3] == "playlist" {
            return uri(from: "spotify:playlist:\(parts[4])")
        }
        if parts.count == 3, parts[0] == "spotify", parts[1] == "album", isValidID(String(parts[2])) {
            return input
        }
        if input == "spotify:collection:tracks" { return input }
        return nil
    }

    static func uri(from input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier: String

        if input.hasPrefix("spotify:playlist:") {
            identifier = String(input.dropFirst("spotify:playlist:".count))
        } else if let url = URL(string: input),
                  url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == "open.spotify.com",
                  url.user == nil, url.password == nil {
            var parts = url.path.split(separator: "/")
            if parts.first?.hasPrefix("intl-") == true {
                parts.removeFirst()
            }
            guard parts.count == 2, parts.first == "playlist" else { return nil }
            identifier = String(parts[1])
        } else {
            return nil
        }

        guard isValidID(identifier) else { return nil }
        return "spotify:playlist:\(identifier)"
    }

    private static func isValidID(_ identifier: String) -> Bool {
        identifier.utf8.count == 22 && identifier.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }
    }
}

// Only user-selected playlists are retained. No SDK objects, credentials or audio are stored.
struct SavedPlaylist: Codable {
    struct Song: Codable {
        let uri: String
        let title: String
        let artist: String
        let playable: Bool
    }

    let uri: String
    let title: String
    let songs: [Song]

    static func read(clientID: String) -> [Self] {
        guard !clientID.isEmpty, let data = UserDefaults.standard.data(forKey: "savedPlaylists." + clientID) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    static func write(_ playlists: [Self], clientID: String) -> Bool {
        guard !clientID.isEmpty, let data = try? JSONEncoder().encode(playlists) else { return false }
        UserDefaults.standard.set(data, forKey: "savedPlaylists." + clientID)
        return true
    }
}
