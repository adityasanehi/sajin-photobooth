#if DEBUG
import UIKit

/// DEBUG-only: jump straight to a guest screen for screenshots, driving the real AppModel API.
/// Launch args: `-screen frames|select|preview|delivery`, `-picks N`, `-frame <id>`, `-delivery ready|queued|uploading`,
/// `-orient portrait|landscape` (iOS 16+ simulators).
@MainActor
enum GuestDebug {
    private static var done = false

    static func runOnce(_ app: AppModel) {
        guard !done else { return }
        done = true
        if #available(iOS 16, *), let o = UserDefaults.standard.string(forKey: "orient"),
           let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: o == "portrait" ? .portrait : .landscapeRight))
        }
        guard let target = UserDefaults.standard.string(forKey: "screen") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { run(app, target: target) }
    }

    private static func run(_ app: AppModel, target: String) {
        let d = UserDefaults.standard
        app.start()
        guard target != "frames", let session = app.session else { return }
        let frame = app.availableFrames.first { $0.id == d.string(forKey: "frame") } ?? session.frame
        app.choose(frame)
        app.capturesFinished(makePhotos(count: max(app.config.captureCount, app.config.selectionCount), in: session.folder))
        let picks = d.object(forKey: "picks") == nil ? 2 : d.integer(forKey: "picks")
        session.selection = Array(session.photos.prefix(target == "select" ? picks : app.config.selectionCount).map(\.id))
        guard target != "select" else { return }
        app.confirmSelection()
        guard target != "preview" else { return }
        app.confirmPreview()
        let state = d.string(forKey: "delivery") ?? "ready"
        // After the upload queue's own first state change (no backend → queued), so the shot shows the requested state.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            switch state {
            case "uploading": session.delivery = .uploading
            case "queued": session.delivery = .queued(reason: "No connection right now")
            default: session.delivery = .ready(URL(string: "https://booth.example.com/s/debug-screenshot-only")!)
            }
        }
    }

    /// Copies bundled sample photos into the session folder as captures + thumbnails.
    private static func makePhotos(count: Int, in folder: URL) -> [CapturedPhoto] {
        (0..<count).compactMap { i in
            let full = folder.appendingPathComponent(String(format: "capture-%02d.jpg", i + 1))
            let thumb = folder.appendingPathComponent(String(format: "capture-%02d-thumb.jpg", i + 1))
            if let src = GuestSamples.urls[safe: i % max(1, GuestSamples.urls.count)] {
                try? FileManager.default.removeItem(at: full)
                try? FileManager.default.copyItem(at: src, to: full)
            } else {
                let img = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { ctx in
                    UIColor(hue: CGFloat(i) / CGFloat(count), saturation: 0.35, brightness: 0.8, alpha: 1).setFill()
                    ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
                }
                try? img.jpegData(compressionQuality: 0.8)?.write(to: full)
            }
            guard let small = GuestImages.downsample(full, maxPixel: 600)?.jpegData(compressionQuality: 0.8) else { return nil }
            try? small.write(to: thumb)
            return CapturedPhoto(id: UUID(), fileURL: full, thumbnailURL: thumb)
        }
    }
}
#endif
