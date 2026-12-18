import SwiftUI
import UIKit

/// Screen 03: a timed sequence of `config.captureCount` shots on a darkroom surface.
struct CameraScreen: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject private var camera = CameraController.shared

    @State private var shot = 0              // 0-based shot in progress
    @State private var taken = 0
    @State private var count: Int?          // countdown numeral on screen
    @State private var flash = false
    @State private var blink = false
    @State private var review: UIImage?
    @State private var failed = false
    @State private var attempt = 0           // bump to restart the whole sequence

    private var total: Int { app.session.map { app.config.shots(for: $0.frame) } ?? max(1, app.config.captureCount) }

    var body: some View {
        GeometryReader { geo in
            let portrait = geo.size.height > geo.size.width
            let margin = portrait ? Spacing.l : Spacing.xl
            ZStack {
                Palette.night.ignoresSafeArea()
                VStack(alignment: .leading, spacing: Spacing.m) {
                    header
                    viewfinder(height: geo.size.height)
                    footer
                }
                .padding(.horizontal, margin)
                .padding(.vertical, Spacing.m)

                if let problem = problem {
                    CameraProblemView(problem: problem,
                                      retry: { failed = false; camera.retry(position: app.config.cameraPosition); attempt += 1 },
                                      startOver: { app.reset() })
                        .transition(.opacity)
                }

                // Selfie illumination: genuinely lights the guest's face for the front camera.
                Color.white.opacity(flash ? 1 : 0).ignoresSafeArea().allowsHitTesting(false)
            }
        }
        .task(id: attempt) { await runSequence() }
        .onDisappear { Brightness.restore() }
    }

    // MARK: Layout

    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Label(text: "Shot \(String(format: "%02d", min(shot + 1, total))) — 촬영", color: Palette.onInkSoft)
                ticks
            }
            Spacer()
            Button("Start over") { app.reset() }
                .buttonStyle(QuietButton())
        }
    }

    private var ticks: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { i in
                Rectangle()
                    .fill(i < taken ? Palette.onInk : i == shot ? Palette.accent : Palette.onInk.opacity(0.2))
                    .frame(width: 28, height: 3)
            }
            Text("\(String(format: "%02d", taken)) / \(String(format: "%02d", total))")
                .font(Typo.mono(14))
                .foregroundColor(Palette.onInk)
                .padding(.leading, Spacing.xs)
        }
        .animation(Motion.gentle(Motion.snap), value: taken)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(taken) of \(total) photos taken")
    }

    private func viewfinder(height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            CameraLivePreview(position: app.config.cameraPosition)
                .scaleEffect(blink && !Motion.reduceMotion ? 0.985 : 1)

            // Shutter: a quick dip to black, like a leaf shutter closing.
            Palette.night.opacity(blink ? 0.75 : 0).allowsHitTesting(false)

            if let review = review {
                Color.clear
                    .overlay(Image(uiImage: review).resizable().scaledToFill())
                    .clipped()
                    .transition(Motion.reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 1.04)))
            }

            if let count = count {
                Text("\(count)")
                    .font(.system(size: min(320, height * 0.36), weight: .black))
                    .monospacedDigit()
                    .foregroundColor(count == 1 ? Palette.accent : Palette.onInk)
                    .shadow(color: Palette.night.opacity(0.35), radius: 16)
                    .padding(.leading, Spacing.l)
                    .padding(.bottom, Spacing.s)
                    .id(count)
                    .transition(Motion.reduceMotion ? .opacity
                                : .asymmetric(insertion: .scale(scale: 1.25).combined(with: .opacity), removal: .opacity))
                    .accessibilityLabel("\(count)")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .layoutPriority(-1)
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(caption)
                .font(Typo.serif(40))
                .foregroundColor(Palette.onInk)
                .id(caption)
                .transition(.opacity)
            Spacer()
            FilmEdge(frame: shot + 1)
        }
        .animation(.easeInOut(duration: 0.25), value: caption)
    }

    private var caption: String {
        if review != nil { return taken == total ? "That's the roll." : "Nice. Next one." }
        if count != nil { return "Look at the camera." }
        return camera.status == .running ? "Get ready." : "Waking the camera…"
    }

    private var problem: CameraProblemView.Problem? {
        if failed { return .failed }
        switch camera.status {
        case .denied: return .denied
        case .unavailable: return .unavailable
        case .failed: return .failed
        default: return nil
        }
    }

    // MARK: Sequence

    private func runSequence() async {
        let config = app.config
        guard let session = app.session else { return }
        shot = 0; taken = 0; review = nil; count = nil
        var photos: [CapturedPhoto] = []
        do {
            try await waitForCamera()
            try await pause(0.8)
            for i in 0..<total {
                shot = i
                for n in stride(from: max(1, config.countdownSeconds), through: 1, by: -1) {
                    try await waitForCamera()
                    if n == max(1, config.countdownSeconds) { camera.prepareShot() }
                    withAnimation(Motion.reduceMotion ? .easeInOut(duration: 0.2) : Motion.tick) { count = n }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    app.touch()
                    try await pause(1)
                }
                withAnimation(.easeOut(duration: 0.12)) { count = nil }
                let photo = try await shoot(index: i + 1, session: session, config: config)
                photos.append(photo)
                taken = i + 1
                app.touch()
                try await showReview(photo)
            }
            app.capturesFinished(photos)
        } catch is CancellationError {
            // Left the screen (start over / idle reset).
        } catch {
            failed = true
        }
    }

    private func shoot(index: Int, session: BoothSession, config: AppConfig) async throws -> CapturedPhoto {
        if config.screenFlash {
            withAnimation(Motion.flashIn) { flash = true }
            Brightness.max()
            try await pause(0.3) // let auto-exposure settle on the lit face
        }
        withAnimation(.easeIn(duration: 0.08)) { blink = true }
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred() // no-op on iPads without a Taptic Engine
        defer {
            withAnimation(Motion.flashOut) { flash = false; blink = false }
            Brightness.restore()
        }
        var lastError: Error?
        for _ in 0..<3 {
            do {
                return try await camera.capture(index: index, into: session.folder, config: config)
            } catch {
                lastError = error
                try await waitForCamera()
            }
        }
        throw lastError ?? CameraController.CaptureError.notRunning
    }

    private func showReview(_ photo: CapturedPhoto) async throws {
        let url = photo.fileURL
        let cg = await Task.detached(priority: .userInitiated) { CaptureWriter.downsample(url, maxPixel: 1400) }.value
        withAnimation(Motion.reduceMotion ? .easeInOut(duration: 0.25) : Motion.reveal) { review = cg.map(UIImage.init) }
        try await pause(1.1)
        withAnimation(.easeInOut(duration: 0.3)) { review = nil }
        try await pause(0.4)
    }

    /// Holds while the camera is interrupted or starting. Doesn't feed the idle timer, so a dead camera still resets.
    private func waitForCamera() async throws {
        while camera.status != .running || failed {
            try await pause(0.2)
        }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}

/// Full-brightness during the selfie flash, then back to whatever was set before.
@MainActor
private enum Brightness {
    private static var saved: CGFloat?
    static func max() {
        if saved == nil { saved = UIScreen.main.brightness }
        UIScreen.main.brightness = 1
    }
    static func restore() {
        if let saved { UIScreen.main.brightness = saved }
        saved = nil
    }
}

/// Designed failure state: never a crash, always a way out, with a line for staff.
struct CameraProblemView: View {
    enum Problem { case denied, unavailable, failed }
    let problem: Problem
    let retry: () -> Void
    let startOver: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Palette.night.ignoresSafeArea()
            VStack(alignment: .leading, spacing: Spacing.m) {
                Label(text: "Camera — 카메라", color: Palette.accent)
                Text(title)
                    .font(Typo.headline)
                    .foregroundColor(Palette.onInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Please ask a member of staff.")
                    .font(Typo.body(24))
                    .foregroundColor(Palette.onInk)
                Hairline(color: Palette.onInk.opacity(0.2)).frame(maxWidth: 520)
                Text(staffNote)
                    .font(Typo.mono(14))
                    .foregroundColor(Palette.onInkSoft)
                    .frame(maxWidth: 520, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Spacing.m) {
                    Button("Try again", action: retry)
                        .buttonStyle(SolidButton())
                    Button("Start over", action: startOver)
                        .buttonStyle(QuietButton())
                }
                .padding(.top, Spacing.s)
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    private var title: String {
        switch problem {
        case .denied: return "The camera\nis switched off."
        case .unavailable: return "No camera\nfound."
        case .failed: return "The camera\nstopped."
        }
    }

    private var staffNote: String {
        switch problem {
        case .denied: return "STAFF: Settings › Privacy & Security › Camera › Sajin → on. The app restarts; reopen it."
        case .unavailable: return "STAFF: this device reports no usable camera. Check Screen Time camera restrictions."
        case .failed: return "STAFF: tap Try again. If it repeats, close other camera apps or restart the iPad."
        }
    }
}

// Local primitives for the dark camera surface. Swap for DesignSystem components once they settle.

private struct Label: View {
    let text: String
    var color: Color
    var body: some View {
        Text(text.uppercased()).font(Typo.mono(13)).tracking(2).foregroundColor(color)
    }
}

/// Underlined text action on `night`; hit area ≥ Touch.minimum.
private struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.title(17)).textCase(.uppercase)
            .foregroundColor(Palette.onInk)
            .padding(.bottom, 3)
            .overlay(Rectangle().fill(Palette.onInk).frame(height: 1), alignment: .bottom)
            .frame(minWidth: Touch.minimum, minHeight: Touch.minimum)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// Ivory bar on `night`: the one primary action of the problem state.
private struct SolidButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.title(20)).textCase(.uppercase)
            .foregroundColor(Palette.ink)
            .padding(.horizontal, Spacing.l)
            .frame(minWidth: 240, minHeight: Touch.primary)
            .background(Palette.onInk)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}
