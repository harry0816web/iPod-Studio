import SwiftUI
import UIKit
import MediaPlayer
import AVFoundation
import UIKit.UIGestureRecognizerSubclass

final class DeckDisplay: ObservableObject {
    @Published private(set) var isDimmed = false
    @Published var isLocked = false
    @Published private(set) var volume = AVAudioSession.sharedInstance().outputVolume
    let volumeView = MPVolumeView()
    private var volumeObservation: NSKeyValueObservation?

    init() {
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            DispatchQueue.main.async { self?.volume = session.outputVolume }
        }
    }

    func adjustVolume(by step: Int) -> Bool {
        guard let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first, slider.isEnabled else { return false }
        let next = min(1, max(0, slider.value + Float(step) / 24))
        guard slider.value != next else { return true }
        slider.setValue(next, animated: false)
        slider.sendActions(for: .valueChanged)
        return true
    }

    private var isActive = false
    private var timer: Timer?

    func setActive(_ active: Bool) {
        isActive = active
        UIApplication.shared.isIdleTimerDisabled = active
        touch(isDown: false)
    }

    func touch(isDown: Bool) {
        timer?.invalidate()
        timer = nil
        if isDimmed { isDimmed = false }
        guard isActive, !isDown else { return }
        let delay = UserDefaults.standard.object(forKey: "backlightSeconds") as? Int ?? 10
        guard delay > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(delay), repeats: false) { [weak self] _ in
            self?.isDimmed = true
        }
    }
}

// Observe the whole window, including scroll views and the wheel, without claiming touches.
struct TouchMonitor: UIViewRepresentable {
    let display: DeckDisplay

    func makeUIView(context: Context) -> MonitorView {
        MonitorView(display: display)
    }

    func updateUIView(_ uiView: MonitorView, context: Context) {}

    final class MonitorView: UIView {
        private let observer: ActivityGesture
        private weak var observedWindow: UIWindow?

        init(display: DeckDisplay) {
            observer = ActivityGesture(display: display)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { return nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            observedWindow?.removeGestureRecognizer(observer)
            observedWindow = window
            window?.addGestureRecognizer(observer)
        }
    }

    private final class ActivityGesture: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private weak var display: DeckDisplay?
        private var activeTouches = Set<UITouch>()

        init(display: DeckDisplay) {
            self.display = display
            super.init(target: nil, action: nil)
            delegate = self
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            activeTouches.formUnion(touches)
            display?.touch(isDown: true)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            activeTouches.subtract(touches)
            if activeTouches.isEmpty {
                display?.touch(isDown: false)
                state = .failed
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            touchesEnded(touches, with: event)
        }

        override func reset() {
            if !activeTouches.isEmpty { display?.touch(isDown: false) }
            activeTouches.removeAll()
            super.reset()
        }

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

struct DeckLayout {
    let screenWidth: CGFloat
    let screenHeight: CGFloat
    let wheelDiameter: CGFloat
    let topPadding: CGFloat
    let bottomPadding: CGFloat

    // The parent measures the safe area, including the space left above the keyboard.
    init(size: CGSize) {
        let width = max(0, size.width)
        let height = max(0, size.height)
        screenWidth = width * 0.91
        let preferredScreenHeight = screenWidth * 0.75
        let preferredWheel = min(width * 0.69, height * 0.41)
        let space = height - preferredScreenHeight - preferredWheel
        if space >= width * 0.14 {
            screenHeight = preferredScreenHeight
            wheelDiameter = preferredWheel
            topPadding = space * 0.23
            bottomPadding = space * 0.39
        } else {
            // Keep the wheel reachable even when the keyboard takes up half the display.
            let margin = min(8, height / 3)
            let available = max(0, height - margin * 3)
            topPadding = margin
            bottomPadding = margin
            wheelDiameter = min(preferredWheel, available * 0.44)
            screenHeight = min(preferredScreenHeight, available - wheelDiameter)
        }
    }
}

struct ClassicCase: View {
    let graphite: Bool

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: Color(white: graphite ? 0.23 : 0.88), location: 0),
                .init(color: Color(white: graphite ? 0.32 : 0.92), location: 0.15),
                .init(color: Color(white: graphite ? 0.16 : 0.83), location: 0.55),
                .init(color: Color(white: graphite ? 0.11 : 0.75), location: 1)
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.16), location: 0),
                        .init(color: .white.opacity(0.18), location: 0.025),
                        .init(color: .clear, location: 0.09),
                        .init(color: .clear, location: 0.91),
                        .init(color: .black.opacity(0.15), location: 1)
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            .overlay {
                LinearGradient(colors: [.white.opacity(graphite ? 0.12 : 0.45), .clear, .black.opacity(0.12)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                Canvas { context, size in
                    var light = Path()
                    var dark = Path()
                    for y in stride(from: CGFloat(0), to: size.height, by: 2) {
                        light.move(to: CGPoint(x: 0, y: y))
                        light.addLine(to: CGPoint(x: size.width, y: y))
                        dark.move(to: CGPoint(x: 0, y: y + 1))
                        dark.addLine(to: CGPoint(x: size.width, y: y + 1))
                    }
                    context.stroke(light, with: .color(.white.opacity(0.07)), lineWidth: 0.4)
                    context.stroke(dark, with: .color(.black.opacity(0.04)), lineWidth: 0.4)
                }
            }
            .accessibilityHidden(true)
    }
}

struct HoldSwitch: View {
    @Binding var locked: Bool
    @GestureState private var offset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(locked ? Color.orange : Color(white: 0.32))
                .frame(width: 72, height: 17)
                .overlay { Capsule().strokeBorder(.black.opacity(0.45), lineWidth: 1) }
            Capsule()
                .fill(LinearGradient(colors: [.white, Color(white: 0.68)], startPoint: .top, endPoint: .bottom))
                .frame(width: 36, height: 17)
                .overlay {
                    HStack(spacing: 3) {
                        ForEach(0..<5, id: \.self) { _ in
                            Rectangle().fill(.black.opacity(0.25)).frame(width: 1, height: 9)
                        }
                    }
                }
                .offset(x: min(36, max(0, (locked ? 36 : 0) + offset)))
                .shadow(color: .black.opacity(0.4), radius: 1, y: 1)
        }
        .frame(width: 90, height: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 6)
            .updating($offset) { value, position, _ in position = value.translation.width }
            .onEnded { value in
                if abs(value.translation.width) > 15 { locked = value.translation.width > 0 }
            })
        .onTapGesture { locked.toggle() }
        .animation(.easeOut(duration: 0.14), value: locked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locked ? "解除鎖定" : "鎖定操作")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { locked.toggle() }
    }
}

struct SystemVolumeControl: UIViewRepresentable {
    let display: DeckDisplay

    func makeUIView(context: Context) -> MPVolumeView { display.volumeView }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
