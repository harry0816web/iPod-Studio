import SwiftUI
import UIKit

// Use the property wrapper on both the iOS 15 and iOS 27 SDKs.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct DeckView: View {
    @ObservedObject var spotify: SpotifyRemote
    @StateObject private var router = DeckRouter()
    @StateObject private var camera = CameraController()
    @StateObject private var photos = PhotoBrowser()
    @StateObject private var display = DeckDisplay()
    @Environment(\.scenePhase) private var phase
    @AppStorage("spotifyFlattenContainers") private var flattenContainers = true
    @ViewState private var scrub: Scrub?
    @ViewState private var mode: NowPlayingWheelMode = .volume
    @ViewState private var modeTimeout = UUID()
    @ViewState private var wheelMoving = false
    @ViewState private var showVolume = false
    @ViewState private var standby = false
    @ViewState private var lastPreviousPress: TimeInterval?
    @ViewState private var notice: String?
    @ViewState private var noticeID = UUID()
    @ViewState private var options: [QuickOption] = []
    @ViewState private var optionIndex = 0
    @AppStorage("localRatings") private var savedRatings = "{}"
    @AppStorage("wheelHaptics") private var wheelHaptics = true
    @AppStorage("backlightSeconds") private var backlightSeconds = 10
    @AppStorage("cameraGrid") private var cameraGrid = false
    @AppStorage("graphiteCase") private var graphiteCase = false
    @ViewState private var editingSpotify = false
    @ViewState private var cameraPresentationID = UUID()
    @ViewState private var queries: [Int: String] = [:]
    @ViewState private var musicListVisible = false
    @ViewState private var listLevels: Set<Int> = []
    @ViewState private var expandedLevels: Set<Int> = []
    @FocusState private var focusedSearch: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let screenColor = Color(red: 0.93, green: 0.96, blue: 0.99)
    private let ink = Color(red: 0.09, green: 0.12, blue: 0.17)
    private let accent = Color(red: 0.04, green: 0.36, blue: 0.76)

    private struct QuickOption {
        let title: String
        let action: () -> Void
    }

    private struct Scrub {
        let trackURI: String
        let start: TimeInterval
        var position: TimeInterval
    }

    private enum MenuAction: Equatable {
        case music
        case nowPlaying
        case camera
        case albums
        case settings
        case recommended
        case savedPlaylists
        case playlist(SpotifyLibrary.Playlist)
        case retryLibrary
        case authorizeLibrary
        case configuredPlaylist
        case currentPlaylist
        case shuffle
        case repeatMode
        case reconnectSpotify
        case recoverOffline
        case openSpotify
        case authorizeSpotify

        var title: String {
            switch self {
            case .music: return "音樂"
            case .nowPlaying: return "正在播放"
            case .camera: return "相機"
            case .albums: return "相簿"
            case .settings: return "設定"
            case .recommended: return "離線推薦"
            case .savedPlaylists: return "已保留的歌單"
            case .playlist(let playlist): return playlist.name
            case .retryLibrary: return "重新讀取播放清單"
            case .authorizeLibrary: return "授權讀取播放清單"
            case .configuredPlaylist: return "指定歌單曲目"
            case .currentPlaylist: return "正在播放"
            case .shuffle: return "隨機播放"
            case .repeatMode: return "重複播放"
            case .reconnectSpotify: return "重新連線"
            case .recoverOffline: return "離線恢復"
            case .openSpotify: return "開啟 Spotify"
            case .authorizeSpotify: return "授權 Spotify"
            }
        }

        var icon: String {
            switch self {
            case .music: return "music.note.list"
            case .nowPlaying: return "waveform"
            case .camera: return "camera"
            case .albums: return "photo.on.rectangle"
            case .settings: return "slider.horizontal.3"
            case .recommended: return "arrow.down.circle"
            case .savedPlaylists: return "bookmark.fill"
            case .playlist: return "music.note.list"
            case .retryLibrary: return "arrow.clockwise"
            case .authorizeLibrary: return "link"
            case .configuredPlaylist: return "list.bullet"
            case .currentPlaylist: return "music.note.list"
            case .shuffle: return "shuffle"
            case .repeatMode: return "repeat"
            case .reconnectSpotify: return "arrow.clockwise"
            case .recoverOffline: return "arrow.triangle.2.circlepath"
            case .openSpotify: return "arrow.up.right.square"
            case .authorizeSpotify: return "link"
            }
        }
    }

    private struct MenuRow {
        let title: String
        let icon: String
        var subtitle = ""
        var status: String?
        var opensPage = false
        var isEnabled = true
    }

    @ViewBuilder
    var body: some View {
        if #available(iOS 16.0, *) {
            deck.persistentSystemOverlays(.hidden)
        } else {
            deck
        }
    }

    private var deck: some View {
        GeometryReader { geometry in
            let layout = DeckLayout(size: geometry.size)

            VStack(spacing: 0) {
                screen
                    .frame(width: layout.screenWidth, height: layout.screenHeight)
                    .padding(.top, layout.topPadding)
                    .allowsHitTesting(!display.isLocked)
                    .accessibilityHidden(display.isLocked)
                Spacer(minLength: 0)
                TimelineView(.animation(minimumInterval: 0.5, paused: router.current != .nowPlaying || spotify.track?.isPaused != false)) { _ in
                    wheel(diameter: layout.wheelDiameter)
                }
                .frame(width: layout.wheelDiameter, height: layout.wheelDiameter)
                .allowsHitTesting(!display.isLocked)
                .accessibilityHidden(display.isLocked)
                .overlay {
                    if display.isLocked {
                        Image(systemName: "lock.fill").foregroundColor(.orange)
                    }
                }
                .opacity(display.isLocked ? 0.88 : 1)
                .padding(.bottom, layout.bottomPadding)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(alignment: .topTrailing) {
                HoldSwitch(locked: $display.isLocked)
                    .offset(y: layout.topPadding / 2 - 22)
                    .opacity(layout.topPadding >= 20 ? 1 : 0)
                    .allowsHitTesting(layout.topPadding >= 20)
            }
            .overlay {
                if standby {
                    Color.black.ignoresSafeArea().contentShape(Rectangle())
                        .onTapGesture { standby = false }
                        .accessibilityLabel("喚醒")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { standby = false }
                }
            }
        }
        .background {
            ClassicCase(graphite: graphiteCase).ignoresSafeArea()
            SystemVolumeControl(display: display)
                .frame(width: 100, height: 30)
                .opacity(0.001)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background(TouchMonitor(display: display))
        .overlay {
            Color.black.opacity(display.isDimmed && router.current != .camera ? 0.28 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: display.isDimmed)
        }
        .onAppear {
            display.setActive(phase == .active)
            handlePlaybackChange()
        }
        .onChange(of: phase) { newPhase in
            display.setActive(newPhase == .active)
            if newPhase != .active { resetWheel() }
        }
        .onChange(of: display.isLocked) { locked in
            if locked {
                camera.cancelCountdown()
                resetWheel()
                focusedSearch = nil
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        .task(id: modeTimeout) {
            guard !wheelMoving, showVolume || mode != .volume else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            resetWheel()
        }
        .task(id: noticeID) {
            guard notice != nil else { return }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { notice = nil }
        }
        .onDisappear { display.setActive(false) }
        .onChange(of: spotify.isConnected) { connected in
            guard !connected else { return }
            resetWheel()
            options.removeAll()
            if !spotify.isBrowsingOnline && spotify.contentLevels.first?.isSavedCopy != true { closeContentLists() }
        }
        .onChange(of: spotify.onlineLibraryID) { library in
            if spotify.contentLevels.first?.isSavedCopy != true { closeContentLists() }
            router.setSelectedIndex(0, for: .musicMenu)
            musicListVisible = false
            if library != nil && router.current == .musicMenu { spotify.loadLibrary() }
        }
        .onChange(of: spotify.clientID) { _ in
            closeContentLists()
            options.removeAll()
        }
        .onChange(of: spotify.savedPlaylists.count) { count in
            if count == 0 && router.current == .savedPlaylists { router.pop() }
        }
        .onChange(of: display.volume) { _ in
            if router.current == .nowPlaying && mode == .volume {
                showVolume = true
                modeTimeout = UUID()
            }
        }
        .onChange(of: spotify.track?.uri) { _ in
            lastPreviousPress = nil
            resetWheel()
            if router.current == .nowPlaying { options.removeAll() }
        }
        .onChange(of: playingURI) { _ in handlePlaybackChange() }
        .onChange(of: router.current) { _ in
            resetWheel()
            options.removeAll()
            notice = nil
            focusedSearch = nil
            if router.current != .settings { editingSpotify = false }
        }
        .task(id: router.current.isPhotoBrowser && phase == .active) {
            if router.current.isPhotoBrowser && phase == .active {
                await photos.refresh(router: router)
            }
        }
    }

    private func reviewLatestPhoto() {
        guard router.current == .camera, !camera.isCapturing else { return }
        camera.stop()
        router.setSelectedIndex(0, for: .photoGrid)
        router.push(.photo)
    }

    private func closeContentLists() {
        guard router.stack.contains(.contentList(levelIndex: 0)) else { return }
        queries.removeAll()
        listLevels.removeAll()
        expandedLevels.removeAll()
        spotify.discardContent(keepingCount: 0)
        router.popContentLevels(keepingCount: 0)
    }

    private var playingURI: String? {
        guard let track = spotify.track, !track.isPaused else { return nil }
        return track.uri
    }

    private func handlePlaybackChange() {
        guard playingURI != nil, !display.isLocked, !standby, router.current == .mainMenu else { return }
        router.showNowPlaying()
    }

    private func resetWheel() {
        scrub = nil
        mode = .volume
        wheelMoving = false
        showVolume = false
        modeTimeout = UUID()
    }

    private func notify(_ text: String) {
        notice = text
        noticeID = UUID()
    }

    private var screen: some View {
        IPodScreenView(
            title: screenTitle,
            connectionStatus: spotify.connectionStatus,
            isConnected: spotify.isConnected || spotify.isUsingWebPlayback,
            isPaused: spotify.track?.isPaused,
            route: router.current,
            direction: router.lastDirection,
            canGoBack: router.canPop,
            screenColor: screenColor,
            ink: ink,
            onBack: goBack,
            isLocked: display.isLocked
        ) {
            routeContent
                .accessibilityHidden(!options.isEmpty)
                .overlay {
                    if !options.isEmpty { quickMenu }
                }
                .overlay(alignment: .bottom) {
                    if let notice {
                        Text(notice)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.82), in: Capsule())
                            .padding(.bottom, 10)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var screenTitle: String {
        switch router.current {
        case .mainMenu: return "iPod"
        case .musicMenu: return "音樂"
        case .savedPlaylists: return "已保留的歌單"
        case let .contentList(index):
            if let title = contentLevel(at: index)?.title, !title.isEmpty { return title }
            return spotify.isShowingCurrentPlayback ? spotify.currentPlaylistTitle ?? "正在播放" : "歌單／曲目"
        case .nowPlaying: return "正在播放"
        case .camera: return "相機"
        case .photoGrid, .photo: return CaptureAlbum.title
        case .settings: return "設定"
        }
    }

    @ViewBuilder
    private var routeContent: some View {
        switch router.current {
        case .mainMenu:
            menuScreen
        case .savedPlaylists:
            savedPlaylistsMenu
        case .musicMenu:
            if showingPlaylistCovers {
                playlistCovers
            } else {
                menuScreen
            }
        case let .contentList(index):
            contentScreen(at: index)
        case .nowPlaying:
            TimelineView(.animation(minimumInterval: 0.25, paused: spotify.track?.isPaused != false)) { _ in
                nowPlaying
            }
        case .camera:
            CameraView(controller: camera, grid: cameraGrid, review: reviewLatestPhoto)
                .id(cameraPresentationID)
        case .photoGrid:
            PhotoGrid(browser: photos, router: router, accent: accent)
        case .photo:
            PhotoViewer(browser: photos, router: router)
        case .settings:
            if editingSpotify {
                SpotifySettingsView(spotify: spotify, flattenContainers: $flattenContainers, accent: accent)
            } else {
                settingsMenu
            }
        }
    }

    private var showingPlaylistCovers: Bool {
        router.current == .musicMenu && !musicListVisible && !spotify.onlinePlaylists.isEmpty
    }

    private var playlistCovers: some View {
        let playlists = spotify.onlinePlaylists
        let index = router.selectedIndex(for: .musicMenu)
        return CoverBrowser(
            spotify: spotify,
            items: playlists.map(SpotifyRemote.ContentItem.init(playlist:)),
            selected: index,
            select: { router.setSelectedIndex($0, for: .musicMenu) },
            activate: openSelectedPlaylist,
            showList: toggleList
        )
        .onAppear {
            router.moveSelection(by: 0, count: playlists.count, for: .musicMenu)
        }
    }

    private var menuActions: [MenuAction] {
        switch router.current {
        case .mainMenu:
            return [.music, .camera, .albums, .settings, .nowPlaying]
        case .musicMenu:
            if showingPlaylistCovers { return spotify.onlinePlaylists.map(MenuAction.playlist) }
            var actions: [MenuAction] = []
            if spotify.clientID.isEmpty { return [.settings] }
            if !spotify.savedPlaylists.isEmpty { actions.append(.savedPlaylists) }
            if spotify.useLocalLibrary { actions.append(.recommended) }
            if spotify.isConnected && spotify.track != nil {
                actions.append(.currentPlaylist)
            }
            if spotify.useLocalLibrary, !spotify.playlistURI.isEmpty && spotify.currentContextURI != spotify.playlistURI {
                actions.append(.configuredPlaylist)
            }
            if spotify.playbackOptions != nil { actions += [.shuffle, .repeatMode] }
            if spotify.canBrowseOnline {
                switch spotify.libraryState {
                case .loaded(let playlists): actions += playlists.map(MenuAction.playlist)
                case .authorization: actions.append(.authorizeLibrary)
                case .failed: actions.append(.retryLibrary)
                case .idle, .loading: break
                }
            }
            if !spotify.isConnected && !spotify.clientID.isEmpty {
                if spotify.track != nil { actions.append(.nowPlaying) }
                if spotify.canRecoverOffline { actions.append(.recoverOffline) }
                if spotify.canReconnect {
                    actions += spotify.needsSpotifyPlayback ? [.openSpotify, .reconnectSpotify] : [.reconnectSpotify, .openSpotify]
                } else if spotify.authorizationRejected && !spotify.canRecoverOffline {
                    actions.append(.settings)
                } else if !spotify.hasSavedToken {
                    actions.append(.authorizeSpotify)
                }
            }
            return actions
        default:
            return []
        }
    }

    private var savedPlaylistsMenu: some View {
        let playlists = spotify.savedPlaylists
        let rows = playlists.map {
            MenuRow(title: $0.title, icon: "music.note.list", status: "\($0.songs.count) 首", opensPage: true)
        }
        return menuList(rows, for: .savedPlaylists) { index in
            openSavedPlaylist(at: index)
        }
    }

    private func openSavedPlaylist(at index: Int) {
        guard spotify.savedPlaylists.indices.contains(index) else { return }
        let route = DeckRoute.contentList(levelIndex: 0)
        router.setSelectedIndex(0, for: route)
        listLevels = [0]
        queries.removeAll()
        spotify.loadSavedPlaylist(spotify.savedPlaylists[index])
        router.push(route)
    }

    private var menuScreen: some View {
        let route = router.current
        let actions = menuActions
        let rows = actions.map { action in
            let options = spotify.playbackOptions
            let status: String?
            let enabled: Bool
            switch action {
            case .recommended:
                status = spotify.isConnected ? spotify.connectivityStatus : nil
                enabled = true
            case .currentPlaylist:
                status = spotify.currentPlaylistTitle
                enabled = true
            case .retryLibrary:
                if case .failed(let reason) = spotify.libraryState { status = reason } else { status = nil }
                enabled = true
            case .authorizeLibrary:
                status = "僅供連網歌單使用"
                enabled = !spotify.isConnecting
            case .recoverOffline:
                status = "透過 Spotify 恢復播放"
                enabled = !spotify.isConnecting && !spotify.isAuthorizing
            case .reconnectSpotify, .openSpotify, .authorizeSpotify:
                status = action == .openSpotify && spotify.needsSpotifyPlayback ? "播放下載的歌曲後返回" : nil
                enabled = !spotify.isConnecting
            case .shuffle:
                status = options?.shuffle == true ? "開" : "關"
                enabled = options?.canShuffle == true
            case .repeatMode:
                status = options?.repeatTitle
                enabled = options?.nextRepeatMode != nil
            default:
                status = nil
                enabled = true
            }
            return MenuRow(
                title: action.title,
                icon: action.icon,
                status: status,
                opensPage: action != .recoverOffline && action != .reconnectSpotify && action != .openSpotify && action != .authorizeSpotify &&
                    action != .shuffle && action != .repeatMode && action != .retryLibrary && action != .authorizeLibrary,
                isEnabled: enabled
            )
        }

        let selection = router.selectedIndex(for: route)
        return GeometryReader { geometry in
            let split = route == .mainMenu && geometry.size.width >= 250
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    menuList(rows, for: route) { index in
                        perform(actions[index])
                    }
                    if route == .musicMenu && spotify.canBrowseOnline {
                        switch spotify.libraryState {
                        case .idle, .loading: ProgressView().padding(8)
                        case .loaded(let playlists) where playlists.isEmpty: diagnosticsText("目前沒有播放清單")
                        default: EmptyView()
                        }
                    }
                    if !split && (!spotify.isConnected || spotify.message != nil) {
                        diagnosticsText(spotify.message ?? spotify.connectionStatus)
                    }
                }
                .frame(width: split ? geometry.size.width * 0.52 : geometry.size.width)
                if split, actions.indices.contains(selection) {
                    menuPreview(for: actions[selection])
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if route == .musicMenu && !spotify.onlinePlaylists.isEmpty {
                Button(action: showPlaylistCovers) {
                    Image(systemName: "square.stack")
                        .frame(width: 38, height: 38)
                        .background(.regularMaterial, in: Circle())
                }
                .padding(4)
                .accessibilityLabel("瀏覽封面")
            }
        }
        .onAppear {
            if route == .musicMenu, case .idle = spotify.libraryState { spotify.loadLibrary() }
        }
    }

    private func menuPreview(for action: MenuAction) -> some View {
        let showsMusic = action == .music || action == .nowPlaying
        let caption = showsMusic ? spotify.track?.title ?? (spotify.clientID.isEmpty ? "設定 Spotify" : nil) : nil
        return GeometryReader { geometry in
            let side = min(geometry.size.width * 0.82, geometry.size.height * 0.69)
            VStack(spacing: 8) {
                if showsMusic, let artwork = spotify.artwork {
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .clipped()
                        .rotation3DEffect(.degrees(-12), axis: (x: 0, y: 1, z: 0))
                        .shadow(color: ink.opacity(0.3), radius: 4, y: 3)
                } else {
                    MenuIllustration(icon: action.icon, size: side)
                }
                if let caption {
                    Text(caption)
                        .font(.system(size: 13, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(action.title)
            .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: action.title)
        .background(LinearGradient(
            colors: [Color(red: 0.69, green: 0.77, blue: 0.87), Color(red: 0.96, green: 0.98, blue: 1)],
            startPoint: .top, endPoint: .bottom
        ))
        .overlay(alignment: .leading) {
            Rectangle().fill(ink.opacity(0.2)).frame(width: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(caption ?? action.title)
    }

    private func contentLevel(at index: Int) -> SpotifyRemote.ContentLevel? {
        guard spotify.contentLevels.indices.contains(index) else { return nil }
        return spotify.contentLevels[index]
    }

    private func listItems(at index: Int) -> [SpotifyRemote.ContentItem] {
        guard let level = contentLevel(at: index) else { return [] }
        if spotify.isShowingCurrentPlayback { return level.allItems }
        return expandedLevels.contains(index) ? level.allItems : level.items
    }

    private func visibleItems(at index: Int) -> [SpotifyRemote.ContentItem] {
        let items = listItems(at: index)
        let query = queries[index]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.title.localizedStandardContains(query) || $0.subtitle.localizedStandardContains(query)
        }
    }

    private func searchBar(levelIndex: Int) -> some View {
        let query = Binding(
            get: { queries[levelIndex] ?? "" },
            set: { value in
                queries[levelIndex] = value
                router.setSelectedIndex(0, for: .contentList(levelIndex: levelIndex))
            }
        )
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            TextField("搜尋曲名或歌手", text: query)
                .focused($focusedSearch, equals: levelIndex)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.done)
                .onSubmit { focusedSearch = nil }
            if !query.wrappedValue.isEmpty {
                Button { query.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .accessibilityLabel("清除搜尋")
            }
            Button {
                focusedSearch = nil
                toggleList()
            } label: {
                Image(systemName: "square.stack")
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("瀏覽封面")
        }
        .font(.subheadline)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .background(ink.opacity(0.045))
    }

    @ViewBuilder
    private func contentScreen(at levelIndex: Int) -> some View {
        if spotify.isLoadingContent {
            VStack(spacing: 10) {
                ProgressView()
                Text(spotify.contentStatus ?? "讀取中…")
            }
            .font(.subheadline)
            .padding(16)
        } else if spotify.contentError == nil, let level = contentLevel(at: levelIndex), !listItems(at: levelIndex).isEmpty {
            let items = visibleItems(at: levelIndex)
            let route = DeckRoute.contentList(levelIndex: levelIndex)
            VStack(alignment: .leading, spacing: 0) {
                if !items.isEmpty && !listLevels.contains(levelIndex) {
                    CoverBrowser(
                        spotify: spotify,
                        items: items,
                        selected: router.selectedIndex(for: route),
                        select: { router.setSelectedIndex($0, for: route) },
                        activate: { activateContent(at: router.selectedIndex(for: route), in: levelIndex) },
                        showList: { listLevels.insert(levelIndex) }
                    )
                } else if items.isEmpty {
                    searchBar(levelIndex: levelIndex)
                    Text("找不到符合的項目")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    searchBar(levelIndex: levelIndex)
                    let rows = items.map { item in
                        let current = spotify.isShowingCurrentPlayback && item.uri == spotify.track?.uri
                        return MenuRow(
                            title: item.title,
                            icon: current ? "waveform" : item.isContainer ? "folder" : "music.note",
                            subtitle: item.subtitle,
                            status: current ? playbackStatus : availabilityStatus(item),
                            opensPage: item.isContainer,
                            isEnabled: item.canSelect
                        )
                    }
                    menuList(rows, for: route) { index in
                        activateContent(at: index, in: levelIndex)
                    }
                }
                if listLevels.contains(levelIndex), spotify.useLocalLibrary && !spotify.isShowingCurrentPlayback && level.items.count < level.allItems.count {
                    Button(expandedLevels.contains(levelIndex) ? "只顯示離線標記" : "顯示全部項目") {
                        toggleExpanded(levelIndex)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(accent)
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                if let status = spotify.contentStatus, listLevels.contains(levelIndex), !spotify.isShowingCurrentPlayback {
                    diagnosticsText(status)
                }
            }
            .onAppear {
                guard spotify.isShowingCurrentPlayback, queries[levelIndex]?.isEmpty != false,
                      let index = items.firstIndex(where: { $0.uri == spotify.track?.uri }) else { return }
                router.setSelectedIndex(index, for: route)
            }
        } else if spotify.isShowingCurrentPlayback {
            ScrollView {
                VStack(spacing: 10) {
                    Text(spotify.contentError ?? "Spotify 未提供來源歌單的曲目。")
                    Button("選擇來源歌單") { spotify.choosePlaybackPlaylist() }
                    Button("重新讀取歌單") { spotify.loadCurrentPlayback() }
                    if spotify.useLocalLibrary && !spotify.playlistURI.isEmpty && spotify.playlistURI != spotify.currentContextURI {
                        Button("開啟指定歌單") { spotify.loadPlaylistContent(uri: spotify.playlistURI) }
                    }
                }
                .buttonStyle(.bordered)
                .font(.subheadline)
                .padding(16)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(spotify.contentError ?? (!spotify.useLocalLibrary ? "這份播放清單沒有曲目。" :
                        (contentLevel(at: levelIndex)?.allItems.isEmpty == false
                        ? "Spotify 沒有回傳帶離線標記的項目。" : "Spotify 沒有回傳任何項目。")))
                        .font(.subheadline.weight(.semibold))
                    Text(spotify.connectivityStatus)
                    if let status = spotify.contentStatus { Text(status) }
                    if spotify.requestedPlaylistURI != nil {
                        Button("直接播放歌單") { playRequestedPlaylist() }
                            .buttonStyle(.bordered)
                    } else if spotify.useLocalLibrary {
                        if let level = contentLevel(at: levelIndex), !level.allItems.isEmpty {
                            Button("查看下載狀態未確認的項目") { toggleExpanded(levelIndex) }
                                .buttonStyle(.bordered)
                        }
                        Text("在 Spotify 播放已下載的歌單，再回到「音樂」選擇「正在播放」。")
                    }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
    }

    private func toggleExpanded(_ levelIndex: Int) {
        if expandedLevels.contains(levelIndex) { expandedLevels.remove(levelIndex) }
        else { expandedLevels.insert(levelIndex) }
        router.setSelectedIndex(0, for: .contentList(levelIndex: levelIndex))
    }

    private func playRequestedPlaylist() {
        spotify.playRequestedPlaylist()
        router.showNowPlaying()
    }

    private var playbackStatus: String {
        spotify.track?.isPaused == true ? "已暫停" : "正在播放"
    }

    private func availabilityStatus(_ item: SpotifyRemote.ContentItem) -> String? {
        if !spotify.useLocalLibrary || spotify.contentLevels.last?.isSavedCopy == true { return item.canSelect ? nil : "無法播放" }
        return item.availabilityLabel
    }

    private func menuList(_ rows: [MenuRow], for route: DeckRoute, select: @escaping (Int) -> Void) -> some View {
        let selected = router.selectedIndex(for: route)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { index in
                        let row = rows[index]
                        Button {
                            router.setSelectedIndex(index, for: route)
                            select(index)
                        } label: {
                            rowLabel(row, isSelected: index == selected, isMainMenu: route == .mainMenu)
                        }
                        .buttonStyle(.plain)
                        .disabled(!row.isEnabled)
                        .opacity(row.isEnabled ? 1 : 0.5)
                        .accessibilityAddTraits(index == selected ? .isSelected : [])
                        .id(index)
                    }
                }
            }
            .onAppear {
                let index = router.moveSelection(by: 0, count: rows.count, for: route)
                proxy.scrollTo(index)
            }
            .onChange(of: selected) { index in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    proxy.scrollTo(index)
                }
            }
            .onChange(of: rows.count) { count in
                router.moveSelection(by: 0, count: count, for: route)
            }
        }
    }

    private func rowLabel(_ row: MenuRow, isSelected: Bool, isMainMenu: Bool) -> some View {
        HStack(spacing: 6) {
            if !isMainMenu {
                Image(systemName: row.icon)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.system(size: isMainMenu ? 17 : 15, weight: .semibold))
                    .lineLimit(2)

                if !row.subtitle.isEmpty {
                    Text(row.subtitle)
                        .font(.caption)
                        .lineLimit(1)
                }
                if let status = row.status {
                    Text(status)
                        .font(.caption2.weight(.medium))
                }
            }

            Spacer(minLength: 4)

            if row.opensPage && (isSelected || !isMainMenu) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .frame(minHeight: 38)
        .foregroundColor(isSelected ? .white : ink)
        .background {
            if isSelected {
                LinearGradient(
                    colors: [Color(red: 0.32, green: 0.65, blue: 0.97), accent],
                    startPoint: .top, endPoint: .bottom
                )
            }
        }
        .contentShape(Rectangle())
    }

    private func diagnosticsText(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .lineLimit(3)
            .foregroundColor(ink.opacity(0.9))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(ink.opacity(0.07))
    }

    @ViewBuilder
    private var nowPlaying: some View {
        if let track = spotify.track {
            GeometryReader { geometry in
                let inset = geometry.size.width * 0.045
                let availableWidth = geometry.size.width - inset * 2
                let coverSize = max(0, min(availableWidth * 0.37, geometry.size.height - 85))
                VStack(spacing: 0) {
                    playbackHeader
                    Spacer(minLength: 0)
                    HStack(spacing: inset) {
                        albumArt(size: coverSize)
                        VStack(alignment: .leading, spacing: 4) {
                            ScrollingTitle(text: track.title, font: .system(size: 17, weight: .bold), centered: false)
                            if !track.artist.isEmpty {
                                ScrollingTitle(text: track.artist, font: .system(size: 14, weight: .medium), centered: false)
                            }
                            if !track.album.isEmpty {
                                ScrollingTitle(text: track.album, font: .system(size: 14, weight: .medium), centered: false)
                            }
                            if let stars = ratings[track.uri], stars > 0 {
                                Text(String(repeating: "★", count: stars))
                                    .foregroundColor(accent)
                                    .accessibilityLabel("\(stars) 星")
                            }
                        }
                        .font(.system(size: 14, weight: .medium))
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(maxHeight: coverSize)
                    }
                    Spacer(minLength: 0)
                    playbackControls(track)
                }
                .padding(.horizontal, inset)
                .padding(.bottom, 6)
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "music.note").font(.largeTitle)
                Text(spotify.message ?? (spotify.isConnected ? "沒有播放中的歌曲" : spotify.connectionStatus))
                    .multilineTextAlignment(.center)
                if !spotify.isConnected {
                    if spotify.canRecoverOffline {
                        Button("離線恢復") { spotify.authorizeSpotify() }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                            .disabled(spotify.isConnecting || spotify.isAuthorizing)
                    }
                    if spotify.canReconnect {
                        Button("重新連線") { spotify.connectIfPossible() }
                            .buttonStyle(.bordered)
                            .tint(accent)
                            .disabled(spotify.isConnecting)
                    }
                    if !spotify.canRecoverOffline {
                        let showSettings = spotify.clientID.isEmpty || spotify.authorizationRejected
                        Button(showSettings ? "設定 Spotify" : spotify.canReconnect ? "開啟 Spotify" : "授權 Spotify") {
                            if showSettings { router.push(.settings) }
                            else if spotify.canReconnect { spotify.openSpotify() }
                            else { spotify.authorizeSpotify() }
                        }
                        .buttonStyle(.bordered)
                        .tint(accent)
                        .disabled(spotify.isConnecting || spotify.isAuthorizing)
                    }
                }
            }
            .padding(16)
        }
    }

    private var playbackHeader: some View {
        HStack(spacing: 4) {
            if let message = spotify.message {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            if spotify.message == nil, let caption = spotify.playbackCaption {
                Text(caption)
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !spotify.isConnected && !spotify.isConnecting && !spotify.isAuthorizing {
                if spotify.canRecoverOffline {
                    Button("離線恢復", action: spotify.authorizeSpotify)
                } else if spotify.needsSpotifyWakeup {
                    Button(spotify.authorizationRejected ? "更新權杖" : "繼續播放", action: spotify.togglePlayback)
                } else if spotify.authorizationRejected {
                    Button("設定") { router.push(.settings) }
                } else if !spotify.isUsingWebPlayback {
                    Button("開啟 Spotify", action: spotify.openSpotify)
                }
            }
            if let options = spotify.playbackOptions {
                Button(action: spotify.toggleShuffle) {
                    Image(systemName: "shuffle")
                        .foregroundColor(options.shuffle ? accent : ink.opacity(0.5))
                        .frame(width: 38, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("隨機播放")
                .accessibilityValue(options.shuffle ? "開" : "關")
                .disabled(!options.canShuffle)
                Button(action: spotify.cycleRepeatMode) {
                    Image(systemName: options.repeatMode == .track ? "repeat.1" : "repeat")
                        .foregroundColor(options.repeatMode == .off ? ink.opacity(0.5) : accent)
                        .frame(width: 38, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("重複播放")
                .accessibilityValue(options.repeatTitle)
                .disabled(options.nextRepeatMode == nil)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 16, weight: .semibold))
        .frame(height: 30)
    }

    private func playbackProgress(duration: TimeInterval) -> some View {
        let elapsed = playbackPosition
        let fraction = duration > 0 ? min(1, max(0, elapsed / duration)) : 0
        return VStack(spacing: 4) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    LinearGradient(colors: [Color(white: 0.76), Color(white: 0.94)], startPoint: .top, endPoint: .bottom)
                    LinearGradient(
                        colors: [Color(red: 0.44, green: 0.77, blue: 0.99), accent, Color(red: 0.23, green: 0.62, blue: 0.91)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(width: (geometry.size.width * fraction).rounded())
                    if mode == .scrub {
                        Rectangle().fill(ink).frame(width: 3, height: 16)
                            .offset(x: max(0, geometry.size.width * fraction - 2))
                    }
                }
                .overlay { Rectangle().strokeBorder(ink.opacity(0.22), lineWidth: 1) }
            }
            .frame(height: 12)
            HStack {
                Text(formattedTime(elapsed))
                Spacer()
                Text("-" + formattedTime(duration - elapsed))
            }
        }
        .font(.system(size: 14, weight: .semibold).monospacedDigit())
        .frame(height: 38)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放進度")
        .accessibilityValue("已播 \(formattedTime(elapsed))，剩餘 \(formattedTime(duration - elapsed))")
    }

    private func albumArt(size: CGFloat) -> some View {
        Group {
            if let cover = spotify.artwork {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                            .frame(width: size, height: size)
                            .clipped()
                            .scaleEffect(x: 1, y: -1)
                            .mask(LinearGradient(
                                colors: [.black.opacity(0.22), .clear],
                                startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.18)
                            ))
                            .offset(y: size)
                    }
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.9), Color(white: 0.75)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.36, weight: .semibold))
                        .foregroundColor(accent)
                }
            }
        }
        .frame(width: size, height: size)
        .overlay { Rectangle().strokeBorder(ink.opacity(0.22), lineWidth: 1) }
        .shadow(color: ink.opacity(0.15), radius: 2, y: 1)
        .accessibilityHidden(true)
    }

    private var playbackPosition: TimeInterval {
        guard let track = spotify.track else { return 0 }
        return scrub?.trackURI == track.uri ? scrub?.position ?? track.elapsed : track.elapsed
    }

    private func formattedTime(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var ratings: [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: Data(savedRatings.utf8))) ?? [:]
    }

    private func changeRating(uri: String, by step: Int) {
        var values = ratings
        let rating = max(0, min(5, (values[uri] ?? 0) + step))
        values[uri] = rating == 0 ? nil : rating
        if let data = try? JSONEncoder().encode(values) {
            savedRatings = String(decoding: data, as: UTF8.self)
        }
    }

    @ViewBuilder
    private func playbackControls(_ track: SpotifyRemote.Track) -> some View {
        if mode == .volume && showVolume {
            HStack {
                Image(systemName: "speaker.fill")
                ProgressView(value: Double(display.volume)).tint(accent)
                Image(systemName: "speaker.wave.3.fill")
            }
            .frame(height: 38)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("音量")
            .accessibilityValue("\(Int(display.volume * 100))%")
        } else if mode == .rating {
            let rating = ratings[track.uri] ?? 0
            HStack {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        changeRating(uri: track.uri, by: star == rating ? -rating : star - rating)
                        modeTimeout = UUID()
                    } label: {
                        Image(systemName: rating >= star ? "star.fill" : "star")
                            .foregroundColor(accent)
                            .frame(width: 32, height: 38)
                    }
                    .accessibilityLabel("\(star) 星")
                }
            }
            .buttonStyle(.plain)
            .font(.title3)
        } else if mode == .shuffle {
            HStack(spacing: 12) {
                Image(systemName: "shuffle")
                Text("隨機播放")
                Text(spotify.playbackOptions?.shuffle == true ? "開" : "關")
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .background(accent, in: Capsule())
            }
            .font(.subheadline.weight(.semibold))
            .frame(height: 38)
        } else {
            playbackProgress(duration: track.duration)
        }
    }

    private var settingsOptions: [QuickOption] {
        let timer = backlightSeconds == 0 ? "恆亮" : "\(backlightSeconds) 秒"
        return [
            QuickOption(title: "Spotify") { editingSpotify = true },
            QuickOption(title: "轉盤震動　" + (wheelHaptics ? "開" : "關")) { wheelHaptics.toggle() },
            QuickOption(title: "背光　" + timer) {
                let choices = [10, 20, 30, 0]
                let index = choices.firstIndex(of: backlightSeconds) ?? 0
                backlightSeconds = choices[(index + 1) % choices.count]
                display.touch(isDown: false)
            },
            QuickOption(title: "相機格線　" + (cameraGrid ? "開" : "關")) { cameraGrid.toggle() },
            QuickOption(title: "機身　" + (graphiteCase ? "石墨黑" : "銀色")) { graphiteCase.toggle() },
            QuickOption(title: "待機") { sleepDeck() }
        ]
    }

    private var settingsMenu: some View {
        let actions = settingsOptions
        let icons = ["music.note", "waveform", "sun.max", "grid", "paintpalette", "moon.fill"]
        let rows = actions.indices.map { index in
            MenuRow(title: actions[index].title, icon: icons[index], opensPage: index == 0)
        }
        return menuList(rows, for: .settings) { actions[$0].action() }
    }

    private var quickMenu: some View {
        VStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                Button {
                    optionIndex = index
                    activateSelection()
                } label: {
                    rowLabel(MenuRow(title: options[index].title, icon: "", opensPage: false),
                             isSelected: index == optionIndex, isMainMenu: true)
                }
                .buttonStyle(.plain)
            }
        }
        .background(screenColor)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.38))
    }

    private func sleepDeck() {
        if playingURI != nil { spotify.togglePlayback() }
        returnToMainMenu()
        standby = true
    }

    private func wheel(diameter: CGFloat) -> some View {
        let route = router.current
        let selected = router.selectedIndex(for: route)
        let value: String
        switch route {
        case .mainMenu, .musicMenu:
            let actions = menuActions
            value = actions.indices.contains(selected) ? actions[selected].title : ""
        case let .contentList(index):
            let items = visibleItems(at: index)
            value = items.indices.contains(selected) ? items[selected].title : ""
        case .nowPlaying:
            switch mode {
            case .volume: value = "\(Int(display.volume * 100))%"
            case .scrub: value = formattedTime(playbackPosition)
            case .rating: value = "\(ratings[spotify.track?.uri ?? ""] ?? 0) 星"
            case .shuffle: value = spotify.playbackOptions?.shuffle == true ? "開" : "關"
            }
        case .photoGrid, .photo:
            value = photos.count == 0 ? "" : "\(router.selectedIndex(for: .photoGrid) + 1) / \(photos.count)"
        case .savedPlaylists:
            value = spotify.savedPlaylists.indices.contains(selected) ? spotify.savedPlaylists[selected].title : ""
        case .settings:
            value = settingsOptions.indices.contains(selected) ? settingsOptions[selected].title : ""
        case .camera:
            value = String(format: "%.1f 倍", Double(camera.zoom))
        }

        return ClickWheelView(
            centerAccessibilityLabel: route == .camera ? "快門" : route == .nowPlaying ? "切換播放控制" : "確認",
            previousAccessibilityLabel: route == .camera ? "切換鏡頭" : route == .photo ? "上一張" : "上一首",
            nextAccessibilityLabel: route == .camera ? "三秒自拍" : route == .photo ? "下一張" : "下一首",
            playPauseAccessibilityLabel: route == .photo ? "播放或暫停幻燈片" : "播放或暫停",
            wheelAccessibilityLabel: route == .nowPlaying ? mode.rawValue : "Click Wheel 轉盤",
            wheelAccessibilityValue: options.isEmpty ? value : options[optionIndex].title,
            isRotationEnabled: !options.isEmpty || canRotate(on: route),
            isCenterEnabled: !options.isEmpty || canActivateCenter(on: route),
            diameter: diameter,
            graphite: graphiteCase,
            stepAngleDegrees: route == .nowPlaying || route == .camera ? 15 : 18,
            onRotateStep: rotate,
            onRotateStart: beginScrubbing,
            onRotateEnd: finishScrubbing,
            onRotateCancel: resetWheel,
            onCenterTap: activateSelection,
            onCenterHold: options.isEmpty ? holdAction : nil,
            centerHoldLabel: route == .camera ? "切換格線" : route == .musicMenu ? "切換清單" : "更多選項",
            onSeekHold: route == .nowPlaying && spotify.isConnected && options.isEmpty ? seekStep : nil,
            onStandby: sleepDeck,
            accelerates: isLongList,
            onMenuTap: goBack,
            onMenuHold: returnToMainMenu,
            onPreviousTap: { skip(by: -1) },
            onNextTap: { skip(by: 1) },
            onPlayPauseTap: playPause
        )
    }

    private var isLongList: Bool {
        guard case let .contentList(index) = router.current else { return false }
        return listLevels.contains(index) && visibleItems(at: index).count > 30
    }

    private var showingTrackCovers: Bool {
        guard case let .contentList(index) = router.current else { return false }
        return !listLevels.contains(index) && selectedItem != nil
    }

    private var selectedItem: SpotifyRemote.ContentItem? {
        guard case let .contentList(index) = router.current, !spotify.isLoadingContent else { return nil }
        let items = visibleItems(at: index)
        let selected = router.selectedIndex(for: router.current)
        return items.indices.contains(selected) ? items[selected] : nil
    }

    private func playPause() {
        guard !display.isLocked else { return }
        if !options.isEmpty { return }
        if router.current == .photo {
            photos.toggleSlideshow(router: router)
            return
        }
        if !spotify.isConnected && !spotify.isUsingWebPlayback {
            if spotify.isConnecting || spotify.isAuthorizing { return }
            if spotify.authorizationRejected && !spotify.canRecoverOffline && !spotify.needsSpotifyWakeup {
                notify("請在設定重新授權")
            } else if spotify.canRecoverOffline || spotify.needsSpotifyWakeup { spotify.authorizeSpotify() }
            else if spotify.canReconnect && !spotify.needsSpotifyPlayback { spotify.connectIfPossible() }
            else if spotify.needsSpotifyPlayback { spotify.openSpotify() }
            else if spotify.clientID.isEmpty { notify("請先設定 Spotify") }
            else { spotify.authorizeSpotify() }
            return
        }
        if router.current == .savedPlaylists {
            let index = router.selectedIndex(for: .savedPlaylists)
            guard spotify.savedPlaylists.indices.contains(index) else { return }
            spotify.playPlaylist(spotify.savedPlaylists[index].uri)
            router.showNowPlaying()
        } else if router.current == .musicMenu, case .playlist(let playlist) = selectedAction {
            spotify.playPlaylist(playlist.uri)
            router.showNowPlaying()
        } else if case .contentList = router.current, let item = selectedItem, item.canSelect {
            if item.isContainer && item.uri.hasPrefix("spotify:playlist:") {
                spotify.playPlaylist(item.uri)
                router.showNowPlaying()
            } else if !item.isContainer {
                activateSelection()
            }
        } else {
            spotify.togglePlayback()
        }
    }

    private var selectedAction: MenuAction? {
        let actions = menuActions
        let index = router.selectedIndex(for: router.current)
        return actions.indices.contains(index) ? actions[index] : nil
    }

    private func skip(by step: Int) {
        guard !display.isLocked else { return }
        if router.current == .camera {
            if step < 0 { camera.flip() } else { camera.toggleTimer() }
            return
        }
        if !options.isEmpty || router.current == .photo || showingPlaylistCovers || showingTrackCovers {
            rotate(by: step)
            return
        }
        guard step < 0, let track = spotify.track, spotify.isConnected else {
            lastPreviousPress = nil
            spotify.skip(forward: step > 0)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if track.elapsed < 3 || lastPreviousPress.map({ now - $0 < 0.7 }) == true {
            lastPreviousPress = nil
            spotify.skip(forward: false)
        } else {
            lastPreviousPress = now
            spotify.seek(to: 0, trackURI: track.uri)
        }
    }

    private func seekStep(_ step: Int) {
        guard let track = spotify.track, !display.isLocked, router.current == .nowPlaying else { return }
        spotify.seek(to: track.elapsed + Double(step) * 5, trackURI: track.uri)
    }

    private func canRotate(on route: DeckRoute) -> Bool {
        switch route {
        case .mainMenu, .musicMenu: return menuActions.count > 1
        case .savedPlaylists: return spotify.savedPlaylists.count > 1
        case let .contentList(index):
            return !spotify.isLoadingContent && spotify.contentError == nil && visibleItems(at: index).count > 1
        case .nowPlaying: return spotify.track != nil
        case .photoGrid, .photo: return photos.count > 1
        case .camera: return camera.canCapture
        case .settings: return !editingSpotify
        }
    }

    private func canActivateCenter(on route: DeckRoute) -> Bool {
        switch route {
        case .mainMenu, .musicMenu:
            return !menuActions.isEmpty
        case .savedPlaylists: return !spotify.savedPlaylists.isEmpty
        case let .contentList(index):
            guard !spotify.isLoadingContent else { return false }
            if spotify.contentError != nil || listItems(at: index).isEmpty {
                if spotify.isShowingCurrentPlayback { return spotify.track != nil }
                return contentLevel(at: index)?.allItems.isEmpty == false
            }
            let items = visibleItems(at: index)
            let selected = router.selectedIndex(for: route)
            return items.indices.contains(selected) && items[selected].canSelect
        case .nowPlaying:
            return !spotify.isAuthorizing && !spotify.isConnecting
        case .camera:
            return camera.canCapture
        case .photoGrid: return photos.count > 0
        case .photo: return photos.count > 1
        case .settings:
            return !editingSpotify
        }
    }

    private func rotate(by step: Int) {
        guard !display.isLocked else { return }
        if !options.isEmpty {
            optionIndex = max(0, min(options.count - 1, optionIndex + step))
            return
        }
        switch router.current {
        case .mainMenu, .musicMenu:
            router.moveSelection(by: step, count: menuActions.count, for: router.current)
        case .savedPlaylists:
            router.moveSelection(by: step, count: spotify.savedPlaylists.count, for: .savedPlaylists)
        case let .contentList(index):
            focusedSearch = nil
            router.moveSelection(by: step, count: visibleItems(at: index).count, for: router.current)
        case .nowPlaying:
            guard let track = spotify.track else { return }
            switch mode {
            case .volume:
                if display.adjustVolume(by: step) {
                    showVolume = true
                } else {
                    notify("請使用側邊音量鍵")
                }
            case .scrub:
                guard var current = scrub, current.trackURI == track.uri else { return }
                let stepDuration = max(1, min(track.duration / 45, 8))
                current.position = min(track.duration, max(0, current.position + Double(step) * stepDuration))
                scrub = current
            case .shuffle:
                if (step > 0) != spotify.playbackOptions?.shuffle { spotify.toggleShuffle() }
            case .rating:
                changeRating(uri: track.uri, by: step)
            }
            modeTimeout = UUID()
        case .photoGrid, .photo:
            photos.isPlaying = false
            router.moveSelection(by: step, count: photos.count, for: .photoGrid)
        case .camera:
            camera.changeZoom(by: step)
        case .settings:
            router.moveSelection(by: step, count: settingsOptions.count, for: .settings)
        }
    }

    private func beginScrubbing() {
        guard options.isEmpty, router.current == .nowPlaying, let track = spotify.track else { return }
        wheelMoving = true
        modeTimeout = UUID()
        guard mode == .scrub else { return }
        let start = track.elapsed
        scrub = Scrub(trackURI: track.uri, start: start, position: start)
    }

    private func finishScrubbing() {
        wheelMoving = false
        modeTimeout = UUID()
        defer { scrub = nil }
        guard router.current == .nowPlaying, let scrub, scrub.start != scrub.position else { return }
        spotify.seek(to: scrub.position, trackURI: scrub.trackURI)
    }

    private func showPlaylistCovers() {
        let offset = menuActions.count - spotify.onlinePlaylists.count
        let index = router.selectedIndex(for: .musicMenu)
        router.setSelectedIndex(max(0, index - offset), for: .musicMenu)
        musicListVisible = false
    }

    private func toggleList() {
        if router.current == .musicMenu {
            if musicListVisible { showPlaylistCovers() }
            else {
                let offset = menuActions.count - spotify.onlinePlaylists.count
                let index = router.selectedIndex(for: .musicMenu)
                musicListVisible = true
                router.setSelectedIndex(index + offset, for: .musicMenu)
            }
        } else if case let .contentList(index) = router.current {
            if listLevels.remove(index) != nil { queries[index] = nil }
            else { listLevels.insert(index) }
        }
    }

    private var holdAction: (() -> Void)? {
        if router.current == .camera { return { cameraGrid.toggle() } }
        if router.current == .savedPlaylists { return savedPlaylistOptions }
        if router.current == .musicMenu && !spotify.onlinePlaylists.isEmpty { return toggleList }
        if router.current == .nowPlaying && spotify.track != nil { return showTrackOptions }
        if selectedItem != nil { return showTrackOptions }
        return nil
    }

    private func savedPlaylistOptions() {
        let index = router.selectedIndex(for: .savedPlaylists)
        guard spotify.savedPlaylists.indices.contains(index) else { return }
        let playlist = spotify.savedPlaylists[index]
        optionIndex = 0
        options = [
            QuickOption(title: "查看曲目") { openSavedPlaylist(at: index) },
            QuickOption(title: "移除保留的歌單") { spotify.removeSavedPlaylist(playlist.uri) },
            QuickOption(title: "取消") {}
        ]
    }

    private func showTrackOptions() {
        guard !display.isLocked else { return }
        resetWheel()
        var actions: [QuickOption] = []
        let uri = router.current == .nowPlaying ? spotify.track?.uri : selectedItem?.uri
        if let uri, uri.hasPrefix("spotify:track:"), spotify.isConnected {
            actions.append(QuickOption(title: "加入播放佇列") {
                spotify.enqueue(uri) { added in notify(added ? "已加入播放佇列" : "無法加入佇列") }
            })
        }
        if router.current == .nowPlaying {
            if let mode = spotify.playbackOptions, mode.nextRepeatMode != nil {
                actions.append(QuickOption(title: "重複播放　" + mode.repeatTitle) { spotify.cycleRepeatMode() })
            }
            actions.append(QuickOption(title: "來源歌單") {
                closeContentLists()
                perform(.currentPlaylist)
            })
        } else {
            let list = selectedItem?.isContainer == true
            if let level = spotify.contentLevels.last, !level.isSavedCopy, let snapshot = level.snapshot {
                actions.append(QuickOption(title: "保留這份歌單") {
                    let saved = spotify.savePlaylist(snapshot)
                    notify(saved ? "已保留 \(snapshot.songs.count) 首曲目" : "無法保留歌單")
                })
            }
            if selectedItem?.canSelect == true && (!list || selectedItem?.uri.hasPrefix("spotify:playlist:") == true) {
                actions.append(QuickOption(title: list ? "播放歌單" : "播放歌曲", action: playPause))
            }
            actions.append(QuickOption(title: showingTrackCovers ? "切換清單" : "瀏覽封面", action: toggleList))
        }
        actions.append(QuickOption(title: "取消") {})
        optionIndex = 0
        options = actions
    }

    private func openSelectedPlaylist() {
        let playlists = spotify.onlinePlaylists
        let index = router.selectedIndex(for: .musicMenu)
        guard showingPlaylistCovers, playlists.indices.contains(index), !display.isLocked else { return }
        perform(.playlist(playlists[index]))
    }

    private func activateSelection() {
        guard !display.isLocked else { return }
        if !options.isEmpty {
            let action = options[optionIndex].action
            options.removeAll()
            action()
            return
        }
        let selected = router.selectedIndex(for: router.current)
        switch router.current {
        case .savedPlaylists:
            openSavedPlaylist(at: selected)
        case .mainMenu, .musicMenu:
            let actions = menuActions
            guard actions.indices.contains(selected) else { return }
            perform(actions[selected])
        case let .contentList(index):
            if spotify.contentError != nil || listItems(at: index).isEmpty {
                if spotify.isShowingCurrentPlayback { spotify.choosePlaybackPlaylist() }
                else if contentLevel(at: index)?.allItems.isEmpty == false { toggleExpanded(index) }
            } else {
                activateContent(at: selected, in: index)
            }
        case .nowPlaying:
            guard let track = spotify.track else {
                if spotify.clientID.isEmpty || spotify.authorizationRejected {
                    perform(.settings)
                    editingSpotify = true
                }
                else { playPause() }
                return
            }
            mode = mode.next(canSeek: spotify.isConnected && track.duration > 0,
                             canShuffle: spotify.playbackOptions?.canShuffle == true,
                             canRate: track.uri.hasPrefix("spotify:track:"))
            showVolume = false
            modeTimeout = UUID()
        case .camera:
            camera.capturePhoto()
        case .photoGrid:
            if photos.count > 0 { router.push(.photo) }
        case .photo:
            photos.toggleSlideshow(router: router)
        case .settings:
            if !editingSpotify && settingsOptions.indices.contains(selected) {
                settingsOptions[selected].action()
            }
        }
    }

    private func perform(_ action: MenuAction) {
        switch action {
        case .music:
            if spotify.clientID.isEmpty {
                perform(.settings)
                editingSpotify = true
                return
            }
            musicListVisible = false
            if let index = spotify.onlinePlaylists.firstIndex(where: { $0.uri == spotify.currentContextURI }) {
                router.setSelectedIndex(index, for: .musicMenu)
            }
            router.push(.musicMenu)
        case .savedPlaylists:
            router.push(.savedPlaylists)
        case .nowPlaying:
            router.showNowPlaying()
        case .camera:
            cameraPresentationID = UUID()
            router.push(.camera)
        case .albums:
            router.setSelectedIndex(0, for: .photoGrid)
            router.push(.photoGrid)
        case .settings:
            router.setSelectedIndex(0, for: .settings)
            router.push(.settings)
        case .shuffle:
            spotify.toggleShuffle()
        case .repeatMode:
            spotify.cycleRepeatMode()
        case .retryLibrary:
            spotify.loadLibrary()
        case .recommended, .configuredPlaylist, .currentPlaylist, .playlist:
            guard !spotify.clientID.isEmpty else {
                router.push(.settings)
                return
            }
            let route = DeckRoute.contentList(levelIndex: 0)
            listLevels.removeAll()
            router.setSelectedIndex(0, for: route)
            router.push(route)
            switch action {
            case .recommended:
                spotify.loadRecommendedContent(flattenContainers: flattenContainers)
            case .currentPlaylist:
                spotify.loadCurrentPlayback()
            case .playlist(let playlist):
                spotify.loadOnlinePlaylist(playlist)
            default:
                spotify.loadPlaylistContent(uri: spotify.playlistURI)
            }
        case .reconnectSpotify:
            spotify.connectIfPossible()
        case .openSpotify:
            spotify.openSpotify()
        case .recoverOffline, .authorizeSpotify, .authorizeLibrary:
            spotify.authorizeSpotify()
        }
    }

    private func activateContent(at index: Int, in levelIndex: Int) {
        guard !display.isLocked, !spotify.isLoadingContent, spotify.contentError == nil,
              let level = contentLevel(at: levelIndex) else { return }
        let items = visibleItems(at: levelIndex)
        guard items.indices.contains(index), items[index].canSelect else { return }
        let item = items[index]
        if level.isSavedCopy && !spotify.isConnected && !spotify.isUsingWebPlayback {
            notify("按播放鍵重新連線")
            return
        }
        if item.isContainer {
            let childRoute = DeckRoute.contentList(levelIndex: levelIndex + 1)
            listLevels.remove(levelIndex + 1)
            router.setSelectedIndex(0, for: childRoute)
            router.push(childRoute)
            spotify.openContentItem(item)
        } else {
            spotify.playContentItem(item, in: level)
            router.showNowPlaying()
        }
    }

    private func returnToMainMenu() {
        guard !display.isLocked else { return }
        focusedSearch = nil
        scrub = nil
        options.removeAll()
        guard router.canPop else { return }
        if router.stack.contains(.camera) { camera.stop() }
        if router.current.isPhotoBrowser { photos.closeAlbum() }
        closeContentLists()
        router.popToRoot()
    }

    private func goBack() {
        guard !display.isLocked else { return }
        if !options.isEmpty {
            options.removeAll()
            return
        }
        if router.current == .settings && editingSpotify {
            editingSpotify = false
            return
        }
        switch router.current {
        case .photo:
            photos.isPlaying = false
            if router.stack.dropLast().last == .camera { photos.closeAlbum() }
        case .photoGrid: photos.closeAlbum()
        case .camera:
            if camera.countdown != nil {
                camera.cancelCountdown()
                return
            }
            camera.stop()
        default: break
        }
        if router.current == .musicMenu && musicListVisible && !spotify.onlinePlaylists.isEmpty {
            showPlaylistCovers()
            return
        }
        if case let .contentList(index) = router.current {
            if focusedSearch == index {
                focusedSearch = nil
                return
            }
            if listLevels.remove(index) != nil, spotify.contentError == nil, !listItems(at: index).isEmpty {
                queries[index] = nil
                return
            }
            expandedLevels.remove(index)
            queries[index] = nil
            spotify.discardContent(keepingCount: index)
        }
        router.pop()
    }
}

private struct MenuIllustration: View {
    let icon: String
    let size: CGFloat

    var body: some View {
        ZStack {
            switch icon {
            case "music.note.list", "waveform":
                record
            case "camera":
                camera
            case "photo.on.rectangle":
                photographs
            default:
                Image(systemName: "gearshape.fill")
                    .font(.system(size: size * 0.75, weight: .medium))
                    .foregroundStyle(LinearGradient(colors: [.white, .gray, .white, .gray],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.42), radius: 1, y: 2)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.22), radius: 4, y: 4)
        .accessibilityHidden(true)
    }

    private var record: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: [.black, .gray, .black, .black, .gray, .black],
                                          center: .center, angle: .degrees(30)))
            ForEach(0..<12, id: \.self) { groove in
                Circle().stroke(.white.opacity(0.13), lineWidth: 0.6)
                    .padding(size * (0.02 + CGFloat(groove) * 0.024))
            }
            Circle().fill(LinearGradient(colors: [.orange, .red], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.35)
            Circle().fill(Color.white).frame(width: size * 0.042)
        }
        .padding(size * 0.07)
        .rotation3DEffect(.degrees(-20), axis: (x: 0, y: 1, z: 0))
    }

    private var camera: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(colors: [.white, .gray, .white], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.94, height: size * 0.61)
            RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.2))
                .frame(width: size * 0.94, height: size * 0.41)
            Circle()
                .fill(RadialGradient(colors: [.black, Color(red: 0.13, green: 0.29, blue: 0.47), .black],
                                     center: .center, startRadius: 1, endRadius: size * 0.23))
                .frame(width: size * 0.49)
                .overlay { Circle().strokeBorder(.white.opacity(0.65), lineWidth: 3) }
                .overlay {
                    Circle().fill(.white.opacity(0.72)).frame(width: size * 0.08)
                        .offset(x: -size * 0.08, y: -size * 0.08)
                }
            RoundedRectangle(cornerRadius: 2).fill(.white)
                .frame(width: size * 0.13, height: size * 0.07)
                .offset(x: size * 0.32, y: -size * 0.24)
        }
        .rotationEffect(.degrees(-6))
    }

    private var photographs: some View {
        ZStack {
            Rectangle().fill(.white)
                .frame(width: size * 0.73, height: size * 0.77)
                .rotationEffect(.degrees(12))
            Image(systemName: "sun.haze.fill")
                .font(.system(size: size * 0.38))
                .foregroundColor(.white)
                .frame(width: size * 0.68, height: size * 0.60)
                .background(LinearGradient(colors: [.blue, .orange], startPoint: .top, endPoint: .bottom))
                .padding(5)
                .padding(.bottom, 10)
                .background(.white)
                .shadow(color: .black.opacity(0.2), radius: 2)
                .rotationEffect(.degrees(-10))
        }
    }
}
