import SwiftUI
import Combine

enum GuestScreen: Equatable {
    case welcome, frames, camera, select, preview, delivery
}

/// One guest's run through the booth. Lives only in memory; its files live in `folder`.
@MainActor
final class BoothSession: ObservableObject, Identifiable {
    let id: UUID
    let folder: URL
    let startedAt = Date()
    @Published var frame: FrameDefinition
    @Published var photos: [CapturedPhoto] = []
    /// Ordered photo ids. Position = slot order in the strip.
    @Published var selection: [UUID] = []
    @Published var filter: PhotoFilter = .original
    @Published var compositeURL: URL?
    @Published var delivery: DeliveryState = .idle

    init(id: UUID = UUID(), folder: URL, frame: FrameDefinition) {
        self.id = id
        self.folder = folder
        self.frame = frame
    }

    var selectedPhotos: [CapturedPhoto] {
        selection.compactMap { id in photos.first { $0.id == id } }
    }
}

/// Root state machine for the guest journey. Modules call back into this; they never navigate themselves.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var screen: GuestScreen = .welcome
    @Published private(set) var session: BoothSession?
    @Published var config: AppConfig {
        didSet { if config != oldValue { ConfigStore.save(config) } }
    }
    @Published var isAdminPresented = false

    let frames: FrameLibrary
    let sessions: SessionStore
    let uploads: UploadQueue
    let kiosk: KioskManager

    private var bag = Set<AnyCancellable>()

    private init() {
        config = ConfigStore.load()
        frames = FrameLibrary()
        sessions = SessionStore()
        uploads = UploadQueue()
        kiosk = KioskManager()
        frames.reload()
        // Nested ObservableObjects don't propagate; forward so views re-render.
        frames.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
    }

    /// Frames a guest may pick under the current configuration.
    var availableFrames: [FrameDefinition] {
        frames.frames.filter {
            $0.enabled && !config.disabledFrameIDs.contains($0.id) && $0.requiredPhotos <= config.selectionCount
        }
    }

    // MARK: Journey

    func start() {
        guard screen == .welcome, !sessions.isDiskCritical, let first = availableFrames.first else { return }
        let id = UUID()
        session = BoothSession(id: id, folder: sessions.makeFolder(for: id), frame: first)
        go(.frames)
    }

    func choose(_ frame: FrameDefinition) {
        session?.frame = frame
        go(.camera)
    }

    func capturesFinished(_ photos: [CapturedPhoto]) {
        guard let session else { return }
        session.photos = photos
        session.selection = []
        go(.select)
    }

    func confirmSelection() {
        guard let session, session.selection.count == session.frame.requiredPhotos else { return }
        go(.preview)
    }

    /// Frames the preview can switch to without retaking: the guest picked enough photos for them.
    var switchableFrames: [FrameDefinition] {
        availableFrames.filter { $0.requiredPhotos <= session?.selection.count ?? 0 }
    }

    /// Back to frame gallery from the preview without retaking photos.
    func changeFrame(_ frame: FrameDefinition) {
        session?.frame = frame
    }

    /// Render at full output resolution, persist, queue upload, then show delivery.
    func confirmPreview() {
        guard let session else { return }
        go(.delivery)
        let frame = session.frame
        let photos = session.selectedPhotos
        let filter = session.filter
        let folder = session.folder
        let quality = config.jpegQuality
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result = try Compositor.renderFinal(frame: frame, photos: photos, filter: filter,
                                                        into: folder, jpegQuality: quality)
                await self?.finalized(session: session, result: result)
            } catch {
                await MainActor.run { session.delivery = .queued(reason: "Couldn't render: \(error.localizedDescription)") }
            }
        }
    }

    private func finalized(session: BoothSession, result: Compositor.FinalOutput) {
        session.compositeURL = result.strip
        sessions.markComplete(session: session, output: result)
        StatsStore.record(sessionCompleted: true)
        uploads.enqueue(sessionID: session.id) { [weak session] state in
            session?.delivery = state
        }
    }

    /// Ends the guest session and wipes it from the UI. Files stay for the upload queue.
    func reset() {
        if let session, session.compositeURL == nil {
            sessions.discard(id: session.id)
            StatsStore.record(sessionCompleted: false)
        }
        session = nil
        go(.welcome)
    }

    /// Any guest interaction. Feeds the idle timeout.
    func touch() { kiosk.noteActivity() }

    private func go(_ next: GuestScreen) {
        withAnimation(Motion.screen) { screen = next }
        kiosk.noteActivity()
    }
}
