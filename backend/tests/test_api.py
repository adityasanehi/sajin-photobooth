import io
import json
import time
import uuid
import zipfile

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app import main

DEV = {"Authorization": "Bearer dev-key-123"}
ADM = {"Authorization": "Bearer admin-secret"}


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("DATA_DIR", str(tmp_path))
    monkeypatch.setenv("DEVICE_KEYS", "other-key,dev-key-123")
    monkeypatch.setenv("ADMIN_TOKEN", "admin-secret")
    monkeypatch.setenv("UPLOADS_PER_MINUTE", "1000")
    main._hits.clear()
    with TestClient(main.app) as c:
        yield c


def img(fmt="JPEG", size=(120, 360)):
    b = io.BytesIO()
    Image.new("RGB" if fmt == "JPEG" else "RGBA", size, (200, 80, 40)).save(b, fmt)
    return b.getvalue()


def upload(client, cid=None, photos=2, headers=DEV, **data):
    files = [("strip", ("strip.jpg", img(), "image/jpeg"))] + \
            [("photos", (f"p{i}.jpg", img(size=(300, 200)), "image/jpeg")) for i in range(photos)]
    return client.post("/api/v1/sessions", headers=headers, files=files,
                       data={"client_id": cid or str(uuid.uuid4()), **data})


def test_upload_page_and_files(client):
    r = upload(client)
    assert r.status_code == 201
    body = r.json()
    assert len(body["token"]) >= 43 and body["url"] == f"http://testserver/s/{body['token']}"
    assert body["expires_at"].endswith("Z")

    page = client.get(f"/s/{body['token']}")
    assert page.status_code == 200 and "noindex" in page.text and "Save the strip" in page.text
    assert f"/s/{body['token']}/photo/2.jpg?dl=1" in page.text and "Available until" in page.text
    assert page.headers["x-robots-tag"].startswith("noindex")

    strip = client.get(f"/s/{body['token']}/strip.jpg?dl=1")
    assert strip.status_code == 200 and strip.content[:3] == b"\xff\xd8\xff"
    assert strip.headers["content-disposition"].startswith("attachment")
    assert client.get(f"/s/{body['token']}/photo/1.jpg").headers["content-disposition"].startswith("inline")
    assert client.get(f"/s/{body['token']}/photo/3.jpg").status_code == 404


def test_forwarded_proto(client):
    r = upload(client, headers={**DEV, "X-Forwarded-Proto": "https"})
    assert r.json()["url"].startswith("https://testserver/s/")


def test_idempotent_by_client_id(client):
    cid = str(uuid.uuid4())
    a, b = upload(client, cid), upload(client, cid.upper())
    assert (a.status_code, b.status_code) == (201, 200)
    assert a.json()["token"] == b.json()["token"]


def test_rejects_bad_input_and_auth(client):
    assert upload(client, headers={}).status_code == 401
    assert upload(client, headers={"Authorization": "Bearer nope"}).status_code == 401
    assert upload(client, headers=ADM).status_code == 401  # admin token is not a device key
    assert upload(client, cid="not-a-uuid").status_code == 422
    r = client.post("/api/v1/sessions", headers=DEV, data={"client_id": str(uuid.uuid4())},
                    files=[("strip", ("x.jpg", b"\xff\xd8\xffnot really a jpeg", "image/jpeg"))])
    assert r.status_code == 422
    r = client.post("/api/v1/sessions", headers=DEV, data={"client_id": str(uuid.uuid4())},
                    files=[("strip", ("x.jpg", img("PNG"), "image/jpeg"))])
    assert r.status_code == 422
    for path in ("/api/v1/config", "/api/v1/frames"):
        assert client.get(path).status_code == 401
    assert client.get("/api/v1/devices", headers=DEV).status_code == 401
    assert client.put("/api/v1/config", headers=DEV, json={}).status_code == 401


def test_unknown_token_page(client):
    r = client.get("/s/" + "a" * 43)
    assert r.status_code == 404 and "has faded" in r.text
    assert client.get("/s/short").status_code == 404


def test_expiry(client, tmp_path):
    r = upload(client, retention_hours="9999")
    token = r.json()["token"]
    with main.db() as c:  # capped at MAX_RETENTION_HOURS
        assert c.execute("SELECT expires_at-created_at FROM sessions").fetchone()[0] == 168 * 3600
        c.execute("UPDATE sessions SET expires_at=?", (int(time.time()) - 1,))
    assert client.get(f"/s/{token}").status_code == 404  # hidden before the sweep runs
    assert (tmp_path / "sessions" / token / "strip.jpg").exists()
    assert main.sweep() == 1
    assert not (tmp_path / "sessions" / token).exists()


def test_rate_limit(client, monkeypatch):
    monkeypatch.setattr(main.S, "uploads_per_minute", 1)
    assert upload(client).status_code == 201
    assert upload(client).status_code == 429


def pack(frame, files=None, folder=None):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        p = f"{folder}/" if folder else ""
        z.writestr(p + "frame.json", json.dumps(frame))
        for name, data in (files or {}).items():
            z.writestr(p + name, data)
        z.writestr("__MACOSX/._frame.json", b"junk")
    return b.getvalue()


FRAME = {"id": "classic-mono", "name": "Classic Mono", "collection": "Essentials", "version": 1, "enabled": True,
         "canvas": {"width": 200, "height": 600}, "background": "#111111", "overlay": "overlay.png",
         "preview": "preview.png", "layout": "strip-vertical",
         "slots": [{"x": 0.05, "y": 0.04, "width": 0.9, "height": 0.2, "rotation": 0, "photoIndex": 0}]}


def test_frames(client):
    files = {"overlay.png": img("PNG", (200, 600)), "preview.png": img("PNG", (100, 300))}
    up = lambda data, h=ADM: client.post("/api/v1/frames", headers=h, files={"file": ("p.zip", data, "application/zip")})
    assert up(pack(FRAME, files), DEV).status_code == 401
    r = up(pack(FRAME, files, folder="classic-mono"))
    assert r.status_code == 201, r.text

    listing = client.get("/api/v1/frames", headers=DEV).json()["frames"]
    assert [f["id"] for f in listing] == ["classic-mono"]
    urls = listing[0]["files"]
    assert set(urls) == {"frame.json", "overlay.png", "preview.png"}
    path = urls["overlay.png"].replace("http://testserver", "")
    assert client.get(path).status_code == 401
    got = client.get(path, headers=DEV)
    assert got.status_code == 200 and got.content == files["overlay.png"]
    assert client.get(urls["frame.json"].replace("http://testserver", ""), headers=DEV).json()["id"] == "classic-mono"

    # New version replaces; older version is refused.
    assert up(pack({**FRAME, "version": 2}, files)).status_code == 201
    assert client.get(path, headers=DEV).status_code == 404
    assert up(pack(FRAME, files)).status_code == 409

    # Invalid packs.
    assert up(pack({**FRAME, "id": "Bad Id"}, files)).status_code == 422
    assert up(pack(FRAME, {"preview.png": files["preview.png"]})).status_code == 422  # overlay missing
    assert up(pack(FRAME, {**files, "overlay.png": img("PNG", (10, 10))})).status_code == 422
    assert up(pack(FRAME, files, folder="wrong-name")).status_code == 422
    assert up(b"not a zip").status_code == 422


def test_validate_frame():
    assert main.validate_frame(FRAME) is None
    assert main.validate_frame({**FRAME, "slots": []}) == "slots must be a non-empty list"
    assert "normalized" in main.validate_frame({**FRAME, "slots": [{"x": 2, "y": 0, "width": 1, "height": 1}]})
    assert main.validate_frame({**FRAME, "version": True}) is not None
    assert main.validate_frame({**FRAME, "background": "red"}) is not None


def test_config_and_health(client):
    assert client.get("/api/v1/config", headers=DEV).json() == {}
    assert client.put("/api/v1/config", headers=ADM, json={"countdownSeconds": 3}).status_code == 200
    assert client.get("/api/v1/config", headers=DEV).json() == {"countdownSeconds": 3}
    assert client.put("/api/v1/config", headers=ADM, json=[1]).status_code == 422

    hb = {"deviceID": "ipad-1", "deviceName": "Lobby", "appVersion": "1.0", "battery": 0.8, "queueLength": 0}
    assert client.post("/api/v1/health", headers=DEV, json=hb).json() == {"ok": True}
    devices = client.get("/api/v1/devices", headers=ADM).json()["devices"]
    assert devices[0]["id"] == "ipad-1" and devices[0]["data"]["deviceName"] == "Lobby"
    assert client.get("/healthz").json() == {"ok": True}


def test_body_limits(client, monkeypatch):
    big = b'{"k":"' + b"x" * (64 * 1024) + b'"}'
    assert client.put("/api/v1/config", headers={**ADM, "Content-Type": "application/json"}, content=big).status_code == 413
    hb = b'{"deviceID":"' + b"x" * (16 * 1024) + b'"}'
    assert client.post("/api/v1/health", headers=DEV, content=hb).status_code == 413
    # Chunked (no Content-Length) is refused before reading.
    assert client.put("/api/v1/config", headers=ADM, content=iter([b"{}"])).status_code == 411
    # Uploads are refused on the declared length alone.
    monkeypatch.setattr(main.S, "max_upload_mb", 0)
    assert upload(client).status_code == 413
