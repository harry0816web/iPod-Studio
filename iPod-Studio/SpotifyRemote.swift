import Darwin
import Network
import Security
import SpotifyiOS
import UIKit

final class SpotifyRemote: NSObject, ObservableObject, SPTAppRemoteDelegate {
    private final class PlayerStateObserver: NSObject, SPTAppRemotePlayerStateDelegate {
        let onChange: (SPTAppRemotePlayerState) -> Void

        init(onChange: @escaping (SPTAppRemotePlayerState) -> Void) {
            self.onChange = onChange
        }

        func playerStateDidChange(_ playerState: SPTAppRemotePlayerState) {
            onChange(playerState)
        }
    }

    private final class ConnectivityObserver: NSObject, SPTAppRemoteConnectivityAPIDelegate {
        let onChange: (Bool) -> Void

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
        }

        func connectivityAPI(_ connectivityAPI: SPTAppRemoteConnectivityAPI, didReceiveNewConnectivityState state: SPTAppRemoteConnectivityState) {
            onChange(state.isOffline)
        }
    }

    struct Track {
        let uri: String
        let title: String
        let artist: String
        let album: String
        let contextURI: String
        let contextTitle: String
        let duration: TimeInterval
        let position: TimeInterval
        let receivedAt: TimeInterval
        let isPaused: Bool

        var elapsed: TimeInterval {
            let delta = isPaused ? 0 : ProcessInfo.processInfo.systemUptime - receivedAt
            return min(duration, max(0, position + delta))
        }

        func withPlayback(position: TimeInterval, paused: Bool) -> Track {
            Track(uri: uri, title: title, artist: artist, album: album,
                  contextURI: contextURI, contextTitle: contextTitle, duration: duration,
                  position: position, receivedAt: ProcessInfo.processInfo.systemUptime, isPaused: paused)
        }
    }

    struct ContentItem: Identifiable {
        fileprivate let raw: SPTAppRemoteContentItem?
        fileprivate let webTrack: SpotifyLibrary.Track?
        let coverURL: URL?
        let id: String
        let uri: String
        let title: String
        let subtitle: String
        let isContainer: Bool
        let isPlayable: Bool
        let isAvailableOffline: Bool
        fileprivate let sourceIndex: Int?

        init(playlist: SpotifyLibrary.Playlist) {
            raw = nil
            webTrack = nil
            coverURL = SpotifyLibrary.coverURL(from: playlist.images)
            id = playlist.uri
            uri = playlist.uri
            title = playlist.name
            subtitle = ""
            isContainer = true
            isPlayable = true
            isAvailableOffline = false
            sourceIndex = nil
        }

        fileprivate init(savedSong: SavedPlaylist.Song, index: Int) {
            raw = nil
            webTrack = nil
            coverURL = nil
            id = "saved-\(index)"
            uri = savedSong.uri
            title = savedSong.title
            subtitle = savedSong.artist
            isContainer = false
            isPlayable = savedSong.playable
            isAvailableOffline = false
            sourceIndex = index
        }

        fileprivate init(track: SpotifyLibrary.Track?, index: Int) {
            raw = nil
            webTrack = track
            coverURL = SpotifyLibrary.coverURL(from: track?.album?.images ?? track?.images)
            id = "track-\(index)"
            uri = track?.uri ?? ""
            title = track?.name ?? "無法播放的曲目"
            subtitle = track?.artists?.map(\.name).joined(separator: "、") ?? ""
            isContainer = false
            isPlayable = !uri.isEmpty && track?.isPlayable != false
            isAvailableOffline = false
            sourceIndex = index
        }

        fileprivate init(raw: SPTAppRemoteContentItem, fallbackID: String, sourceIndex: Int? = nil) {
            self.raw = raw
            webTrack = nil
            coverURL = nil
            self.id = raw.identifier.isEmpty ? (raw.uri.isEmpty ? fallbackID : raw.uri) : raw.identifier
            self.uri = raw.uri
            self.title = raw.title ?? (raw.uri.isEmpty ? "未命名項目" : raw.uri)
            self.subtitle = raw.subtitle ?? ""
            self.isContainer = raw.isContainer || raw.children?.isEmpty == false || raw.uri.contains(":playlist:")
            self.isPlayable = raw.isPlayable
            self.isAvailableOffline = raw.isAvailableOffline ||
                (raw.isContainer && raw.children?.contains(where: \.isAvailableOffline) == true)
            self.sourceIndex = sourceIndex
        }

        var availabilityLabel: String {
            if !isAvailableOffline { return isContainer ? "資料夾" : "下載狀態未確認" }
            return isContainer ? "含離線內容" : "離線可用"
        }

        var canSelect: Bool {
            isContainer || (raw == nil ? isPlayable : !uri.isEmpty)
        }
    }

    struct PlaybackOptions {
        let shuffle: Bool
        let canShuffle: Bool
        let repeatMode: SPTAppRemotePlaybackOptionsRepeatMode
        let canRepeatTrack: Bool
        let canRepeatContext: Bool

        var repeatTitle: String {
            switch repeatMode {
            case .track: return "單曲"
            case .context: return "清單"
            default: return "關"
            }
        }

        var nextRepeatMode: SPTAppRemotePlaybackOptionsRepeatMode? {
            if repeatMode == .off && canRepeatContext { return .context }
            if repeatMode != .track && canRepeatTrack { return .track }
            return repeatMode == .off ? nil : .off
        }
    }

    struct ContentLevel {
        enum Source {
            case recommended
            case offlineRecommended
            case saved
            case playlist
            case online
        }

        let title: String
        fileprivate let parent: ContentItem?
        let items: [ContentItem]
        let allItems: [ContentItem]
        fileprivate let source: Source
        private let markedCount: Int
        fileprivate let returnedItemCount: Int

        fileprivate init(saved: SavedPlaylist) {
            title = saved.title
            parent = ContentItem(playlist: .init(name: saved.title, uri: saved.uri))
            source = .saved
            returnedItemCount = saved.songs.count
            allItems = saved.songs.enumerated().map { ContentItem(savedSong: $0.element, index: $0.offset) }
            items = allItems
            markedCount = 0
        }

        var isSavedCopy: Bool { source == .saved }

        var snapshot: SavedPlaylist? {
            guard let parent, let uri = SpotifyPlaylist.uri(from: parent.uri), !allItems.isEmpty,
                  allItems.allSatisfy({ !$0.isContainer }), allItems.contains(where: \.canSelect) else { return nil }
            let songs = allItems.map {
                SavedPlaylist.Song(uri: $0.uri, title: $0.title, artist: $0.subtitle, playable: $0.canSelect)
            }
            return SavedPlaylist(uri: uri, title: title, songs: songs)
        }

        fileprivate init(playlists: [SpotifyLibrary.Playlist]) {
            title = "選擇來源歌單"
            parent = nil
            source = .online
            returnedItemCount = playlists.count
            allItems = playlists.map(ContentItem.init(playlist:))
            items = allItems
            markedCount = 0
        }

        fileprivate init(playlist: ContentItem, tracks: [SpotifyLibrary.Track?]) {
            title = playlist.title
            parent = playlist
            source = .online
            returnedItemCount = tracks.count
            allItems = tracks.enumerated().map { ContentItem(track: $0.element, index: $0.offset) }
            items = allItems
            markedCount = 0
        }

        fileprivate init(title: String, parent: ContentItem? = nil, rawItems: [SPTAppRemoteContentItem], source: Source) {
            self.title = title
            self.parent = parent
            self.source = source
            self.returnedItemCount = rawItems.count
            allItems = rawItems.enumerated().map { index, raw in
                // Playback uses the index in Spotify's container, before filtering the displayed rows.
                return ContentItem(raw: raw, fallbackID: "item-\(index)", sourceIndex: index)
            }
            let marked = allItems.filter(\.isAvailableOffline)
            markedCount = marked.count
            switch source {
            case .recommended: items = marked
            case .offlineRecommended, .online, .saved: items = allItems
            case .playlist: items = marked.isEmpty ? allItems : marked
            }
        }

        fileprivate var summary: String {
            let counts = "回傳 \(returnedItemCount) 項，離線標記 \(markedCount) 項"
            switch source {
            case .offlineRecommended: return "Spotify 離線推薦 · " + counts
            case .recommended: return counts
            case .playlist: return "歌單內容 · " + counts
            case .online: return "\(returnedItemCount) 首"
            case .saved: return "已保留 \(returnedItemCount) 首 · 下載狀態未確認"
            }
        }
    }

    private struct PlaylistSelection {
        let level: ContentLevel
        let index: Int
        var confirmed = false

        var item: ContentItem { level.allItems[index] }
        var contextURI: String? { SpotifyPlaylist.playbackContext(from: level.parent?.uri ?? "") }

        func adjacent(forward: Bool, options: PlaybackOptions?) -> ContentItem? {
            let tracks = level.items.filter { !$0.isContainer && $0.canSelect }
            if options?.shuffle == true {
                return tracks.filter { $0.sourceIndex != index }.randomElement()
            }
            let next = forward ? tracks.first { ($0.sourceIndex ?? -1) > index } :
                tracks.last { ($0.sourceIndex ?? -1) < index }
            if let next { return next }
            guard options?.repeatMode == .context else { return nil }
            return forward ? tracks.first : tracks.last
        }
    }

    enum LibraryState {
        case idle
        case loading
        case loaded([SpotifyLibrary.Playlist])
        case authorization
        case failed(String)
    }

    static let redirectURL = URL(string: "ipod-studio-6s://spotify-callback")!

    @Published private(set) var clientID = UserDefaults.standard.string(forKey: "spotifyClientID") ?? ""
    @Published private(set) var playlistURI = UserDefaults.standard.string(forKey: "spotifyPlaylistURI") ?? ""
    @Published private(set) var isConnected = false
    @Published private(set) var isUsingWebPlayback = false
    @Published private(set) var isSpotifyOffline: Bool?
    @Published private(set) var isConnecting = false
    @Published private(set) var track: Track?
    @Published private(set) var playbackOptions: PlaybackOptions?
    @Published private(set) var artwork: UIImage?
    @Published private(set) var message: String?
    @Published private(set) var authorizationDetail: String?
    @Published private(set) var connectionDiagnostic: String?
    @Published private(set) var callbackDiagnostic: String?
    @Published private(set) var needsSpotifyPlayback = false
    @Published private(set) var needsSpotifyWakeup = false
    @Published private(set) var authorizationRejected = false
    @Published private(set) var contentLevels: [ContentLevel] = []
    @Published private(set) var isLoadingContent = false
    @Published private(set) var contentStatus: String?
    @Published private(set) var contentError: String?
    @Published private(set) var contentDiagnostic: String?
    @Published private(set) var requestedPlaylistURI: String?
    @Published private(set) var isShowingCurrentPlayback = false
    @Published private(set) var libraryState: LibraryState = .idle
    @Published private(set) var savedPlaylists: [SavedPlaylist] = []

    func savePlaylist(_ playlist: SavedPlaylist) -> Bool {
        var next = savedPlaylists.filter { $0.uri != playlist.uri }
        next.insert(playlist, at: 0)
        guard SavedPlaylist.write(next, clientID: clientID) else { return false }
        savedPlaylists = next
        return true
    }

    func removeSavedPlaylist(_ uri: String) {
        let next = savedPlaylists.filter { $0.uri != uri }
        if SavedPlaylist.write(next, clientID: clientID) { savedPlaylists = next }
    }

    func loadSavedPlaylist(_ playlist: SavedPlaylist) {
        discardContent(keepingCount: 0)
        let level = ContentLevel(saved: playlist)
        contentLevels = [level]
        requestedPlaylistURI = playlist.uri
        finishContentRead(status: level.summary)
    }

    var connectionStatus: String {
        if clientID.isEmpty { return "尚未設定 Spotify Client ID" }
        if isUsingWebPlayback { return "Spotify 網路播放控制" }
        if isConnecting { return "Spotify 連線中" }
        if !isConnected && canBrowseOnline { return "可瀏覽 Spotify 歌單" }
        return isConnected ? "Spotify 已連線" : "Spotify 未連線"
    }

    private static func timestamped(_ event: String) -> String {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium)
        return "\(time) · \(event)"
    }

    var connectivityStatus: String {
        if networkAvailable == false { return "iPhone 無網路，使用本機播放" }
        guard let isSpotifyOffline else { return "Spotify 尚未回報連網狀態" }
        return isSpotifyOffline ? "Spotify 離線中" : "Spotify 連網中"
    }

    // Web API reads need a token and a network path, even when Spotify's local player is suspended.
    var canBrowseOnline: Bool {
        networkAvailable == true && hasSavedToken && !authorizationRejected && !(reportedOffline ?? lastSpotifyOffline)
    }

    var onlineLibraryID: UUID? { canBrowseOnline ? libraryID : nil }

    var isBrowsingOnline: Bool {
        tracksTask != nil || contentLevels.first?.source == .online
    }

    var useLocalLibrary: Bool {
        guard isConnected else { return false }
        if !canBrowseOnline { return true }
        switch libraryState {
        case .authorization, .failed: return true
        default: return false
        }
    }

    var currentContextURI: String? {
        guard let track else { return nil }
        if let selection = playlistSelection, selection.item.uri == track.uri {
            return selection.contextURI
        }
        return SpotifyPlaylist.playbackContext(from: track.contextURI)
    }

    var onlinePlaylists: [SpotifyLibrary.Playlist] {
        guard canBrowseOnline, case .loaded(let playlists) = libraryState else { return [] }
        return playlists
    }

    private var currentPlaybackLevel: ContentLevel? {
        guard let track else { return nil }
        if let selection = playlistSelection, selection.item.uri == track.uri { return selection.level }
        if let level = playbackLevel, let parent = level.parent {
            if !track.contextURI.isEmpty, track.contextURI == parent.uri { return level }
            if let uri = currentContextURI, SpotifyPlaylist.playbackContext(from: parent.uri) == uri {
                return level
            }
            // A direct track play can lose its context, especially in offline mode.
            if track.contextURI.isEmpty || track.contextURI == track.uri,
               track.contextTitle.isEmpty || track.contextTitle == track.title || track.contextTitle == level.title,
               level.allItems.contains(where: { $0.uri == track.uri }) {
                return level
            }
        }
        if let uri = currentContextURI {
            return recentPlaylists.first { SpotifyPlaylist.playbackContext(from: $0.parent?.uri ?? "") == uri }
        }
        guard !track.contextTitle.isEmpty, track.contextTitle != track.title else { return nil }
        let matches = recentPlaylists.filter { level in
            level.title == track.contextTitle && level.allItems.contains { $0.uri == track.uri }
        }
        return matches.count == 1 ? matches.first : nil
    }

    var currentPlaylistTitle: String? {
        if let uri = currentContextURI, let playlist = onlinePlaylists.first(where: { $0.uri == uri }) {
            return playlist.name
        }
        if let title = currentPlaybackLevel?.title, !title.isEmpty { return title }
        guard let track, !track.contextTitle.isEmpty, track.contextTitle != track.title else { return nil }
        return track.contextTitle
    }

    var playbackCaption: String? {
        guard let track else { return nil }
        if let selection = playlistSelection, selection.item.uri == track.uri {
            return "\(selection.index + 1) / \(selection.level.returnedItemCount)"
        }
        if let level = currentPlaybackLevel ?? contentLevels.last(where: {
            guard let uri = $0.parent?.uri else { return false }
            return uri == track.contextURI || uri == currentContextURI
        }),
           let item = level.allItems.first(where: { $0.uri == track.uri }),
           let index = item.sourceIndex {
            return "\(index + 1) / \(level.returnedItemCount)"
        }
        return currentPlaylistTitle
    }

    private var remote: SPTAppRemote?
    private var savedAccessToken: String?
    private let networkMonitor = NWPathMonitor()
    @Published private var networkAvailable: Bool?
    private var waitingForNetworkPath = false
    private var reportedOffline: Bool?
    private var lastSpotifyOffline = false
    private var webPlaybackTask: Task<Void, Never>?
    private var webCommandPending = false
    private var webDeviceID: String?
    private let covers = NSCache<NSString, UIImage>()
    private var connectionID = UUID()
    private var playerStateObserver: PlayerStateObserver?
    private var connectivityObserver: ConnectivityObserver?
    private var confirmedTrack: Track?
    private var pendingSeekID: UUID?
    private var contentRequestID = UUID()
    private var requestedContainer: ContentItem?
    private var playbackLevel: ContentLevel?
    private var playlistSelection: PlaylistSelection?
    private var playbackRequestID = UUID()
    private var recentPlaylists: [ContentLevel] = []
    private var isForeground = false
    private var backgroundDisconnect: DispatchWorkItem?
    private var retryAfterReturning = false
    @Published private(set) var isAuthorizing = false
    private var isRecoveringOffline = false
    private var authAttemptID: UUID?
    private var authReturnCheckToken: UUID?
    private var libraryTask: Task<Void, Never>?
    private var libraryID = UUID()
    private var tracksTask: Task<Void, Never>?

    override init() {
        super.init()
        covers.countLimit = 24
        covers.totalCostLimit = 16 * 1024 * 1024
        configureRemote()
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            DispatchQueue.main.async {
                guard let self, self.networkAvailable != available else { return }
                self.networkAvailable = available
                self.updateConnectivity()
                if !available && !self.isConnected {
                    self.stopWebPlayback()
                    self.showOfflineSnapshot()
                } else if available && !self.isConnected && !self.isConnecting && !self.waitingForNetworkPath {
                    self.checkWebPlayback()
                }
                if available && self.waitingForNetworkPath {
                    self.connectIfPossible()
                }
            }
        }
        networkMonitor.start(queue: DispatchQueue(label: "iPodSim.network"))
    }

    deinit {
        networkMonitor.cancel()
    }

    private func updateConnectivity() {
        if !canBrowseOnline { resetLibrary() }
        guard isConnected else { return }
        // Spotify may still report online after iOS has lost its network path.
        let offline: Bool? = networkAvailable == false || reportedOffline == true
            ? true : (networkAvailable == true ? reportedOffline : nil)
        guard isSpotifyOffline != offline else { return }
        isSpotifyOffline = offline
    }

    func save(clientID: String, playlistURI: String) {
        let changed = self.clientID != clientID
        self.clientID = clientID
        self.playlistURI = playlistURI
        UserDefaults.standard.set(clientID, forKey: "spotifyClientID")
        UserDefaults.standard.set(playlistURI, forKey: "spotifyPlaylistURI")
        if changed {
            configureRemote()
            connectIfPossible()
        }
    }

    func activate() {
        let returningFromBackground = !isForeground
        backgroundDisconnect?.cancel()
        backgroundDisconnect = nil
        if !isForeground && needsSpotifyPlayback {
            retryAfterReturning = true
        }
        isForeground = true
        if returningFromBackground && isConnected {
            if let remote, remote.isConnected {
                refreshPlayerState(remote, returningFromBackground: true)
                return
            }
            clearPlayback()
        }
        if !authorizationRejected { connectIfPossible() }
        scheduleAuthReturnHintIfNeeded()
    }

    func enterBackground() {
        isForeground = false
        stopWebPlayback()
        retryAfterReturning = false
        authReturnCheckToken = nil
        // Only an established session can survive a brief trip to the Home screen.
        guard isConnected else {
            if isConnecting {
                clearPlayback()
                remote?.disconnect()
            }
            return
        }
        let session = connectionID
        let disconnect = DispatchWorkItem { [weak self] in
            guard let self, !self.isForeground, self.connectionID == session else { return }
            self.backgroundDisconnect = nil
            self.clearPlayback()
            self.remote?.disconnect()
        }
        backgroundDisconnect?.cancel()
        backgroundDisconnect = disconnect
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: disconnect)
    }

    func openSpotify() {
        guard !isConnecting, !isAuthorizing, let url = URL(string: "spotify://") else { return }
        UIApplication.shared.open(url) { [weak self] opened in
            if !opened {
                self?.message = "無法開啟 Spotify。請從 iPhone 主畫面開啟 Spotify。"
            }
        }
    }

    var canRecoverOffline: Bool {
        hasSavedToken && !isConnected && (networkAvailable == false || lastSpotifyOffline || waitingForNetworkPath)
    }

    private var canUseWebPlayback: Bool {
        canBrowseOnline && !isConnected
    }

    private func showOfflineSnapshot() {
        guard let track, canRecoverOffline else { return }
        if !track.isPaused { self.track = track.withPlayback(position: track.elapsed, paused: true) }
        message = "離線 · 按播放鍵恢復"
    }

    private func stopWebPlayback() {
        webPlaybackTask?.cancel()
        webPlaybackTask = nil
        webCommandPending = false
        isUsingWebPlayback = false
        needsSpotifyWakeup = false
    }

    private enum WebCommand {
        case setPlaying(Bool)
        case playPlaylist(String, PlaylistSelection?)

        var playing: Bool {
            switch self {
            case .setPlaying(let playing): return playing
            case .playPlaylist: return true
            }
        }
    }

    // Only send a command for an explicit button press. A reconnect must never resume a paused song.
    private func checkWebPlayback(_ command: WebCommand? = nil) {
        guard isForeground, canUseWebPlayback, !isAuthorizing, !webCommandPending,
              let track, let token = savedAccessToken else { return }
        // An explicit tap can replace a pending read, but must not duplicate a command.
        if command == nil && webPlaybackTask != nil { return }
        webPlaybackTask?.cancel()
        webCommandPending = command != nil
        let phoneName = UIDevice.current.name
        let knownID = webDeviceID
        let session = connectionID
        message = command == nil ? "正在確認 Spotify 播放狀態…" : "正在控制 Spotify…"
        let resume: Bool
        if case .setPlaying(true) = command {
            resume = true
        } else {
            resume = false
        }
        webPlaybackTask = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.webPlaybackTask = nil
                    self?.webCommandPending = false
                }
            }
            do {
                let state = try await SpotifyLibrary.playback(token: token)
                let deviceID: String?
                if let state {
                    deviceID = state.matches(phoneName: phoneName, trackURI: track.uri) ? state.device.id : nil
                } else {
                    try Task.checkCancellation()
                    deviceID = try await SpotifyLibrary.pausedDeviceID(token: token, phoneName: phoneName, knownID: knownID)
                }
                guard let self, !Task.isCancelled, self.connectionID == session,
                      self.canUseWebPlayback else { return }
                if case .playPlaylist = command, deviceID != knownID {
                    self.webPlaybackFailed("播放裝置已變更，請在 Spotify 確認這支 iPhone。")
                    return
                }
                guard let deviceID else {
                    if state == nil {
                        self.requireSpotifyWakeup("沒有可用的播放裝置（HTTP 204）", resume: resume)
                    } else {
                        self.webPlaybackFailed("裝置或歌曲不符，請在 Spotify 確認播放狀態。")
                    }
                    return
                }
                self.webDeviceID = deviceID
                if case .playPlaylist(let uri, let selection) = command {
                    try await SpotifyLibrary.playPlaylist(uri, trackURI: selection?.item.uri,
                                                         deviceID: deviceID, token: token)
                } else if let command, command.playing != (state?.is_playing ?? false) {
                    try await SpotifyLibrary.setPlaying(command.playing, deviceID: deviceID, token: token)
                }
                guard !Task.isCancelled, self.connectionID == session, self.canUseWebPlayback else { return }
                if case .playPlaylist(let uri, let selection) = command {
                    self.showWebSelection(selection, playlistURI: uri)
                } else {
                    let position = state?.progress_ms.map { Double($0) / 1_000 } ?? track.elapsed
                    let playing = command?.playing ?? state?.is_playing ?? false
                    self.track = track.withPlayback(position: position, paused: !playing)
                }
                self.isUsingWebPlayback = true
                self.needsSpotifyPlayback = false
                self.needsSpotifyWakeup = false
                self.message = nil
                self.connectionDiagnostic = Self.timestamped(state == nil ? "網路控制 · 已找到暫停的手機" : "網路控制 · 已確認播放裝置")
                if command?.playing == true { self.scheduleReconnect() }
            } catch {
                guard let self, !Task.isCancelled, self.connectionID == session else { return }
                switch error {
                case SpotifyLibrary.Failure.unavailable(401):
                    self.authorizationRejected = true
                    self.resetLibrary()
                    self.requireSpotifyWakeup("Web API · 權杖失效（HTTP 401）", resume: false)
                case SpotifyLibrary.Failure.playbackForbidden(let reason):
                    self.webPlaybackFailed("Web API · HTTP 403 · \(reason)")
                case SpotifyLibrary.Failure.unavailable(404):
                    self.requireSpotifyWakeup("Spotify 找不到播放裝置（HTTP 404）", resume: resume)
                case SpotifyLibrary.Failure.unavailable(let status):
                    self.webPlaybackFailed("網路播放控制失敗（HTTP \(status)）。")
                default:
                    self.webPlaybackFailed("無法透過網路控制播放，請開啟 Spotify。")
                }
            }
        }
    }

    private func showWebSelection(_ selection: PlaylistSelection?, playlistURI: String) {
        playlistSelection = selection
        playbackLevel = selection?.level
        artwork = selection?.item.coverURL.flatMap { covers.object(forKey: $0.absoluteString as NSString) }
        guard let selection else {
            track = nil
            return
        }
        let item = selection.item
        let duration = Double(max(0, item.webTrack?.durationMS ?? 0)) / 1_000
        track = Track(uri: item.uri, title: item.title, artist: item.subtitle, album: "",
                      contextURI: playlistURI, contextTitle: selection.level.title, duration: duration,
                      position: 0, receivedAt: ProcessInfo.processInfo.systemUptime, isPaused: false)
    }

    private func requireSpotifyWakeup(_ reason: String, resume: Bool) {
        webPlaybackFailed(reason)
        needsSpotifyPlayback = false
        needsSpotifyWakeup = true
        message = authorizationRejected ? "按播放鍵更新 Spotify 權杖" : "按播放鍵透過 Spotify 續播"
        if resume { authorizeSpotify() }
    }

    private func webPlaybackFailed(_ reason: String) {
        isUsingWebPlayback = false
        if let track, !track.isPaused { self.track = track.withPlayback(position: track.elapsed, paused: true) }
        needsSpotifyPlayback = true
        message = reason
        connectionDiagnostic = Self.timestamped(reason)
    }

    // Spotify requires the exact last successful scope set for offline authorization.
    private var webScopesKey: String { "spotifyWebPlaybackScopes." + clientID }
    private var authorizationScopes: [String] {
        var scopes = ["playlist-read-private", "playlist-read-collaborative"]
        if !isRecoveringOffline || UserDefaults.standard.bool(forKey: webScopesKey) {
            scopes += ["user-read-playback-state", "user-modify-playback-state"]
        }
        return scopes
    }

    func authorizeSpotify() {
        guard let remote, !isConnecting, !isAuthorizing else { return }
        let waking = needsSpotifyWakeup
        let renewing = waking && authorizationRejected
        stopWebPlayback()
        isRecoveringOffline = canRecoverOffline
        authorizationDetail = nil
        callbackDiagnostic = nil
        let attemptID = UUID()
        isAuthorizing = true
        authAttemptID = attemptID
        authReturnCheckToken = nil
        if renewing {
            message = "正在向 Spotify 取得新權杖…"
        } else {
            message = waking || isRecoveringOffline ? "正在透過 Spotify 恢復播放…" : "請在 Spotify 完成授權，再返回 iPod-Studio。"
        }
        remote.authorizeAndPlayURI("", asRadio: false, additionalScopes: authorizationScopes) { [weak self, weak remote] canOpen in
            DispatchQueue.main.async {
                guard let self, let remote, remote === self.remote, self.authAttemptID == attemptID,
                      self.isAuthorizing, !canOpen else { return }
                self.isAuthorizing = false
                self.isRecoveringOffline = false
                self.authAttemptID = nil
                self.authReturnCheckToken = nil
                self.message = "無法開啟 Spotify。請在這支 iPhone 上開啟 Spotify 並確認已登入。"
            }
        }
    }

    func handleAuthorization(_ url: URL) {
        let expected = Self.redirectURL
        let normalizedPath = String(url.path.reversed().drop(while: { $0 == "/" }).reversed())
        let expectedPath = String(expected.path.reversed().drop(while: { $0 == "/" }).reversed())
        let schemeMatches = url.scheme?.lowercased() == expected.scheme?.lowercased()
        let hostMatches = url.host?.lowercased() == expected.host?.lowercased()

        guard schemeMatches else { return }
        let requestedAuthorization = isAuthorizing
        let offlineRecovery = isRecoveringOffline
        isRecoveringOffline = false
        authorizationDetail = nil
        isAuthorizing = false
        authAttemptID = nil
        authReturnCheckToken = nil

        guard hostMatches, normalizedPath == expectedPath else {
            message = "Spotify 回傳的主機名稱或路徑不符。請確認 Redirect URI 為 \(expected.absoluteString)。"
            return
        }
        guard let remote else {
            message = "收到 Spotify 授權回傳，但尚未設定 Client ID。"
            return
        }

        var callback = URLComponents(url: url, resolvingAgainstBaseURL: false)
        callback?.scheme = expected.scheme
        callback?.host = expected.host
        callback?.path = expected.path
        let parameters = callback?.url.flatMap { remote.authorizationParameters(from: $0) }
        let version = callback?.queryItems?.first { $0.name == "spotify_version" }?.value
        let validVersion = version.flatMap { value in
            !value.isEmpty && value.count <= 32 && value.allSatisfy { $0.isNumber || $0 == "." } ? value : nil
        }
        let versionLabel = validVersion.map { "Spotify \($0)" } ?? "Spotify"
        if let errorDescription = parameters?[SPTAppRemoteErrorDescriptionKey], !errorDescription.isEmpty {
            if !isConnected { authorizationRejected = true }
            callbackDiagnostic = "\(versionLabel) 回傳授權錯誤"
            authorizationDetail = Self.safeAuthorizationDetail(errorDescription)
            message = Self.authorizationFailureMessage(errorDescription)
            return
        }
        guard parameters?[SPTAppRemoteErrorKey] == nil,
              callback?.queryItems?.contains(where: { $0.name == "error" }) != true else {
            if !isConnected { authorizationRejected = true }
            callbackDiagnostic = "\(versionLabel) 回傳授權錯誤"
            message = "Spotify 拒絕或取消授權。"
            return
        }
        guard let token = parameters?[SPTAppRemoteAccessTokenKey], !token.isEmpty else {
            callbackDiagnostic = "\(versionLabel) 未回傳新權杖"
            // Spotify can return only its version when waking offline.
            if requestedAuthorization, !authorizationRejected, validVersion != nil,
               callback?.fragment == nil, savedAccessToken != nil {
                callbackDiagnostic = "\(versionLabel) 未回傳新權杖，沿用已儲存的權杖"
                connectIfPossible()
                return
            }
            if requestedAuthorization && !isConnected { authorizationRejected = true }
            message = offlineRecovery ? "Spotify 未提供離線授權。請確認過去 24 小時內曾成功連線。" :
                "Spotify 未回傳有效的授權憑證。請檢查 Dashboard 設定後重新授權。"
            return
        }
        callbackDiagnostic = Self.timestamped("\(versionLabel) 已回傳新權杖")
        connectionDiagnostic = nil
        needsSpotifyPlayback = false
        stopWebPlayback()
        if requestedAuthorization && !offlineRecovery {
            UserDefaults.standard.set(true, forKey: webScopesKey)
        }
        authorizationRejected = false
        resetLibrary()
        savedAccessToken = token
        remote.connectionParameters.accessToken = token
        storeAccessToken(token)
        message = nil
        connectIfPossible()
    }

    // Only show short error text. Exclude URLs, parameters and opaque identifiers.
    static func safeAuthorizationDetail(_ description: String) -> String? {
        let words = description.split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty, description.count <= 200 else { return nil }
        let allowed = CharacterSet.letters.union(.decimalDigits)
            .union(CharacterSet(charactersIn: " _-',.!():"))
        guard description.unicodeScalars.allSatisfy({ allowed.contains($0) || $0.properties.isWhitespace }),
              words.allSatisfy({ $0.count <= 24 }) else { return nil }
        let text = words.joined(separator: " ")
        let lower = text.lowercased()
        guard !["token", "bearer", "secret", "password", "credential"].contains(where: lower.contains) else {
            return nil
        }
        return text
    }

    static func authorizationFailureMessage(_ description: String) -> String {
        let reason = description.lowercased().replacingOccurrences(of: "_", with: " ")
        if reason.contains("bundle") {
            return "Spotify 拒絕此 App 的 Bundle ID。請將設定頁顯示的 Bundle ID 填入 Dashboard 的 iOS Bundle IDs。"
        }
        if reason.contains("redirect") {
            return "Spotify 拒絕回呼網址。請確認 Dashboard 的 Redirect URIs 與設定頁的 Redirect URI 完全一致。"
        }
        if reason.contains("client id") || reason.contains("invalid client") || reason.contains("unknown client") ||
            reason.contains("unauthorized client") {
            return "Spotify 無法辨識此 App。請核對 Client ID，並確認在同一個 Dashboard 專案中啟用 iOS SDK。"
        }
        if reason.contains("premium") {
            return "Spotify 要求 Premium 帳號。請確認這支 iPhone 上的 Spotify 登入了正確帳號。"
        }
        if reason.contains("access denied") || reason.contains("cancel") || reason.contains("not allowed") {
            return "Spotify 拒絕或取消授權。請確認帳號有權使用此 App，再到「設定」重新授權。"
        }
        if reason.contains("offline") || reason.contains("network") {
            return "Spotify 無法完成離線授權。若已授權過，請先在 Spotify 播放下載的歌曲，再回來重新連線。"
        }
        return "Spotify 回傳授權錯誤。請核對 Dashboard 的 Client ID、iOS Bundle ID 和 Redirect URI，再連網重新授權。"
    }

    func togglePlayback() {
        guard !isAuthorizing, !webCommandPending else { return }
        if canRecoverOffline || needsSpotifyWakeup {
            authorizeSpotify()
            return
        }
        if needsSpotifyPlayback && !isConnected {
            guard !authorizationRejected else { return }
            openSpotify()
            return
        }
        if !isConnected, let track, canUseWebPlayback {
            checkWebPlayback(.setPlaying(track.isPaused))
            return
        }
        guard let player = remote?.playerAPI, let track, isConnected else { return }
        message = nil
        if track.isPaused {
            player.resume(commandResult("繼續播放"))
        } else {
            player.pause(commandResult("暫停"))
        }
    }

    func toggleShuffle() {
        guard let player = remote?.playerAPI, isConnected, let options = playbackOptions, options.canShuffle else { return }
        message = nil
        player.setShuffle(!options.shuffle, callback: commandResult("切換隨機播放"))
    }

    func cycleRepeatMode() {
        guard let player = remote?.playerAPI, isConnected, let mode = playbackOptions?.nextRepeatMode else { return }
        message = nil
        player.setRepeatMode(mode, callback: commandResult("切換重複播放"))
    }

    func fetchCover(for item: ContentItem, completion: @escaping (UIImage?) -> Void) {
        guard let raw = item.raw else {
            completion(nil)
            return
        }
        let key = raw.imageIdentifier as NSString
        guard isConnected, let api = remote?.imageAPI, key.length > 0 else {
            completion(nil)
            return
        }
        if let image = covers.object(forKey: key) {
            completion(image)
            return
        }
        let session = connectionID
        api.fetchImage(forItem: raw, with: CGSize(width: 360, height: 360)) { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let self, self.connectionID == session else { return }
                let image = result as? UIImage
                if let image { self.covers.setObject(image, forKey: key) }
                completion(image)
            }
        }
    }

    @MainActor
    func loadCover(at url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let cached = covers.object(forKey: key) { return cached }
        guard let session = onlineLibraryID else { return nil }
        let request = URLRequest(url: url, timeoutInterval: 12)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              !Task.isCancelled, session == onlineLibraryID,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = UIImage(data: data) else { return nil }
        let cost = (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)
        covers.setObject(image, forKey: key, cost: cost)
        return image
    }

    func enqueue(_ uri: String, completion: @escaping (Bool) -> Void) {
        guard isConnected, let player = remote?.playerAPI, uri.hasPrefix("spotify:track:") else {
            completion(false)
            return
        }
        let session = connectionID
        player.enqueueTrackUri(uri) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self, self.connectionID == session else { return }
                completion(error == nil)
            }
        }
    }

    func skip(forward: Bool) {
        guard let player = remote?.playerAPI, isConnected else { return }
        message = nil
        if let selection = playlistSelection,
           selection.level.isSavedCopy || !selection.confirmed || selection.contextURI == nil ||
           SpotifyPlaylist.playbackContext(from: track?.contextURI ?? "") != selection.contextURI {
            guard let next = selection.adjacent(forward: forward, options: playbackOptions) else {
                message = forward ? "已到歌單最後一首" : "已到歌單第一首"
                return
            }
            playContentItem(next, in: selection.level)
            return
        }
        if forward {
            player.skip(toNext: commandResult("下一首"))
        } else {
            player.skip(toPrevious: commandResult("上一首"))
        }
    }

    func seek(to position: TimeInterval, trackURI: String) {
        guard let track, track.uri == trackURI, position.isFinite, track.duration > 0,
              let player = remote?.playerAPI, isConnected else { return }
        let target = min(track.duration, max(0, position))
        let seekID = UUID()
        let session = connectionID
        pendingSeekID = seekID
        let updated = track.withPlayback(position: target, paused: track.isPaused)
        self.track = updated
        message = nil
        player.seek(toPosition: Int(target * 1_000)) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self, self.connectionID == session, self.pendingSeekID == seekID else { return }
                self.pendingSeekID = nil
                guard let error, self.track?.uri == trackURI else { return }
                if self.track?.receivedAt == updated.receivedAt {
                    self.track = self.confirmedTrack
                }
                self.message = "調整進度失敗（錯誤碼 \((error as NSError).code)）。"
            }
        }
    }

    func loadLibrary() {
        guard let session = onlineLibraryID, let token = savedAccessToken, libraryTask == nil else { return }
        libraryState = .loading
        libraryTask = Task { @MainActor [weak self] in
            let state: LibraryState
            do {
                let playlists = try await SpotifyLibrary.playlists(token: token)
                state = .loaded(playlists)
            } catch SpotifyLibrary.Failure.authorization {
                state = .authorization
            } catch SpotifyLibrary.Failure.unavailable(let code) {
                state = .failed("讀取播放清單失敗（HTTP \(code)）")
            } catch {
                state = .failed("無法讀取播放清單，請檢查網路。")
            }
            guard let self, !Task.isCancelled, self.onlineLibraryID == session else { return }
            self.libraryTask = nil
            self.libraryState = state
        }
    }

    func loadOnlinePlaylist(_ playlist: SpotifyLibrary.Playlist) {
        discardContent(keepingCount: 0)
        fetchOnlineTracks(playlist)
    }

    private func fetchOnlineTracks(_ playlist: SpotifyLibrary.Playlist) {
        guard canBrowseOnline, let token = savedAccessToken else {
            failContentRead("請確認網路和 Spotify 授權。")
            return
        }
        requestedPlaylistURI = playlist.uri
        let requestID = beginContentRead(status: "正在讀取「\(playlist.name)」…")
        tracksTask = Task { @MainActor [weak self] in
            do {
                let tracks = try await SpotifyLibrary.tracks(uri: playlist.uri, token: token)
                guard let self, !Task.isCancelled, self.contentRequestID == requestID else { return }
                let level = ContentLevel(playlist: ContentItem(playlist: playlist), tracks: tracks)
                if self.isShowingCurrentPlayback && self.contentLevels.isEmpty { self.playbackLevel = level }
                self.contentLevels.append(level)
                self.finishContentRead(status: level.summary)
            } catch {
                guard let self, !Task.isCancelled, self.contentRequestID == requestID else { return }
                if self.isConnected {
                    // An unavailable Web API playlist can still be available in Spotify.
                    self.fetchContext(uri: playlist.uri)
                } else if case SpotifyLibrary.Failure.authorization = error {
                    self.failContentRead("無法讀取這份歌單，請確認 Spotify 授權或開啟 Spotify 後再試。")
                } else if case SpotifyLibrary.Failure.unavailable(let code) = error {
                    self.failContentRead("讀取曲目失敗（HTTP \(code)）。")
                } else {
                    self.failContentRead("無法讀取曲目，請檢查網路後再試。")
                }
            }
        }
    }

    func loadRecommendedContent(flattenContainers: Bool = true) {
        discardContent(keepingCount: 0)
        fetchRecommendations(flattenContainers: flattenContainers)
    }

    private func fetchRecommendations(flattenContainers: Bool) {
        guard let contentAPI = remote?.contentAPI, isConnected else {
            failContentRead("請先連線到 Spotify。")
            return
        }
        let requestID = beginContentRead(status: "正在讀取離線推薦內容…")
        let offlineAtRequest = isSpotifyOffline == true
        contentAPI.fetchRecommendedContentItems(
            forType: SPTAppRemoteContentTypeDefault,
            flattenContainers: flattenContainers
        ) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.contentRequestID == requestID else { return }
                if let error {
                    if let fallback = self.contentLevels.first {
                        self.contentLevels = [fallback]
                        self.finishContentRead(status: fallback.summary)
                        return
                    }
                    self.failContentRead("讀取推薦內容失敗（錯誤碼 \((error as NSError).code)）。")
                    return
                }

                let source: ContentLevel.Source = offlineAtRequest && self.isSpotifyOffline == true ? .offlineRecommended : .recommended
                var level = ContentLevel(title: "離線推薦內容", rawItems: result as? [SPTAppRemoteContentItem] ?? [], source: source)
                if level.items.isEmpty && flattenContainers {
                    self.contentLevels = [level]
                    self.fetchRecommendations(flattenContainers: false)
                    return
                }
                if level.items.isEmpty, let fallback = self.contentLevels.first, !fallback.allItems.isEmpty {
                    level = fallback
                }
                self.contentLevels = [level]
                self.finishContentRead(status: level.summary)
            }
        }
    }

    func loadPlaylistContent(uri: String) {
        discardContent(keepingCount: 0)
        guard let requestedURI = SpotifyPlaylist.uri(from: uri) else {
            failContentRead("尚未設定指定歌單連結。")
            return
        }
        requestedPlaylistURI = requestedURI
        fetchContext(uri: requestedURI)
    }

    func loadCurrentPlayback() {
        discardContent(keepingCount: 0)
        guard track != nil else { return }
        isShowingCurrentPlayback = true
        if let selection = playlistSelection, selection.item.uri == track?.uri {
            contentLevels = [selection.level]
            finishContentRead(status: selection.level.summary)
        } else if !useLocalLibrary, let uri = currentContextURI, uri.hasPrefix("spotify:playlist:") {
            let playlist = onlinePlaylists.first { $0.uri == uri }
            fetchOnlineTracks(playlist ?? .init(name: currentPlaylistTitle ?? "正在播放", uri: uri))
        } else if let level = currentPlaybackLevel {
            contentLevels = [level]
            finishContentRead(status: level.summary)
        } else if let uri = currentContextURI, let saved = savedPlaylists.first(where: { $0.uri == uri }) {
            let level = ContentLevel(saved: saved)
            contentLevels = [level]
            playbackLevel = level
            finishContentRead(status: level.summary)
        } else if let uri = currentContextURI {
            fetchContext(uri: uri)
        } else {
            findPlaybackPlaylist()
        }
    }

    func choosePlaybackPlaylist() {
        discardContent(keepingCount: 0)
        isShowingCurrentPlayback = true
        findPlaybackPlaylist(chooseManually: true)
    }

    private func findPlaybackPlaylist(chooseManually: Bool = false) {
        if !useLocalLibrary {
            guard case .loaded(let playlists) = libraryState, !playlists.isEmpty else {
                failContentRead("請回到「音樂」重新讀取播放清單。")
                return
            }
            let candidates = playlists.filter { $0.name == currentPlaylistTitle }
            if !chooseManually, candidates.count == 1, let playlist = candidates.first {
                fetchOnlineTracks(playlist)
            } else {
                let choices = candidates.isEmpty || chooseManually ? playlists : candidates
                let level = ContentLevel(playlists: choices)
                contentLevels = [level]
                finishContentRead(status: level.summary)
            }
            return
        }
        guard let contentAPI = remote?.contentAPI, isConnected, let track else {
            failContentRead("請先連線到 Spotify。")
            return
        }
        let uri = currentContextURI
        let title = currentPlaylistTitle
        let requestID = beginContentRead(status: "正在查找來源歌單…")
        contentAPI.fetchRecommendedContentItems(
            forType: SPTAppRemoteContentTypeDefault, flattenContainers: false
        ) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.contentRequestID == requestID else { return }
                if let error, self.recentPlaylists.isEmpty {
                    self.failContentRead("讀取離線歌單失敗（錯誤碼 \((error as NSError).code)）。")
                    return
                }
                let roots = result as? [SPTAppRemoteContentItem] ?? []
                var seen = Set<String>()
                let cached = self.recentPlaylists.compactMap { $0.parent?.raw }
                let playlists = (roots + roots.flatMap { $0.children ?? [] } + cached).filter { item in
                    guard item.isContainer || item.children?.isEmpty == false else { return false }
                    guard item.uri.contains(":playlist:") || item.uri == uri else { return false }
                    return seen.insert(item.uri).inserted
                }
                let exact = uri.flatMap { uri in
                    playlists.first { SpotifyPlaylist.playbackContext(from: $0.uri) == uri }
                }
                let candidates = playlists.filter { item in
                    if let uri, let candidateURI = SpotifyPlaylist.playbackContext(from: item.uri),
                       candidateURI != uri { return false }
                    if let title {
                        guard item.title == title else { return false }
                        if item.children?.isEmpty != false { return true }
                    }
                    return item.children?.contains(where: { $0.uri == track.uri }) == true
                }
                if !chooseManually, let first = exact ?? (candidates.count == 1 ? candidates.first : nil) {
                    self.fetchChildren(of: ContentItem(raw: first, fallbackID: first.uri), matchingTrack: track.uri)
                    return
                }
                let choices = chooseManually || candidates.isEmpty ? playlists : candidates
                guard !choices.isEmpty else {
                    self.failContentRead("Spotify 未提供可讀取的離線歌單。")
                    return
                }
                let level = ContentLevel(title: "選擇來源歌單", rawItems: choices, source: .offlineRecommended)
                self.contentLevels = [level]
                self.finishContentRead(status: level.summary)
            }
        }
    }

    private func fetchContext(uri: String) {
        guard let contentAPI = remote?.contentAPI, isConnected else {
            failContentRead("請先連線到 Spotify。")
            return
        }
        let requestID = beginContentRead(status: "正在讀取播放清單…")
        contentAPI.fetchContentItem(forURI: uri) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.contentRequestID == requestID else { return }
                guard error == nil, let rawItem = result as? SPTAppRemoteContentItem else {
                    if self.isShowingCurrentPlayback && self.useLocalLibrary {
                        self.findPlaybackPlaylist()
                    } else if let error {
                        self.failContentRead("讀取播放清單失敗（錯誤碼 \((error as NSError).code)）。")
                    } else {
                        self.failContentRead("Spotify 未回傳這個播放清單的內容。")
                    }
                    return
                }
                let item = ContentItem(raw: rawItem, fallbackID: uri)
                if item.isContainer {
                    self.fetchChildren(of: item)
                } else if self.isShowingCurrentPlayback && self.useLocalLibrary {
                    self.findPlaybackPlaylist()
                } else if !self.useLocalLibrary {
                    self.failContentRead("Spotify 未提供這份歌單的曲目。")
                } else {
                    let level = ContentLevel(title: item.title, rawItems: [rawItem], source: .playlist)
                    self.contentLevels = [level]
                    self.finishContentRead(status: level.summary)
                }
            }
        }
    }

    func openContentItem(_ item: ContentItem) {
        guard item.isContainer else { return }
        if item.raw == nil {
            let playlist = onlinePlaylists.first { $0.uri == item.uri }
            fetchOnlineTracks(playlist ?? .init(name: item.title, uri: item.uri))
            return
        }
        if isShowingCurrentPlayback, let cached = recentPlaylists.first(where: { $0.parent?.uri == item.uri }) {
            contentLevels.append(cached)
            finishContentRead(status: cached.summary)
            return
        }
        fetchChildren(of: item)
    }

    func discardContent(keepingCount count: Int) {
        tracksTask?.cancel()
        tracksTask = nil
        if count == 0 || isShowingCurrentPlayback { requestedPlaylistURI = nil }
        if count == 0 { isShowingCurrentPlayback = false }
        contentRequestID = UUID()
        requestedContainer = nil
        isLoadingContent = false
        contentError = nil
        if count < contentLevels.count {
            contentLevels = Array(contentLevels.prefix(max(0, count)))
        }
        contentStatus = contentLevels.last?.summary
    }

    func playContentItem(_ item: ContentItem, in level: ContentLevel) {
        guard !item.isContainer, item.canSelect else { return }
        let selection: PlaylistSelection?
        if let parent = level.parent, parent.uri.contains(":playlist:"),
           let index = item.sourceIndex, level.allItems.indices.contains(index) {
            selection = PlaylistSelection(level: level, index: index)
        } else {
            selection = nil
        }
        if !isConnected, let selection, let uri = selection.contextURI, level.source == .online || level.source == .saved {
            playWebPlaylist(uri, selection: selection)
            return
        }
        guard let player = remote?.playerAPI, isConnected else {
            contentError = "請先連線到 Spotify。"
            return
        }
        message = nil
        contentError = nil
        playbackRequestID = UUID()
        playlistSelection = selection
        playbackLevel = level.parent == nil ? nil : level
        if let parent = level.parent, let raw = parent.raw, parent.isPlayable, item.isPlayable, let sourceIndex = item.sourceIndex {
            player.play(raw, skipToTrackIndex: sourceIndex, callback: commandResult("播放曲目"))
        } else if level.isSavedCopy {
            // A saved index can be stale after an edit. Play the selected URI directly.
            player.play(item.uri, callback: commandResult("播放曲目"))
        } else if let selection = playlistSelection, let parent = level.parent, parent.raw == nil,
                  let contentAPI = remote?.contentAPI {
            playOnlineSelection(selection, playlistURI: parent.uri, contentAPI: contentAPI)
        } else if let raw = item.raw, item.isPlayable {
            player.play(raw, callback: commandResult("播放曲目"))
        } else {
            player.play(item.uri, callback: commandResult("播放曲目"))
        }
    }

    private func playOnlineSelection(_ selection: PlaylistSelection, playlistURI: String,
                                     contentAPI: SPTAppRemoteContentAPI) {
        let request = playbackRequestID
        contentAPI.fetchContentItem(forURI: playlistURI) { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let self, self.playbackRequestID == request, self.isConnected,
                      let player = self.remote?.playerAPI else { return }
                guard let playlist = result as? SPTAppRemoteContentItem, playlist.isPlayable,
                      playlist.uri == playlistURI else {
                    player.play(selection.item.uri, callback: self.commandResult("播放曲目"))
                    return
                }
                if let children = playlist.children, !children.isEmpty {
                    self.play(selection, in: playlist, children: children, player: player)
                    return
                }
                contentAPI.fetchChildren(of: playlist) { [weak self] result, _ in
                    DispatchQueue.main.async {
                        guard let self, self.playbackRequestID == request, self.isConnected,
                              let player = self.remote?.playerAPI else { return }
                        self.play(selection, in: playlist, children: result as? [SPTAppRemoteContentItem] ?? [], player: player)
                    }
                }
            }
        }
    }

    private func play(_ selection: PlaylistSelection, in playlist: SPTAppRemoteContentItem,
                      children: [SPTAppRemoteContentItem], player: SPTAppRemotePlayerAPI) {
        let callback = commandResult("播放曲目")
        // A Web API position can differ from Spotify's local list after an edit or filter.
        if children.indices.contains(selection.index), children[selection.index].uri == selection.item.uri {
            player.play(playlist, skipToTrackIndex: selection.index, callback: callback)
        } else {
            player.play(selection.item.uri, callback: callback)
        }
    }

    func playRequestedPlaylist() {
        guard let requestedPlaylistURI else { return }
        playPlaylist(requestedPlaylistURI)
    }

    func playPlaylist(_ requestedPlaylistURI: String) {
        guard requestedPlaylistURI.hasPrefix("spotify:playlist:") else { return }
        if !isConnected {
            playWebPlaylist(requestedPlaylistURI, selection: nil)
            return
        }
        guard let player = remote?.playerAPI else { return }
        message = nil
        contentError = nil
        playbackRequestID = UUID()
        playlistSelection = nil
        playbackLevel = nil
        player.play(requestedPlaylistURI, callback: commandResult("播放歌單"))
    }

    private func playWebPlaylist(_ uri: String, selection: PlaylistSelection?) {
        guard canUseWebPlayback, track != nil, webDeviceID != nil else {
            message = "請先開啟 Spotify，確認這支 iPhone 是播放裝置。"
            return
        }
        checkWebPlayback(.playPlaylist(uri, selection))
    }

    private func fetchChildren(of item: ContentItem, matchingTrack: String? = nil) {
        guard let contentAPI = remote?.contentAPI, isConnected, let raw = item.raw else {
            failContentRead("請先連線到 Spotify。")
            return
        }

        let requestID = beginContentRead(status: "正在讀取「\(item.title)」…")
        requestedContainer = item
        contentAPI.fetchChildren(of: raw) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.contentRequestID == requestID,
                      let container = self.requestedContainer else { return }

                let fetched = error == nil ? (result as? [SPTAppRemoteContentItem] ?? []) : []
                let source: ContentLevel.Source = !self.useLocalLibrary ? .online :
                    (self.isShowingCurrentPlayback || self.requestedPlaylistURI != nil ||
                    container.uri.hasPrefix("spotify:playlist:") ? .playlist : .recommended)
                let title = self.isShowingCurrentPlayback && raw.title == nil
                    ? self.currentPlaylistTitle ?? container.title : container.title
                var level = ContentLevel(title: title, parent: container, rawItems: fetched, source: source)
                if let inlineItems = raw.children, !inlineItems.isEmpty,
                   level.items.isEmpty || (self.isShowingCurrentPlayback && inlineItems.count > fetched.count) {
                    let inlineLevel = ContentLevel(title: title, parent: container, rawItems: inlineItems, source: source)
                    if !inlineLevel.items.isEmpty || fetched.isEmpty { level = inlineLevel }
                }
                if self.isShowingCurrentPlayback && self.useLocalLibrary && self.contentLevels.isEmpty && matchingTrack == nil,
                   level.allItems.isEmpty {
                    self.findPlaybackPlaylist()
                    return
                }
                if let error, level.items.isEmpty {
                    self.failContentRead("讀取子項目失敗（錯誤碼 \((error as NSError).code)）。")
                    return
                }
                if let matchingTrack, !level.allItems.contains(where: { $0.uri == matchingTrack }) {
                    self.failContentRead("無法確認目前歌曲的來源歌單。")
                    return
                }
                if self.isShowingCurrentPlayback && level.allItems.isEmpty {
                    self.failContentRead("Spotify 未回傳播放清單中的曲目。")
                    return
                }
                if SpotifyPlaylist.playbackContext(from: container.uri) != nil, !level.allItems.isEmpty {
                    self.recentPlaylists.removeAll { $0.parent?.uri == container.uri }
                    self.recentPlaylists.insert(level, at: 0)
                    if self.recentPlaylists.count > 8 { self.recentPlaylists.removeLast() }
                }
                if self.isShowingCurrentPlayback && self.contentLevels.isEmpty {
                    self.playbackLevel = level
                }
                self.contentLevels.append(level)
                self.finishContentRead(status: level.summary)
            }
        }
    }

    private func beginContentRead(status: String) -> UUID {
        contentRequestID = UUID()
        requestedContainer = nil
        isLoadingContent = true
        contentError = nil
        contentStatus = status
        return contentRequestID
    }

    private func finishContentRead(status: String) {
        tracksTask = nil
        requestedContainer = nil
        isLoadingContent = false
        contentStatus = status
        contentDiagnostic = status
    }

    private func failContentRead(_ error: String) {
        tracksTask = nil
        requestedContainer = nil
        isLoadingContent = false
        contentStatus = nil
        contentError = error
        contentDiagnostic = error
    }

    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        DispatchQueue.main.async { [weak self, weak appRemote] in
            guard let self, let appRemote, appRemote === self.remote, appRemote.isConnected else { return }
            self.connectionEstablished(appRemote)
        }
    }

    private func connectionEstablished(_ appRemote: SPTAppRemote) {
        isConnecting = false
        guard isForeground else {
            appRemote.disconnect()
            return
        }
        stopWebPlayback()
        isConnected = true
        connectionDiagnostic = Self.timestamped("App Remote · 已連線")
        authorizationRejected = false
        needsSpotifyPlayback = false
        retryAfterReturning = false
        message = nil
        updateConnectivity()
        let session = connectionID
        let connectivity = appRemote.connectivityAPI
        let connectionObserver = ConnectivityObserver { [weak self] offline in
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.connectionID == session else { return }
                self.reportedOffline = offline
                self.updateConnectivity()
            }
        }
        connectivityObserver = connectionObserver
        connectivity?.delegate = connectionObserver
        connectivity?.subscribe(toConnectivityState: nil)
        let player = appRemote.playerAPI
        let observer = PlayerStateObserver { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.connectionID == session else { return }
                self.applyPlayerState(state)
            }
        }
        playerStateObserver = observer
        player?.delegate = observer
        player?.subscribe(toPlayerState: commandResult("同步播放狀態"))
        refreshPlayerState(appRemote, returningFromBackground: false)
    }

    private func refreshPlayerState(_ appRemote: SPTAppRemote, returningFromBackground: Bool) {
        let session = connectionID
        appRemote.playerAPI?.getPlayerState { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.connectionID == session,
                      returningFromBackground || self.confirmedTrack == nil else { return }
                if let state = result as? SPTAppRemotePlayerState {
                    self.applyPlayerState(state)
                } else if let error {
                    self.message = "無法讀取播放狀態（錯誤碼 \((error as NSError).code)）。"
                }
            }
        }
    }

    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        connectionEnded(appRemote, error: error)
    }

    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        connectionEnded(appRemote, error: error)
    }

    private func applyPlayerState(_ playerState: SPTAppRemotePlayerState) {
        let item = playerState.track
        let restrictions = playerState.playbackRestrictions
        let options = playerState.playbackOptions
        playbackOptions = PlaybackOptions(
            shuffle: options.isShuffling,
            canShuffle: restrictions.canToggleShuffle,
            repeatMode: options.repeatMode,
            canRepeatTrack: restrictions.canRepeatTrack,
            canRepeatContext: restrictions.canRepeatContext
        )
        let changedTrack = item.uri != track?.uri
        let needsArtwork = changedTrack || (artwork == nil && confirmedTrack == nil)
        let updatedTrack = Track(
            uri: item.uri,
            title: item.name,
            artist: item.artist.name,
            album: item.album.name,
            contextURI: playerState.contextURI.absoluteString,
            contextTitle: playerState.contextTitle,
            duration: Double(max(0, item.duration)) / 1_000,
            position: Double(playerState.playbackPosition) / 1_000,
            receivedAt: ProcessInfo.processInfo.systemUptime,
            isPaused: playerState.isPaused
        )
        confirmedTrack = updatedTrack
        let previousContext = currentContextURI
        if let selection = playlistSelection {
            if selection.item.uri == updatedTrack.uri {
                playlistSelection?.confirmed = true
            } else if selection.confirmed {
                playlistSelection = nil
            }
        }
        track = updatedTrack
        if isShowingCurrentPlayback, previousContext != currentContextURI ||
            (currentContextURI == nil && changedTrack && currentPlaybackLevel == nil) {
            loadCurrentPlayback()
        }
        if changedTrack { artwork = nil }
        if needsArtwork {
            let session = connectionID
            let trackURI = item.uri
            remote?.imageAPI?.fetchImage(forItem: item, with: CGSize(width: 480, height: 480)) { [weak self] result, _ in
                DispatchQueue.main.async {
                    guard let self, self.connectionID == session, self.track?.uri == trackURI else { return }
                    self.artwork = result as? UIImage
                }
            }
        }
    }

    private func configureRemote() {
        savedPlaylists = SavedPlaylist.read(clientID: clientID)
        playbackLevel = nil
        playlistSelection = nil
        recentPlaylists.removeAll()
        authorizationDetail = nil
        connectionDiagnostic = nil
        callbackDiagnostic = nil
        authorizationRejected = false
        waitingForNetworkPath = false
        needsSpotifyPlayback = false
        retryAfterReturning = false
        savedAccessToken = nil
        clearPlayback(keepSnapshot: false)
        remote?.delegate = nil
        remote?.disconnect()
        remote = nil
        isAuthorizing = false
        isRecoveringOffline = false
        authAttemptID = nil
        authReturnCheckToken = nil
        message = nil
        guard !clientID.isEmpty else { return }
        savedAccessToken = readAccessToken()
        createRemote()
    }

    private func createRemote() {
        let configuration = SPTConfiguration(clientID: clientID, redirectURL: Self.redirectURL)
        let remote = SPTAppRemote(configuration: configuration, logLevel: .none)
        remote.delegate = self
        remote.connectionParameters.accessToken = savedAccessToken
        self.remote = remote
    }

    var hasSavedToken: Bool { savedAccessToken != nil }
    var canReconnect: Bool { hasSavedToken && !isAuthorizing && !authorizationRejected }

    func connectIfPossible() {
        guard isForeground, !isAuthorizing, !isConnecting, let remote,
              !remote.isConnected, let savedAccessToken else { return }
        waitingForNetworkPath = false
        remote.connectionParameters.accessToken = savedAccessToken
        isConnecting = true
        message = nil
        remote.connect()
    }

    private func scheduleReconnect() {
        let session = connectionID
        if !isUsingWebPlayback { message = "正在重新連線 Spotify…" }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            guard let self, self.connectionID == session, !self.isConnected, self.webPlaybackTask == nil else { return }
            self.connectIfPossible()
        }
    }

    private func scheduleAuthReturnHintIfNeeded() {
        guard isAuthorizing else { return }
        let token = UUID()
        authReturnCheckToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.authReturnCheckToken == token, self.isForeground,
                  self.isAuthorizing else { return }
            self.authReturnCheckToken = nil
            self.isAuthorizing = false
            self.authAttemptID = nil
            self.message = self.isRecoveringOffline ? "Spotify 未回傳離線授權。" :
                "尚未收到 Spotify 授權回傳。請確認 Dashboard 的 Redirect URI 和 Bundle ID 與設定頁相符。"
            self.isRecoveringOffline = false
            if !self.authorizationRejected { self.connectIfPossible() }
        }
    }

    // WAMP has its own error codes. Only report known reasons, never raw SDK details.
    private static func wampRejection(_ error: NSError) -> String? {
        guard error.domain == "com.spotify.app-remote.wamp-client" else { return nil }
        let details = error.userInfo["details"] as? [String: Any]
        let message = (details?["message"] as? String)?.lowercased() ?? ""
        if message.contains("token expired") || message.contains("token has expired") {
            return "Spotify 回報權杖已過期"
        }
        if message.contains("token not valid") || message.contains("invalid token") || message.contains("invalid access token") {
            return "Spotify 回報權杖無效"
        }
        if error.localizedFailureReason == "wamp.error.not_authorized" ||
            error.localizedDescription == "wamp.error.not_authorized" {
            return "Spotify 拒絕播放控制授權"
        }
        return nil
    }

    private func connectionEnded(_ appRemote: SPTAppRemote, error: Error?) {
        DispatchQueue.main.async { [weak self, weak appRemote] in
            guard let self, let appRemote, appRemote === self.remote, !appRemote.isConnected,
                  self.isConnected || self.isConnecting else { return }
            let wasConnected = self.isConnected
            let wasPaused = self.track?.isPaused == true
            let stage = wasConnected ? "播放控制中斷" : "重新連線失敗"
            let failure = error as NSError?
            var errors: [NSError] = []
            var current = failure
            while let cause = current, errors.count < 8 {
                errors.append(cause)
                current = cause.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            let codes = errors.map { "\($0.domain) \($0.code)" }
            let hostUnreachable = errors.contains {
                $0.domain == NSPOSIXErrorDomain && $0.code == Int(EHOSTUNREACH)
            }
            let rejection = errors.compactMap(Self.wampRejection).first
            let reason = hostUnreachable ? "無法連到本機 Spotify" : rejection
            self.connectionDiagnostic = Self.timestamped((["App Remote", stage] + codes + [reason].compactMap { $0 }).joined(separator: " · "))
            if !wasConnected, self.webPlaybackTask != nil, rejection == nil {
                self.isConnecting = false
                return
            }
            self.clearPlayback()
            guard self.isForeground, !self.isAuthorizing else { return }
            if let rejection {
                self.authorizationRejected = true
                self.resetLibrary()
                self.needsSpotifyPlayback = false
                self.retryAfterReturning = false
                if self.track != nil && !self.canRecoverOffline && rejection != "Spotify 拒絕播放控制授權" {
                    self.needsSpotifyWakeup = true
                    self.message = "按播放鍵更新 Spotify 權杖"
                } else {
                    self.message = "\(rejection)。" + (self.canRecoverOffline ? "請試「離線恢復」。" : "請到設定重新授權。")
                }
                return
            }
            if wasConnected && wasPaused && self.canUseWebPlayback {
                self.checkWebPlayback()
                return
            }
            if wasConnected {
                self.scheduleReconnect()
                return
            }
            if self.canRecoverOffline, self.track != nil {
                self.showOfflineSnapshot()
                return
            }
            if hostUnreachable {
                self.needsSpotifyPlayback = false
                self.retryAfterReturning = false
                self.waitingForNetworkPath = true
                self.message = "無法連到本機 Spotify（65）。請試「離線恢復」。"
                return
            }
            let isWAMPFailure = errors.contains { $0.domain == "com.spotify.app-remote.wamp-client" }
            let wakeFailed = !isWAMPFailure && errors.contains {
                $0.domain == SPTAppRemoteErrorDomain && ($0.code == -1000 || $0.code == -1001)
            }
            if wakeFailed {
                // A failed transport can outlive the Spotify process. Reuse the token on a fresh remote.
                appRemote.delegate = nil
                appRemote.disconnect()
                self.createRemote()
                if self.retryAfterReturning {
                    self.retryAfterReturning = false
                    self.scheduleReconnect()
                    return
                }
            }
            if self.canUseWebPlayback, self.track != nil {
                self.checkWebPlayback()
                return
            }
            self.needsSpotifyPlayback = wakeFailed
            self.retryAfterReturning = false
            let code = failure.map { "（\($0.code)）" } ?? ""
            self.message = "Spotify 連線失敗\(code)。" + (self.canRecoverOffline ? "請試「離線恢復」。" :
                "若 Spotify 已在播放，請查看「設定 → Spotify 診斷」。")
        }
    }

    private func resetLibrary() {
        libraryID = UUID()
        libraryTask?.cancel()
        libraryTask = nil
        libraryState = .idle
        if isBrowsingOnline { discardContent(keepingCount: 0) }
    }

    private func clearPlayback(keepSnapshot: Bool = true) {
        stopWebPlayback()
        if let reportedOffline { lastSpotifyOffline = reportedOffline }
        if keepSnapshot, let track {
            self.track = track.withPlayback(position: track.elapsed, paused: true)
        } else {
            track = nil
            artwork = nil
            webDeviceID = nil
            lastSpotifyOffline = false
        }
        backgroundDisconnect?.cancel()
        backgroundDisconnect = nil
        if !keepSnapshot || !canBrowseOnline { resetLibrary() }
        playbackRequestID = UUID()
        if playlistSelection?.confirmed != true { playlistSelection = nil }
        connectionID = UUID()
        playbackOptions = nil
        covers.removeAllObjects()
        remote?.playerAPI?.delegate = nil
        playerStateObserver = nil
        remote?.connectivityAPI?.delegate = nil
        connectivityObserver = nil
        reportedOffline = nil
        isSpotifyOffline = nil
        if !isBrowsingOnline && (contentLevels.first?.isSavedCopy != true || !keepSnapshot) {
            discardContent(keepingCount: 0)
            contentDiagnostic = nil
        }
        isConnecting = false
        isConnected = false
        confirmedTrack = nil
        pendingSeekID = nil
    }

    private func commandResult(_ action: String) -> SPTAppRemoteCallback {
        let session = connectionID
        return { [weak self] _, error in
            guard let error else { return }
            DispatchQueue.main.async {
                guard let self, self.isConnected, self.connectionID == session else { return }
                self.message = "\(action)失敗（錯誤碼 \((error as NSError).code)）。"
            }
        }
    }

    private var tokenQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "iPod-Studio") + ".spotify",
            kSecAttrAccount as String: clientID
        ]
    }

    private func readAccessToken() -> String? {
        var query = tokenQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func storeAccessToken(_ token: String) {
        let data = Data(token.utf8)
        let query = tokenQuery
        let values = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
