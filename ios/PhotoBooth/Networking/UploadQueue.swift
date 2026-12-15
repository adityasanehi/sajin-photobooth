import Foundation

/// Persistent upload queue. Stub: the session/networking agent implements it.
@MainActor
final class UploadQueue: ObservableObject {
    func enqueue(sessionID: UUID, onChange: @escaping (DeliveryState) -> Void) {
        onChange(.queued(reason: "Delivery not configured"))
    }
}
