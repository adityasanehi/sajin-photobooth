# Project Brief — Native iPad Korean Photo Booth (verbatim requirements, condensed formatting)

## 1. Objective
Premium native iPad photo booth inspired by MY4CUT and Korean self-service booths (Life4Cuts, Photoism, Haru Film). Simple, focused, visually exceptional, suitable for permanent unattended kiosk installs.
Core: **Start → Choose frame → Capture photos → Select favourites → Preview → Scan QR → Download**. A small, exceptionally polished consumer product — not a feature-heavy event platform.

## 2. References
Product: MY4CUT (https://my4cut-official.com/, primary functional reference), Life4Cuts (https://life4cuts.com/), Photoism (https://photoism.com/), Haru Film — visual identity & physical booth experience. Also Mini Photobooth, Simple Booth, LumaBooth, Touchpix.
UI/UX: Dribbble searches (photo-booth, photobooth, kiosk-ui, touchscreen-kiosk, camera-app, editorial-ui, film-camera, qr-code), Behance (korean photobooth, photobooth branding, kiosk design), Pinterest (korean photobooth design, korean photo strip design), Awwwards, Mobbin.
Apple: HIG, design resources, design videos — typography, motion, accessibility, camera interactions, native performance, without looking like a generic iOS settings UI.
**DESIGN.md deliverable**: actually inspect references; direct links to selected projects; screenshots where appropriate; what makes each effective; elements to adopt; elements to avoid; cohesive visual direction; typography, colour, spacing, motion guidelines. Do not clone another product's UI or branding.

## 3. Visual identity
Like a high-end Dribbble/Behance project brought to life. Three directions:
- **A. Seoul Editorial (preferred, core UI)**: warm ivory/off-white, bold black editorial type, minimal graphics, asymmetrical but balanced, generous negative space, oversized photo previews, subtle analog film references.
- **B. Pop Club**: muted pinks/blues/greens, Korean youth culture, playful type, sticker graphics, Y2K frames, expressive controlled motion.
- **C. Film Club**: cream/burgundy/charcoal, vintage film packaging, analog camera type, subtle paper/film textures, contact sheets, photographic numbering.
Frame collections may have expressive, varied identities.
Rules: designed for iPad touch; large touch targets; custom compositions not nav-heavy layouts; every screen an individually designed composition; real photographic imagery during development; concise text; intentional typography; photo strips are the centrepiece; consistent.
Avoid: generic SaaS, excessive cards, unnecessary rounded rectangles, glassmorphism, purple gradients, excessive shadows, generic AI UI, unnecessary navigation.

## 4. Guest experience
01 Welcome: immersive attract screen — wordmark, large editorial headline, animated sample strips, optional venue branding, ambient motion, prominent tap-to-start. Attractive when idle.
02 Frame selection: curated gallery of real strip previews — classic monochrome, minimal ivory, vintage film, pastel, Y2K, birthday, seasonal, custom venue-branded. Browse collections, select, continue. Feels like browsing collectibles.
03 Camera: immersive; large mirrored live preview; animated countdown typography; default 5 s; automatic sequential captures; progress indicators; subtle shutter animation; optional shutter sound; brief preview after each capture; optional screen selfie illumination. Default: capture 6, choose 4.
04 Photo selection: editorial contact-sheet grid; select favourites; clear selection order; reordering; live preview of finished strip; optional small set of tasteful filters.
05 Final preview: render completed strip prominently at high quality; change frame without retaking; restart; clear confirm.
06 QR delivery: finished strip; real unique QR; "Scan to save your photos"; finish button; auto-reset after configurable timeout. Destination: polished mobile download page. No app install, account, email or phone number.

## 5. Native implementation
Swift, SwiftUI, UIKit where necessary, AVFoundation, Core Image, Core Graphics, Core Animation, URLSession, FileManager/SQLite. No Flutter/RN/Electron/Capacitor/WebView guest UI. Capture, selection, filtering, compositing all local.
Hardware: primary legacy target iPad Air 2, iPadOS 15.8.x, A8X, 2 GB RAM. Min deployment iPadOS 15.0. Support modern iPads. Availability checks, fallbacks, memory-efficient image processing. Test on real hardware before claiming legacy compat.

## 6. TrollStore & distribution
Xcode dev builds, IPA, TrollStore TIPA, reproducible CLI build scripts, install/update docs. Refs: github.com/opa334/TrollStore, github.com/opa334/ldid, ios.cfw.guide. Investigate TrollStore entitlements/privileged APIs for kiosk: stronger restrictions, auto relaunch, brightness, scheduled display, health monitoring, recovery after termination. Verify real support before implementing. Keep privileged features optional and isolated; core app works without TrollStore.

## 7. Kiosk reliability
Full-screen; hidden status bar; prevent display sleep; Guided Access compatible; portrait & landscape; idle timeout; session reset; camera interruption recovery; network reconnection; persistent upload retry queue; recovery after termination; PIN-protected admin; local diagnostics; configurable branding. Runs unattended for long periods.

## 8. Frame engine
Data-driven, add designs without rebuilding. Each frame: id, name, collection, preview image, transparent PNG overlay, output width/height, slot coordinates, slot dimensions, slot rotation, background colour, enabled. Support vertical 4-cut strips, horizontal strips, 2×2 grids, single-photo postcards, arbitrary layouts. Normalized coords. Final compositing at output resolution independent of preview. At least six professionally designed sample frames.

## 9. Administration
Separate from guest UI; hidden PIN-protected entry. Settings: upload/manage frames; collections; enable/disable frames; capture & selection count; countdown; session timeout; camera & image quality; venue branding; backend connection; photo retention; test camera; test QR delivery; basic session stats; device & upload health. Not an enterprise platform.

## 10. Backend
Lightweight self-hostable: Docker Compose, small REST API, SQLite, S3-compatible or local storage, Cloudflare Tunnel compatible. Handles uploads, secure session ids, mobile download pages, frame distribution, remote kiosk config, automatic expiry, basic device health. App must not depend on backend for capture/frames/compositing. Offline → keep sessions locally and retry. Never present a QR as functional until the photo is actually available.

## 11. Privacy
Crypto-random download ids; private storage; HTTPS delivery; default 24 h retention (configurable); auto-delete expired; no public galleries; no unnecessary personal data; clear previous guest images from kiosk UI; no predictable URLs; admin & storage credentials never in public download interface.

## 12. Motion
Part of the design system: gentle attract animation, fluid frame selection, animated countdown numbers, shutter flash, capture feedback, strip reveal, smooth QR transitions, haptics where supported, reduced-motion support. Avoid expensive effects on old iPads.

## 13–16
Modules: App, DesignSystem, GuestExperience, CameraEngine, FrameEngine, ImageCompositor, SessionManager, QRDelivery, Networking, LocalStorage, Administration, KioskManager, TrollStoreExtensions, Tests; separate backend dir.
Docs: README, DESIGN, ARCHITECTURE, ROADMAP, AGENTS, DISTRIBUTION. Git from the start.
Phases: research & design (moodboard, 3 directions, hi-fi mockups of six screens, design system) → technical validation (camera, iOS 15, compositing, QR, IPA/TIPA) → implementation → QA (screenshots of every screen, portrait & landscape, interruptions, repeated sessions, physical hardware, IPA/TIPA artifacts).
V1 excludes: payments, AI backgrounds/face effects, social, email/SMS, video, complex events, billing, DSLR, printing.
Final standard: beautiful enough for premium retail, reliable unattended, usable by first-timers without instructions. No placeholder interactions, fake QR codes, simulated production camera, or unfinished core features.

## Addendum (user, after kickoff)
The app must also install through normal sideloading (AltStore/SideStore/Sideloadly/Apple-ID resigning). The standard IPA carries no private entitlements; TrollStore features stay TIPA-only.
