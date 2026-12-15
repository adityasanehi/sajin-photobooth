# Roadmap

## Phase 1 — Research & design
- [x] Brief captured (`docs/BRIEF.md`)
- [ ] Reference research, moodboard, three directions (`DESIGN.md`, `docs/design/`)
- [ ] Hi-fi mockups of all six guest screens (`docs/design/mockups/`)
- [ ] Design system in code (`ios/PhotoBooth/DesignSystem/`)

## Phase 2 — Technical validation
- [x] XcodeGen project, iPadOS 15.0 deployment target, builds with Xcode 27.2
- [ ] Native camera capture (AVFoundation)
- [ ] Frame compositing at output resolution
- [ ] QR delivery end-to-end against the backend
- [ ] IPA and TIPA packaging validated

## Phase 3 — Implementation
- [ ] Guest journey: welcome → frames → camera → select → preview → QR
- [ ] Frame engine + ≥ 6 sample frames
- [ ] Session manager, persistent upload queue, recovery
- [ ] Backend: uploads, download page, frames, config, health, expiry
- [ ] Administration (PIN)
- [ ] Kiosk reliability

## Phase 4 — QA
- [ ] Screenshots of every screen, portrait + landscape
- [ ] Camera & network interruption tests
- [ ] Repeated-session soak test (memory)
- [ ] **Physical iPad Air 2 / iPadOS 15 testing** — blocked: no iPad attached to the dev Mac, and Xcode 27.2 ships no iOS 15 simulator runtime
- [ ] IPA + TIPA artifacts

## Later (out of V1 scope)
Printing, payments, video booths, AI effects, social/email/SMS delivery, DSLR, multi-tenant management.
