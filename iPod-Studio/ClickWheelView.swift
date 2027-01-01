import SwiftUI
import UIKit

// Use the property wrapper on both the iOS 15 and iOS 27 SDKs.
private typealias ViewState<Value> = SwiftUI.State<Value>

private enum WheelSegment: Equatable {
    case top
    case left
    case right
    case bottom
}

private final class ClickWheelHaptics: ObservableObject {
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let impactGenerator = UIImpactFeedbackGenerator(style: .light)

    func prepare() {
        runOnMain {
            self.selectionGenerator.prepare()
            self.impactGenerator.prepare()
        }
    }

    func selectionChanged() {
        runOnMain {
            self.selectionGenerator.selectionChanged()
            self.selectionGenerator.prepare()
        }
    }

    func lightImpact() {
        runOnMain {
            self.impactGenerator.impactOccurred()
            self.impactGenerator.prepare()
        }
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}

struct ClickWheelView: View {
    var menuLabel: String = "MENU"
    var centerAccessibilityLabel: String = "確認"
    var menuAccessibilityLabel: String = "MENU 返回"
    var previousAccessibilityLabel: String = "上一首"
    var nextAccessibilityLabel: String = "下一首"
    var playPauseAccessibilityLabel: String = "播放或暫停"
    var wheelAccessibilityLabel: String = "Click Wheel 轉盤"
    var wheelAccessibilityValue: String = ""
    var isRotationEnabled: Bool = true
    var isCenterEnabled: Bool = true
    var diameter: CGFloat = 236
    var graphite = false
    var stepAngleDegrees: Double = 20

    var onRotateStep: (Int) -> Void
    var onRotateStart: (() -> Void)? = nil
    var onRotateEnd: (() -> Void)? = nil
    var onRotateCancel: (() -> Void)? = nil
    var onCenterTap: () -> Void
    var onCenterHold: (() -> Void)? = nil
    var centerHoldLabel = "更多選項"
    var onSeekHold: ((Int) -> Void)? = nil
    var onStandby: (() -> Void)? = nil
    var accelerates = false
    var onMenuTap: () -> Void
    var onMenuHold: () -> Void
    var onPreviousTap: () -> Void
    var onNextTap: () -> Void
    var onPlayPauseTap: () -> Void

    @ViewState private var isTrackingRing = false
    @ViewState private var isRotating = false
    @ViewState private var activeSegment: WheelSegment?
    @ViewState private var pressedSegment: WheelSegment?
    @ViewState private var lastAngle: Double?
    @ViewState private var accumulatedAngle: Double = 0
    @ViewState private var totalAbsAngle: Double = 0
    @ViewState private var exceededTapDistance = false
    @ViewState private var ringGestureID: UUID?
    @ViewState private var didTriggerHold = false
    @ViewState private var lastTime: Date?
    @ViewState private var speed: Double = 0
    @AppStorage("wheelHaptics") private var feedbackEnabled = true
    @GestureState private var ringGestureIsActive = false
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var haptics = ClickWheelHaptics()

    private var wheelInk: Color { Color(white: graphite ? 0.91 : 0.23) }
    private var wheelHighlight: Color { Color(white: graphite ? 0.34 : 0.90) }
    private var wheelMid: Color { Color(white: graphite ? 0.2 : 0.81) }
    private var wheelShadow: Color { Color(white: graphite ? 0.10 : 0.72) }
    private let accent = Color(red: 0.18, green: 0.46, blue: 0.78)

    private var outerRadius: CGFloat { diameter / 2 }
    private var centerButtonDiameter: CGFloat { diameter * 0.355 }
    private var centerButtonRadius: CGFloat { centerButtonDiameter / 2 }
    private var stepAngleRadians: Double { max(stepAngleDegrees, 5) * .pi / 180.0 }
    private var rotationActivationAngleRadians: Double { 8.0 * .pi / 180.0 }
    private var rotationActivationDistance: CGFloat { 8 }
    private var maximumTapDistance: CGFloat { 10 }
    private var holdID: UUID? {
        guard !didTriggerHold, let pressedSegment else { return nil }
        switch pressedSegment {
        case .top: return ringGestureID
        case .bottom: return onStandby == nil ? nil : ringGestureID
        case .left, .right: return onSeekHold == nil ? nil : ringGestureID
        }
    }

    var body: some View {
        ZStack {
            outerRingVisual
                .contentShape(Circle())
                .gesture(ringDragGesture)
                .accessibilityRepresentation {
                    accessibilityControls
                }

            centerButton
        }
        .frame(width: diameter, height: diameter)
        .onAppear {
            haptics.prepare()
        }
        .task(id: holdID) {
            guard let id = holdID, let segment = pressedSegment else { return }
            let delay: UInt64 = segment == .bottom ? 1_000_000_000 : 550_000_000
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, holdID == id, ringGestureIsActive else { return }
            if feedbackEnabled { haptics.lightImpact() }
            if segment == .left || segment == .right {
                while !Task.isCancelled && pressedSegment == segment && ringGestureID == id && ringGestureIsActive {
                    exceededTapDistance = true
                    onSeekHold?(segment == .left ? -1 : 1)
                    try? await Task.sleep(nanoseconds: 350_000_000)
                }
            } else {
                didTriggerHold = true
                if segment == .top { onMenuHold() } else { onStandby?() }
            }
        }
        .onChange(of: ringGestureIsActive) { isActive in
            guard !isActive, let ringGestureID else { return }
            // A canceled drag resets GestureState without calling onEnded.
            DispatchQueue.main.async {
                if self.ringGestureID == ringGestureID {
                    cancelRingTracking()
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { cancelRingTracking() }
        }
        .onDisappear(perform: cancelRingTracking)
    }

    private var outerRingVisual: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: graphite ? [Color(white: 0.20), Color(white: 0.13), Color(white: 0.08)] :
                        [Color(white: 0.98), Color(white: 0.94), Color(white: 0.91)],
                    startPoint: .top, endPoint: .bottom
                ))
                .overlay {
                    Circle().strokeBorder(LinearGradient(
                        colors: [.black.opacity(0.42), .black.opacity(0.12), .white.opacity(0.8)],
                        startPoint: .top, endPoint: .bottom
                    ), lineWidth: 1.2)
                }
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: -1)
                .shadow(color: .white.opacity(0.5), radius: 1, y: 1)

            if isRotating && isRotationEnabled, let lastAngle {
                Circle().fill(wheelInk.opacity(0.3))
                    .frame(width: 5, height: 5)
                    .offset(x: outerRadius * 0.94)
                    .rotationEffect(.radians(lastAngle))
            }

            // Directional button highlight
            if let pressedSegment = pressedSegment {
                segmentHighlight(for: pressedSegment)
            }

            // Subtle inner groove surrounding the center button
            Circle()
                .stroke(Color.black.opacity(0.22), lineWidth: 0.8)
                .frame(width: centerButtonDiameter + 2, height: centerButtonDiameter + 2)

            // Four cardinal labels
            wheelLabels
        }
        .accessibilityHidden(true)
    }

    private func segmentHighlight(for segment: WheelSegment) -> some View {
        let offsetDistance = (outerRadius + centerButtonRadius) / 2
        let offset: CGSize
        switch segment {
        case .top:
            offset = CGSize(width: 0, height: -offsetDistance)
        case .bottom:
            offset = CGSize(width: 0, height: offsetDistance)
        case .left:
            offset = CGSize(width: -offsetDistance, height: 0)
        case .right:
            offset = CGSize(width: offsetDistance, height: 0)
        }

        return Circle()
            .fill(graphite ? Color.white.opacity(0.12) : Color.black.opacity(0.1))
            .frame(width: diameter * 0.24, height: diameter * 0.24)
            .offset(offset)
    }

    private var wheelLabels: some View {
        let inset = diameter * 0.055
        let iconSize = max(14, diameter * 0.065)
        let menuFontSize = max(12, diameter * 0.056)

        return ZStack {
            // Top: MENU
            VStack {
                Text(menuLabel)
                    .font(.system(size: menuFontSize, weight: .semibold))
                    .tracking(0.4)
                    .foregroundColor(labelColor(for: .top))
                    .padding(.top, inset)
                Spacer()
            }

            // Bottom: Play / Pause
            VStack {
                Spacer()
                Image(systemName: "playpause.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundColor(labelColor(for: .bottom))
                    .padding(.bottom, inset)
            }

            // Left: Previous
            HStack {
                Image(systemName: "backward.end.alt.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundColor(labelColor(for: .left))
                    .padding(.leading, inset)
                Spacer()
            }

            // Right: Next
            HStack {
                Spacer()
                Image(systemName: "forward.end.alt.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundColor(labelColor(for: .right))
                    .padding(.trailing, inset)
            }
        }
    }

    private func labelColor(for segment: WheelSegment) -> Color {
        if pressedSegment == segment {
            return wheelInk
        }
        return wheelInk.opacity(0.74)
    }

    @ViewBuilder
    private var centerButton: some View {
        if let onCenterHold {
            centerControl
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.55).onEnded { _ in
                    if feedbackEnabled { haptics.lightImpact() }
                    onCenterHold()
                })
                .accessibilityAction(named: Text(centerHoldLabel)) { onCenterHold() }
        } else {
            centerControl
        }
    }

    private var centerControl: some View {
        Button {
            if feedbackEnabled { haptics.lightImpact() }
            onCenterTap()
        } label: {
            Color.clear
                .contentShape(Circle())
            .frame(width: centerButtonDiameter, height: centerButtonDiameter)
        }
        .buttonStyle(CenterButtonStyle(
            diameter: centerButtonDiameter,
            highlightColor: wheelHighlight,
            midColor: wheelMid,
            shadowColor: wheelShadow,
            accentColor: accent
        ))
        .disabled(!isCenterEnabled)
        .accessibilityLabel(centerAccessibilityLabel)
    }

    private var accessibilityControls: some View {
        VStack {
            if isRotationEnabled {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(wheelAccessibilityLabel)
                    .accessibilityValue(wheelAccessibilityValue)
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment:
                            onRotateStart?()
                            if feedbackEnabled { haptics.selectionChanged() }
                            onRotateStep(1)
                            onRotateEnd?()
                        case .decrement:
                            onRotateStart?()
                            if feedbackEnabled { haptics.selectionChanged() }
                            onRotateStep(-1)
                            onRotateEnd?()
                        @unknown default:
                            break
                        }
                    }
            }

            Button(menuAccessibilityLabel) {
                if feedbackEnabled { haptics.lightImpact() }
                onMenuTap()
            }
            .accessibilityAction(named: Text("回主選單")) {
                if feedbackEnabled { haptics.lightImpact() }
                onMenuHold()
            }
            Button(previousAccessibilityLabel) {
                if feedbackEnabled { haptics.lightImpact() }
                onPreviousTap()
            }
            Button(nextAccessibilityLabel) {
                if feedbackEnabled { haptics.lightImpact() }
                onNextTap()
            }
            Button(playPauseAccessibilityLabel) {
                if feedbackEnabled { haptics.lightImpact() }
                onPlayPauseTap()
            }
            if let onStandby { Button("待機", action: onStandby) }
        }
    }

    private var ringDragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($ringGestureIsActive) { _, isActive, _ in
                isActive = true
            }
            .onChanged { value in
                handleRingChanged(value)
            }
            .onEnded { value in
                handleRingEnded(value)
            }
    }

    private func handleRingChanged(_ value: DragGesture.Value) {
        guard !didTriggerHold else { return }
        let center = CGPoint(x: outerRadius, y: outerRadius)
        let currentDX = value.location.x - center.x
        let currentDY = value.location.y - center.y
        let currentDistance = hypot(currentDX, currentDY)
        let dragDistance = hypot(value.translation.width, value.translation.height)

        if !isTrackingRing {
            let startDX = value.startLocation.x - center.x
            let startDY = value.startLocation.y - center.y
            let startDistance = hypot(startDX, startDY)

            guard startDistance >= centerButtonRadius && startDistance <= outerRadius + 10 else {
                return
            }

            let startAngle = atan2(startDY, startDX)
            let segment = segment(forAngle: startAngle)
            isTrackingRing = true
            ringGestureID = UUID()
            isRotating = false
            activeSegment = segment
            pressedSegment = segment
            lastAngle = startAngle
            lastTime = value.time
            speed = 0
            accumulatedAngle = 0
            totalAbsAngle = 0
            haptics.prepare()
        }

        if dragDistance > maximumTapDistance {
            exceededTapDistance = true
        }

        // Ignore noisy angle jumps near the exact center of the wheel.
        if currentDistance < centerButtonRadius * 0.55 {
            if !isRotating {
                pressedSegment = nil
            }
            lastAngle = nil
            accumulatedAngle = 0
            totalAbsAngle = 0
            return
        }

        let currentAngle = atan2(currentDY, currentDX)
        if let previousAngle = lastAngle {
            let delta = normalizedAngleDelta(from: previousAngle, to: currentAngle)
            if isRotationEnabled {
                if let lastTime {
                    let interval = max(0.008, value.time.timeIntervalSince(lastTime))
                    speed = speed * 0.65 + abs(delta) / interval * 0.35
                }
                lastTime = value.time
                totalAbsAngle += abs(delta)
                accumulatedAngle += delta

                if !isRotating {
                    let crossedAngleThreshold = totalAbsAngle >= rotationActivationAngleRadians && dragDistance >= rotationActivationDistance
                    let crossedLargeAngle = totalAbsAngle >= (rotationActivationAngleRadians * 1.4)
                    if crossedAngleThreshold || crossedLargeAngle {
                        isRotating = true
                        pressedSegment = nil
                        onRotateStart?()
                    }
                }

                if isRotating {
                    let step = stepAngleRadians
                    // A complete turn can land just below a detent after summing angle deltas.
                    let turns = accumulatedAngle / step
                    let nearest = turns.rounded()
                    let ticks = Int(abs(turns - nearest) < 1e-8 ? nearest : turns)
                    if ticks != 0 {
                        accumulatedAngle -= Double(ticks) * step
                        let multiplier = accelerates ? (speed > 9 ? 4 : speed > 5 ? 2 : 1) : 1
                        if feedbackEnabled { haptics.selectionChanged() }
                        onRotateStep(ticks * multiplier)
                    }
                }
            }
        }
        lastAngle = currentAngle

        if !isRotating {
            if !exceededTapDistance, segment(forAngle: currentAngle) == activeSegment,
               currentDistance >= centerButtonRadius * 0.85 && currentDistance <= outerRadius + 12 {
                pressedSegment = activeSegment
            } else {
                pressedSegment = nil
            }
        }
    }

    private func handleRingEnded(_ value: DragGesture.Value) {
        guard isTrackingRing else { return }
        if didTriggerHold {
            resetRingTracking()
            return
        }
        handleRingChanged(value)
        let wasRotating = isRotating
        let targetSegment = activeSegment
        let shortTap = !exceededTapDistance

        let center = CGPoint(x: outerRadius, y: outerRadius)
        let endX = value.location.x - center.x
        let endY = value.location.y - center.y
        let endDistance = hypot(endX, endY)
        let releasedOnRing = endDistance >= centerButtonRadius * 0.85 && endDistance <= outerRadius + 12
        let endSegment = segment(forAngle: atan2(endY, endX))

        resetRingTracking()

        if wasRotating {
            onRotateEnd?()
            return
        }

        guard shortTap, releasedOnRing, let segment = targetSegment, endSegment == segment else { return }

        if feedbackEnabled { haptics.lightImpact() }
        switch segment {
        case .top:
            onMenuTap()
        case .left:
            onPreviousTap()
        case .right:
            onNextTap()
        case .bottom:
            onPlayPauseTap()
        }
    }

    private func cancelRingTracking() {
        guard isTrackingRing else { return }
        let wasRotating = isRotating
        resetRingTracking()
        if wasRotating { onRotateCancel?() }
    }

    private func resetRingTracking() {
        isTrackingRing = false
        isRotating = false
        activeSegment = nil
        pressedSegment = nil
        lastAngle = nil
        lastTime = nil
        speed = 0
        accumulatedAngle = 0
        totalAbsAngle = 0
        exceededTapDistance = false
        ringGestureID = nil
        didTriggerHold = false
    }

    private func normalizedAngleDelta(from previous: Double, to current: Double) -> Double {
        var delta = current - previous
        while delta > .pi {
            delta -= 2 * .pi
        }
        while delta < -.pi {
            delta += 2 * .pi
        }
        return delta
    }

    private func segment(forAngle angle: Double) -> WheelSegment {
        if angle >= -.pi / 4 && angle < .pi / 4 {
            return .right
        } else if angle >= .pi / 4 && angle < 3 * .pi / 4 {
            return .bottom
        } else if angle >= -3 * .pi / 4 && angle < -.pi / 4 {
            return .top
        } else {
            return .left
        }
    }
}

private struct CenterButtonStyle: ButtonStyle {
    let diameter: CGFloat
    let highlightColor: Color
    let midColor: Color
    let shadowColor: Color
    let accentColor: Color

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed

        return configuration.label
            .background(
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                gradient: Gradient(colors: isPressed
                                    ? [shadowColor, midColor, highlightColor]
                                    : [highlightColor, midColor, shadowColor]
                                ),
                                center: isPressed ? .bottomTrailing : .topLeading,
                                startRadius: max(2, diameter * 0.05),
                                endRadius: max(30, diameter)
                            )
                        )

                    if isPressed {
                        Circle()
                            .fill(accentColor.opacity(0.18))
                    }
                }
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: isPressed
                                ? [.black.opacity(0.35), .white.opacity(0.5)]
                                : [.white.opacity(0.85), .black.opacity(0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .scaleEffect(isPressed ? 0.95 : 1.0)
            .shadow(
                color: .black.opacity(isPressed ? 0.16 : 0.08),
                radius: 1,
                x: 0,
                y: isPressed ? 1 : 0
            )
            .animation(.easeOut(duration: 0.08), value: isPressed)
    }
}
