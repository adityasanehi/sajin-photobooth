# Sajin backend

A small self-hosted service for the Sajin iPad booth. It stores uploaded sessions, serves the guest download page at `/s/<token>`, distributes frame packs, holds remote kiosk config and records device heartbeats. It runs on FastAPI with SQLite (WAL), and files live on local disk or in an S3-compatible bucket. The booth never depends on it to capture: when the backend is down, the iPad queues uploads and retries.

## Run it

```sh
cd backend
cp .env.example .env            # then set real DEVICE_KEYS / ADMIN_TOKEN
docker compose up -d --build    # http://localhost:8787 (API_PORT)
docker compose logs -f api
docker compose down             # stop (data stays in the "data" volume)
```

Generate keys with `python3 -c "import secrets;print(secrets.token_urlsafe(32))"`. Use one device key per iPad in `DEVICE_KEYS` (comma-separated), so you can revoke a single booth.

For a real iPad on the LAN, set the app's backend URL to `http://<mac-ip>:8787`. Production should run behind HTTPS (see the tunnel section below).

### Development without Docker

```sh
uv venv -p 3.12 .venv && uv pip install -p .venv -r requirements-dev.txt
.venv/bin/python -m pytest -q
DEVICE_KEYS=dev ADMIN_TOKEN=admin .venv/bin/uvicorn app.main:app --reload --port 8787
```

## Public HTTPS with Cloudflare Tunnel (no open ports)

1. Cloudflare dashboard → Zero Trust → Networks → Tunnels → Create tunnel (cloudflared). Copy the token.
2. Under Public hostname, add e.g. `booth.example.com` with service `http://api:8000`.
3. In `.env`, set `TUNNEL_TOKEN=<token>` and `PUBLIC_BASE_URL=https://booth.example.com`.
4. Run `docker compose --profile tunnel up -d`.
5. In the iPad admin settings, set the backend URL to `https://booth.example.com` and enter that iPad's device key.

You can also put any reverse proxy in front. Links are built from `PUBLIC_BASE_URL`, or failing that from `Host` + `X-Forwarded-Proto`. If you expose only through the tunnel, set `API_PORT` to a localhost-only mapping or remove `ports:`.

## Environment

| Var | Default | |
|---|---|---|
| `DEVICE_KEYS` | — | Comma-separated Bearer keys for the iPads. If empty, device endpoints reject everything. |
| `ADMIN_TOKEN` | — | Bearer token for admin endpoints. If empty, admin is disabled. |
| `BRAND_NAME` | `Sajin` | Wordmark and file-name prefix on the download page. |
| `TIMEZONE` | `UTC` | IANA zone for "available until …" on the page (e.g. `Asia/Seoul`). |
| `PUBLIC_BASE_URL` | derived | Absolute base for returned URLs. |
| `RETENTION_HOURS` | `24` | Default lifetime of an upload. |
| `MAX_RETENTION_HOURS` | `168` | Cap for a per-upload `retention_hours`. |
| `MAX_UPLOAD_MB` | `60` | Max request size for a session upload (Content-Length required). |
| `MAX_PHOTOS` | `10` | Max `photos` files per session. |
| `UPLOADS_PER_MINUTE` | `30` | Per device key, in-process. |
| `EXPIRY_INTERVAL_SECONDS` | `300` | How often the expiry sweep runs. |
| `DATA_DIR` | `/data` (Docker) | SQLite db and local files. |
| `STORAGE` | `local` | `local` or `s3`. |
| `S3_ENDPOINT`, `S3_REGION`, `S3_BUCKET`, `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` | | S3 / R2 / B2 / RustFS. Keep the bucket private: objects are streamed through the API, never linked directly. |
| `TUNNEL_TOKEN` | | For the `tunnel` profile. |
| `API_PORT` | `8787` | Host port. |

The SQLite db always lives in `DATA_DIR`, even with `STORAGE=s3`, so keep the volume.

To test against a local S3 server, use `docker compose --profile s3 up -d s3 s3-init`. This starts RustFS (MinIO-compatible; MinIO no longer publishes pullable images) and creates the bucket. Then point the API at it with `STORAGE=s3`, `S3_ENDPOINT=http://s3:9000`, `S3_REGION=us-east-1`, `S3_ACCESS_KEY_ID=s3admin`, `S3_SECRET_ACCESS_KEY=s3admin-secret`.

## API (v1)

Device endpoints take `Authorization: Bearer <device key>`; admin endpoints take `Authorization: Bearer <ADMIN_TOKEN>`. Errors are JSON: `{"detail": "..."}`.

| | | |
|---|---|---|
| `POST /api/v1/sessions` | device | multipart with `client_id` (UUID; the idempotency key), `strip` (JPEG), `photos` (JPEG, repeatable, slot order) and optional `retention_hours`. Returns `201 {"token","url","expires_at"}`; repeating a `client_id` returns the same record with `200`. Files are fsynced (or acknowledged by S3) and the row committed before the response, so `url` is live at once. Possible errors: `401`, `411` (no Content-Length), `413`, `422` (bad UUID / not a JPEG), `429` (rate limit, `Retry-After`). |
| `GET /s/{token}` | public | Download page. Unknown or expired tokens get a `404` "has faded" page. |
| `GET /s/{token}/strip.jpg`, `/s/{token}/photo/{n}.jpg` | public | `n` starts at 1. `?dl=1` sends `Content-Disposition: attachment`. |
| `GET /api/v1/frames` | device | `{"frames":[{"id","version","files":{"frame.json":url,"overlay.png":url,"preview.png":url}}]}`, with absolute URLs. |
| `GET /api/v1/frames/{id}/{version}/{file}` | device | Pack file. |
| `POST /api/v1/frames` | admin | multipart field `file` = pack `.zip` (files at the root or inside one folder) **or a bare overlay `.png`**, plus optional fields `id`, `name` and `collection`. Validated: `frame.json` schema, PNG validity, overlay exactly canvas size, preview ≤ 600 px long edge. If `frame.json` is missing or has no `slots`, slots are detected from the overlay's transparent holes (below) and a complete `frame.json` is stored, so iPads always get full packs. An equal or higher version replaces the pack (`409` if older). To retire a frame, upload it with `"enabled": false`. |
| `GET /api/v1/config` | device | Stored partial AppConfig JSON (`{}` by default). |
| `PUT /api/v1/config` | admin | Replaces the stored object (send the full partial each time). |
| `POST /api/v1/health` | device | Heartbeat JSON, e.g. `{"deviceID","deviceName","appVersion","battery","freeDiskMB","queueLength","lastError"}`. The device is identified by `deviceID`, else `deviceName`. |
| `GET /api/v1/devices` | admin | `{"devices":[{"id","last_seen","data"}]}`, newest first. |
| `GET /healthz` | public | Liveness. |

### Slot detection (packs without slots)

This is implemented in `app/slots.py` and follows the same spec as the Swift detector in FrameEngine, so change both together.
- The overlay's alpha channel is box-downsampled so its long edge is 512 px.
- A pixel with alpha < 128 counts as a hole. Holes are grouped into 4-connected components, and any smaller than 0.5% of the canvas are ignored.
- If no border pixel is opaque, the transparent surround is dropped. Otherwise holes touching the edge are kept as full-bleed slots.
- Each hole gets its rotation from PCA. Under 1.5° counts as axis-aligned and uses the bounding box. Rotation is clockwise around the slot centre.
- Each slot is grown by 1 downsampled pixel on every side, so photos bleed under the overlay, then normalized to the canvas.
- Slots are ordered for reading: by row (within 25% of the median slot height), then left to right.

When values are missing, the defaults are:
- `id`: the `id` field, else the folder name, else the file name, slugified
- `name`: the id in Title Case
- `collection`: `Custom`
- `background`: `#FFFFFF`
- `version`: 1, with `enabled: true` and `layout: "custom"`

The canvas is set to the overlay's pixel size. Overlays whose photos sit *behind* a mostly transparent decoration (no holes) can't be detected; give those explicit `slots`. Square holes have no measurable PCA orientation, so a rotated square comes out axis-aligned.

Examples:

```sh
K="Authorization: Bearer $DEVICE_KEY"; A="Authorization: Bearer $ADMIN_TOKEN"; B=http://localhost:8787
curl -H "$K" -F client_id=$(uuidgen) -F strip=@strip.jpg -F photos=@p1.jpg -F photos=@p2.jpg $B/api/v1/sessions
(cd packs && zip -r minimal-ivory.zip minimal-ivory) && curl -H "$A" -F file=@packs/minimal-ivory.zip $B/api/v1/frames
curl -H "$A" -F file=@lobby-overlay.png -F id=lobby-strip -F collection=Venue $B/api/v1/frames   # slots detected
curl -X PUT -H "$A" -H 'Content-Type: application/json' -d '{"countdownSeconds":3}' $B/api/v1/config
curl -H "$A" $B/api/v1/devices
```

## Privacy & security

- Tokens come from `secrets.token_urlsafe(32)` (256 bits). There is no listing of sessions anywhere.
- Every session expires (default 24 h). The page and files stop being served the moment `expires_at` passes, and the sweep deletes the files and then the row.
- Keys are compared in constant time against every configured key. API docs (`/docs`, `/openapi.json`) are disabled.
- The page loads no scripts, fonts or third-party assets. CSP is `default-src 'none'`, and every response sends `X-Robots-Tag: noindex` and `Referrer-Policy: no-referrer`.
- Uploads are validated by magic bytes plus Pillow `verify()`. Size is capped via Content-Length.

## Backup

Only frames and config are worth backing up, since sessions expire within hours anyway.

```sh
docker compose exec api python -c "import sqlite3;s=sqlite3.connect('/data/sajin.db');d=sqlite3.connect('/data/backup.db');s.backup(d)"
docker compose cp api:/data/backup.db ./sajin-backup.db
docker run --rm -v backend_data:/data -v "$PWD":/out alpine tar czf /out/sajin-data.tgz -C /data .   # everything, incl. local files
```

To restore, stop the stack, untar into the volume, then start it again.
