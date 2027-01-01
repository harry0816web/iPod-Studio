import SwiftUI

@main
struct iPodSimApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var spotify = SpotifyRemote()

    var body: some Scene {
        WindowGroup {
            DeckView(spotify: spotify)
                .statusBar(hidden: true)
                .preferredColorScheme(.dark)
                .onOpenURL { spotify.handleAuthorization($0) }
                .onAppear {
                    if scenePhase == .active { spotify.activate() }
                }
                .onChange(of: scenePhase) { phase in
                    switch phase {
                    case .active: spotify.activate()
                    case .background: spotify.enterBackground()
                    default: break
                    }
                }
        }
    }
}
