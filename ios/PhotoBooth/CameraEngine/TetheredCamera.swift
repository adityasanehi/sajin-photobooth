import ImageCaptureCore
import ImageIO
import UIKit

/// A Canon EOS camera on the Lightning/USB port, driven with Canon's PTP vendor operations through
/// ImageCaptureCore pass-through (`requestTakePicture` doesn't exist on iOS). Verified on an EOS 60D:
/// live view ~15 fps at 1056×704; with manual focus the photo is on the card ~2 s after the press.
/// The sequence follows libgphoto2's `camera_canon_eos_capture`.
@MainActor
final class TetheredCamera: NSObject, ObservableObject {
    enum State: Equatable { case none, connecting(String), ready(String) }
    enum TetherError: Error { case notReady, ptp(Int), noPhoto, rawOnly }

    static let shared = TetheredCamera()

    @Published private(set) var state: State = .none
    /// Latest live-view frame while a preview is running.
    @Published private(set) var frame: UIImage?
    var isReady: Bool { if case .ready = state { return true } else { return false } }

    private let browser = ICDeviceBrowser()
    private var camera: ICCameraDevice?
    private var transaction: UInt32 = 1
    private var previewUsers = 0
    private var liveView: Task<Void, Never>?
    private var busy = false            // a capture owns the camera; live view pauses
    private var halfPressed = false
    private var decoding = false        // drop live-view frames while one is still being decoded

    /// Starts watching for a USB camera. The first call asks for permission to control external cameras.
    func activate() {
        guard browser.delegate == nil else { return }
        browser.delegate = self
        if #available(iOS 15.2, *) {
            browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue:
                ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
        }
        browser.requestControlAuthorization { status in
            guard status == .authorized else { return }
            Task { @MainActor in self.browser.start() }
        }
    }

    // MARK: Live view

    func startPreview() {
        previewUsers += 1
        guard liveView == nil, isReady else { return }
        liveView = Task { await runLiveView() }
    }

    func stopPreview() {
        previewUsers = max(0, previewUsers - 1)
        guard previewUsers == 0 else { return }
        liveView?.cancel()
        liveView = nil
        frame = nil
        Task { try? await setProp(PTP.evfOutputDevice, 0) }
    }

    private func runLiveView() async {
        guard (try? await setProp(PTP.evfOutputDevice, 2)) != nil else { return }    // 2 = host
        while !Task.isCancelled, isReady {
            if busy { try? await Task.sleep(nanoseconds: 50_000_000); continue }
            guard let (rc, data) = try? await send(PTP.getViewFinderData, [0x0010_0000, 0, 0]) else { break }
            if rc == PTP.deviceBusy || rc == PTP.notReady {
                try? await Task.sleep(nanoseconds: 50_000_000)
            } else if !decoding, let jpeg = PTP.liveViewJPEG(data) {
                // Decode off the main thread: a lazily decoded UIImage would decode on main at every
                // render, 15 times a second, under the countdown animation.
                decoding = true
                Task.detached(priority: .userInitiated) {
                    let image = Self.decode(jpeg)
                    await MainActor.run {
                        self.decoding = false
                        if self.liveView != nil, let image = image { self.frame = image }
                    }
                }
            }
        }
    }

    private nonisolated static func decode(_ jpeg: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    // MARK: Capture

    /// Half-press: focus (and meter) now so the shot itself is quick. Call at the start of a countdown.
    func focus() {
        guard isReady, !halfPressed else { return }
        halfPressed = true
        Task { _ = try? await send(PTP.remoteReleaseOn, [1, 0]) }
    }

    /// Full press, then the JPEG straight from the card, untouched.
    func capture() async throws -> Data {
        guard isReady else { throw TetherError.notReady }
        busy = true
        defer { busy = false; halfPressed = false }
        _ = try await send(PTP.getEvent)                         // stale events make the release report busy
        if !halfPressed { _ = try await send(PTP.remoteReleaseOn, [1, 0]) }
        let (rc, _) = try await send(PTP.remoteReleaseOn, [2, 0])
        _ = try? await send(PTP.remoteReleaseOff, [2])
        _ = try? await send(PTP.remoteReleaseOff, [1])
        guard rc == PTP.ok else { throw TetherError.ptp(rc) }    // e.g. autofocus failed

        var rawSeen = false
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            let (_, events) = try await send(PTP.getEvent)
            for object in PTP.addedObjects(events) {
                if object.format == PTP.formatJPEG {
                    let (rc, data) = try await send(PTP.getObject, [object.handle])
                    guard rc == PTP.ok, !data.isEmpty else { throw TetherError.ptp(rc) }
                    return PTP.payload(data)
                }
                rawSeen = true                                   // RAW of a RAW+JPEG pair; keep waiting
            }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        throw rawSeen ? TetherError.rawOnly : TetherError.noPhoto
    }

    // MARK: PTP plumbing

    private func setProp(_ prop: UInt32, _ value: UInt32) async throws {
        _ = try await send(PTP.setDevicePropValueEx, out: PTP.propData(prop, value))
    }

    @discardableResult
    private func send(_ code: UInt16, _ params: [UInt32] = [], out: Data? = nil) async throws -> (Int, Data) {
        guard let camera = camera else { throw TetherError.notReady }
        let command = PTP.command(code, params, transaction: transaction)
        transaction &+= 1
        return try await withCheckedThrowingContinuation { continuation in
            camera.requestSendPTPCommand(command, outData: out) { data, response, error in
                if let error = error { continuation.resume(throwing: error); return }
                continuation.resume(returning: (PTP.responseCode(response), data))
            }
        }
    }

    private func connect(_ device: ICCameraDevice) async {
        // Commands queue until ImageCaptureCore has catalogued the card: slow the first time on a full card.
        state = .connecting(device.name ?? "Camera")
        do {
            let (_, info) = try await send(PTP.getDeviceInfo)
            let ops = PTP.supportedOperations(info)
            guard ops.contains(Int(PTP.remoteReleaseOn)), ops.contains(Int(PTP.getViewFinderData)) else {
                state = .none; return                            // not a Canon EOS we can drive
            }
            try await send(PTP.setRemoteMode, [1])
            try await send(PTP.setEventMode, [1])
            try await send(PTP.getEvent)
            state = .ready(device.name ?? "Camera")
            if previewUsers > 0, liveView == nil { liveView = Task { await runLiveView() } }
        } catch {
            state = .none
        }
    }

    private func disconnect() {
        liveView?.cancel()
        liveView = nil
        camera = nil
        frame = nil
        halfPressed = false
        state = .none
    }
}

extension TetheredCamera: ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let cam = device as? ICCameraDevice,
              cam.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue) else { return }
        Task { @MainActor in
            guard self.camera == nil else { return }
            self.camera = cam
            cam.delegate = self
            cam.requestOpenSession(options: nil) { error in
                Task { @MainActor in
                    if error == nil { await self.connect(cam) } else { self.disconnect() }
                }
            }
        }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        Task { @MainActor in if self.camera === device { self.disconnect() } }
    }

    nonisolated func didRemove(_ device: ICDevice) {
        Task { @MainActor in if self.camera === device { self.disconnect() } }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        Task { @MainActor in if self.camera === device { self.disconnect() } }
    }

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?,
                                  for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?,
                                  for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {}
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}

/// PTP containers and Canon EOS codes (names as in libgphoto2's ptp.h). Little-endian throughout.
enum PTP {
    static let getDeviceInfo: UInt16 = 0x1001, getObject: UInt16 = 0x1009
    static let setDevicePropValueEx: UInt16 = 0x9110, setRemoteMode: UInt16 = 0x9114
    static let setEventMode: UInt16 = 0x9115, getEvent: UInt16 = 0x9116
    static let remoteReleaseOn: UInt16 = 0x9128, remoteReleaseOff: UInt16 = 0x9129
    static let getViewFinderData: UInt16 = 0x9153
    static let evfOutputDevice: UInt32 = 0xD1B0
    static let ok = 0x2001, deviceBusy = 0x2019, notReady = 0xA102
    static let objectAddedEx = 0xC181, formatJPEG = 0x3801

    static func command(_ code: UInt16, _ params: [UInt32], transaction: UInt32) -> Data {
        var d = Data()
        append32(&d, UInt32(12 + 4 * params.count))
        append16(&d, 1)                                          // command block
        append16(&d, code)
        append32(&d, transaction)
        params.forEach { append32(&d, $0) }
        return d
    }

    /// Canon SetDevicePropValueEx payload: size, property, value.
    static func propData(_ prop: UInt32, _ value: UInt32) -> Data {
        var d = Data()
        [12, prop, value].forEach { append32(&d, $0) }
        return d
    }

    static func responseCode(_ response: Data) -> Int { response.count >= 8 ? u16(response, 6) : -1 }

    /// Drops a data-container header if one is present.
    static func payload(_ d: Data) -> Data {
        d.count >= 12 && u32(d, 0) == d.count && u16(d, 4) == 2 ? Data(d.dropFirst(12)) : d
    }

    static func supportedOperations(_ deviceInfo: Data) -> Set<Int> {
        let d = payload(deviceInfo)
        guard d.count > 9 else { return [] }
        var o = 8                                                // standard version, vendor ext id + version
        o += 1 + Int(d[d.startIndex + o]) * 2                    // vendor extension description
        o += 2                                                   // functional mode
        guard o + 4 <= d.count else { return [] }
        let n = u32(d, o); o += 4
        guard o + n * 2 <= d.count else { return [] }
        return Set((0..<n).map { u16(d, o + $0 * 2) })
    }

    /// Objects announced in a GetEvent reply (records of size, type, …; a zero type ends the list).
    static func addedObjects(_ events: Data) -> [(handle: UInt32, format: Int)] {
        let d = payload(events)
        var o = 0, found: [(UInt32, Int)] = []
        while o + 8 <= d.count {
            let size = u32(d, o), type = u32(d, o + 4)
            if size < 8 || type == 0 { break }
            if type == objectAddedEx, size >= 18, o + 18 <= d.count {
                found.append((UInt32(u32(d, o + 8)), u16(d, o + 16)))  // handle, storage id, format
            }
            o += size
        }
        return found
    }

    /// GetViewFinderData returns records; the JPEG starts at its SOI marker.
    static func liveViewJPEG(_ data: Data) -> Data? {
        let d = payload(data)
        guard let soi = d.range(of: Data([0xFF, 0xD8])) else { return nil }
        return Data(d[soi.lowerBound...])
    }

    private static func append16(_ d: inout Data, _ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    private static func append32(_ d: inout Data, _ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    static func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
    static func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) | u16(d, o + 2) << 16 }
}
