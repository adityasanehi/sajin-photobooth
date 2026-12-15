import SwiftUI
import Combine

/// 06 Delivery: finished strip beside an honest status. A QR appears only once the upload is confirmed.
struct DeliveryScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        if let session = app.session { DeliveryContent(session: session) }
    }
}

private struct DeliveryContent: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var session: BoothSession
    @StateObject private var renderer = StripRenderer()
    @State private var finalImage: UIImage?
    @State private var qr: UIImage?
    @State private var remaining: Int?
    @State private var stripHeight: CGFloat = 800
    @State private var sweep = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// Ready or queued: nothing more will happen on screen, so the auto-reset countdown runs.
    private var settled: Bool {
        switch session.delivery {
        case .ready, .queued: return true
        case .idle, .uploading: return false
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            if geo.isLandscape {
                HStack(spacing: 0) {
                    strip(maxWidth: w * 0.4 - 96, maxHeight: h - 140)
                        .frame(width: w * 0.4, height: h)
                    // Sized by height too: on a 4:3 iPad (768 pt tall) the fixed sizes pushed Done off screen.
                    status(titleSize: min(76, h * 0.07), qrSize: min(250, h * 0.26))
                        .padding(.horizontal, max(40, w * 0.05))
                }
            } else {
                VStack(spacing: 0) {
                    strip(maxWidth: w - 160, maxHeight: h * 0.26)
                        .frame(width: w, height: h * 0.30)
                    status(titleSize: min(68, h * 0.06), qrSize: min(260, w * 0.32, h * 0.2))
                        .padding(.horizontal, max(40, w * 0.06))
                }
            }
        }
        .background(Palette.paper.ignoresSafeArea())
        .onAppear {
            renderer.render(frame: session.frame, urls: session.selectedPhotos.map(\.thumbnailURL),
                            filter: session.filter, height: min(stripHeight * UIScreen.main.scale, 1600), debounce: 0)
            loadFinal()
            deliveryChanged()
            sweep = !Motion.reduceMotion
        }
        .onChange(of: session.compositeURL) { _ in loadFinal() }
        .onChange(of: session.delivery) { _ in deliveryChanged() }
        .onReceive(tick) { _ in
            guard let r = remaining else { return }
            if r <= 1 { remaining = nil; app.reset() } else { remaining = r - 1 }
        }
    }

    private func deliveryChanged() {
        if case .ready(let url) = session.delivery {
            qr = QRCode.image(for: url.absoluteString, size: 300)
            Haptic.success()
            remaining = max(5, Int(app.config.qrTimeout)) // full time to scan, even if a retry succeeded late
        } else {
            qr = nil
        }
        if settled, remaining == nil { remaining = max(5, Int(app.config.qrTimeout)) }
    }

    private func loadFinal() {
        guard let url = session.compositeURL else { return }
        let px = min(stripHeight * UIScreen.main.scale, 2000)
        Task {
            let image = await Task.detached(priority: .userInitiated) { GuestImages.downsample(url, maxPixel: px) }.value
            withAnimation(.easeInOut(duration: 0.4)) { finalImage = image }
        }
    }

    private func strip(maxWidth: CGFloat, maxHeight: CGFloat) -> some View {
        let frame = session.frame
        let height = min(maxHeight, maxWidth / frame.aspectRatio)
        return StripView(frame: frame, image: finalImage ?? (renderer.failed ? nil : renderer.image),
                         urls: session.selectedPhotos.map(\.thumbnailURL))
            .frame(width: height * frame.aspectRatio, height: height)
            .rotationEffect(.degrees(frame.aspectRatio < 1 ? -3 : -1.5))
            .onAppear { stripHeight = height }
    }

    private func status(titleSize: CGFloat, qrSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(step: 6, text: "사진 저장하기").padding(.top, Spacing.l)
            Headline(text: copy.title, size: titleSize)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .padding(.top, Spacing.s)
                .id(copy.title).transition(.opacity)
            Spacer(minLength: Spacing.m)
            HStack(alignment: .top, spacing: Spacing.l) {
                if let qr {
                    Image(uiImage: qr).interpolation(.none).resizable()
                        .frame(width: qrSize, height: qrSize)
                        .padding(22).background(Color.white)
                        .overlay(Rectangle().stroke(Palette.rule, lineWidth: 1))
                        .accessibilityLabel("QR code to download your photos")
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(copy.lead).font(Typo.title(19)).foregroundColor(Palette.ink)
                    Text(copy.body).font(Typo.body(18)).foregroundColor(Palette.inkSoft)
                    if !settled { progressLine.padding(.top, Spacing.s) }
                    if case .queued(let reason) = session.delivery, !reason.isEmpty {
                        Text(reason.uppercased()).font(Typo.mono(13)).kerning(2).foregroundColor(Palette.inkSoft).padding(.top, Spacing.s)
                    }
                    if case .ready = session.delivery {
                        Hairline().padding(.vertical, Spacing.s)
                        Text("LINK EXPIRES IN \(app.config.retentionHours) H\nPRIVATE · NOT LISTED ANYWHERE")
                            .font(Typo.mono(13)).kerning(2).lineSpacing(8).foregroundColor(Palette.inkSoft)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420, alignment: .leading)
            }
            .animation(Motion.gentle(Motion.reveal), value: qr != nil)
            Spacer(minLength: Spacing.m)
            countdownRule
            HStack(alignment: .top) {
                Text(remaining.map { String(format: "NEXT GUEST IN %d:%02d", $0 / 60, $0 % 60) } ?? " ")
                    .font(Typo.mono(13)).kerning(2).foregroundColor(Palette.inkSoft)
                Spacer()
                InkButton(title: "Done") { app.reset() }.frame(width: 300)
            }
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.l)
        }
    }

    private var copy: (title: String, lead: String, body: String) {
        switch session.delivery {
        case .idle:
            return ("Printing\nyour strip.", "Finishing it at full size.", "This takes a few seconds.")
        case .uploading:
            return ("Almost\nready.", "Preparing your private link…", "Your QR code appears here in a moment.")
        case .ready:
            return ("Scan to save\nyour photos.", "Open your phone camera and point it here.",
                    "Strip and all \(spelled(session.selection.count)) photos, full size. No app, no account.")
        case .queued:
            return ("Your photos\nare saved.", "They'll be ready to download shortly.",
                    "Please ask a member of staff and they'll help you get them.")
        }
    }

    /// Thin indeterminate bar: a short ink segment sliding along a rule.
    private var progressLine: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.rule)
                Rectangle().fill(Palette.ink).frame(width: g.size.width * 0.25)
                    .offset(x: sweep ? g.size.width * 0.75 : 0)
                    .animation(sweep ? .easeInOut(duration: 1.2).repeatForever() : nil, value: sweep)
            }
        }
        .frame(maxWidth: 420).frame(height: 3)
    }

    /// Full-width rule that drains as the auto-reset countdown runs.
    private var countdownRule: some View {
        let total = CGFloat(max(5, Int(app.config.qrTimeout)))
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.rule)
                Rectangle().fill(Palette.ink)
                    .frame(width: g.size.width * CGFloat(remaining ?? 0) / total)
                    .animation(.linear(duration: 1), value: remaining)
            }
        }
        .frame(height: 2)
    }
}
