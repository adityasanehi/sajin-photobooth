import SwiftUI

/// 05 Final preview: the finished strip prints out of a slot; swap frames without retaking, start over, or confirm.
struct FinalPreviewScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        if let session = app.session { FinalPreviewContent(session: session) }
    }
}

private struct FinalPreviewContent: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var session: BoothSession
    @StateObject private var renderer = StripRenderer()
    @State private var revealed = Motion.reduceMotion
    @State private var thumbs: [String: UIImage] = [:]
    @State private var stripHeight: CGFloat = 800

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            if geo.isLandscape {
                HStack(spacing: 0) {
                    stage(maxWidth: w * 0.42 - 96, maxHeight: h - 140)
                        .frame(width: w * 0.42, height: h)
                        .background(Palette.paperDeep.ignoresSafeArea())
                    controls(titleSize: 76)
                        .padding(.horizontal, max(40, w * 0.05))
                }
            } else {
                VStack(spacing: 0) {
                    stage(maxWidth: w - 160, maxHeight: h * 0.4)
                        .frame(width: w, height: h * 0.45)
                        .background(Palette.paperDeep.ignoresSafeArea())
                    controls(titleSize: 64)
                        .padding(.horizontal, max(40, w * 0.06))
                }
            }
        }
        .background(Palette.paper.ignoresSafeArea())
        .onAppear {
            for f in app.switchableFrames { thumbs[f.id] = app.frames.previewImage(for: f) }
            refresh(debounce: 0)
        }
        .onChange(of: session.frame) { _ in refresh(debounce: 0.05) }
        .onChange(of: stripHeight) { _ in refresh(debounce: 0.05) }
        .onChange(of: renderer.image) { _ in reveal() }
        .onChange(of: renderer.failed) { _ in reveal() }
    }

    private func refresh(debounce: Double) {
        // Full-resolution captures here: this is the guest's last look before it's final.
        renderer.render(frame: session.frame, urls: session.selectedPhotos.map(\.fileURL), filter: session.filter,
                        height: min(stripHeight * UIScreen.main.scale, 2400), debounce: debounce)
    }

    private func reveal() {
        guard !revealed else { return }
        Haptic.success()
        withAnimation(.easeOut(duration: 1.6)) { revealed = true }
    }

    /// The strip emerging below a printer slot.
    private func stage(maxWidth: CGFloat, maxHeight: CGFloat) -> some View {
        let frame = session.frame
        let height = min(maxHeight, maxWidth / frame.aspectRatio)
        let width = height * frame.aspectRatio
        return VStack(spacing: 0) {
            Rectangle().fill(Palette.ink).frame(width: width + 48, height: 4)
            StripView(frame: frame, image: renderer.failed ? nil : renderer.image,
                      urls: session.selectedPhotos.map(\.thumbnailURL))
                .frame(width: width, height: height)
                .offset(y: revealed ? 0 : -height)
                .frame(width: width, height: height, alignment: .top)
                .clipped()
                .id(frame.id) // fresh cross-fade when the frame changes
                .transition(.opacity)
        }
        .onAppear { stripHeight = height }
        .onChange(of: height) { stripHeight = $0 }
    }

    private func controls(titleSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(step: 5, text: "Final check").padding(.top, Spacing.l)
            Headline(text: "That's a\nkeeper.", size: titleSize).padding(.top, Spacing.s)
            VStack(alignment: .leading, spacing: 12) {
                meta("Frame", session.frame.name)
                meta("Filter", session.filter.title)
                meta("Cuts", "\(session.selection.count) of \(session.photos.count)")
            }
            .padding(.top, Spacing.m)
            Spacer(minLength: Spacing.m)
            Hairline()
            Text("TRY ANOTHER FRAME — NO RETAKE").font(Typo.mono(13)).kerning(2).foregroundColor(Palette.inkSoft)
                .padding(.top, Spacing.m)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: Spacing.s) {
                    ForEach(app.switchableFrames) { frame in frameChip(frame) }
                }
                .padding(.vertical, 12)
            }
            Spacer(minLength: Spacing.m)
            HStack(spacing: Spacing.m) {
                TextAction(title: "Start over") { app.reset() }
                Spacer()
                InkButton(title: "Get my photos") { app.confirmPreview() }.frame(width: 340)
            }
            .padding(.bottom, Spacing.l)
        }
    }

    private func meta(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(key.uppercased()).font(Typo.mono(13)).kerning(2).foregroundColor(Palette.inkSoft).frame(width: 120, alignment: .leading)
            Text(value).font(Typo.title(19)).foregroundColor(Palette.ink)
        }
    }

    private func frameChip(_ frame: FrameDefinition) -> some View {
        let isCurrent = frame.id == session.frame.id
        let h: CGFloat = 132
        return Button {
            guard !isCurrent else { return }
            Haptic.tap()
            withAnimation(.easeInOut(duration: 0.25)) { app.changeFrame(frame) }
        } label: {
            StripView(frame: frame, image: thumbs[frame.id], urls: session.selectedPhotos.map(\.thumbnailURL))
                .frame(width: min(h * frame.aspectRatio, h * 1.4), height: min(h, h * 1.4 / frame.aspectRatio))
                .padding(5)
                .overlay(Rectangle().stroke(Palette.ink, lineWidth: isCurrent ? 3 : 0))
                .frame(minHeight: Touch.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(frame.name)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
