import SwiftUI

/// Ordered pick logic for the contact sheet. Position in the array = slot in the strip.
enum SelectionRules {
    /// Tap on a photo: deselect if picked (later picks move up), else append while under `limit`.
    static func toggle<ID: Equatable>(_ id: ID, in selection: [ID], limit: Int) -> [ID] {
        var s = selection
        if let i = s.firstIndex(of: id) { s.remove(at: i) } else if s.count < limit { s.append(id) }
        return s
    }

    static func swap<ID>(_ a: Int, _ b: Int, in selection: [ID]) -> [ID] {
        guard selection.indices.contains(a), selection.indices.contains(b) else { return selection }
        var s = selection
        s.swapAt(a, b)
        return s
    }
}

/// 04 Photo selection: contact sheet, ordered picks, swap order, filters, live strip preview.
struct PhotoSelectScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        if let session = app.session { PhotoSelectContent(session: session) }
    }
}

private struct PhotoSelectContent: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var session: BoothSession
    @StateObject private var renderer = StripRenderer()
    @State private var lifted: Int?
    @State private var stripHeight: CGFloat = 600

    private var limit: Int { session.frame.requiredPhotos }
    private var picked: Int { session.selection.count }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            if geo.isLandscape {
                let pad = Spacing.xl
                let side = max(260, w * 0.24)
                let left = w - pad * 2 - side - Spacing.xl
                // Top content and bottom action bar are separate rows: nothing can overlap the preview.
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: Spacing.xl) {
                        VStack(alignment: .leading, spacing: 0) {
                            header
                            Spacer(minLength: Spacing.m)
                            sheet(width: left, height: h - 360, columns: 3)
                            Spacer(minLength: 0)
                        }
                        .frame(width: left, alignment: .leading)
                        previewColumn(width: side, stripMax: h - 400)
                    }
                    .padding(.top, Spacing.l)
                    HStack(alignment: .center, spacing: Spacing.m) {
                        filters
                        Spacer()
                        StepIndicator(current: 4)
                        Spacer()
                        continueButton.frame(width: min(380, w * 0.32))
                    }
                    .frame(height: Touch.primary + Spacing.m)
                }
                .padding(.horizontal, pad)
                .padding(.bottom, Spacing.l)
            } else {
                let pad = Spacing.l
                let side = w * 0.27
                let left = w - pad * 2 - side - Spacing.l
                VStack(alignment: .leading, spacing: 0) {
                    header.padding(.top, Spacing.xl)
                    Spacer(minLength: Spacing.m)
                    HStack(alignment: .top, spacing: Spacing.l) {
                        sheet(width: left, height: h * 0.5, columns: 2)
                        previewColumn(width: side, stripMax: h * 0.5 - 140)
                    }
                    Spacer(minLength: Spacing.m)
                    filters
                    Spacer(minLength: Spacing.m)
                    HStack {
                        StepIndicator(current: 4)
                        Spacer()
                        continueButton.frame(width: min(420, w * 0.55))
                    }
                }
                .padding(.horizontal, pad)
                .padding(.bottom, Spacing.xl)
            }
        }
        .background(Palette.paper.ignoresSafeArea())
        .onAppear(perform: refresh)
        .onChange(of: session.selection) { _ in refresh() }
        .onChange(of: session.filter) { _ in refresh() }
        .onChange(of: stripHeight) { _ in refresh() }
    }

    private func refresh() {
        renderer.render(frame: session.frame, urls: session.selectedPhotos.map(\.thumbnailURL), filter: session.filter,
                        height: min(stripHeight * UIScreen.main.scale, 1600))
    }

    // MARK: Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Eyebrow(step: 4, text: "Choose your favourites")
            HStack(alignment: .lastTextBaseline) {
                Headline(text: picked == limit ? "Perfect." : "Pick \(spelled(limit)).", size: 72).fixedSize()
                Spacer(minLength: Spacing.m)
                (Text("\(picked)").foregroundColor(Palette.accent) + Text(" / \(limit) SELECTED").foregroundColor(Palette.ink))
                    .font(Typo.mono(15)).kerning(2)
                    .padding(.bottom, 12)
            }
        }
    }

    /// Contact sheet on a recessed bed, film-edge numbering under each frame.
    private func sheet(width: CGFloat, height: CGFloat, columns cols: Int) -> some View {
        let inset: CGFloat = 20, gap: CGFloat = 16, label: CGFloat = 26
        let rows = max(1, Int(ceil(Double(session.photos.count) / Double(cols))))
        let innerW = width - inset * 2, innerH = height - inset * 2
        let cellW = max(80, min((innerW - gap * CGFloat(cols - 1)) / CGFloat(cols),
                                ((innerH - gap * CGFloat(rows - 1)) / CGFloat(rows) - label) / 0.75))
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellW), spacing: gap, alignment: .leading), count: cols),
                         alignment: .leading, spacing: gap) {
            ForEach(Array(session.photos.enumerated()), id: \.element.id) { i, photo in
                cell(photo, number: i + 1, width: cellW)
            }
        }
        .padding(inset)
        .background(Palette.paperDeep)
    }

    private func cell(_ photo: CapturedPhoto, number: Int, width: CGFloat) -> some View {
        let order = session.selection.firstIndex(of: photo.id)
        let full = picked >= limit && order == nil
        return Button {
            Haptic.tap()
            lifted = nil
            withAnimation(Motion.gentle(Motion.snap)) {
                session.selection = SelectionRules.toggle(photo.id, in: session.selection, limit: limit)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                GuestPhoto(url: photo.thumbnailURL)
                    .frame(width: width - 10, height: width * 0.75 - 10)
                    .overlay(OrderBadge(order: order.map { $0 + 1 }).padding(10), alignment: .topTrailing)
                    .padding(5)
                    .overlay(Rectangle().stroke(Palette.ink, lineWidth: order == nil ? 0 : 3))
                    .opacity(full ? 0.45 : 1)
                Text("▸ \(number)A").font(Typo.mono(11)).kerning(1.5).foregroundColor(Palette.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(order.map { "Photo \(number), pick \($0 + 1)" } ?? "Photo \(number)")
    }

    private func previewColumn(width: CGFloat, stripMax: CGFloat) -> some View {
        let frame = session.frame
        let height = min(stripMax, width / frame.aspectRatio)
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Text("LIVE PREVIEW").font(Typo.mono(13)).kerning(2).foregroundColor(Palette.inkSoft)
            StripView(frame: frame, image: renderer.failed ? nil : renderer.image,
                      urls: session.selectedPhotos.map(\.thumbnailURL))
                .frame(width: height * frame.aspectRatio, height: height)
                .onAppear { stripHeight = height }
                .onChange(of: height) { stripHeight = $0 }
            rail(width: width).padding(.top, Spacing.xs)
        }
        .frame(width: width, alignment: .leading)
    }

    /// Order chips: tap one, then another, to swap their places on the strip.
    private func rail(width: CGFloat) -> some View {
        let gap: CGFloat = 8
        let chip = min(Touch.minimum, (width - gap * CGFloat(limit - 1)) / CGFloat(limit))
        return VStack(alignment: .leading, spacing: 8) {
            Text(lifted == nil ? "ORDER · TAP TWO TO SWAP" : "NOW TAP WHERE IT GOES")
                .font(Typo.mono(11)).kerning(1.5)
                .foregroundColor(lifted == nil ? Palette.inkSoft : Palette.accent)
            HStack(spacing: gap) {
                ForEach(0..<limit, id: \.self) { i in
                    let photo = session.selectedPhotos[safe: i]
                    Button {
                        guard photo != nil else { return }
                        Haptic.tap()
                        if let a = lifted {
                            withAnimation(Motion.gentle(Motion.snap)) {
                                session.selection = SelectionRules.swap(a, i, in: session.selection)
                            }
                            lifted = nil
                        } else {
                            lifted = i
                        }
                    } label: {
                        ZStack(alignment: .topLeading) {
                            if let photo {
                                GuestPhoto(url: photo.thumbnailURL, maxPixel: 200)
                            } else {
                                Rectangle().stroke(Palette.ink.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            }
                            Text("\(i + 1)").font(Typo.mono(12)).foregroundColor(Palette.paper)
                                .frame(width: 20, height: 20).background(photo == nil ? Palette.inkSoft : Palette.ink)
                        }
                        .frame(width: chip, height: chip)
                        .overlay(Rectangle().stroke(Palette.accent, lineWidth: lifted == i ? 3 : 0))
                        .offset(y: lifted == i && !Motion.reduceMotion ? -6 : 0)
                    }
                    .buttonStyle(.plain)
                    .disabled(photo == nil)
                    .accessibilityLabel(photo == nil ? "Slot \(i + 1), empty" : "Slot \(i + 1), tap to move")
                }
            }
        }
    }

    @ViewBuilder private var filters: some View {
        if app.config.filtersEnabled {
            HStack(spacing: Spacing.m) {
                Text("FILTER").font(Typo.mono(13)).kerning(2).foregroundColor(Palette.inkSoft)
                ForEach(PhotoFilter.allCases) { f in
                    Button {
                        Haptic.tap()
                        session.filter = f
                    } label: {
                        VStack(spacing: 6) {
                            Text(f.title).font(Typo.title(19))
                                .foregroundColor(session.filter == f ? Palette.ink : Palette.inkSoft)
                            Rectangle().fill(session.filter == f ? Palette.ink : Color.clear).frame(height: 2)
                        }
                        .fixedSize()
                        .frame(minWidth: Touch.minimum, minHeight: Touch.minimum)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(session.filter == f ? .isSelected : [])
                }
            }
        }
    }

    private var continueButton: some View {
        let left = limit - picked
        return InkButton(title: left == 0 ? "Preview my strip" : "Pick \(left == 1 ? "one" : spelled(left)) more",
                         enabled: left == 0) {
            app.confirmSelection()
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
