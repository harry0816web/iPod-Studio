import AVFoundation
import Combine
import ImageIO
import Photos
import UIKit

final class CameraController: ObservableObject {
    struct Issue {
        enum Recovery {
            case none
            case settings
            case retry
        }

        let message: String
        var recovery: Recovery = .none
    }

    @Published private(set) var previewSession: AVCaptureSession?
    @Published private(set) var issue: Issue?
    @Published private(set) var isCapturing = false
    @Published private(set) var isInterrupted = false
    @Published private(set) var isFlashing = false
    @Published private(set) var didSave = false
    @Published private(set) var zoom: CGFloat = 1
    @Published private(set) var thumbnail: UIImage?
    @Published private(set) var countdown: Int?
    @Published private(set) var isFront = false
    private var countdownTask: Task<Void, Never>?
    private var maxZoom: CGFloat = 1

    // View state and the request ID are accessed on the main queue. The ID
    // invalidates delayed permission, session, and save results after leaving.
    private var visibleViewID: UUID?
    private var requestID: UUID?
    private var startupWork: DispatchWorkItem?
    private var observations: [NSObjectProtocol] = []
    private var flashReset: DispatchWorkItem?
    private var saveReset: DispatchWorkItem?

    private let sessionQueue = DispatchQueue(label: "app.ipod-sim.camera")
    private var captureSession: AVCaptureSession?
    private var photoOutput: AVCapturePhotoOutput?
    private var photoProcessors: [Int64: PhotoProcessor] = [:]

    var canCapture: Bool { previewSession != nil && !isCapturing && !isInterrupted && issue == nil }
    var canFlip: Bool { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil }

    func flip() {
        guard canCapture, canFlip else { return }
        isFront.toggle()
        restart()
    }

    func changeZoom(by step: Int) {
        guard canCapture else { return }
        let target = min(maxZoom, max(1, zoom + CGFloat(step) * 0.1))
        guard target != zoom else { return }
        zoom = target
        configureDevice { device in
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, target))
        }
    }

    func focus(at point: CGPoint) {
        guard canCapture else { return }
        configureDevice { device in
            if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = point
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = point
                device.exposureMode = .continuousAutoExposure
            }
        }
    }

    private func configureDevice(_ change: @escaping (AVCaptureDevice) -> Void) {
        sessionQueue.async {
            guard let input = self.captureSession?.inputs.first as? AVCaptureDeviceInput else { return }
            let device = input.device
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                change(device)
            } catch {
                DispatchQueue.main.async { self.zoom = device.videoZoomFactor }
            }
        }
    }

    func toggleTimer() {
        guard canCapture else { return }
        if countdown != nil {
            cancelCountdown()
            return
        }
        countdown = 3
        countdownTask = Task { @MainActor [weak self] in
            for second in [2, 1, 0] {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                if second > 0 {
                    self.countdown = second
                } else {
                    self.cancelCountdown()
                    self.capturePhoto()
                }
            }
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    func appear(viewID: UUID, isBackground: Bool) {
        if let previous = visibleViewID, previous != viewID { stopSession() }
        visibleViewID = viewID
        if !isBackground { startSessionIfNeeded() }
    }

    func disappear(viewID: UUID) {
        guard visibleViewID == viewID else { return }
        stop()
    }

    func setForeground(_ isForeground: Bool, viewID: UUID) {
        guard visibleViewID == viewID else { return }
        if isForeground {
            startSessionIfNeeded()
        } else {
            stopSession()
        }
    }

    func stop() {
        visibleViewID = nil
        stopSession()
    }

    func restart() {
        guard visibleViewID != nil else { return }
        stopSession()
        startSessionIfNeeded()
    }

    private func startSessionIfNeeded() {
        guard requestID == nil else { return }
        let id = UUID()
        requestID = id
        issue = nil

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: isFront ? .front : .back) else {
            issue = Issue(message: "這台裝置沒有可用的相機。")
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession(device: device, id: id)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.requestID == id else { return }
                    if granted {
                        self.startSession(device: device, id: id)
                    } else {
                        self.showCameraPermissionIssue()
                    }
                }
            }
        case .denied, .restricted:
            showCameraPermissionIssue()
        @unknown default:
            issue = Issue(message: "無法確認相機權限。")
        }
    }

    private func stopSession() {
        cancelCountdown()
        zoom = 1
        maxZoom = 1
        requestID = nil
        startupWork?.cancel()
        startupWork = nil
        observations.forEach(NotificationCenter.default.removeObserver)
        observations.removeAll()
        flashReset?.cancel()
        saveReset?.cancel()
        previewSession = nil
        issue = nil
        isCapturing = false
        isInterrupted = false
        isFlashing = false
        didSave = false

        sessionQueue.async {
            self.captureSession?.stopRunning()
            self.photoOutput = nil
            self.captureSession = nil
        }
    }

    func capturePhoto() {
        guard canCapture, let id = requestID else { return }
        if countdown != nil {
            cancelCountdown()
            return
        }
        issue = nil
        didSave = false
        saveReset?.cancel()
        isCapturing = true

        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if access == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                DispatchQueue.main.async { self?.handlePhotoAccess(status, id: id) }
            }
        } else {
            handlePhotoAccess(access, id: id)
        }
    }

    private func showCameraPermissionIssue() {
        let restricted = AVCaptureDevice.authorizationStatus(for: .video) == .restricted
        issue = restricted
            ? Issue(message: "這台裝置限制了相機存取。")
            : Issue(message: "請允許 iPod-Studio 使用相機。", recovery: .settings)
    }

    private func startSession(device: AVCaptureDevice, id: UUID) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            do {
                let (session, output) = try self.configureSession(device: device)
                session.startRunning()
                guard session.isRunning else { throw CameraFailure.startup }
                self.captureSession = session
                self.photoOutput = output

                DispatchQueue.main.async {
                    guard self.requestID == id else { return }
                    self.startupWork = nil
                    self.isInterrupted = session.isInterrupted
                    self.observe(session, id: id)
                    self.maxZoom = min(4, device.maxAvailableVideoZoomFactor)
                    self.zoom = device.videoZoomFactor
                    self.previewSession = session
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.requestID == id else { return }
                    self.startupWork = nil
                    self.issue = Issue(message: "無法啟動相機。", recovery: .retry)
                }
            }
        }
        startupWork = work
        sessionQueue.async(execute: work)
    }

    private func configureSession(device: AVCaptureDevice) throws -> (AVCaptureSession, AVCapturePhotoOutput) {
        let input = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()
        // Use a video-only input and keep Spotify's audio session untouched.
        session.automaticallyConfiguresApplicationAudioSession = false
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        guard session.canAddInput(input) else { throw CameraFailure.startup }
        session.addInput(input)
        if (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = 1
            device.unlockForConfiguration()
        }
        guard session.canAddOutput(output) else { throw CameraFailure.startup }
        session.addOutput(output)
        return (session, output)
    }

    private func observe(_ session: AVCaptureSession, id: UUID) {
        let center = NotificationCenter.default
        observations = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
                guard let self, self.requestID == id else { return }
                self.isInterrupted = true
                self.cancelCountdown()
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
                guard let self, self.requestID == id else { return }
                self.isInterrupted = false
            },
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
                guard let self, self.requestID == id else { return }
                self.stopSession()
                self.issue = Issue(message: "相機已停止，請重新開啟。", recovery: .retry)
            }
        ]
    }

    private func handlePhotoAccess(_ status: PHAuthorizationStatus, id: UUID) {
        guard requestID == id else { return }
        switch status {
        case .authorized, .limited:
            takePhoto(id: id)
        case .denied:
            isCapturing = false
            issue = Issue(message: "請允許 iPod-Studio 存取照片，才能建立相簿並儲存照片。", recovery: .settings)
        case .restricted:
            isCapturing = false
            issue = Issue(message: "這台裝置限制了新增照片至相簿。")
        case .notDetermined:
            isCapturing = false
            issue = Issue(message: "尚未取得新增照片至相簿的權限。")
        @unknown default:
            isCapturing = false
            issue = Issue(message: "無法確認相簿權限。")
        }
    }

    private func takePhoto(id: UUID) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let session = self.captureSession, session.isRunning, !session.isInterrupted,
                  let output = self.photoOutput, let connection = output.connection(with: .video), connection.isActive else {
                self.finish(.failure(CameraFailure.capture), id: id)
                return
            }

            connection.setCameraPortraitOrientation()
            if connection.isVideoMirroringSupported, let input = session.inputs.first as? AVCaptureDeviceInput {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = input.device.position == .front
            }
            let settings = AVCapturePhotoSettings()
            let captureID = settings.uniqueID
            let processor = PhotoProcessor(onShutter: { [weak self] in
                DispatchQueue.main.async { self?.flash(id: id) }
            }, completion: { [weak self] result in
                guard let self else { return }
                self.sessionQueue.async { self.photoProcessors.removeValue(forKey: captureID) }
                self.finish(result, id: id)
            })
            self.photoProcessors[captureID] = processor
            output.capturePhoto(with: settings, delegate: processor)
        }
    }

    private func flash(id: UUID) {
        guard requestID == id else { return }
        flashReset?.cancel()
        isFlashing = true
        let reset = DispatchWorkItem { [weak self] in self?.isFlashing = false }
        flashReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: reset)
    }

    private static func makeThumbnail(_ photo: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 160
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private func finish(_ result: Result<Data, Error>, id: UUID) {
        switch result {
        case .success(let photo):
            CaptureAlbum.save(photo) { [weak self] success in
                let thumbnail = success ? Self.makeThumbnail(photo) : nil
                DispatchQueue.main.async {
                    guard let self, self.requestID == id else { return }
                    self.isCapturing = false
                    guard success else {
                        self.issue = Issue(message: "無法儲存至 iPod-Sim 相簿，請確認照片權限和可用空間。", recovery: .settings)
                        return
                    }
                    self.thumbnail = thumbnail
                    self.didSave = true
                    if UIAccessibility.isVoiceOverRunning {
                        UIAccessibility.post(notification: .announcement, argument: "已儲存至 iPod-Sim 相簿")
                    }
                    let reset = DispatchWorkItem { [weak self] in self?.didSave = false }
                    self.saveReset = reset
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: reset)
                }
            }
        case .failure:
            DispatchQueue.main.async { [weak self] in
                guard let self, self.requestID == id else { return }
                self.isCapturing = false
                self.issue = Issue(message: "拍照失敗，請再試一次。")
            }
        }
    }
}

enum CaptureAlbum {
    static let title = "iPod-Sim"
    private static let identifierKey = "captureAlbumIdentifier"
    private static let queue = DispatchQueue(label: "app.ipod-sim.album")

    static func find() -> PHAssetCollection? {
        if let identifier = UserDefaults.standard.string(forKey: identifierKey),
           let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [identifier], options: nil).firstObject,
           album.canPerform(.addContent) {
            return album
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }

    static func save(_ photo: Data, completion: @escaping (Bool) -> Void) {
        // Serialize the lookup and commit even if the camera is closed and reopened.
        queue.async {
            let existing = find()
            var identifier = existing?.localIdentifier
            var added = false
            do {
                try PHPhotoLibrary.shared().performChangesAndWait {
                    let album: PHAssetCollectionChangeRequest
                    if let existing {
                        guard let change = PHAssetCollectionChangeRequest(for: existing) else { return }
                        album = change
                    } else {
                        album = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                        identifier = album.placeholderForCreatedAssetCollection.localIdentifier
                    }
                    let asset = PHAssetCreationRequest.forAsset()
                    asset.addResource(with: .photo, data: photo, options: nil)
                    guard let placeholder = asset.placeholderForCreatedAsset else { return }
                    album.addAssets([placeholder] as NSArray)
                    added = true
                }
                if added, let identifier {
                    UserDefaults.standard.set(identifier, forKey: identifierKey)
                }
                completion(added)
            } catch {
                completion(false)
            }
        }
    }
}

private enum CameraFailure: Error {
    case startup
    case capture
}

private final class PhotoProcessor: NSObject, AVCapturePhotoCaptureDelegate {
    private let onShutter: () -> Void
    private let completion: (Result<Data, Error>) -> Void
    private var result: Result<Data, Error>?

    init(onShutter: @escaping () -> Void, completion: @escaping (Result<Data, Error>) -> Void) {
        self.onShutter = onShutter
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        onShutter()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            result = .failure(error)
        } else if let data = photo.fileDataRepresentation() {
            result = .success(data)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error {
            completion(.failure(error))
        } else {
            completion(result ?? .failure(CameraFailure.capture))
        }
    }
}

extension AVCaptureConnection {
    func setCameraPortraitOrientation() {
        if #available(iOS 17.0, *) {
            // The camera uses the rear wide-angle sensor and a portrait-only UI.
            if isVideoRotationAngleSupported(90) { videoRotationAngle = 90 }
        } else if isVideoOrientationSupported {
            videoOrientation = .portrait
        }
    }
}
