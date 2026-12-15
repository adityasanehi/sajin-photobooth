# Handoff: backend

## What was built (`backend/`)
- `app/main.py` covers the whole API from ARCHITECTURE.md "Backend API (v1)": uploads (idempotent on `client_id`, JPEG validation, durable write before `201`), `/s/{token}` page and files (`?dl=1`), frame packs (admin zip upload with validation, device listing with per-file absolute URLs), config GET/PUT, heartbeat and device list, `/healthz`, the background expiry sweep, security headers, and a per-key upload rate limit.
- `app/storage.py` holds the two storage backends: local filesystem (fsync file and directory) and S3-compatible via boto3. S3 objects are private and streamed through the API.
- `app/pages.py` renders the Seoul Editorial download page and the "has faded" 404 page with inline CSS. It has no scripts, no external assets, and is noindex.
- Also added: `Dockerfile` (python:3.12-slim, non-root uid 10001, healthcheck), `docker-compose.yml` (api + `data` volume; profile `tunnel` = cloudflared; profile `s3` = RustFS + bucket init), `.env.example`, `README.md` (deploy, tunnel, env vars, API, backup), and `tests/test_api.py`.

## Verified
- `pytest`: 11 passing (incl. body-size limits: JSON bodies need Content-Length and are streamed with a running cap, oversized → 413, chunked → 411). They cover upload, page and files, dl header, X-Forwarded-Proto, idempotency, auth failures (none, wrong key, admin token used as device key, device key on admin routes), invalid JPEG/PNG, 404 page, retention cap, expiry (hidden immediately, then swept), rate limit, frames (upload, list, fetch, auth, version replace, `409` on older, invalid packs), frame.json validator, config, and health.
- `docker compose up --build`: I uploaded a real 1200×3600 strip plus 4 photos built from `Resources/SamplePhotos` with curl. Results:
  - The first upload returned `201`; a retry with the same `client_id` returned `200` with the same token; a bad key got `401`.
  - The page returned `200` and the strip download returned `200` with `attachment; filename="sajin-20261215-strip.jpg"`.
- Screenshots (390×844 viewport): `docs/screenshots/download-page.png`, plus `download-page-full.png` (full page) and `download-page-expired.png` (404).
- Live expiry: with `EXPIRY_INTERVAL_SECONDS=5`, I backdated a session. The page went `404` immediately, and the sweep then deleted the folder and the row.
- S3 path (RustFS): upload, byte-identical download, frame upload and fetch, and expiry all worked. Session objects were deleted and frame objects kept.
- Containers are stopped (`docker compose --profile s3 down`).

## For the platform agent
```sh
cd backend && cp .env.example .env && docker compose up -d --build
# Base URL (simulator on this Mac): http://localhost:8787   (port 8000 on this Mac is taken by another process)
# Real iPad on LAN:                 http://<mac-ip>:8787
# Dev device key: dev-device-key-change-me     Dev admin token: dev-admin-token-change-me
curl localhost:8787/healthz
docker compose down
```
- The existing `UploadQueue.upload` already matches: lowercase UUID `client_id`, `retention_hours`, `strip` and `photos` parts, a file-backed body (so Content-Length is set), reading `url`. `411`/`413`/`422` are permanent errors; `429` and `5xx` are worth retrying.
- Photo URLs are 1-based: `/s/{token}/photo/1.jpg` maps to the first `photos` part.
- Heartbeat body: any JSON object up to 16 KB. Send `deviceID` (stable, e.g. identifierForVendor) and ideally `deviceName`, `appVersion`, `battery`, `freeDiskMB`, `queueLength`, `lastError`.
- `GET /api/v1/config` returns only the overridden keys (`{}` by default). Merge them over the local AppConfig. The backend does not police keys, so be careful about applying a remote `backendURL`.
- Frame file URLs carry the version (`/api/v1/frames/<id>/<version>/<file>`) and need the device Bearer header.

## Known gaps / decisions
- The MinIO images (`minio/minio`, quay.io) can no longer be pulled, so the `s3` compose profile uses RustFS, which is MinIO-compatible.
- The rate limit lives in process memory (one uvicorn worker), so it resets on restart.
- Frames can't be deleted through the API. To retire one, re-upload it with `"enabled": false`.
- If the process crashes between writing the files and committing the row, those files are left orphaned. There is no orphan scan.
- Expiry times on the page use the server `TIMEZONE` (default UTC), because there is no JS to convert them to the viewer's local time.
- There is no favicon (it returns 404, which is harmless).

## For the coordinator to merge
- Nothing in `ios/` or other modules. `docs/screenshots/` was created for the screenshots this task asked for.
- `backend/.env` (dev keys) and `backend/.venv` are gitignored via `backend/.gitignore`. Don't commit them.

## Update: frame packs without slots
- `POST /api/v1/frames` now also accepts a bare overlay `.png`, plus optional form fields `id`, `name` and `collection`. If `frame.json` is missing or has no `slots`, `app/slots.py` detects the slots from the overlay's transparent holes and a complete `frame.json` is stored. Defaults: `collection` "Custom", `background` `#FFFFFF`, version 1, `enabled: true`, `layout: "custom"`, canvas = overlay size.
- The algorithm follows the coordinator's spec. Where the spec left room, the `slots.py` docstring records my reading. I also asked the frames agent to match it (or flag differences) in `docs/REQUESTS.md`.
- Tests are in `tests/test_slots.py`: 4 vertical holes, a rotated hole, a speck being ignored plus 2×2 reading order, background drop vs a full-bleed hole, and uploads of a bare PNG and of a zip without slots. 16 pytest tests pass in total.
- Against the bundled packs, detection matches the authored slots for contact-sheet, pastel-grid, vintage-film and y2k-polaroid: within 0.015 normalized, rotation within 0.15°, under 0.12 s each.
- The other packs (classic-mono, minimal-ivory, birthday, twin-cut and others) use mostly transparent decorative overlays with no holes, so nothing can be detected from them. They need explicit slots, which they already have.
- Verified in Docker: uploaded `y2k-polaroid/overlay.png` as a bare PNG and got a full `frame.json` back with 4 rotated slots. Containers are stopped.
- Known limit: a rotated *square* hole has no measurable PCA orientation, so it comes out axis-aligned.
