# Architecture

```
┌──────────────────────── iPad (all capture/compositing local) ────────────────────────┐
│ KioskWindow → KioskHostingController → RootView ── switch AppModel.screen ──┐         │
│                                                                             ▼         │
│  Welcome → FrameGallery → Camera → PhotoSelect → FinalPreview → Delivery(QR)           │
│     │           │            │          │              │             │                 │
│  AppModel (state machine, @MainActor) ── BoothSession (per guest, in memory)           │
│     ├── FrameLibrary   bundle Frames/ + AppSupport/Frames/ (runtime installs)           │
│     ├── CameraController  AVFoundation, front cam, mirrored preview                      │
│     ├── Compositor     CoreGraphics + CoreImage, renders at frame.canvas size            │
│     ├── SessionStore   AppSupport/Sessions/<uuid>/ + session.json manifest               │
│     ├── UploadQueue    persistent (manifests on disk), NWPathMonitor, backoff            │
│     ├── KioskManager   idle timeout, display sleep, recovery, brightness                │
│     └── Admin          hidden long-press (top-right, 3 s) → PIN → settings               │
└───────────────────────────────────────────┬──────────────────────────────────────────┘
                                            │ HTTPS (Bearer device key)
                         ┌──────────────────▼───────────────────┐
                         │ backend/ (FastAPI + SQLite + files)  │  docker compose, cloudflared optional
                         │ uploads · /s/<token> download page   │
                         │ frames · config · health · expiry    │
                         └──────────────────────────────────────┘
```

## Guest flow & ownership of navigation
Only `AppModel` changes `screen`. Screens call:
`start()` → `choose(frame)` → `capturesFinished(photos)` → (guest edits `session.selection` / `session.filter`) → `confirmSelection()` → `changeFrame(_)` optional → `confirmPreview()` → `reset()`.

`confirmPreview()` immediately shows Delivery, renders the final strip off the main thread, writes it, calls `SessionStore.markComplete`, then `UploadQueue.enqueue(sessionID:onChange:)`. Delivery shows a QR **only** for `DeliveryState.ready(url)`. `.uploading` shows progress; `.queued(reason)` shows "saved, will upload" copy without a QR.

Idle timeout: `KioskWindow` reports every touch to `AppModel.touch()` → `KioskManager.noteActivity()`. KioskManager calls `AppModel.shared.reset()` after `config.sessionTimeout` of inactivity on any screen except welcome (delivery uses `qrTimeout`; the camera screen must keep calling `touch()` while a countdown runs).

## Selection rules
`config.captureCount` photos are taken (default 6). Guest picks exactly `config.selectionCount` (default 4), ordered. The gallery shows frames with `requiredPhotos <= selectionCount`; a frame uses the first `requiredPhotos` of the ordered selection (postcards use pick #1). A slot's `photoIndex` lets one photo repeat (double strips).

## Frame pack format (shared by app and backend)
A folder named after the id (the backend admin upload also accepts a `.zip` of it; on the iPad, admins import a folder via the Files picker):
```
minimal-ivory/
  frame.json
  overlay.png      transparent PNG at exactly canvas size (optional)
  preview.png      gallery thumbnail, ≤ 600 px tall-edge (optional; app renders one if missing)
```
```json
{
  "id": "minimal-ivory", "name": "Minimal Ivory", "collection": "Essentials",
  "version": 1, "enabled": true,
  "canvas": { "width": 1200, "height": 3600 },
  "background": "#F3EEE4",
  "overlay": "overlay.png", "preview": "preview.png",
  "layout": "strip-vertical",
  "slots": [ { "x": 0.05, "y": 0.04, "width": 0.90, "height": 0.20, "rotation": 0, "photoIndex": 0 } ]
}
```
**`frame.json` is optional.** If it is missing or has no `slots`, slots are detected from the transparent holes in `overlay.png` (alpha < 128, connected regions ≥ 0.5 % of canvas, PCA rotation, 1 px bleed, reading order); id/name come from the folder or file name, collection `Custom`. The iPad (on import) and the backend (on upload) both run the same rules and store the generated `frame.json`. A bare PNG is a valid pack. Authoring guide: `docs/FRAMES.md`.

Coordinates are normalized to canvas, origin top-left, rotation degrees clockwise about slot centre. Photos are aspect-filled into slots. Draw order: background → photos → overlay. Final render happens at canvas size, independent of on-screen preview size.
Runtime packs in `AppSupport/Frames/<id>/` override bundled packs with the same id when their `version` is higher or equal.

## Session folder & manifest
`AppSupport/Sessions/<uuid>/`
```
capture-01.jpg … capture-06.jpg     full res (long edge ≤ config.captureMaxDimension)
capture-01-thumb.jpg …              ~600 px
strip.jpg                           final render
photo-1.jpg … photo-4.jpg           selected photos, filter applied, slot order
session.json                        manifest
```
```json
{ "id": "UUID", "createdAt": "ISO8601", "frameID": "minimal-ivory", "filter": "film",
  "status": "capturing|complete|uploaded", "strip": "strip.jpg", "photos": ["photo-1.jpg"],
  "downloadURL": null, "attempts": 0, "lastError": null }
```
Recovery: on launch, `complete` sessions re-enter the upload queue; `capturing` sessions older than an hour are deleted (guest abandoned / app killed). Uploaded sessions are deleted after `config.localRetentionHours`.

## Backend API (v1)
Auth for device endpoints: `Authorization: Bearer <DEVICE_KEY>` (env `DEVICE_KEYS`, comma-separated). Admin endpoints: `Bearer <ADMIN_TOKEN>`.

| Method | Path | Notes |
|---|---|---|
| `POST` | `/api/v1/sessions` | multipart: `client_id` (session UUID, idempotency key), `strip` (jpeg), `photos` (jpeg, repeatable), optional `retention_hours`. Returns `201 {"token","url","expires_at"}`; repeating the same `client_id` returns the existing record (200). Responds only after files are durably stored, so `url` is immediately live. |
| `GET` | `/s/{token}` | Mobile download page (HTML). 404 page for unknown/expired. `noindex`. |
| `GET` | `/s/{token}/strip.jpg`, `/s/{token}/photo/{n}.jpg` | `?dl=1` sets `Content-Disposition: attachment`. |
| `GET` | `/api/v1/frames` | `{"frames":[{"id","version","files":{"frame.json":url,"overlay.png":url,"preview.png":url}}]}` — absolute or root-relative URLs; the app downloads each file (iOS has no public unzip API). Device auth, also on the file URLs. |
| `POST` | `/api/v1/frames` | admin: upload pack zip. |
| `GET` | `/api/v1/config` | device: remote config overrides (partial AppConfig JSON, keys as in `Models.swift`). |
| `PUT` | `/api/v1/config` | admin. |
| `POST` | `/api/v1/health` | device heartbeat JSON (device name, app version, battery, free disk, queue length, last error). |
| `GET` | `/api/v1/devices` | admin: last heartbeat per device. |
| `GET` | `/healthz` | liveness. |

Tokens: 32 bytes from `secrets.token_urlsafe` (≥ 43 chars). Files stored under `DATA_DIR/sessions/<token>/` or S3 bucket keys `sessions/<token>/…` (private; served via the API, never public URLs). An expiry loop deletes records past `expires_at` (default 24 h, `RETENTION_HOURS`).

## Kiosk configuration storage
`AppSupport/config.json` (AppConfig, tolerant decoding). Admin PIN and device key in Keychain. Stats in UserDefaults.

## TrollStore
Everything privileged lives in `TrollStoreExtensions/`, compiled only with `-DTROLLSTORE` (TIPA builds). The standard build never references it. See `DISTRIBUTION.md`.
