# Handoff — design

## Built
- **Research**: opened MY4CUT, Life4Cuts (real site is lifefourcuts.com; life4cuts.com is parked), Photoism (photoism.co.kr; photoism.com now redirects elsewhere), Haru Film, Dribbble searches (photo booth, kiosk ui, editorial ui) and specific shots, Behance "korean photobooth" (headed browser only; no screenshot kept), and Apple HIG Accessibility in a browser. 9 downscaled screenshots in `docs/design/refs/` (41–107 KB each).
- **DESIGN.md** (repo root): reference table with direct links, embedded screenshots, adopt/avoid notes; the three directions with palettes and type; the approved six screens; tokens (colour, type scale, 8 pt spacing, touch sizes, motion curves and durations, Reduce Motion rules, A8X limits, haptics); primitives; rules.
- **Mockups**: `docs/design/mockups/index.html`, self-contained except for relative `img/` (12 downscaled Pexels sample photos, the two fonts, and a QR generated with CoreImage that encodes a mockup URL). It holds 3 direction boards, 6 guest screens at 1180×820, and Welcome in portrait at 820×1180. `index.html#<id>` shows one artboard alone. PNG exports: `00a…07-*.png` (palette-quantised, 87–310 KB). `READY` marker created. User approved them along with Seoul Editorial.
- **Fonts** (`Resources/Fonts/`, 122 KB total, OFL licences included as `*-OFL.txt`): `DMMono-Medium.ttf`, `InstrumentSerif-Italic.ttf`. Auto-registered by the existing `FontRegistry`.
- **Tokens** (`DesignSystem/Theme.swift`): kept every existing name. Refined values: paper `#F5F1E8`, ink `#12110F`, inkSoft raised to 64 % for 4.5:1 contrast, accent `#D9412E`. `screenTransition` is now fade + 24 pt rise, fade only under Reduce Motion. Added:
  - `Palette.night/onInk/onInkSoft`
  - `Typo.serif`; `Typo.mono` now uses DM Mono with a system fallback
  - named sizes `Typo.hero/headline/countdown/label/caption`
  - `Spacing`, `Touch`
  - `Motion.snap/reveal/tick/flashIn/flashOut/drift/gentle(_:)`
  - primitives `StepIndicator`, `FilmEdge`, `OrderBadge`, `Hairline`, `Color(hex:)`
- **Test**: `ios/PhotoBoothTests/DesignSystemTests.swift` checks that the bundled fonts register under the PostScript names Theme uses.

## Verified
- `xcodebuild build` on the shared simulator (92CF4926…): succeeded.
- `xcodebuild test -only-testing:SajinTests/DesignSystemTests`: passed. Both fonts are inside `Sajin.app`.
- PostScript names checked with CoreText (`DMMono-Medium`, `InstrumentSerif-Italic`).
- Every mockup PNG reviewed by eye after export (overlaps fixed).

## Decisions / for the coordinator
- **No duplicate primitives.** guest-ui had already written `InkButton`, `TextAction`, `PressScale`, `Eyebrow` and `Haptic` in `GuestExperience/GuestShared.swift`. I removed my early `PrimaryButtonStyle`, `QuietButtonStyle`, `Eyebrow` and `Haptics` to avoid the `Eyebrow` name clash and parallel conventions, and DESIGN.md documents theirs as canonical. If you'd rather have them in DesignSystem, moving them is a cut and paste, no code changes. `Touch.primary` = 76 to match `InkButton`.
- Primary action is a flat, square-edged ink bar (matching `InkButton` and the brief's "no unnecessary rounded rectangles"), not a pill.
- Hangul relies on the system Apple SD Gothic Neo; no Korean font bundled (size).

## Known gaps
- Pinterest (needs a login), Awwwards and Mobbin weren't inspected; reference capture was cut short at your request so mockups came first.
- The mockup PNGs predate the inkSoft change from 56 % to 64 % (index.html is updated; the difference is barely visible).
- Mockups render SF via headless Chrome's system font. Weights in the app (`.black`) are a bit heavier than in the PNGs.
- Haptics do nothing on most iPads (no Taptic Engine), as noted in DESIGN.md.
- No simulator screenshots of the real screens from me; guest-ui owns those.
