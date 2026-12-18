@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// Reusable live preview: starts the shared camera while on screen, stops it when gone.
/// Aspect-fill, mirrored for the front camera. Admin "test camera": `CameraLivePreview(position: app.config.cameraPosition)`.
struct CameraLivePreview: View {
    var position: CameraPositionSetting
    @ObservedObject private var camera = CameraController.shared
    @ObservedObject private var tether = TetheredCamera.shared

    var body: some View {
        // Overlay, not ZStack: an aspect-filled image must never dictate the container's size.
        Palette.night
            .overlay(feed)
            .clipped()
        .onAppear { camera.start(position: position) }
        .onDisappear { camera.stop() }
        .onChange(of: position) { camera.retry(position: $0) }
    }

    @ViewBuilder private var feed: some View {
        if camera.usingTether {
            if let frame = tether.frame {
                Image(uiImage: frame).resizable().scaledToFill().scaleEffect(x: -1, y: 1) // mirrored like a selfie
            }
        } else {
            builtInFeed
        }
    }

    @ViewBuilder private var builtInFeed: some View {
        #if targetEnvironment(simulator)
        if let frame = camera.simulatorFrame {
            Image(uiImage: frame).resizable().scaledToFill()
        }
        #else
        PreviewLayerView(session: camera.session)
        #endif
    }
}

private struct PreviewLayerView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
}

/// Front-camera previews mirror automatically (`automaticallyAdjustsVideoMirroring`); we only track rotation.
final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private var observer: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // 180° rotations don't change bounds, so layoutSubviews alone would miss them.
        observer = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            // ponytail: fixed delay to let the interface finish rotating; use a rotation coordinator if it ever lags.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.setNeedsLayout() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { observer.map(NotificationCenter.default.removeObserver) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let connection = previewLayer.connection, connection.isVideoOrientationSupported,
              let orientation = window?.windowScene?.interfaceOrientation else { return }
        connection.videoOrientation = AVCaptureVideoOrientation(orientation)
    }
}
