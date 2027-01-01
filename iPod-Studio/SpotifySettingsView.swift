import SwiftUI

// Use the property wrapper on both the iOS 15 and iOS 27 SDKs.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct SpotifySettingsView: View {
    @ObservedObject var spotify: SpotifyRemote
    @Binding var flattenContainers: Bool
    let accent: Color
    @ViewState private var clientID = ""
    @ViewState private var playlist = ""
    @FocusState private var focusedField: Field?

    private enum Field {
        case clientID
        case playlist
    }

    private var cleanClientID: String {
        clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isClientIDValid: Bool {
        cleanClientID.count == 32 && cleanClientID.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    private var hasPlaylist: Bool {
        !playlist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var playlistURI: String? { SpotifyPlaylist.uri(from: playlist) }

    private var hasChanges: Bool {
        cleanClientID != spotify.clientID ||
            (playlistURI ?? "") != spotify.playlistURI ||
            (hasPlaylist && playlistURI == nil)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Spotify Client ID").font(.subheadline.weight(.semibold))
                    TextField("貼上 Client ID", text: $clientID)
                        .focused($focusedField, equals: .clientID)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Spotify Client ID")

                    if !cleanClientID.isEmpty && !isClientIDValid {
                        Text("Client ID 必須是 32 位十六進位字元。")
                            .font(.caption)
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("Spotify 歌單連結").font(.subheadline.weight(.semibold))
                    TextField("貼上歌單連結", text: $playlist)
                        .focused($focusedField, equals: .playlist)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Spotify 歌單連結")

                    if hasPlaylist && playlistURI == nil {
                        Text("請輸入 open.spotify.com 的歌單網址或 spotify:playlist: URI。")
                            .font(.caption)
                    }
                }

                HStack {
                    Button("儲存") {
                        spotify.save(clientID: cleanClientID, playlistURI: playlistURI ?? "")
                        playlist = spotify.playlistURI
                        clientID = spotify.clientID
                        focusedField = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isClientIDValid || (hasPlaylist && playlistURI == nil) || !hasChanges)

                    Button(spotify.canRecoverOffline ? "離線恢復" : spotify.hasSavedToken ? "重新授權" : "授權 Spotify") {
                        focusedField = nil
                        spotify.authorizeSpotify()
                    }
                    .buttonStyle(.bordered)
                    .disabled(spotify.clientID.isEmpty || spotify.isConnecting || spotify.isAuthorizing || hasChanges)
                }

                Divider()

                settingValue("Redirect URI", SpotifyRemote.redirectURL.absoluteString)
                settingValue("Bundle ID", Bundle.main.bundleIdentifier ?? "app.ipod-sim.studio")

                Toggle("攤平推薦清單", isOn: $flattenContainers)
                    .font(.subheadline.weight(.semibold))

                Divider()

                VStack(alignment: .leading, spacing: 7) {
                    Text("Spotify 診斷")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(spotify.connectionStatus)
                    Text(spotify.authorizationRejected ? "目前的 Spotify 授權遭拒" :
                        spotify.hasSavedToken ? "已儲存 Spotify 權杖" : "尚未儲存 Spotify 權杖")
                    if spotify.isConnected { Text(spotify.connectivityStatus) }
                    if let callback = spotify.callbackDiagnostic {
                        Text("上次授權回傳").fontWeight(.semibold)
                        Text(verbatim: callback).textSelection(.enabled)
                    }
                    if let diagnostic = spotify.connectionDiagnostic {
                        Text("最近連線結果").fontWeight(.semibold)
                        Text(verbatim: diagnostic).textSelection(.enabled)
                    }
                    if let message = spotify.message, message != spotify.connectionDiagnostic {
                        Text(message).textSelection(.enabled)
                    }
                    if let detail = spotify.authorizationDetail {
                        Text(verbatim: detail).textSelection(.enabled)
                    }
                    if let diagnostic = spotify.contentDiagnostic { Text(diagnostic).textSelection(.enabled) }
                }
                .font(.footnote)
            }
            .padding(15)
        }
        .tint(accent)
        .onAppear {
            clientID = spotify.clientID
            playlist = spotify.playlistURI
        }
    }

    private func settingValue(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
        }
    }
}
