import Photos
import SwiftUI
import UIKit

private typealias ViewState<Value> = SwiftUI.State<Value>

final class PhotoBrowser: ObservableObject {
    @Published private(set) var access: PHAuthorizationStatus = .notDetermined
    @Published private(set) var assets: PHFetchResult<PHAsset>?
    @Published var isPlaying = false

    var count: Int { assets?.count ?? 0 }

    func asset(at index: Int) -> PHAsset? {
        guard let assets, index >= 0, index < assets.count else { return nil }
        return assets.object(at: index)
    }

    @MainActor
    func refresh(router: DeckRouter) async {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard !Task.isCancelled, router.current.isPhotoBrowser else { return }
        guard (status == .authorized || status == .limited), let album = CaptureAlbum.find() else {
            closeAlbum()
            access = status
            if router.current == .photo { router.pop() }
            return
        }

        access = status
        let previous = asset(at: router.selectedIndex(for: .photoGrid))
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let result = PHAsset.fetchAssets(in: album, options: options)
        assets = result
        if let previous {
            let index = result.index(of: previous)
            if index != NSNotFound { router.setSelectedIndex(index, for: .photoGrid) }
        }
        router.moveSelection(by: 0, count: count, for: .photoGrid)
        if count < 2 { isPlaying = false }
        if count == 0 && router.current == .photo { router.pop() }
    }

    func closeAlbum() {
        isPlaying = false
        assets = nil
        access = .notDetermined
    }

    func toggleSlideshow(router: DeckRouter) {
        guard count > 1 else { return }
        if !isPlaying && router.selectedIndex(for: .photoGrid) == count - 1 {
            router.setSelectedIndex(0, for: .photoGrid)
        }
        isPlaying.toggle()
    }

    func advance(router: DeckRouter) {
        guard isPlaying, router.current == .photo else { return }
        let index = router.moveSelection(by: 1, count: count, for: .photoGrid)
        if index == count - 1 { isPlaying = false }
    }
}

struct AlbumAccessView: View {
    let access: PHAuthorizationStatus
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 10) {
            if access == .notDetermined {
                ProgressView()
            } else if access == .authorized {
                Text("拍下第一張照片後，這裡會顯示 iPod-Sim 相簿。")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            } else {
                Text(access == .limited ? "找不到 iPod-Sim 相簿。請先拍照，或檢查照片權限。" : "請允許讀取照片，才能瀏覽 iPod-Sim 相簿。")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                Button(access == .limited ? "管理照片權限" : "前往設定") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
    }
}

struct PhotoGrid: View {
    @ObservedObject var browser: PhotoBrowser
    @ObservedObject var router: DeckRouter
    let accent: Color
    @Environment(\.displayScale) private var scale

    var body: some View {
        let index = router.selectedIndex(for: .photoGrid)
        if browser.assets == nil {
            AlbumAccessView(access: browser.access)
        } else if browser.count == 0 {
            Text("這個相簿沒有可瀏覽的照片。").font(.subheadline)
        } else {
            GeometryReader { geometry in
                let side = (geometry.size.width - 32) / 3
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(0..<browser.count, id: \.self) { position in
                                if let asset = browser.asset(at: position) {
                                    Button {
                                        router.setSelectedIndex(position, for: .photoGrid)
                                        router.push(.photo)
                                    } label: {
                                        PhotoImage(asset: asset, size: CGSize(width: side * scale, height: side * scale), thumbnail: true)
                                            .frame(width: side, height: side)
                                            .clipped()
                                            .overlay {
                                                if position == index {
                                                    Rectangle().strokeBorder(accent, lineWidth: 4)
                                                }
                                            }
                                    }
                                    .id(position)
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("第 \(position + 1) 張照片")
                                    .accessibilityAddTraits(position == index ? .isSelected : [])
                                }
                            }
                        }
                        .padding(10)
                    }
                    .onAppear { proxy.scrollTo(index) }
                    .onChange(of: index) { proxy.scrollTo($0) }
                }
            }
        }
    }
}

struct PhotoViewer: View {
    @ObservedObject var browser: PhotoBrowser
    @ObservedObject var router: DeckRouter
    @Environment(\.displayScale) private var scale
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let index = router.selectedIndex(for: .photoGrid)
        VStack(spacing: 0) {
            GeometryReader { geometry in
                if let asset = browser.asset(at: index) {
                    PhotoImage(asset: asset, size: CGSize(width: geometry.size.width * scale, height: geometry.size.height * scale), thumbnail: false)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .id(asset.localIdentifier)
                }
            }
            HStack {
                Text("\(index + 1) / \(browser.count)").monospacedDigit()
                Spacer()
                if browser.count > 1 {
                    Button {
                        browser.toggleSlideshow(router: router)
                    } label: {
                        Label(browser.isPlaying ? "暫停" : "幻燈片", systemImage: browser.isPlaying ? "pause.fill" : "play.fill")
                    }
                }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(height: 38)
        }
        .foregroundColor(.white)
        .background(Color.black)
        .task(id: browser.isPlaying && phase == .active) {
            guard browser.isPlaying, phase == .active else { return }
            while !Task.isCancelled && browser.isPlaying {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                browser.advance(router: router)
            }
        }
    }
}

private struct PhotoImage: View {
    let asset: PHAsset
    let size: CGSize
    let thumbnail: Bool
    @ViewState private var image: UIImage?
    @ViewState private var unavailable = false
    @ViewState private var request: PHImageRequestID?
    @ViewState private var generation: UUID?

    var body: some View {
        ZStack {
            Color.black.opacity(0.08)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: thumbnail ? .fill : .fit)
            } else if unavailable {
                if thumbnail {
                    Image(systemName: "photo")
                } else {
                    Text("本機無法讀取這張照片").font(.subheadline)
                }
            } else {
                ProgressView()
            }
        }
        .onAppear(perform: load)
        .onChange(of: asset.localIdentifier) { _ in load() }
        .onDisappear(perform: cancel)
    }

    private func load() {
        cancel()
        unavailable = false
        let token = UUID()
        generation = token
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = thumbnail ? .fastFormat : .opportunistic
        options.resizeMode = .fast
        let manager = PHImageManager.default()
        request = manager.requestImage(for: asset, targetSize: size, contentMode: thumbnail ? .aspectFill : .aspectFit, options: options) { result, info in
            let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
            DispatchQueue.main.async {
                guard generation == token else { return }
                if let result { image = result }
                if image == nil && (!degraded || info?[PHImageResultIsInCloudKey] as? Bool == true) {
                    unavailable = true
                }
            }
        }
    }

    private func cancel() {
        generation = nil
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
        image = nil
    }
}
