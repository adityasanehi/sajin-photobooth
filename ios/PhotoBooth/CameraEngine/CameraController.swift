@preconcurrency import AVFoundation
import AudioToolbox
import Combine
import ImageIO
import UIKit

/// Owns the one capture session. Shared so the guest screen and the admin "test camera" reuse the warm session.
/// Views call `start`/`stop` in pairs (reference counted); the session runs on a private serial queue.
@MainActor
final class CameraController: ObservableObject {
    enum Status: Equatable { case idle, starting, running, interrupted, denied, unavailable, failed }
    enum CaptureError: Error { case notRunning, noData, encode }

    static let shared = CameraController()

    @Published private(set) var status: Status = .idle
    /// A USB camera (`TetheredCamera`) is standing in for the built-in one.
    @Published private(set) var usingTether = false
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "app.sajin.camera")
    private var users = 0
    private var position: CameraPositionSetting = .front
    private var observers: [NSObjectProtocol] = []
    private var tetherWatch: AnyCancellable?

    #if targetEnvironment(simulator)
    /// Simulator-only stand-in for the live feed (no camera there).
    @Published private(set) var simulatorFrame: UIImage?
    private var simulatorIndex = 0
    #endif

    init() {
        let nc = NotificationCenter.default
        func on(_ name: Notification.Name, _ body: @escaping @MainActor (Notification) -> Void) {
            observers.append(nc.addObserver(forName: name, object: session, queue: .main) { note in
                Task { @MainActor in body(note) }
            })
        }
        on(.AVCaptureSessionDidStartRunning) { [weak self] _ in
            if let self, self.users > 0 { self.status = .running }
        }
        on(.AVCaptureSessionWasInterrupted) { [weak self] _ in
            if let self, self.users > 0 { self.status = .interrupted }
        }
        on(.AVCaptureSessionInterruptionEnded) { [weak self] _ in self?.restart(after: 0) }
        // Plugging a camera in or out mid-session switches source; the hop runs after the new state is set.
        tetherWatch = TetheredCamera.shared.$state.removeDuplicates().sink { [weak self] _ in
            Task { @MainActor in if let self, self.users > 0 { self.run() } }
        }
        on(.AVCaptureSessionRuntimeError) { [weak self] _ in
            guard let self, self.users > 0 else { return }
            self.status = .interrupted
            self.restart(after: 1)
        }
    }

    // MARK: Lifecycle

    func start(position: CameraPositionSetting) {
        users += 1
        self.position = position
        run()
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        status = .idle
        if usingTether { usingTether = false; TetheredCamera.shared.stopPreview() }
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    /// Re-checks permission and (re)configures, e.g. after a failure or a camera-position change.
    func retry(position: CameraPositionSetting) {
        self.position = position
        guard users > 0 else { return }
        run()
    }

    private func run() {
        if TetheredCamera.shared.isReady {
            if !usingTether {
                usingTether = true
                TetheredCamera.shared.startPreview()
                let session = session
                queue.async { if session.isRunning { session.stopRunning() } }
            }
            status = .running
            return
        }
        if usingTether { usingTether = false; TetheredCamera.shared.stopPreview() }
        #if targetEnvironment(simulator)
        if simulatorFrame == nil { simulatorFrame = Self.simulatorPreview(index: simulatorIndex) }
        status = .running
        #else
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            status = .starting
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { self.configureAndRun() } else { self.status = .denied }
                }
            }
        default:
            status = .denied
        }
        #endif
    }

    private func configureAndRun() {
        guard users > 0 else { return }
        if status != .running { status = .starting }
        let session = session, output = output
        let avPosition: AVCaptureDevice.Position = position == .front ? .front : .back
        queue.async {
            let result = Self.configure(session, output, avPosition)
            Task { @MainActor in if self.users > 0 { self.status = result } }
        }
    }

    private func restart(after delay: Double) {
        guard users > 0 else { return }
        let session = session
        queue.asyncAfter(deadline: .now() + delay) {
            if !session.isRunning { session.startRunning() }
            let running = session.isRunning
            Task { @MainActor in
                guard self.users > 0 else { return }
                if running { self.status = .running } else if self.status != .interrupted { self.status = .failed }
            }
        }
    }

    /// Runs on the camera queue.
    private nonisolated static func configure(_ session: AVCaptureSession, _ output: AVCapturePhotoOutput,
                                              _ position: AVCaptureDevice.Position) -> Status {
        let current = session.inputs.first as? AVCaptureDeviceInput
        if current?.device.position != position {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                    ?? AVCaptureDevice.default(for: .video) else { return .unavailable }
            guard let input = try? AVCaptureDeviceInput(device: device) else { return .failed }
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
            let ok = session.canAddInput(input)
            if ok { session.addInput(input) }
            if ok, !session.outputs.contains(output), session.canAddOutput(output) {
                session.addOutput(output)
                output.isHighResolutionCaptureEnabled = true
            }
            session.commitConfiguration()
            guard ok, session.outputs.contains(output) else { return .failed }
        }
        if !session.isRunning { session.startRunning() }
        // Interrupted sessions (e.g. Split View) report not running; the interruption-ended notification resumes them.
        return session.isRunning ? .running : .interrupted
    }

    // MARK: Capture

    /// Takes one photo and writes `capture-NN.jpg` (mirrored as the guest saw it, long edge ≤ maxDimension)
    /// and `capture-NN-thumb.jpg` into `folder`. Encoding happens off the main thread.
    func capture(index: Int, into folder: URL, config: AppConfig) async throws -> CapturedPhoto {
        let name = String(format: "capture-%02d", index)
        let file = folder.appendingPathComponent(name + ".jpg")
        let thumb = folder.appendingPathComponent(name + "-thumb.jpg")
        let maxDimension = config.captureMaxDimension, quality = config.jpegQuality

        let data: Data, mirror: Bool
        if usingTether {
            data = try await TetheredCamera.shared.capture()
            mirror = true // same as the front camera: the photo matches the mirrored preview
        } else {
            #if targetEnvironment(simulator)
            data = Self.simulatorJPEG(index: simulatorIndex)
            simulatorIndex += 1
            simulatorFrame = Self.simulatorPreview(index: simulatorIndex)
            if config.shutterSound { AudioServicesPlaySystemSound(1108) }
            mirror = false
            #else
            guard status == .running else { throw CaptureError.notRunning }
            mirror = position == .front
            data = try await takePhoto(orientation: AVCaptureVideoOrientation(Self.interfaceOrientation),
                                       shutterSound: config.shutterSound)
            #endif
        }

        try await Task.detached(priority: .userInitiated) {
            try CaptureWriter.write(data, mirror: mirror, maxDimension: maxDimension, quality: quality,
                                    to: file, thumbnail: thumb)
        }.value
        return CapturedPhoto(id: UUID(), fileURL: file, thumbnailURL: thumb)
    }

    /// Call when a countdown starts: a USB camera focuses now so the shot at zero is quick.
    func prepareShot() {
        if usingTether { TetheredCamera.shared.focus() }
    }

    private func takePhoto(orientation: AVCaptureVideoOrientation, shutterSound: Bool) async throws -> Data {
        let output = output
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let connection = output.connection(with: .video), connection.isVideoOrientationSupported {
                    connection.videoOrientation = orientation
                }
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.isHighResolutionPhotoEnabled = output.isHighResolutionCaptureEnabled
                // The system shutter sound plays by default; it can only be silenced on iOS 18+ (and never in some regions).
                if #available(iOS 18.0, *), !shutterSound, output.isShutterSoundSuppressionSupported {
                    settings.isShutterSoundSuppressionEnabled = true
                }
                output.capturePhoto(with: settings, delegate: PhotoDelegate { continuation.resume(with: $0) })
            }
        }
    }

    static var interfaceOrientation: UIInterfaceOrientation {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first ?? .portrait
    }

    // MARK: Simulator feed

    #if targetEnvironment(simulator)
    private static let samples: [URL] = {
        guard let dir = Bundle.main.url(forResource: "SamplePhotos", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }()

    private static func simulatorJPEG(index: Int) -> Data {
        if !samples.isEmpty, let data = try? Data(contentsOf: samples[index % samples.count]) { return data }
        return gradient(index: index).jpegData(compressionQuality: 0.9) ?? Data()
    }

    private static func simulatorPreview(index: Int) -> UIImage {
        if !samples.isEmpty, let image = CaptureWriter.downsample(samples[index % samples.count], maxPixel: 1600) {
            return UIImage(cgImage: image)
        }
        return gradient(index: index)
    }

    private static func gradient(index: Int) -> UIImage {
        let hue = CGFloat(index % 6) / 6
        let size = CGSize(width: 1600, height: 1200)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(hue: hue, saturation: 0.35, brightness: 0.95, alpha: 1).cgColor,
                          UIColor(hue: hue + 0.08, saturation: 0.55, brightness: 0.55, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }
    }
    #endif
}

/// Retains itself until the photo arrives, then hands back the encoded data exactly once.
private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private var completion: ((Result<Data, Error>) -> Void)?
    private var keepAlive: PhotoDelegate?

    init(_ completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
        super.init()
        keepAlive = self
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            finish(.failure(error))
        } else if let data = photo.fileDataRepresentation() {
            finish(.success(data))
        } else {
            finish(.failure(CameraController.CaptureError.noData))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        finish(.failure(error ?? CameraController.CaptureError.noData)) // no-op if a photo already arrived
    }

    private func finish(_ result: Result<Data, Error>) {
        completion?(result)
        completion = nil
        keepAlive = nil
    }
}

extension AVCaptureVideoOrientation {
    init(_ orientation: UIInterfaceOrientation) {
        switch orientation {
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        default: self = .portrait
        }
    }
}

/// ImageIO-only JPEG pipeline: never decodes a full-resolution UIImage.
enum CaptureWriter {
    static func write(_ data: Data, mirror: Bool, maxDimension: Int, quality: Double,
                      to file: URL, thumbnail: URL) throws {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  var image = downsample(source, maxPixel: maxDimension) else { throw CameraController.CaptureError.encode }
            if mirror { image = try mirrored(image) }
            try writeJPEG(image, to: file, quality: quality)
            guard let small = downsample(file, maxPixel: 600) else { throw CameraController.CaptureError.encode }
            try writeJPEG(small, to: thumbnail, quality: 0.8)
        }
    }

    /// Upright (EXIF applied) image whose long edge is at most `maxPixel`. Never upscales.
    static func downsample(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return downsample(source, maxPixel: maxPixel)
    }

    static func downsample(_ source: CGImageSource, maxPixel: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func mirrored(_ image: CGImage) throws -> CGImage {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CameraController.CaptureError.encode }
        ctx.translateBy(x: CGFloat(image.width), y: 0)
        ctx.scaleBy(x: -1, y: 1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let result = ctx.makeImage() else { throw CameraController.CaptureError.encode }
        return result
    }

    private static func writeJPEG(_ image: CGImage, to url: URL, quality: Double) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)
        else { throw CameraController.CaptureError.encode }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CameraController.CaptureError.encode }
    }
}
