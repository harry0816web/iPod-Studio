import SwiftUI
import UIKit

private typealias ViewState<Value> = SwiftUI.State<Value>

struct IPodScreenView<Content: View>: View {
    let title: String
    let connectionStatus: String
    let isConnected: Bool
    let isPaused: Bool?
    let route: DeckRoute
    let direction: NavigationDirection
    let canGoBack: Bool
    let screenColor: Color
    let ink: Color
    let onBack: () -> Void
    let isLocked: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if route != .camera && route != .photo { statusBar }

            ZStack(alignment: .topLeading) {
                content()
                    .id(route)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(screenTransition)
            }
            .clipped()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.19), value: route)
        }
        .foregroundColor(ink)
        .background(screenColor)
        .overlay {
            if !route.isPhotoBrowser && route != .camera {
                LCDTexture().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .environment(\.colorScheme, .light)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .padding(6)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(LinearGradient(
                    colors: [Color(white: 0.28), .white.opacity(0.6)],
                    startPoint: .top, endPoint: .bottom
                ), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.38), radius: 1.5, y: -1)
        .shadow(color: .white.opacity(0.7), radius: 1, y: 1)
    }

    private var screenTransition: AnyTransition {
        if reduceMotion { return .identity }
        let forward = direction == .push
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading),
            removal: .move(edge: forward ? .leading : .trailing)
        )
    }

    private var statusBar: some View {
        HStack(spacing: 5) {
            if isLocked {
                Image(systemName: "lock.fill").foregroundColor(.orange)
            } else if canGoBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .frame(width: 24, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
            if let isPaused {
                Image(systemName: isPaused ? "pause.fill" : "play.fill")
                    .foregroundColor(Color(red: 0.06, green: 0.35, blue: 0.65))
                    .accessibilityLabel(isPaused ? "已暫停" : "播放中")
            }
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            TimelineView(.everyMinute) { context in
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .fixedSize()
                    .accessibilityLabel("目前時間")
                    .accessibilityValue(Text(context.date, style: .time))
            }
            if !isConnected {
                Image(systemName: "link.badge.plus")
                    .accessibilityLabel(connectionStatus)
            }
            BatteryIndicator()
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background {
            LinearGradient(
                colors: [.white, Color(red: 0.87, green: 0.91, blue: 0.96), Color(red: 0.71, green: 0.77, blue: 0.84)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(ink.opacity(0.32)).frame(height: 1)
        }
    }
}

private struct BatteryIndicator: View {
    @ViewState private var level: Float = -1
    @ViewState private var enabledMonitoring = false
    @Environment(\.scenePhase) private var scenePhase

    private var percentage: String { "\(Int((level * 100).rounded()))%" }

    var body: some View {
        Group {
            if level >= 0 {
                HStack(spacing: 3) {
                    Text(percentage)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    batteryIcon
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("電池電量")
                .accessibilityValue(percentage)
            }
        }
        .onAppear {
            let device = UIDevice.current
            enabledMonitoring = !device.isBatteryMonitoringEnabled
            if enabledMonitoring { device.isBatteryMonitoringEnabled = true }
            level = device.batteryLevel
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            level = UIDevice.current.batteryLevel
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { level = UIDevice.current.batteryLevel }
        }
        .onDisappear {
            if enabledMonitoring { UIDevice.current.isBatteryMonitoringEnabled = false }
        }
    }

    private var batteryIcon: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                Color.white.opacity(0.7)
                LinearGradient(
                    colors: level < 0.2 ? [.orange, .red] : [Color(red: 0.64, green: 0.9, blue: 0.36), .green],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(width: 18 * CGFloat(level))
            }
            .frame(width: 18, height: 9)
            .padding(1)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(Color.gray, lineWidth: 1) }
            Rectangle().fill(Color.gray).frame(width: 2, height: 5)
        }
    }
}

private struct LCDTexture: View {
    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { context, size in
            var lines = Path()
            let pitch = 3 / scale
            for x in stride(from: CGFloat.zero, to: size.width, by: pitch) {
                lines.move(to: CGPoint(x: x, y: 0))
                lines.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: CGFloat.zero, to: size.height, by: pitch) {
                lines.move(to: CGPoint(x: 0, y: y))
                lines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(lines, with: .color(.black.opacity(0.045)), lineWidth: 1 / scale)
        }
    }
}
