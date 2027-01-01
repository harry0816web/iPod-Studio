import Foundation

enum DeckRoute: Hashable {
    case mainMenu
    case musicMenu
    case savedPlaylists
    case contentList(levelIndex: Int)
    case nowPlaying
    case camera
    case photoGrid
    case photo
    case settings

    var isPhotoBrowser: Bool {
        self == .photoGrid || self == .photo
    }
}

enum NowPlayingWheelMode: String {
    case volume = "音量"
    case scrub = "進度"
    case shuffle = "隨機播放"
    case rating = "評分"

    func next(canSeek: Bool, canShuffle: Bool, canRate: Bool) -> Self {
        if self == .volume && canSeek { return .scrub }
        if (self == .volume || self == .scrub) && canShuffle { return .shuffle }
        if self != .rating && canRate { return .rating }
        return .volume
    }
}

enum NavigationDirection: Equatable {
    case push
    case pop
}

final class DeckRouter: ObservableObject {
    @Published private(set) var stack: [DeckRoute]
    @Published private(set) var selectedIndexByRoute: [DeckRoute: Int]
    @Published private(set) var lastDirection: NavigationDirection = .push

    init(
        initialStack: [DeckRoute] = [.mainMenu],
        selectedIndexByRoute: [DeckRoute: Int] = [:]
    ) {
        self.stack = initialStack.isEmpty ? [.mainMenu] : initialStack
        self.selectedIndexByRoute = selectedIndexByRoute
    }

    var current: DeckRoute {
        stack.last ?? .mainMenu
    }

    var canPop: Bool {
        stack.count > 1
    }

    func push(_ route: DeckRoute) {
        guard current != route else { return }
        lastDirection = .push
        stack.append(route)
    }

    func showNowPlaying() {
        guard current != .nowPlaying else { return }
        if let index = stack.lastIndex(of: .nowPlaying) {
            lastDirection = .pop
            stack.removeSubrange((index + 1)...)
        } else {
            push(.nowPlaying)
        }
    }

    func pop() {
        guard stack.count > 1 else { return }
        lastDirection = .pop
        stack.removeLast()
    }

    func popToRoot() {
        guard stack.count > 1 else { return }
        lastDirection = .pop
        stack = [.mainMenu]
    }

    func replaceTop(with route: DeckRoute) {
        lastDirection = .push
        if stack.isEmpty {
            stack = [route]
        } else {
            stack[stack.count - 1] = route
        }
    }

    /// Removes any `.contentList(levelIndex:)` routes whose index is no longer valid
    /// after Spotify disconnects or resets `contentLevels`.
    func popContentLevels(keepingCount: Int) {
        let validCount = max(0, keepingCount)
        let originalTop = current

        let filteredStack = stack.filter { route in
            if case let .contentList(levelIndex) = route {
                return levelIndex >= 0 && levelIndex < validCount
            }
            return true
        }

        let nextStack = filteredStack.isEmpty ? [.mainMenu] : filteredStack
        let removedTop = nextStack.last != originalTop

        if nextStack != stack {
            if removedTop {
                lastDirection = .pop
            }
            stack = nextStack
        }

        let prunedSelections = selectedIndexByRoute.filter { route, _ in
            if case let .contentList(levelIndex) = route {
                return levelIndex >= 0 && levelIndex < validCount
            }
            return true
        }
        if prunedSelections.count != selectedIndexByRoute.count {
            selectedIndexByRoute = prunedSelections
        }
    }

    func selectedIndex(for route: DeckRoute) -> Int {
        selectedIndexByRoute[route] ?? 0
    }

    func setSelectedIndex(_ index: Int, for route: DeckRoute) {
        let clamped = max(0, index)
        if selectedIndexByRoute[route] != clamped {
            selectedIndexByRoute[route] = clamped
        }
    }

    @discardableResult
    func moveSelection(by delta: Int, count: Int, for route: DeckRoute) -> Int {
        let upperBound = max(count, 1) - 1
        let next = min(max(selectedIndex(for: route) + delta, 0), upperBound)
        if selectedIndexByRoute[route] != next {
            selectedIndexByRoute[route] = next
        }
        return next
    }
}
