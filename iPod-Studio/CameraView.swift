import AVFoundation
import SwiftUI
import UIKit

private typealias ViewState<Value> = SwiftUI.State<Value>

struct CameraView: View {
    @ObservedObject var controller: CameraController
    let grid: Bool
    let review: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var viewID = UUID()
    @ViewState private var focusPoint: CGPoint?
    @ViewState private var focusID = UUID()

    var body: some View {
        ZStack {
            Color.black
            if let session = controller.previewSession {
                GeometryReader { geometry in
                    let width = min(geometry.size.width, geometry.size.height * 0.75)
                    ZStack {
                        CameraPreview(session: session) { point, devicePoint in
                            controller.focus(at: devicePoint)
                            focusPoint = point
                            focusID = UUID()
                        }
                        .accessibilityHidden(true)
                        if grid { gridLines }
                        if let focusPoint {
                            Rectangle().stroke(Color.yellow, lineWidth: 1.5)
                                .frame(width: 36, height: 36)
                                .position(focusPoint)
                                .allowsHitTesting(false)
                        }
                        if let number = controller.countdown {
                            Text("\(number)").font(.system(size: 58, weight: .bold))
                                .foregroundColor(.white)
                                .shadow(radius: 6)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: width, height: geometry.size.height)
                    .frame(maxWidth: .infinity)
                    .task(id: focusID) {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        if !Task.isCancelled { focusPoint = nil }
                    }
                    .overlay { shutterOverlay }
                }
            }
            if !reduceMotion && controller.isFlashing {
                Color.white
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let issue = controller.issue {
                issueView(issue)
            } else if controller.isInterrupted {
                status("相機暫時無法使用。", busy: false)
            } else if controller.previewSession == nil {
                status("正在準備相機…", busy: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear { controller.appear(viewID: viewID, isBackground: scenePhase == .background) }
        .onDisappear { controller.disappear(viewID: viewID) }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active: controller.setForeground(true, viewID: viewID)
            case .background: controller.setForeground(false, viewID: viewID)
            default: break
            }
        }
    }

    private var gridLines: some View {
        Canvas { context, size in
            var path = Path()
            for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
                path.move(to: CGPoint(x: size.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                path.move(to: CGPoint(x: 0, y: size.height * fraction))
                path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
            }
            context.stroke(path, with: .color(.white.opacity(0.6)), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }

    private var shutterOverlay: some View {
        HStack {
            VStack(spacing: 10) {
                Button(action: controller.flip) {
                    Image(systemName: "camera.rotate").frame(width: 44, height: 44)
                }
                .disabled(!controller.canFlip || !controller.canCapture)
                .accessibilityLabel("切換鏡頭")
                Button(action: controller.toggleTimer) {
                    Image(systemName: "timer")
                        .foregroundColor(controller.countdown == nil ? .white : .yellow)
                        .frame(width: 44, height: 44)
                }
                .disabled(!controller.canCapture)
                .accessibilityLabel("三秒自拍")
                Spacer()
                if let image = controller.thumbnail {
                    Button(action: review) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 41, height: 41)
                            .clipped()
                            .overlay { Rectangle().strokeBorder(.white, lineWidth: 1) }
                    }
                    .disabled(controller.isCapturing)
                    .accessibilityLabel("檢視最新照片")
                }
            }
            Spacer()
            VStack(spacing: 6) {
                Text(String(format: "%.1f×", Double(controller.zoom)))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Spacer()
                Button(action: controller.capturePhoto) {
                    Circle()
                        .fill(.white)
                        .frame(width: 34, height: 34)
                        .padding(4)
                        .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                }
                .disabled(!controller.canCapture)
                .accessibilityLabel(controller.countdown == nil ? "拍照" : "取消倒數")
                Spacer()
                Image(systemName: controller.didSave ? "checkmark.circle.fill" : "camera")
                    .foregroundColor(controller.didSave ? .green : .white.opacity(0.65))
                    .accessibilityLabel(controller.didSave ? "已儲存" : "相機")
            }
            .frame(width: 44)
        }
        .foregroundColor(.white)
        .font(.system(size: 20, weight: .medium))
        .buttonStyle(.plain)
        .padding(7)
    }

    private func issueView(_ issue: CameraController.Issue) -> some View {
        VStack(spacing: 10) {
            Text(issue.message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
            switch issue.recovery {
            case .none:
                EmptyView()
            case .settings:
                Button("前往設定") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.bordered)
                .tint(.white)
            case .retry:
                Button("重試", action: controller.restart)
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
        .foregroundColor(.white)
        .padding(16)
        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
        .padding(16)
    }

    private func status(_ message: String, busy: Bool) -> some View {
        VStack(spacing: 10) {
            if busy { ProgressView().tint(.white).accessibilityHidden(true) }
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
        }
        .foregroundColor(.white)
        .padding(16)
        .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let onFocus: (CGPoint, CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.videoGravity = .resizeAspect
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(PreviewUIView.tap(_:))))
        return view
    }

    func updateUIView(_ view: PreviewUIView, context: Context) {
        view.onFocus = onFocus
        guard view.previewLayer.session !== session else { return }
        view.previewLayer.session = session
        view.previewLayer.connection?.setCameraPortraitOrientation()
    }

    static func dismantleUIView(_ view: PreviewUIView, coordinator: ()) {
        view.previewLayer.session = nil
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onFocus: ((CGPoint, CGPoint) -> Void)?

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: self)
            let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
            guard (0...1).contains(devicePoint.x), (0...1).contains(devicePoint.y) else { return }
            onFocus?(point, devicePoint)
        }
    }
}
