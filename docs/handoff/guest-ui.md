# Handoff — guest-ui

## What I built (`ios/PhotoBooth/GuestExperience/`)
All five guest screens follow the approved mockups in `docs/design/mockups/` (01, 02, 04, 05, 06, 07). Each screen has its own landscape and portrait layout, chosen with `GeometryReader` by aspect ratio.

| File | Screen |
|---|---|
| `WelcomeScreen.swift` | **01** Wordmark "SAJIN 사진", optional venue line (`config.venueName`), eyebrow, huge `config.headline` with the last word in the serif italic, "N SHOTS · PICK N · SCAN TO KEEP", ink "Tap to start" bar (`config.welcomeSubline`). Tilted frame previews (`FrameLibrary.previewImage(for:)`) drift slowly in columns. The whole screen is the tap target → `app.start()`. |
| `FrameGalleryScreen.swift` | **02** "Pick your *strip.*" Collection tabs scroll the shelf to that collection. A horizontal shelf of large previews numbered like collectibles. The selected strip gets an ink box, an accent number and its name. "← Back" → `app.reset()`, `StepIndicator`, "Use ‹name›" → `app.choose(_:)`. |
| `PhotoSelectScreen.swift` | **04** "Pick *four.*" (number spelled from `config.selectionCount`) and "n / N SELECTED". A contact sheet on a recessed bed, with `OrderBadge` order circles and "▸ 1A" edge numbers. Tap a photo to pick it; tap again to deselect, and later picks move up. Past the limit, unpicked photos dim. **Reorder:** order chips under the live preview; tap one, then another, to swap them (more reliable than drag on iOS 15). Filter row (`config.filtersEnabled`, `PhotoFilter.allCases`). The live preview is debounced at 150 ms and rendered off the main thread with `Compositor.renderPreview`. Continue is enabled only at the exact count → `app.confirmSelection()`. Following the coordinator's note, the preview column, the top content and the bottom action bar each have their own space, so nothing overlaps in either orientation. |
| `FinalPreviewScreen.swift` | **05** The strip "prints" down out of a slot when the large render arrives (from full-res captures, up to 2400 px tall; haptic on reveal). Then "That's a *keeper.*" with FRAME / FILTER / CUTS rows. "Try another frame — no retake" chips → `app.changeFrame(_:)`, which re-renders the strip. "Start over" → `app.reset()`, "Get my photos" → `app.confirmPreview()`. |
| `DeliveryScreen.swift` | **06** Shows the tilted finished strip: `session.compositeURL`, downsampled with ImageIO, or the preview render until it exists. `.idle`/`.uploading` show progress copy and a thin sweeping rule, with no QR. `.ready(url)` shows the QR (`QRCode.image`), "Scan to save *your photos.*", and expiry/privacy lines (`config.retentionHours`). `.queued(reason)` says "Your photos are saved… please ask a member of staff", shows the guest-safe reason and **never** a QR. The countdown starts once the state is ready or queued. It shows as "NEXT GUEST IN m:ss" plus a draining rule and calls `app.reset()` at `config.qrTimeout`. A late `.ready` after `.queued` (background retry) swaps in the QR and restarts the countdown (platform's request). "Done" → `app.reset()`. |
| `GuestShared.swift` | Shared pieces: `GuestImages` (ImageIO downsample + NSCache, hex colours), `GuestPhoto` (async thumbnail), `StripRenderer` (debounced, cancellable, off-main preview), `FrameSketch`/`StripView` (SwiftUI fallback that lays photos into slots and adds the overlay if the compositor throws, so the guest always sees their photos), `InkButton`, `TextAction`, `PressScale`, `Eyebrow`, `Headline` (per-line tight leading, serif italic last word), `Haptic`, `spelled(_:)`. DESIGN's Theme.swift points to these primitives. |
| `GuestDebug.swift` | `#if DEBUG` only: launch args `-screen frames\|select\|preview\|delivery`, `-picks N`, `-frame <id>`, `-delivery ready\|queued\|uploading`, `-orient portrait\|landscape`. It drives the real `AppModel` API with the bundled sample photos. The `ready` state uses a clearly fake `booth.example.com` URL, for screenshots only. |
| `ios/PhotoBoothTests/SelectionRulesTests.swift` | Toggle order, the limit, deselect compaction, swap, and out-of-range swap. |

Touch targets are ≥ 64 pt (`Touch.minimum`), and primary bars use `Touch.primary`. Reduce Motion skips the drift, the lift/scale effects, the print-out reveal and the sweep (`Motion.gentle`). Haptics fire on taps, picks and the reveal, plus a success haptic when the QR appears. No List/Form/nav bars. The app uses iOS 15 APIs only; I removed a `View.kerning` call, which is iOS 16+. The attract drift is a `TimelineView` at 20 fps that only moves offsets, with no blur and no repeat-forever transactions. (`withAnimation(.repeatForever)` had leaked into screen transitions and left ghosted copies, so I removed it.)

## Coordinator review fixes
- Gallery labels use one mono style (selected = ink name + red number), take the card's width and wrap to two lines.
- Collection tabs moved onto the eyebrow row, so all of them fit in landscape.
- Welcome portrait: the collage is a bounded band between the headline and the facts line, so nothing cuts through text.
- The debug states use a full set of photos. Reshot frames, welcome and delivery (ready and queued) in both orientations.

## Verification
- `xcodebuild build` is clean for my files. `SelectionRulesTests` passes (`-only-testing:SajinTests/SelectionRulesTests`).
- Screenshots on the shared iPad Air 11" (M3) simulator, iOS 18.5, using the DEBUG harness with real frame packs and sample photos: `docs/screenshots/guest-{welcome,frames,select,preview,delivery,delivery-queued}-{landscape,portrait}.png`.

## Known gaps
- Taps, swipes and the auto-reset were not driven by automation (simctl has no tap). They were checked by reading the code and through the pure-logic test, not end to end. A manual run-through on hardware is still needed, especially on an **iPad Air 2** (drift frame rate, 2400 px final-preview render time).
- The DEBUG harness always generates at least `selectionCount` photos, so the debug states show a full strip even when the shared simulator's saved config has fewer shots (another agent set `captureCount = 3`). Select screenshots therefore show 4 photos in the contact sheet.
- The collection tabs scroll the shelf, but scrolling the shelf by hand doesn't update the active tab (iOS 15 has no scroll-position API).
- In landscape, the collection tabs sit on the eyebrow row and scroll horizontally if a venue adds many more collections. The five bundled collections fit.

## For the coordinator
- No `App/` contract changes are required.
- `Array[safe:]` is defined in `PhotoSelectScreen.swift` (module-wide). If another module adds the same subscript, keep one copy.
- `RootView` already handles everything I need. `KioskManager`'s delivery `qrTimeout` reset and my visible countdown both call `reset()`, and running it twice is harmless.
