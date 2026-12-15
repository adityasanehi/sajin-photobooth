"""Sajin backend: session uploads, download pages, frame packs, remote config, device health."""
import asyncio
import hashlib
import hmac
import io
import json
import logging
import os
import re
import secrets
import sqlite3
import time
import uuid
import zipfile
from contextlib import asynccontextmanager, contextmanager
from dataclasses import dataclass
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.responses import HTMLResponse, JSONResponse
from PIL import Image
from starlette.concurrency import run_in_threadpool
from starlette.datastructures import UploadFile

from . import pages
from .slots import detect_slots
from .storage import make_storage

log = logging.getLogger("uvicorn.error")  # shares uvicorn's handler and level
MB = 1024 * 1024
TOKEN_RE = re.compile(r"^[A-Za-z0-9_-]{43}$")
FRAME_ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,63}$")
PNG_NAME_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}\.png$")
HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
IMAGE_CACHE = "private, max-age=3600"


@dataclass
class Settings:
    data_dir: str
    device_keys: list
    admin_token: str
    brand: str
    public_base_url: str
    retention_hours: int
    max_retention_hours: int
    max_upload_mb: int
    max_photos: int
    uploads_per_minute: int
    expiry_interval: int
    tz: ZoneInfo


def load_settings(env) -> Settings:
    return Settings(
        data_dir=env.get("DATA_DIR", "./data"),
        device_keys=[k.strip() for k in env.get("DEVICE_KEYS", "").split(",") if k.strip()],
        admin_token=env.get("ADMIN_TOKEN", "").strip(),
        brand=env.get("BRAND_NAME", "Sajin"),
        public_base_url=env.get("PUBLIC_BASE_URL", "").rstrip("/"),
        retention_hours=int(env.get("RETENTION_HOURS", 24)),
        max_retention_hours=int(env.get("MAX_RETENTION_HOURS", 168)),
        max_upload_mb=int(env.get("MAX_UPLOAD_MB", 60)),
        max_photos=int(env.get("MAX_PHOTOS", 10)),
        uploads_per_minute=int(env.get("UPLOADS_PER_MINUTE", 30)),
        expiry_interval=int(env.get("EXPIRY_INTERVAL_SECONDS", 300)),
        tz=ZoneInfo(env.get("TIMEZONE", "UTC")),
    )


S: Settings
store = None

# ---------- database ----------

SCHEMA = """
CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY, client_id TEXT UNIQUE NOT NULL, photos INTEGER NOT NULL,
  meta TEXT NOT NULL, created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS sessions_expiry ON sessions(expires_at);
CREATE TABLE IF NOT EXISTS frames(id TEXT PRIMARY KEY, version INTEGER NOT NULL, files TEXT NOT NULL, updated_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS devices(id TEXT PRIMARY KEY, data TEXT NOT NULL, last_seen INTEGER NOT NULL);
"""


@contextmanager
def db():
    c = sqlite3.connect(os.path.join(S.data_dir, "sajin.db"), timeout=10)
    c.row_factory = sqlite3.Row
    c.execute("PRAGMA synchronous=FULL")  # a 201 means the row survives power loss
    try:
        with c:
            yield c
    finally:
        c.close()


def init_db():
    os.makedirs(S.data_dir, exist_ok=True)
    with db() as c:
        c.execute("PRAGMA journal_mode=WAL")
        c.executescript(SCHEMA)


def iso(ts: int) -> str:
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


# ---------- sessions & expiry ----------

def purge(token: str):
    store.delete_prefix(f"sessions/{token}/")  # files first: if we crash here, the row remains and the sweep retries
    with db() as c:
        c.execute("DELETE FROM sessions WHERE token=?", (token,))


def sweep() -> int:
    with db() as c:
        tokens = [r[0] for r in c.execute("SELECT token FROM sessions WHERE expires_at<=? LIMIT 1000", (int(time.time()),))]
    for t in tokens:
        purge(t)
    return len(tokens)


async def expiry_loop():
    while True:
        try:
            n = await run_in_threadpool(sweep)
            if n:
                log.info("expired %d session(s)", n)
        except Exception:
            log.exception("expiry sweep failed")
        await asyncio.sleep(S.expiry_interval)


@asynccontextmanager
async def lifespan(app):
    global S, store
    S = load_settings(os.environ)
    store = make_storage(os.environ, S.data_dir)
    init_db()
    if not S.device_keys or not S.admin_token:
        log.warning("DEVICE_KEYS or ADMIN_TOKEN is empty: those endpoints will reject every request")
    task = asyncio.create_task(expiry_loop())
    yield
    task.cancel()


app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)


@app.middleware("http")
async def security_headers(request: Request, call_next):
    r = await call_next(request)
    h = r.headers
    h["X-Content-Type-Options"] = "nosniff"
    h["Referrer-Policy"] = "no-referrer"
    h["X-Frame-Options"] = "DENY"
    h["X-Robots-Tag"] = "noindex, nofollow, noarchive"
    h["Strict-Transport-Security"] = "max-age=31536000"
    h["Content-Security-Policy"] = ("default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; "
                                    "base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
    h["Permissions-Policy"] = "camera=(), microphone=(), geolocation=(), interest-cohort=()"
    h.setdefault("Cache-Control", "no-store")
    return r


def base_url(request: Request) -> str:
    if S.public_base_url:
        return S.public_base_url
    proto = request.headers.get("x-forwarded-proto", request.url.scheme).split(",")[0].strip()
    return f"{proto}://{request.headers.get('host', request.url.netloc)}"


# ---------- auth ----------

def _bearer(request: Request) -> str:
    h = request.headers.get("authorization", "")
    return h[7:].strip() if h[:7].lower() == "bearer " else ""


def _matches(token: str, allowed: list) -> bool:
    # Compare against every key so timing reveals neither the key nor which one matched.
    return bool(token) and any([hmac.compare_digest(token.encode(), k.encode()) for k in allowed])


def device(request: Request) -> str:
    t = _bearer(request)
    if not _matches(t, S.device_keys):
        raise HTTPException(401, "invalid device key", headers={"WWW-Authenticate": "Bearer"})
    return t


def admin(request: Request) -> None:
    if not _matches(_bearer(request), [S.admin_token] if S.admin_token else []):
        raise HTTPException(401, "invalid admin token", headers={"WWW-Authenticate": "Bearer"})


_hits: dict = {}


def rate_ok(key: str) -> bool:
    # ponytail: in-process sliding window per device key; resets on restart and is per-worker (we run one worker).
    now = time.monotonic()
    hits = [t for t in _hits.get(key, []) if now - t < 60]
    ok = len(hits) < S.uploads_per_minute
    if ok:
        hits.append(now)
    _hits[key] = hits
    return ok


def require_length(request: Request, limit: int):
    """Rejects before any body is read. uvicorn/h11 refuse bodies longer than the declared length."""
    n = request.headers.get("content-length", "")
    if not n.isdigit():
        raise HTTPException(411, "Content-Length required")
    if int(n) > limit:
        raise HTTPException(413, f"body larger than {limit // 1024} KB")


async def json_body(request: Request, limit: int) -> dict:
    require_length(request, limit)
    body = bytearray()
    async for chunk in request.stream():  # running total as a second guard
        body += chunk
        if len(body) > limit:
            raise HTTPException(413, "body too large")
    try:
        obj = json.loads(body)
    except ValueError:
        raise HTTPException(422, "body must be JSON")
    if not isinstance(obj, dict):
        raise HTTPException(422, "body must be a JSON object")
    return obj


# ---------- uploads ----------

def image_size(data: bytes, fmt: str, label: str) -> tuple:
    magic = b"\xff\xd8\xff" if fmt == "JPEG" else b"\x89PNG\r\n\x1a\n"
    try:
        if not data.startswith(magic):
            raise ValueError
        im = Image.open(io.BytesIO(data))
        im.verify()
        if im.format != fmt:
            raise ValueError
        return im.size
    except Exception:
        raise HTTPException(422, f"{label} is not a valid {fmt}")


def session_json(row, base: str) -> dict:
    return {"token": row["token"], "url": f"{base}/s/{row['token']}", "expires_at": iso(row["expires_at"])}


def find_by_client(client_id: str):
    with db() as c:
        row = c.execute("SELECT * FROM sessions WHERE client_id=?", (client_id,)).fetchone()
    if row and row["expires_at"] <= time.time():
        purge(row["token"])
        return None
    return row


def save_session(client_id: str, blobs: list, hours: int, base: str):
    meta = {"strip": image_size(blobs[0], "JPEG", "strip"),
            "photos": [image_size(b, "JPEG", f"photo {i}") for i, b in enumerate(blobs[1:], 1)]}
    token = secrets.token_urlsafe(32)
    prefix = f"sessions/{token}/"
    try:
        store.put(prefix + "strip.jpg", blobs[0], "image/jpeg")
        for i, b in enumerate(blobs[1:], 1):
            store.put(f"{prefix}photo-{i}.jpg", b, "image/jpeg")
        now = int(time.time())
        with db() as c:
            c.execute("INSERT INTO sessions VALUES(?,?,?,?,?,?)",
                      (token, client_id, len(blobs) - 1, json.dumps(meta), now, now + hours * 3600))
    except sqlite3.IntegrityError:  # a concurrent retry with the same client_id won the race
        store.delete_prefix(prefix)
        return JSONResponse(session_json(find_by_client(client_id), base), 200)
    except Exception:
        store.delete_prefix(prefix)
        raise
    with db() as c:
        row = c.execute("SELECT * FROM sessions WHERE token=?", (token,)).fetchone()
    return JSONResponse(session_json(row, base), 201)


@app.post("/api/v1/sessions")
async def create_session(request: Request, key: str = Depends(device)):
    if not rate_ok(key):
        raise HTTPException(429, "too many uploads, retry shortly", headers={"Retry-After": "30"})
    require_length(request, S.max_upload_mb * MB)
    form = await request.form(max_files=S.max_photos + 1, max_fields=10)
    try:
        client_id = str(uuid.UUID(str(form.get("client_id", ""))))
    except ValueError:
        raise HTTPException(422, "client_id must be a UUID")
    strip, photos = form.get("strip"), form.getlist("photos")
    if not isinstance(strip, UploadFile):
        raise HTTPException(422, "strip file is required")
    if len(photos) > S.max_photos or not all(isinstance(p, UploadFile) for p in photos):
        raise HTTPException(422, f"photos must be up to {S.max_photos} files")
    try:
        hours = int(form.get("retention_hours") or S.retention_hours)
    except ValueError:
        raise HTTPException(422, "retention_hours must be an integer")
    hours = max(1, min(hours, S.max_retention_hours))

    base = base_url(request)
    existing = await run_in_threadpool(find_by_client, client_id)
    if existing:
        return JSONResponse(session_json(existing, base), 200)
    blobs = [await f.read() for f in [strip, *photos]]
    return await run_in_threadpool(save_session, client_id, blobs, hours, base)


# ---------- download page ----------

def live_session(token: str):
    if not TOKEN_RE.match(token):
        return None
    with db() as c:
        return c.execute("SELECT * FROM sessions WHERE token=? AND expires_at>?", (token, int(time.time()))).fetchone()


def not_found():
    return HTMLResponse(pages.not_found(S.brand, S.retention_hours), 404)


@app.api_route("/s/{token}", methods=["GET", "HEAD"])
def download_page(token: str):
    row = live_session(token)
    if not row:
        return not_found()
    return HTMLResponse(pages.download(S.brand, S.tz, row), headers={"Cache-Control": "private, no-store"})


def serve_session_file(token: str, name: str, dl: str):
    row = live_session(token)
    if not row:
        return not_found()
    day = datetime.fromtimestamp(row["created_at"], S.tz).strftime("%Y%m%d")
    slug = slugify(S.brand) or "photo"
    return store.response(f"sessions/{token}/{name}", "image/jpeg", f"{slug}-{day}-{name}", dl == "1", IMAGE_CACHE)


@app.api_route("/s/{token}/strip.jpg", methods=["GET", "HEAD"])
def strip_file(token: str, dl: str = ""):
    return serve_session_file(token, "strip.jpg", dl)


@app.api_route("/s/{token}/photo/{n:int}.jpg", methods=["GET", "HEAD"])
def photo_file(token: str, n: int, dl: str = ""):
    row = live_session(token)
    if not row or not 1 <= n <= row["photos"]:
        return not_found()
    return serve_session_file(token, f"photo-{n}.jpg", dl)


# ---------- frames ----------

def validate_frame(d) -> str | None:
    """Returns an error message for an invalid frame.json, else None."""
    if not isinstance(d, dict):
        return "frame.json must be an object"
    if not isinstance(d.get("id"), str) or not FRAME_ID_RE.match(d["id"]):
        return "id must be lowercase letters, digits and dashes"
    if not isinstance(d.get("name"), str) or not d["name"].strip():
        return "name is required"
    v = d.get("version")
    if not isinstance(v, int) or isinstance(v, bool) or v < 1:
        return "version must be an integer >= 1"
    for k in ("collection", "layout"):
        if k in d and not isinstance(d[k], str):
            return f"{k} must be a string"
    if "enabled" in d and not isinstance(d["enabled"], bool):
        return "enabled must be true or false"
    canvas = d.get("canvas")
    if not isinstance(canvas, dict) or not all(
            isinstance(canvas.get(k), int) and 100 <= canvas[k] <= 10000 for k in ("width", "height")):
        return "canvas needs integer width and height between 100 and 10000"
    if "background" in d and not (isinstance(d["background"], str) and HEX_RE.match(d["background"])):
        return "background must be #RRGGBB"
    for k in ("overlay", "preview"):
        if d.get(k) is not None and not (isinstance(d[k], str) and PNG_NAME_RE.match(d[k])):
            return f"{k} must be a .png file name"
    slots = d.get("slots")
    if not isinstance(slots, list) or not slots:
        return "slots must be a non-empty list"
    num = (int, float)
    for i, s in enumerate(slots):
        if not isinstance(s, dict) or not all(isinstance(s.get(k), num) and not isinstance(s.get(k), bool)
                                              for k in ("x", "y", "width", "height")):
            return f"slot {i} needs numeric x, y, width, height"
        if not (0 <= s["x"] <= 1 and 0 <= s["y"] <= 1 and 0 < s["width"] <= 1 and 0 < s["height"] <= 1):
            return f"slot {i} coordinates must be normalized (0...1)"
        if "rotation" in s and (not isinstance(s["rotation"], num) or isinstance(s["rotation"], bool)):
            return f"slot {i} rotation must be a number"
        if "photoIndex" in s and (not isinstance(s["photoIndex"], int) or isinstance(s["photoIndex"], bool)
                                  or s["photoIndex"] < 0):
            return f"slot {i} photoIndex must be an integer >= 0"
    return None


def slugify(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:64].strip("-")


def complete_frame(frame: dict, overlay_name: str, overlay: bytes, base: str, fields: dict) -> dict:
    """Fills slots (detected from the overlay's holes), canvas and missing defaults."""
    image_size(overlay, "PNG", overlay_name)
    w, h, slots = detect_slots(overlay)
    if not slots:
        raise HTTPException(422, f"no transparent slots found in {overlay_name}")
    fid = frame.get("id") or slugify(fields.get("id") or base)
    if not fid:
        raise HTTPException(422, "give the pack an id (form field 'id')")
    defaults = {"id": fid, "name": fields.get("name") or fid.replace("-", " ").title(),
                "collection": fields.get("collection") or "Custom", "version": 1, "enabled": True,
                "background": "#FFFFFF", "layout": "custom"}
    return {**defaults, **frame, "canvas": {"width": w, "height": h}, "overlay": overlay_name, "slots": slots}


def parse_pack(data: bytes, filename: str = "", fields: dict | None = None) -> tuple:
    """Pack .zip (files at the root or in one folder) or a bare overlay .png -> (frame dict, {file name: bytes}).
    Without frame.json or without slots, slots are detected from the overlay (see slots.py)."""
    fields = fields or {}
    stem = os.path.splitext(os.path.basename(filename))[0]
    if data.startswith(b"\x89PNG"):
        entries, folders = {"overlay.png": data}, set()
        read = entries.__getitem__
    else:
        try:
            z = zipfile.ZipFile(io.BytesIO(data))
        except zipfile.BadZipFile:
            raise HTTPException(422, "not a zip or png file")
        entries, folders = {}, set()
        for info in z.infolist():
            parts = info.filename.split("/")
            if info.is_dir() or parts[0] == "__MACOSX" or parts[-1].startswith("."):
                continue
            if len(parts) > 2 or parts[-1] in entries:
                raise HTTPException(422, f"unexpected file in pack: {info.filename}")
            if len(parts) == 2:
                folders.add(parts[0])
            entries[parts[-1]] = info
        if len(folders) > 1:
            raise HTTPException(422, "pack must contain a single folder")

        def read(name):
            info = entries[name]
            if info.file_size > 40 * MB:
                raise HTTPException(413, f"{name} is too large")
            return z.read(info)  # zipfile stops at the declared size, so a lying header cannot balloon

    frame = {}
    if "frame.json" in entries:
        try:
            frame = json.loads(read("frame.json"))
        except ValueError:
            raise HTTPException(422, "frame.json is not valid JSON")
        if not isinstance(frame, dict):
            raise HTTPException(422, "frame.json must be an object")
    explicit_id = frame.get("id")
    if not frame.get("slots"):
        frame.pop("slots", None)
        overlay_name = frame.get("overlay") or "overlay.png"
        if overlay_name not in entries:
            raise HTTPException(422, f"{overlay_name} is required to detect slots")
        frame = complete_frame(frame, overlay_name, read(overlay_name), next(iter(folders), stem), fields)
        if "preview" not in frame and "preview.png" in entries:
            frame["preview"] = "preview.png"
    err = validate_frame(frame)
    if err:
        raise HTTPException(422, f"frame.json: {err}")
    if explicit_id and folders - {explicit_id}:
        raise HTTPException(422, f"pack folder must be named {explicit_id}")

    files = {"frame.json": json.dumps(frame, ensure_ascii=False, indent=2).encode()}
    for k in ("overlay", "preview"):
        name = frame.get(k)
        if not name:
            continue
        if name not in entries:
            raise HTTPException(422, f"{k} file {name} missing from pack")
        files[name] = read(name)
        w, h = image_size(files[name], "PNG", name)
        if k == "overlay" and (w, h) != (frame["canvas"]["width"], frame["canvas"]["height"]):
            raise HTTPException(422, f"overlay must be exactly {frame['canvas']['width']}x{frame['canvas']['height']}")
        if k == "preview" and max(w, h) > 600:
            raise HTTPException(422, "preview must be at most 600 px on its long edge")
    return frame, files


@app.post("/api/v1/frames", status_code=201, dependencies=[Depends(admin)])
async def upload_frame(request: Request):
    require_length(request, 50 * MB)
    form = await request.form(max_files=1, max_fields=4)
    f = form.get("file")
    if not isinstance(f, UploadFile):
        raise HTTPException(422, "multipart field 'file' with the pack .zip or overlay .png is required")
    fields = {k: v.strip() for k in ("id", "name", "collection") if isinstance(v := form.get(k), str) and v.strip()}
    data = await f.read()
    frame, files = await run_in_threadpool(parse_pack, data, f.filename or "", fields)
    return await run_in_threadpool(save_frame, frame, files, base_url(request))


def save_frame(frame: dict, files: dict, base: str):
    fid, version = frame["id"], frame["version"]
    with db() as c:
        old = c.execute("SELECT version FROM frames WHERE id=?", (fid,)).fetchone()
    if old and old["version"] > version:
        raise HTTPException(409, f"installed version {old['version']} is newer than {version}")
    for name, data in files.items():
        store.put(f"frames/{fid}/{version}/{name}", data,
                  "application/json" if name.endswith(".json") else "image/png")
    with db() as c:
        c.execute("INSERT OR REPLACE INTO frames VALUES(?,?,?,?)", (fid, version, json.dumps(sorted(files)), int(time.time())))
    if old and old["version"] != version:
        store.delete_prefix(f"frames/{fid}/{old['version']}/")
    return frame_json(fid, version, sorted(files), base)


def frame_json(fid, version, names, base) -> dict:
    return {"id": fid, "version": version, "files": {n: f"{base}/api/v1/frames/{fid}/{version}/{n}" for n in names}}


@app.get("/api/v1/frames", dependencies=[Depends(device)])
def list_frames(request: Request):
    base = base_url(request)
    with db() as c:
        rows = c.execute("SELECT * FROM frames ORDER BY id").fetchall()
    return {"frames": [frame_json(r["id"], r["version"], json.loads(r["files"]), base) for r in rows]}


@app.get("/api/v1/frames/{fid}/{version:int}/{name}", dependencies=[Depends(device)])
def frame_file(fid: str, version: int, name: str):
    with db() as c:
        row = c.execute("SELECT * FROM frames WHERE id=?", (fid,)).fetchone()
    if not row or row["version"] != version or name not in json.loads(row["files"]):
        raise HTTPException(404)
    media = "application/json" if name.endswith(".json") else "image/png"
    return store.response(f"frames/{fid}/{version}/{name}", media, name, False, "private, max-age=86400")


# ---------- config & health ----------

@app.get("/api/v1/config", dependencies=[Depends(device)])
def get_config():
    with db() as c:
        row = c.execute("SELECT v FROM kv WHERE k='config'").fetchone()
    return json.loads(row["v"]) if row else {}


@app.put("/api/v1/config", dependencies=[Depends(admin)])
async def put_config(request: Request):
    obj = await json_body(request, 64 * 1024)
    with db() as c:
        c.execute("INSERT OR REPLACE INTO kv VALUES('config', ?)", (json.dumps(obj),))
    return obj


@app.post("/api/v1/health")
async def heartbeat(request: Request, key: str = Depends(device)):
    obj = await json_body(request, 16 * 1024)
    did = str(obj.get("deviceID") or obj.get("deviceName") or "key-" + hashlib.sha256(key.encode()).hexdigest()[:8])[:100]
    with db() as c:
        c.execute("INSERT OR REPLACE INTO devices VALUES(?,?,?)", (did, json.dumps(obj), int(time.time())))
    return {"ok": True}


@app.get("/api/v1/devices", dependencies=[Depends(admin)])
def list_devices():
    with db() as c:
        rows = c.execute("SELECT * FROM devices ORDER BY last_seen DESC").fetchall()
    return {"devices": [{"id": r["id"], "last_seen": iso(r["last_seen"]), "data": json.loads(r["data"])} for r in rows]}


@app.get("/healthz")
def healthz():
    return {"ok": True}
