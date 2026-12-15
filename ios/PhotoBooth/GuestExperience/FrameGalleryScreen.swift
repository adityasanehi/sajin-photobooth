import SwiftUI

/// 02 Frame gallery: a shelf of real strip previews like collectibles. Collection tabs jump along the shelf;
/// tap a strip to pick it, continue to the camera.
struct FrameGalleryScreen: View {
    @EnvironmentObject var app: AppModel
    @State private var selectedID: String?
    @State private var activeCollection: String?
    @State private var previews: [String: UIImage] = [:]

    private var frames: [FrameDefinition] { app.availableFrames }
    private var collections: [String] {
        frames.reduce(into: [String]()) { if !$0.contains($1.collection) { $0.append($1.collection) } }
    }
    private var selected: FrameDefinition? { frames.first { $0.id == selectedID } ?? frames.first }

    var body: some View {
        GeometryReader { geo in
            let land = geo.isLandscape
            let pad = land ? Spacing.xl : Spacing.l
            let shelf = geo.size.height * (land ? 0.5 : 0.52)
            ScrollViewReader { reader in
                VStack(alignment: .leading, spacing: 0) {
                    if land {
                        HStack(alignment: .center, spacing: Spacing.l) {
                            Eyebrow(step: 2, text: "Choose a frame").fixedSize()
                            tabs(reader)
                        }
                        .padding(.top, Spacing.m)
                        Headline(text: "Pick your strip.", size: 72).fixedSize()
                    } else {
                        titleBlock.padding(.top, Spacing.xl)
                        tabs(reader).padding(.top, Spacing.m)
                    }
                    Hairline().padding(.top, Spacing.m)
                    Spacer(minLength: Spacing.s)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .bottom, spacing: Spacing.l) {
                            ForEach(frames) { frame in card(frame, height: shelf).id(frame.id) }
                        }
                        .padding(.horizontal, pad)
                    }
                    .padding(.horizontal, -pad)
                    Spacer(minLength: Spacing.s)
                    actionBar(width: geo.size.width - pad * 2)
                }
                .padding(.horizontal, pad)
                .padding(.bottom, land ? Spacing.l : Spacing.xl)
            }
        }
        .background(Palette.paper.ignoresSafeArea())
        .onAppear {
            selectedID = app.session?.frame.id ?? frames.first?.id
            activeCollection = selected?.collection
            for f in frames { previews[f.id] = app.frames.previewImage(for: f) }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Eyebrow(step: 2, text: "Choose a frame")
            Headline(text: "Pick your strip.", size: 72).fixedSize()
        }
    }

    private func tabs(_ reader: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.l) {
                ForEach(collections, id: \.self) { name in
                    Button {
                        Haptic.tap()
                        activeCollection = name
                        if let first = frames.first(where: { $0.collection == name }) {
                            withAnimation(Motion.gentle(.easeInOut(duration: 0.5))) { reader.scrollTo(first.id, anchor: .leading) }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(name).font(Typo.title(19))
                                .foregroundColor(activeCollection == name ? Palette.ink : Palette.inkSoft)
                            Rectangle().fill(activeCollection == name ? Palette.ink : Color.clear).frame(height: 2)
                        }
                        .fixedSize()
                        .frame(minHeight: Touch.minimum)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(activeCollection == name ? .isSelected : [])
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ frame: FrameDefinition, height: CGFloat) -> some View {
        let isSelected = frame.id == selected?.id
        let number = (frames.firstIndex(of: frame) ?? 0) + 1
        let stripH = height - 60
        let wide = min(stripH * 1.3, stripH * frame.aspectRatio)
        let size = frame.aspectRatio > 1
            ? CGSize(width: wide, height: wide / frame.aspectRatio)
            : CGSize(width: stripH * frame.aspectRatio, height: stripH)
        return Button {
            Haptic.tap()
            withAnimation(Motion.gentle(Motion.snap)) {
                selectedID = frame.id
                activeCollection = frame.collection
            }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                Spacer(minLength: 0)
                StripView(frame: frame, image: previews[frame.id], urls: GuestSamples.shifted(by: number))
                    .frame(width: size.width, height: size.height)
                    .padding(isSelected ? 8 : 0)
                    .overlay(Rectangle().stroke(Palette.ink, lineWidth: isSelected ? 2 : 0))
                    .padding(isSelected ? 0 : 8)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%02d", number))
                        .foregroundColor(isSelected ? Palette.accent : Palette.inkSoft)
                    Text(frame.name.uppercased()).kerning(1.2)
                        .foregroundColor(isSelected ? Palette.ink : Palette.inkSoft)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .font(Typo.mono(13))
                .frame(width: max(size.width + 16, 120), height: 40, alignment: .topLeading)
            }
            .frame(height: height, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(frame.name), \(frame.collection)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func actionBar(width: CGFloat) -> some View {
        HStack(spacing: Spacing.m) {
            TextAction(title: "← Back") { app.reset() }
            Spacer()
            StepIndicator(current: 2)
            Spacer()
            InkButton(title: "Use \(selected?.name ?? "frame")", enabled: selected != nil) {
                if let selected { app.choose(selected) }
            }
            .frame(width: min(380, width * 0.45))
        }
    }
}
