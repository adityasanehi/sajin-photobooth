# Sajin — Design

Direction: **Seoul Editorial** for the core guest UI (approved). Pop Club and Film Club stay available as frame collections and optional seasonal skins.
Tokens live in `ios/PhotoBooth/DesignSystem/Theme.swift`. Hi-fi mockups: `docs/design/mockups/index.html` (open it in a browser; `index.html#welcome` shows a single artboard).

---

## 1. Research

Everything below was opened in a real browser on 2026-12-15. Screenshots are in `docs/design/refs/`.

### Product references

| Reference | What works | Adopt | Avoid |
|---|---|---|---|
| **MY4CUT** — [my4cut-official.com](https://my4cut-official.com/) <br>![](docs/design/refs/my4cut-home.jpg) | Monochrome page, heavy black Hangul headline ("내 손안의 포토부스, 나만의 네컷"), one black CTA next to an underlined text link. The phone mock shows the whole product in one picture: strip, QR, save. | The pairing of one heavy primary button with an underlined secondary action. Black-on-white confidence. The 4-cut result shown as the hero. | Its rounded phone-chrome and soft drop shadow; the mascot doodles (theirs, not ours). |
| **MY4CUT frame showcase** <br>![](docs/design/refs/my4cut-frames.jpg) | Frames are shown big, side by side, as collectible objects. Each has its own identity (illustrated, corporate KWDC, underwater). | Gallery = a row of strips at real proportions, nothing but the strip and a label. Frame identity can be loud; the UI around it stays quiet. | Rounded tile backgrounds around each frame. |
| **Life4Cuts (인생네컷)** — [lifefourcuts.com](https://lifefourcuts.com/) (note: `life4cuts.com` from the brief is a parked domain) <br>![](docs/design/refs/lifefourcuts-home.jpg) | Pure Korean youth-culture energy: pink, hand-drawn stars, cut-out people, real strips tilted on the page, "I ♡ 4CUT" sticker type. | Tilted real strips as decoration (Welcome). Sticker vocabulary for the **Pop Club** frame collection. | As a core UI: busy, pink everywhere, nav-heavy. Shows why the shell must stay calm. |
| **Photoism** — [photoism.co.kr](https://www.photoism.co.kr/) (`photoism.com` now redirects to an unrelated site) <br>![](docs/design/refs/photoism-home.jpg) | Fashion-editorial photography, three full-height portrait panels, a small serif wordmark. Premium without decoration. | Full-bleed photography as the material; small lowercase/serif accents against big images. | Dark overlay on photos (muddy on an ivory system); generic top nav. |
| **Haru Film (하루필름)** — [harufilm.com](https://harufilm.com/) <br>![](docs/design/refs/harufilm-home.jpg) | Tracked uppercase eyebrow "SELF PHOTO STUDIO" above a very heavy Hangul headline; warm, quiet, analog mood. | The eyebrow → heavy headline stack is exactly our screen header (`Eyebrow` + `Typo.headline`). Warm off-white rather than pure white. | Script logo, pill nav buttons. |

### UI/UX references

| Reference | What works | Adopt | Avoid |
|---|---|---|---|
| Dribbble search **[photo booth](https://dribbble.com/search/photo-booth)** <br>![](docs/design/refs/dribbble-photo-booth.jpg) | Mostly print templates and generic landing pages. Useful as a map of clichés. | Real photos inside real frame layouts. | Neon gradients, glossy "capture the moment" landing pages. |
| **[Photo booth – Visual Identity](https://dribbble.com/shots/25806235-Photo-booth-Visual-Identity)** by Syahrir Allil <br>![](docs/design/refs/dribbble-photobooth-identity.jpg) | Strong system: halftone photo, wide-tracked "PHOTOBOOTH", sticker glyphs, one consistent sticker family. | Halftone and sticker-family thinking for Pop Club frames. Wide tracking on short uppercase labels. | Saturated purple as a base colour (explicitly banned in the brief). |
| Dribbble search **[kiosk ui](https://dribbble.com/search/kiosk-ui)**, e.g. [Asian Food Self-Ordering Kiosk](https://dribbble.com/shots/27310629-Asian-Food-Self-Ordering-Kiosk-Complete-Ordering-Flow), [WRG.Digital Kiosk](https://dribbble.com/shots/26536686-WRG-Digital-KiosK-Design) <br>![](docs/design/refs/dribbble-kiosk-ui.jpg) | The good ones use huge condensed headlines ("SELF ORDERING KIOSK") and one obvious action per screen; WRG puts the QR alone on its own screen. | One primary action per screen; QR gets a screen of its own with plenty of space around it. | Card soup, gradient backgrounds, tiny touch targets, dashboard chrome. That's most of the search results. |
| Dribbble search **[editorial ui](https://dribbble.com/search/editorial-ui)**, especially [Editorial History Website UI](https://dribbble.com/shots/27445457-Editorial-History-Website-UI) (Moobliy) and [NOISEFRACTURE VOL.07](https://dribbble.com/shots/26115100-NOISEFRACTURE-VOL-07-Music-Editorial-Visual-Identity-Typo) <br>![](docs/design/refs/dribbble-editorial-ui.jpg) | Massive black condensed headline over a white page, a timeline of photos in a row, a single red block marking the active item. B&W photography plus editorial type. | **This is the core of Seoul Editorial:** heavy headline, a row of photos as the content, a single red accent marking "current/selected". | Fashion-site micro-type that's too small for a kiosk. |
| Behance **[korean photobooth](https://www.behance.net/search/projects?search=korean%20photobooth)**, e.g. [ARISU – Korean Photobooth in Dublin](https://www.behance.net/gallery/246965935/ARISU-Korean-Photobooth-in-Dublin-Rebrand), [Studio Dalbam](https://www.behance.net/gallery/218491129/Studio-Dalbam) | Branding for physical booths: a wordmark, warm palettes, a strip as the brand object. (Behance blocks headless browsers, so it was reviewed in a headed browser and no screenshot was kept.) | Strip as the brand object; Hangul + Latin wordmark pairing (SAJIN 사진). | Mascot-led branding. |
| Apple HIG — [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) | iPadOS default control 44×44 pt; text ≤17 pt needs 4.5:1 contrast, ≥18 pt or bold needs 3:1; Reduce Motion should reduce automatic and repetitive animation, zooming, scaling and peripheral motion. | All three rules, made stricter for a kiosk (see §4). | — |

Not inspected: Pinterest (needs a login), Awwwards and Mobbin (time-boxed out when the mockups were prioritised). Our references cover the same ground.

### What we take, in one line each
1. Photo strips are the hero, shown at their real 1:3 proportion, tilted like prints on a table (Life4Cuts, MY4CUT).
2. Eyebrow → heavy black headline → one serif word (Haru Film, editorial UI).
3. One primary action per screen as a flat black bar; secondary actions are underlined text (MY4CUT).
4. One red mark means "current / selected / now" (editorial UI). Nothing else is red.
5. QR alone with lots of space and plain-language instructions (WRG kiosk).
6. Loud identity belongs to the **frames**, not the shell (MY4CUT frames, Pop/Film boards).

---

## 2. Three directions

| | A · Seoul Editorial (recommended, approved) | B · Pop Club | C · Film Club |
|---|---|---|---|
| Board | ![](docs/design/mockups/00a-board-seoul-editorial.png) | ![](docs/design/mockups/00b-board-pop-club.png) | ![](docs/design/mockups/00c-board-film-club.png) |
| Palette | Paper `#F5F1E8`, Paper deep `#EAE4D7`, Ink `#12110F`, Safelight `#D9412E`, Night `#0E0D0B` | Peach pink `#F2CBD1`, Sky `#C3D6E6`, Matcha `#CFE0BE`, Butter `#F6E7A8`, Grape ink `#2B2A33`, accent `#E0607E` | Cream `#EFE6D2`, Burgundy `#6E1F2A`, Amber `#C98A2B`, Charcoal `#2A2826` |
| Type | SF Pro Black display, Instrument Serif Italic accent, DM Mono numbering, Apple SD Gothic Neo for Hangul (system fallback) | SF Pro Rounded Black, Hangul in heavy Gothic | Instrument Serif Italic display, DM Mono |
| Graphics | Hairlines, film-edge numbering, nothing else | Stickers (star, heart, speech pill), checker and arch-shaped Y2K slots | Sprocket holes, packaging stripes, contact sheet, stamp, light grain |
| Role | The whole guest UI | Frame collection, seasonal skin | Frame collection, alt skin |

**Why A:** it's the only one that stays out of the way of photos with every frame identity, from mono to pastel to venue-branded. It's also the cheapest to render on an A8X: flat fills, no textures or blur. B and C live inside the frames, where their personality matters most.

---

## 3. Screens (approved mockups)

All six at iPad landscape 1180×820 pt, plus Welcome in portrait 820×1180. They use real sample photos from `Resources/SamplePhotos/` (Pexels, see `docs/design/PHOTO_CREDITS.md`). The QR in 06 encodes a mockup URL, not a live session. In the app, the QR appears only for `DeliveryState.ready`.

| | |
|---|---|
| **01 Welcome / attract.** Wordmark + venue line top-left. Eyebrow, then a 118–132 pt headline with one serif word. Three sample strips drift slowly on the right. Black bar "Tap to start" bottom-left; the whole screen is tappable. ![](docs/design/mockups/01-welcome.png) | **02 Frame gallery.** Collections as text tabs with a 2 pt underline (no pills). Strips sit in a row at true proportion. The selected one gets a 3 pt ink outline with an 8 pt offset, and its label becomes a red number plus a bold name. Back on the left, step `02 — 06` centred, primary bar names the frame. ![](docs/design/mockups/02-frame-gallery.png) |
| **03 Camera.** Night background, mirrored preview as large as possible inside a 1 pt hairline. Countdown numeral 360 pt black in paper colour. A six-segment progress bar shows the current shot in red. The right rail has the shot counter, "Auto · 5 s" with a red dot, and six slots that fill with thumbnails. ![](docs/design/mockups/03-camera.png) | **04 Photo selection.** A contact sheet on paper-deep, 3×2, with film-edge numbers (`▸ 1A`). Selected photos get a 3 pt ink outline and a red order badge (1–4); unselected ones show an empty ring. "3 / 4 selected" in mono. Filters are text tabs. Live strip preview on the right, with an empty slot showing its number. The primary bar stays disabled ("Pick one more") until four are chosen. ![](docs/design/mockups/04-photo-select.png) |
| **05 Final preview.** The strip at full height on a paper-deep half, with meta in a mono/bold grid. "Try another frame — no retake" sits above a row of mini frames showing the guest's own photos. "Start over" is quiet text; "Get my photos" is the bar. ![](docs/design/mockups/05-final-preview.png) | **06 QR delivery.** Strip tilted −3°. "Scan to save your photos." with Hangul eyebrow 사진 저장하기. QR at ≥ 290 pt on white with quiet margin. Two lines of plain instructions plus expiry/privacy in mono. A thin progress rule counts down to the next guest, with "Done" as the bar. ![](docs/design/mockups/06-qr-delivery.png) |
| **Portrait Welcome.** Headline on top, strips across the middle, full-width bar at the bottom. Other screens stack the same way: content on top, actions in a bottom band. ![](docs/design/mockups/07-welcome-portrait.png) | |

---

## 4. Tokens

### Colour (`Palette`)
| Token | Hex | Use |
|---|---|---|
| `paper` | `#F5F1E8` | Background of every guest screen except Camera |
| `paperDeep` | `#EAE4D7` | Recessed beds: contact sheet, preview half, empty slots |
| `ink` | `#12110F` | Type, primary bar, selection outline |
| `inkSoft` | ink @ 64 % | Secondary copy (≈ 5.2:1 on paper; passes 4.5:1 at any size) |
| `rule` | ink @ 14 % | 1 pt hairlines |
| `accent` | `#D9412E` | Safelight red: step number, selection order, current shot, REC dot. **Never** for large fills or body text. |
| `night` | `#0E0D0B` | Camera surface |
| `onInk` / `onInkSoft` | paper / paper @ 60 % | Text on ink or night |

No gradients, no glass or blur materials, no shadows. Depth comes from a hairline (`Palette.ink.opacity(0.08)` around strips) or from a paper/paperDeep step.

### Typography (`Typo`)
| Role | Font | Size (landscape) | Notes |
|---|---|---|---|
| `hero` | SF Pro Black | 120 | Welcome only. Tracking −3.5 %, leading 0.9 |
| `headline` | SF Pro Black | 72 | One per screen |
| serif word | Instrument Serif Italic (`Typo.serif`) | headline × 1.12 | One or two words per screen, e.g. *moment.*, *strip.*, *four.*, *keeper.*, *photos.* |
| `countdown` | SF Pro Black | 360 | Camera |
| `title(24)` | SF Pro Bold | 24 | Primary bar label |
| `label` / `title(20)` | SF Pro Bold | 20 | Text actions, tabs |
| `body(19)` | SF Pro Regular | 19 | Instructions (≤ 2 lines) |
| `mono(12–15)` | DM Mono Medium | 12–15 | Eyebrows, step counter, meta, film edge (tracking +10–14 %, uppercase) |

Hangul uses the system's Apple SD Gothic Neo through `.system`. No Korean font is bundled, which keeps the app light. Bundled fonts total 122 KB: `DMMono-Medium.ttf` and `InstrumentSerif-Italic.ttf`, both OFL with licences next to them, auto-registered by `FontRegistry`. Both fall back to system fonts if registration fails.

### Spacing (`Spacing`, 8 pt grid)
`xxs 4 · xs 8 · s 16 · m 24 · l 40 · xl 64 · xxl 96`. Screen margin: `xl` (64) in landscape, 48 in portrait. The headline sits at about y 52–64. The primary bar sits 56 pt from the bottom.

### Touch (`Touch`)
Guests stand at arm's length, so we go well past the HIG's 44 pt default.
- `Touch.minimum` **64 pt**: anything tappable (text actions use a 60–64 pt hit area).
- `Touch.primary` **76 pt**: primary ink bar height (`InkButton`), 300–420 pt wide.
- `Touch.tile` **120 pt**: smallest photo or frame tile. Real tiles are 150–220 pt.
- Keep at least 16 pt between neighbouring targets.

### Motion (`Motion`)
| Token | Curve | Use |
|---|---|---|
| `screen` | easeInOut 0.45 s | Screen changes (`AppModel`) |
| `screenTransition` | opacity + 24 pt rise | Fade only under Reduce Motion |
| `snap` | spring(response 0.35, damping 0.86) | Taps, selection, reorder, badge changes |
| `reveal` | ease-out-expo 0.8 s | Strip reveal (05), QR arrival (06) |
| `tick` | (0.2, 0.9, 0.3, 1) 0.32 s | Countdown numeral: scale from 1.25 → 1 and fade in |
| `flashIn` / `flashOut` | linear 0.06 s / easeOut 0.5 s | Shutter flash (paper-white overlay at 0.9 opacity) |
| `drift` | linear 40 s, repeats | Welcome sample strips, 1 strip-height per cycle |
| `gentle(_:)` | — | Wraps any decorative animation; returns nil under Reduce Motion |

Press feedback: scale 0.97 + opacity 0.85 (`PressScale`).

**Reduce Motion:** no drift (strips stay still), no rise on transitions, no countdown scale (numbers swap with a crossfade), and the flash becomes a 0.2 s fade instead of a pop. Essential feedback stays: the selection outline, badges and the progress bar still update.

**Old iPads (A8X):** animate only opacity and transform. No blur, shadows, masks or animated layout during capture. Decode images off the main thread (`GuestImages.downsample`).

### Haptics
Most iPads have no Taptic Engine, so `UIFeedbackGenerator` silently does nothing there; never rely on haptics alone. The helpers live in `GuestExperience/GuestShared.swift` (`Haptic.tap / confirm / success`):
- `tap`: selection change (frame, photo, filter, tab).
- `confirm`: primary bar, shutter.
- `success`: QR becomes ready.

### Primitives
In `DesignSystem/Theme.swift`: `StepIndicator` ("02 — 06"), `FilmEdge` ("▸ 3A   SAJIN 400   ▸ 4"), `OrderBadge` (red numbered circle / empty ring, 40 pt), `Hairline`, `Color(hex:)`.
In `GuestExperience/GuestShared.swift` (owned by guest-ui, already in use): `InkButton` (primary bar), `TextAction` (underlined), `PressScale`, `Eyebrow` ("02 —— CHOOSE A FRAME"), `Haptic`. There's one implementation of each; don't duplicate them.

---

## 5. Rules
- One primary action per screen, always bottom-right in landscape and full-width at the bottom in portrait.
- Bars, not cards: no rounded rectangles around content. The only circles are the order badges.
- One serif word per screen at most. One red thing per region.
- Copy: at most 6 words for headlines, 2 short lines for instructions. Korean eyebrow where it helps (사진 저장하기, 네컷 사진).
- Photos fill (aspect-fill), never letterbox. Strips are always shown at their true aspect ratio.
- Don't clone: the references inform the structure. Sajin's wordmark, palette and frames are our own.
