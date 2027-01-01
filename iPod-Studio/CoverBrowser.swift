import SwiftUI
import UIKit

private typealias ViewState<Value> = SwiftUI.State<Value>

struct CoverBrowser: View {
    let spotify: SpotifyRemote
    let items: [SpotifyRemote.ContentItem]
    let selected: Int
    let select: (Int) -> Void
    let activate: () -> Void
    let showList: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragOffset: CGFloat = 0

    private var index: Int { min(max(selected, 0), items.count - 1) }

    var body: some View {
        if !items.isEmpty {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    let side = min(geometry.size.width * 0.39, geometry.size.height * 0.75)
                    let positions = max(0, index - 3)...min(items.count - 1, index + 3)
                    ZStack {
                        ForEach(positions, id: \.self) { position in
                            let item = items[position]
                            let distance = position - index
                            let front = distance == 0
                            let direction: CGFloat = distance < 0 ? -1 : 1
                            let offset = front ? 0 : direction * side * (0.79 + 0.31 * CGFloat(abs(distance) - 1))
                            Button {
                                if front { activate() }
                                else { select(position) }
                            } label: {
                                CoverArtwork(spotify: spotify, item: item)
                                    .id(item.id)
                                    .frame(width: side, height: side)
                                    .scaleEffect(front ? 1 : 0.88)
                                    .brightness(front ? 0 : -0.08)
                                    .rotation3DEffect(.degrees(front ? 0 : Double(direction) * -59),
                                                      axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                                    .shadow(color: .black.opacity(front ? 0.28 : 0.14), radius: 4, y: 3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.title)
                            .accessibilityAddTraits(front ? .isSelected : [])
                            .offset(x: offset + dragOffset, y: -side * 0.09)
                            .zIndex(Double(3 - abs(distance)))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .clipped()
                    .gesture(swipe)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: index)
                }
                caption(items[index])
            }
            .background(LinearGradient(
                colors: [Color(red: 0.89, green: 0.93, blue: 0.97), .white, Color(white: 0.91)],
                startPoint: .top, endPoint: .bottom
            ))
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dragOffset) { value, offset, _ in
                offset = min(36, max(-36, value.translation.width * 0.45))
            }
            .onEnded { value in
                let horizontal = value.translation.width
                guard abs(horizontal) > 18, abs(horizontal) > abs(value.translation.height) else { return }
                let travel = max(abs(horizontal), abs(value.predictedEndTranslation.width))
                let steps = min(5, max(1, Int(travel / 90)))
                let next = index + (horizontal < 0 ? steps : -steps)
                select(max(0, min(items.count - 1, next)))
            }
    }

    private func caption(_ item: SpotifyRemote.ContentItem) -> some View {
        HStack(spacing: 4) {
            Button(action: showList) {
                Image(systemName: "list.bullet").frame(width: 34, height: 40)
            }
            .accessibilityLabel("切換成清單")
            VStack(spacing: 2) {
                ScrollingTitle(text: item.title, font: .system(size: 15, weight: .bold))
                Text(item.isContainer ? "播放清單" : item.canSelect ? item.subtitle : "無法播放")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Text("\(index + 1)/\(items.count)")
                .font(.caption2.monospacedDigit())
                .frame(minWidth: 34)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
        .buttonStyle(.plain)
    }
}

private struct CoverArtwork: View {
    let spotify: SpotifyRemote
    let item: SpotifyRemote.ContentItem
    @ViewState private var image: UIImage?

    private var artwork: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.49, green: 0.65, blue: 0.8), Color(red: 0.13, green: 0.23, blue: 0.38)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: item.isContainer ? "music.note.list" : "music.note")
                    .font(.largeTitle)
                    .foregroundColor(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay { Rectangle().strokeBorder(.black.opacity(0.16), lineWidth: 0.5) }
    }

    var body: some View {
        artwork
            .overlay {
                GeometryReader { geometry in
                    artwork
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(x: 1, y: -1)
                        .mask(LinearGradient(colors: [.black.opacity(0.24), .clear],
                                             startPoint: .top, endPoint: .init(x: 0.5, y: 0.26)))
                        .offset(y: geometry.size.height)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .task(id: item.coverURL) {
                if let url = item.coverURL {
                    let loaded = await spotify.loadCover(at: url)
                    if !Task.isCancelled { image = loaded }
                } else {
                    spotify.fetchCover(for: item) { image = $0 }
                }
            }
    }
}

// Delay the first scroll so changing selections never animates the previous title.
struct ScrollingTitle: View {
    let text: String
    let font: Font
    var centered = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var textWidth: CGFloat = 0
    @ViewState private var offset: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            let overflow = max(0, textWidth - geometry.size.width)
            Text(text)
                .font(font)
                .lineLimit(1)
                .fixedSize()
                .background {
                    GeometryReader { label in
                        Color.clear
                            .onAppear { textWidth = label.size.width }
                            .onChange(of: label.size.width) { textWidth = $0 }
                    }
                }
                .offset(x: reduceMotion || overflow == 0 ? 0 : -offset)
                .frame(width: geometry.size.width, alignment: overflow == 0 && centered ? .center : .leading)
                .clipped()
                .task(id: reduceMotion ? 0 : overflow) {
                    offset = 0
                    guard !reduceMotion, overflow > 1 else { return }
                    let duration = Double(overflow) / 32
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard !Task.isCancelled else { return }
                        withAnimation(.linear(duration: duration)) { offset = overflow }
                        try? await Task.sleep(nanoseconds: UInt64((duration + 1.6) * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        offset = 0
                    }
                }
        }
        .frame(height: 20)
        .id(text)
    }
}
