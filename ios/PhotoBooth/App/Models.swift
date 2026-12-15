import Foundation
import CoreGraphics

// Shared contract between modules. Owned by the coordinator: change via ARCHITECTURE.md, not ad hoc.

// MARK: - Frames

/// A frame pack on disk: `<pack>/frame.json`, `overlay.png`, `preview.png`.
/// Slot geometry is normalized (0...1) against `canvas`, origin top-left, rotation in degrees about the slot centre.
struct FrameDefinition: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var collection: String
    var version: Int = 1
    var enabled: Bool = true
    var canvas: CanvasSize
    /// `#RRGGBB` or `#RRGGBBAA`, painted under the photos.
    var background: String = "#FFFFFF"
    /// Transparent PNG painted over the photos, file name relative to the pack folder.
    var overlay: String?
    /// Thumbnail for the gallery, relative to the pack folder.
    var preview: String?
    var slots: [FrameSlot]
    /// Informational only; rendering is driven entirely by `slots`.
    var layout: String?

    /// Folder the pack was loaded from. Not encoded.
    var baseURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, name, collection, version, enabled, canvas, background, overlay, preview, slots, layout
    }

    /// Number of distinct guest photos this frame needs. A slot with `photoIndex` repeats that photo
    /// (e.g. a double strip of 8 slots fed by 4 photos).
    var requiredPhotos: Int {
        let indices = slots.enumerated().map { $0.element.photoIndex ?? $0.offset }
        return (indices.max() ?? -1) + 1
    }

    func assetURL(_ name: String?) -> URL? {
        guard let name, let baseURL else { return nil }
        return baseURL.appendingPathComponent(name)
    }

    var aspectRatio: CGFloat { CGFloat(canvas.width) / CGFloat(canvas.height) }
}

struct CanvasSize: Codable, Hashable {
    var width: Int
    var height: Int
}

struct FrameSlot: Codable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var rotation: Double = 0
    /// Which selected photo fills this slot. Defaults to the slot's own index.
    var photoIndex: Int?

    func rect(in size: CGSize) -> CGRect {
        CGRect(x: x * size.width, y: y * size.height, width: width * size.width, height: height * size.height)
    }
}

// MARK: - Capture

enum PhotoFilter: String, Codable, CaseIterable, Identifiable {
    case original, mono, film, soft
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Natural"
        case .mono: return "Mono"
        case .film: return "Film"
        case .soft: return "Soft"
        }
    }
}

struct CapturedPhoto: Identifiable, Hashable {
    let id: UUID
    /// Full-resolution JPEG inside the session folder.
    let fileURL: URL
    /// Small JPEG (~600px long edge) for grids; never hold full-res images in SwiftUI state.
    let thumbnailURL: URL
}

// MARK: - Delivery

enum DeliveryState: Equatable {
    case idle
    case uploading
    /// The photo is confirmed available on the server. Only now may a QR code be shown.
    case ready(URL)
    /// Saved locally and queued; the QR must not be shown.
    case queued(reason: String)
}

// MARK: - Configuration

enum CameraPositionSetting: String, Codable, CaseIterable { case front, back }

struct AppConfig: Codable, Equatable {
    var captureCount = 6
    var selectionCount = 4
    var countdownSeconds = 5
    /// Seconds without interaction before a guest session is abandoned.
    var sessionTimeout: Double = 90
    /// Seconds the QR screen stays up before returning to the welcome screen.
    var qrTimeout: Double = 60
    var shutterSound = true
    var screenFlash = true
    var cameraPosition: CameraPositionSetting = .front
    /// Long edge in pixels for stored captures (memory budget on 2 GB devices).
    var captureMaxDimension = 2048
    var jpegQuality: Double = 0.9
    var filtersEnabled = true

    var venueName = ""
    var headline = "Four frames,\none moment."
    var welcomeSubline = "Tap anywhere to begin"

    /// e.g. https://booth.example.com — empty disables delivery.
    var backendURL = ""
    var retentionHours = 24
    /// Delete local session folders after this many hours (once uploaded).
    var localRetentionHours = 24

    var disabledFrameIDs: [String] = []

    static let `default` = AppConfig()
}

extension AppConfig {
    // Tolerate configs written by older/newer builds: missing keys fall back to defaults.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        captureCount = v(.captureCount, captureCount)
        selectionCount = v(.selectionCount, selectionCount)
        countdownSeconds = v(.countdownSeconds, countdownSeconds)
        sessionTimeout = v(.sessionTimeout, sessionTimeout)
        qrTimeout = v(.qrTimeout, qrTimeout)
        shutterSound = v(.shutterSound, shutterSound)
        screenFlash = v(.screenFlash, screenFlash)
        cameraPosition = v(.cameraPosition, cameraPosition)
        captureMaxDimension = v(.captureMaxDimension, captureMaxDimension)
        jpegQuality = v(.jpegQuality, jpegQuality)
        filtersEnabled = v(.filtersEnabled, filtersEnabled)
        venueName = v(.venueName, venueName)
        headline = v(.headline, headline)
        welcomeSubline = v(.welcomeSubline, welcomeSubline)
        backendURL = v(.backendURL, backendURL)
        retentionHours = v(.retentionHours, retentionHours)
        localRetentionHours = v(.localRetentionHours, localRetentionHours)
        disabledFrameIDs = v(.disabledFrameIDs, disabledFrameIDs)
    }
}
