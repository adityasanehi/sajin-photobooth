import SwiftUI

/// Admin › Recent: this iPad's sessions a guest can still collect, so staff can re-show the QR.
struct RecentSection: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject private var uploads = AppModel.shared.uploads
    @State private var sessions: [SessionManifest] = []
    @State private var showing: SessionManifest?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sessions from this iPad that a guest can still collect. Tap an uploaded one to show its QR again.")
                .font(Typo.body(16)).foregroundColor(Palette.inkSoft).padding(.bottom, Spacing.s)
            AdminGroup(title: "\(sessions.count) session\(sessions.count == 1 ? "" : "s")") {
                if sessions.isEmpty {
                    Text("Nothing to collect right now.").font(Typo.body(17)).foregroundColor(Palette.inkSoft)
                        .padding(.vertical, Spacing.m)
                }
                ForEach(sessions) { m in row(m) }
            }
        }
        .onAppear(perform: reload)
        .onReceive(uploads.$pending) { _ in reload() }
        .onReceive(uploads.$lastSuccess) { _ in reload() }
        .fullScreenCover(item: $showing) { m in
            RecentQRSheet(manifest: m, expires: SessionStore.linkExpiry(m, retentionHours: app.config.retentionHours),
                          frameName: frameName(m)) {
                // The guest holds the iPad here: closing must not drop them back into an unlocked admin console.
                showing = nil
                app.isAdminPresented = false
            }
        }
    }

    private func reload() {
        sessions = SessionStore.recent(SessionStore.allManifests(), now: Date(), retentionHours: app.config.retentionHours)
    }

    private func frameName(_ m: SessionManifest) -> String {
        if m.frameID == "test" { return "Delivery test" }
        return app.frames.frames.first { $0.id == m.frameID }?.name ?? m.frameID ?? "—"
    }

    @ViewBuilder private func row(_ m: SessionManifest) -> some View {
        let uploaded = m.status == .uploaded && m.downloadURL != nil
        VStack(spacing: 0) {
            HStack(spacing: Spacing.m) {
                StripThumb(url: m.strip.map { SessionStore.folder(m.id).appendingPathComponent($0) }, maxPixel: 200)
                    .frame(width: 48, height: 96)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.taken(m.createdAt)).font(Typo.body(18))
                    Text(frameName(m)).font(Typo.body(14)).foregroundColor(Palette.inkSoft)
                    if uploaded {
                        Text("Uploaded · link until \(Self.time(SessionStore.linkExpiry(m, retentionHours: app.config.retentionHours)))")
                            .font(Typo.mono(13))
                    } else {
                        Text("Waiting to upload\(m.lastError.map { " · \($0)" } ?? "")")
                            .font(Typo.mono(13)).foregroundColor(Palette.accent).lineLimit(2)
                    }
                }
                Spacer(minLength: Spacing.s)
                if uploaded {
                    AdminButton(title: "Show QR", filled: true) { showing = m }
                } else {
                    AdminButton(title: "Retry now") { app.uploads.add([m.id]); app.uploads.retryNow() }
                }
            }
            .padding(.vertical, Spacing.s)
            .contentShape(Rectangle())
            .onTapGesture { if uploaded { showing = m } }
            Rectangle().fill(Palette.rule).frame(height: 1)
        }
    }

    static func taken(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "Today \(time(d))"
            : DateFormatter.localizedString(from: d, dateStyle: .medium, timeStyle: .short)
    }

    /// "14:05" today, "Tue 14:05" otherwise.
    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }
}

/// Full-screen hand-over: big strip + the real QR, so staff can give the iPad to the guest.
struct RecentQRSheet: View {
    var manifest: SessionManifest
    var expires: Date
    var frameName: String
    var onClose: () -> Void

    var body: some View {
        ZStack {
            Palette.paper.ignoresSafeArea()
            HStack(spacing: Spacing.xl) {
                StripThumb(url: manifest.strip.map { SessionStore.folder(manifest.id).appendingPathComponent($0) }, maxPixel: 1400)
                    .aspectRatio(1 / 3, contentMode: .fit)
                    .padding(.vertical, Spacing.l)
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text("SCAN TO DOWNLOAD").font(Typo.mono(14)).tracking(2).foregroundColor(Palette.inkSoft)
                    if let link = manifest.downloadURL, let qr = QRCode.image(for: link.absoluteString, size: 320) {
                        Image(uiImage: qr).interpolation(.none).resizable().frame(width: 320, height: 320)
                            .padding(Spacing.s).background(Color.white)
                    }
                    Text("Expires at \(RecentSection.time(expires))").font(Typo.title(28))
                    Text("\(frameName) · \(RecentSection.taken(manifest.createdAt))")
                        .font(Typo.body(16)).foregroundColor(Palette.inkSoft)
                    AdminButton(title: "Done", filled: true, action: onClose).padding(.top, Spacing.m)
                }
            }
            .padding(Spacing.xl)
        }
        .foregroundColor(Palette.ink)
    }
}

/// ImageIO-downsampled strip, decoded off the main thread.
private struct StripThumb: View {
    var url: URL?
    var maxPixel: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.rule
            if let image { Image(uiImage: image).resizable().scaledToFit() }
        }
        .task {
            guard let url, image == nil else { return }
            let px = maxPixel
            image = await Task.detached(priority: .userInitiated) { GuestImages.downsample(url, maxPixel: px) }.value
        }
    }
}
