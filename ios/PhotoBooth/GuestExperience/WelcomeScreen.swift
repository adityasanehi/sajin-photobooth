import SwiftUI

/// 01 Attract screen: wordmark, editorial headline, tilted sample strips drifting slowly. Tap anywhere to start.
struct WelcomeScreen: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let land = geo.isLandscape
            let pad = land ? Spacing.xl : Spacing.l
            ZStack(alignment: .topLeading) {
                Palette.paper
                if land {
                    StripDrift(frames: app.availableFrames, library: app.frames, columns: 2)
                        .frame(width: w * 0.36, height: h)
                        .clipped()
                        .offset(x: w * 0.64)
                }
                VStack(alignment: .leading, spacing: 0) {
                    topRow.frame(height: 120)
                    Spacer(minLength: land ? 24 : 16)
                    Eyebrow(step: 1, text: "네컷 사진 · Self photo booth").padding(.bottom, 16)
                    Headline(text: app.config.headline, size: land ? min(h * 0.145, 124) : min(w * 0.135, 124))
                        .frame(maxWidth: land ? w * 0.6 - pad : .infinity, alignment: .leading)
                    if land {
                        facts.padding(.top, 40)
                        Spacer()
                        HStack(spacing: Spacing.m) {
                            startBar.frame(width: min(420, w * 0.36))
                            Text("FREE · NO APP · NO SIGN-UP").font(Typo.mono(13)).kerning(1.5).foregroundColor(Palette.inkSoft)
                        }
                    } else {
                        // Collage gets its own bounded band between headline and facts: nothing cuts through text.
                        StripDrift(frames: app.availableFrames, library: app.frames, columns: 3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .padding(.horizontal, -pad)
                            .padding(.vertical, Spacing.m)
                        facts.padding(.bottom, Spacing.s)
                        startBar
                    }
                }
                .padding(.horizontal, pad)
                .padding(.bottom, land ? Spacing.xl : Spacing.l)
                .frame(width: w, height: h, alignment: .topLeading)
            }
            .contentShape(Rectangle())
            .onTapGesture { Haptic.confirm(); app.start() }
        }
        .ignoresSafeArea()
        .onAppear {
            #if DEBUG
            GuestDebug.runOnce(app)
            #endif
        }
    }

    private var topRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.l) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("SAJIN").font(Typo.display(28)).kerning(-0.5)
                Text("사진").font(Typo.title(22))
            }
            .foregroundColor(Palette.ink)
            if !app.config.venueName.isEmpty {
                Text(app.config.venueName.uppercased()).font(Typo.mono(13)).kerning(2).foregroundColor(Palette.inkSoft)
            }
            Spacer()
        }
    }

    private var facts: some View {
        Text("\(app.config.captureCount) SHOTS  ·  PICK \(app.config.selectionCount)  ·  SCAN TO KEEP")
            .font(Typo.mono(14)).kerning(2).foregroundColor(Palette.inkSoft)
    }

    /// Visual cue only: the whole screen is the tap target.
    private var startBar: some View {
        HStack {
            Text(app.config.welcomeSubline.isEmpty ? "Tap to start" : app.config.welcomeSubline).font(Typo.label)
            Spacer()
            Text("→").font(Typo.title(30))
        }
        .padding(.horizontal, 28)
        .frame(height: Touch.primary)
        .foregroundColor(Palette.paper)
        .background(Palette.ink)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Columns of strip previews drifting vertically, alternating direction. One linear repeating offset per
/// column (Core Animation does the work), no blur, no per-frame layout. Static under Reduce Motion.
private struct StripDrift: View {
    let frames: [FrameDefinition]
    let library: FrameLibrary
    let columns: Int
    @State private var previews: [(FrameDefinition, UIImage?)] = []
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 36
            let colW = (geo.size.width - gap * CGFloat(columns + 1)) / CGFloat(columns)
            // 20 fps is plenty for a ~15 pt/s drift and keeps an A8X idle. Offsets only; nothing re-decodes.
            TimelineView(.periodic(from: start, by: Motion.reduceMotion ? 3600 : 0.05)) { ctx in
                let t = Motion.reduceMotion ? 0 : CGFloat(ctx.date.timeIntervalSince(start))
                HStack(alignment: .top, spacing: gap) {
                    ForEach(0..<columns, id: \.self) { c in
                        let items = column(c)
                        let setHeight = max(1, items.reduce(CGFloat(0)) { $0 + colW / max($1.0.aspectRatio, 0.2) + gap })
                        let travel = (t * (14 + CGFloat(c) * 4) + CGFloat(c) * colW * 0.9).truncatingRemainder(dividingBy: setHeight)
                        VStack(spacing: gap) {
                            ForEach(0..<(items.count * 2), id: \.self) { i in
                                let item = items[i % items.count]
                                StripView(frame: item.0, image: item.1, urls: GuestSamples.shifted(by: i + c * 2))
                                    .frame(width: colW, height: colW / max(item.0.aspectRatio, 0.2))
                                    .rotationEffect(.degrees([-3, 2.5, -1.5, 3][(i + c) % 4]))
                            }
                        }
                        .offset(y: c % 2 == 0 ? -travel : travel - setHeight)
                    }
                }
                .padding(.horizontal, gap)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }
        }
        .task(id: frames.map(\.id)) {
            previews = frames.isEmpty ? [(Self.plainStrip, nil)] : frames.map { ($0, library.previewImage(for: $0)) }
        }
    }

    /// Plain ivory 4-cut used only to dress the attract loop before any frame pack is installed.
    private static let plainStrip = FrameDefinition(
        id: "_welcome", name: "", collection: "", canvas: CanvasSize(width: 1200, height: 3600), background: "#FBF9F4",
        slots: (0..<4).map { FrameSlot(x: 0.06, y: 0.04 + Double($0) * 0.205, width: 0.88, height: 0.19) })

    /// Strips for column `c`: the frames rotated so neighbouring columns differ. Never empty once frames exist.
    private func column(_ c: Int) -> [(FrameDefinition, UIImage?)] {
        guard !previews.isEmpty else { return [] }
        let rotated = Array(previews[(c % previews.count)...] + previews[..<(c % previews.count)])
        return rotated.count >= 3 ? rotated : rotated + rotated + rotated
    }
}

/// Bundled sample photos (frames agent's Resources/SamplePhotos) used to dress previews before a guest has shot anything.
enum GuestSamples {
    static let urls: [URL] = {
        guard let dir = Bundle.main.url(forResource: "SamplePhotos", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }()

    static func shifted(by n: Int) -> [URL] {
        guard !urls.isEmpty else { return [] }
        let k = n % urls.count
        return Array(urls[k...] + urls[..<k])
    }
}
