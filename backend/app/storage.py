"""Object storage: local filesystem (default) or S3-compatible. Objects are private; the API serves them."""
import os
import shutil

from fastapi import HTTPException
from fastapi.responses import FileResponse, StreamingResponse


def _disposition(filename: str, attachment: bool) -> str:
    return f'{"attachment" if attachment else "inline"}; filename="{filename}"'


class LocalStorage:
    def __init__(self, root: str):
        self.root = root

    def _path(self, key: str) -> str:
        return os.path.join(self.root, *key.strip("/").split("/"))

    def put(self, key: str, data: bytes, content_type: str) -> None:
        path = self._path(key)
        folder = os.path.dirname(path)
        os.makedirs(folder, exist_ok=True)
        tmp = path + ".tmp"
        with open(tmp, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
        fd = os.open(folder, os.O_RDONLY)  # persist the rename itself
        try:
            os.fsync(fd)
        finally:
            os.close(fd)

    def response(self, key: str, media_type: str, filename: str, attachment: bool, cache: str):
        path = self._path(key)
        if not os.path.isfile(path):
            raise HTTPException(404)
        return FileResponse(path, media_type=media_type,
                            headers={"Content-Disposition": _disposition(filename, attachment), "Cache-Control": cache})

    def delete_prefix(self, prefix: str) -> None:
        shutil.rmtree(self._path(prefix), ignore_errors=True)


class S3Storage:
    def __init__(self, env):
        import boto3

        self.bucket = env["S3_BUCKET"]
        self.s3 = boto3.client(
            "s3",
            endpoint_url=env.get("S3_ENDPOINT") or None,
            region_name=env.get("S3_REGION") or None,
            aws_access_key_id=env.get("S3_ACCESS_KEY_ID") or None,
            aws_secret_access_key=env.get("S3_SECRET_ACCESS_KEY") or None,
        )

    def put(self, key: str, data: bytes, content_type: str) -> None:
        # put_object returns only after the object is durably stored.
        self.s3.put_object(Bucket=self.bucket, Key=key, Body=data, ContentType=content_type)

    def response(self, key: str, media_type: str, filename: str, attachment: bool, cache: str):
        try:
            obj = self.s3.get_object(Bucket=self.bucket, Key=key)
        except self.s3.exceptions.NoSuchKey:
            raise HTTPException(404)
        # Streamed through the API so the bucket never needs to be publicly reachable.
        return StreamingResponse(obj["Body"].iter_chunks(65536), media_type=media_type, headers={
            "Content-Length": str(obj["ContentLength"]),
            "Content-Disposition": _disposition(filename, attachment),
            "Cache-Control": cache,
        })

    def delete_prefix(self, prefix: str) -> None:
        for page in self.s3.get_paginator("list_objects_v2").paginate(Bucket=self.bucket, Prefix=prefix):
            keys = [{"Key": o["Key"]} for o in page.get("Contents", [])]
            if keys:
                self.s3.delete_objects(Bucket=self.bucket, Delete={"Objects": keys})


def make_storage(env, data_dir: str):
    return S3Storage(env) if env.get("STORAGE", "local").lower() == "s3" else LocalStorage(data_dir)
