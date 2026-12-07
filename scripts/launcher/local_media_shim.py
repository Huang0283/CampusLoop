#!/usr/bin/env python3
"""Minimal zero-dependency localhost S3/MinIO static & upload shim for CampusLoop No-Docker mode.

Listens on 127.0.0.1:9000 and serves:
  - GET /minio/health/live -> 200 OK (for launcher health dashboard)
  - GET/HEAD /campusloop-public/<key> -> serves uploaded media or backend/seed_assets & demo_assets
  - PUT/GET/HEAD/DELETE /<bucket>/<key> -> full boto3 S3 compatibility for live product/avatar/chat uploads
  - Enforces private-bucket isolation: anonymous browser GET to campusloop-private returns 403.
"""
from __future__ import annotations

import argparse
import hashlib
import http.server
import mimetypes
import os
import pathlib
import sys
import urllib.parse

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
BACKEND_DIR = REPO_ROOT / "backend"
SEED_SEARCH_DIRS = [
    BACKEND_DIR / "seed_assets" / "products",
    BACKEND_DIR / "seed_assets",
    BACKEND_DIR / "demo_assets" / "products",
    BACKEND_DIR / "demo_assets",
]

# Minimal valid 1x1 light-slate JPEG fallback for placeholder seed keys (e.g. seed/product-2003-1.jpg)
PLACEHOLDER_JPEG = (
    b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"
    b"\xff\xdb\x00C\x00\x08\x06\x06\x07\x06\x05\x08\x07\x07\x07\t\t\x08\n\x0c"
    b"\x14\r\x0c\x0b\x0b\x0c\x19\x12\x13\x0f\x14\x1d\x1a\x1f\x1e\x1d\x1a\x1c"
    b"\x1c $.' \",#\x1c\x1c(7),01444\x1f'9=82<.342\xff\xc0\x00\x0b\x08\x00\x01"
    b"\x00\x01\x01\x01\x11\x00\xff\xc4\x00\x14\x00\x01\x00\x00\x00\x00\x00\x00"
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x08\xff\xc4\x00\x14\x10\x01\x00\x00"
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xff\xda\x00\x08"
    b"\x01\x01\x00\x00?\x00T\xdf\xff\xd9"
)

STORAGE_ROOT = REPO_ROOT / ".codex-tmp" / "no-docker-media"


def _safe_join(root: pathlib.Path, *parts: str) -> pathlib.Path | None:
    try:
        clean_parts: list[str] = []
        for part in parts:
            for seg in part.replace("\\", "/").split("/"):
                if not seg or seg == ".":
                    continue
                if seg == "..":
                    return None
                clean_parts.append(seg)
        if not clean_parts:
            return None
        candidate = (root / pathlib.Path(*clean_parts)).resolve()
        root_resolved = root.resolve()
        if candidate == root_resolved or root_resolved not in candidate.parents:
            return None
        return candidate
    except OSError:
        return None


def _parse_bucket_key(raw_path: str) -> tuple[str, str] | None:
    path = urllib.parse.unquote(urllib.parse.urlparse(raw_path).path).lstrip("/")
    if "/" not in path:
        return None
    bucket, key = path.split("/", 1)
    if not bucket or not key:
        return None
    return bucket, key


def _decode_aws_chunked(raw: bytes) -> bytes:
    """Decode AWS SigV4 aws-chunked body if sent by newer botocore versions."""
    out = bytearray()
    idx = 0
    total = len(raw)
    while idx < total:
        line_end = raw.find(b"\r\n", idx)
        if line_end < 0:
            break
        header = raw[idx:line_end].decode("ascii", errors="ignore")
        size_hex = header.split(";", 1)[0].strip()
        try:
            chunk_len = int(size_hex, 16)
        except ValueError:
            return raw
        idx = line_end + 2
        if chunk_len == 0:
            break
        out.extend(raw[idx : idx + chunk_len])
        idx += chunk_len + 2  # skip trailing CRLF
    return bytes(out)


def _read_request_body(handler: http.server.BaseHTTPRequestHandler) -> bytes:
    te = (handler.headers.get("Transfer-Encoding") or "").lower()
    if "chunked" in te:
        out = bytearray()
        while True:
            line = handler.rfile.readline().strip()
            if not line:
                break
            size_hex = line.split(b";", 1)[0]
            chunk_len = int(size_hex, 16)
            if chunk_len == 0:
                while True:
                    trailer = handler.rfile.readline()
                    if not trailer or trailer in (b"\r\n", b"\n"):
                        break
                break
            out.extend(handler.rfile.read(chunk_len))
            handler.rfile.read(2)  # CRLF
        data = bytes(out)
    else:
        length = int(handler.headers.get("Content-Length") or "0")
        data = handler.rfile.read(length) if length > 0 else b""

    ce = (handler.headers.get("Content-Encoding") or "").lower()
    sha_hdr = (handler.headers.get("x-amz-content-sha256") or "").upper()
    if "aws-chunked" in ce or sha_hdr.startswith("STREAMING-"):
        return _decode_aws_chunked(data)
    return data


def _resolve_object_bytes(bucket: str, key: str) -> tuple[bytes, str] | None:
    # 1. Uploaded object in local persistent media directory
    stored = _safe_join(STORAGE_ROOT, bucket, key)
    if stored and stored.is_file():
        ctype, _ = mimetypes.guess_type(str(stored))
        return stored.read_bytes(), ctype or "application/octet-stream"

    # 2. Seeded public product / demo assets from repository
    if bucket == "campusloop-public":
        stripped = key[5:] if key.startswith("seed/") else key
        basename = os.path.basename(stripped)
        candidates: list[pathlib.Path] = []
        for search_dir in SEED_SEARCH_DIRS:
            p1 = _safe_join(search_dir, stripped)
            if p1:
                candidates.append(p1)
            if basename and basename != stripped:
                p2 = _safe_join(search_dir, basename)
                if p2:
                    candidates.append(p2)
        for cand in candidates:
            if cand.is_file():
                ctype, _ = mimetypes.guess_type(str(cand))
                return cand.read_bytes(), ctype or "image/jpeg"
        if key.startswith("seed/"):
            return PLACEHOLDER_JPEG, "image/jpeg"

    return None


class LocalMediaHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send_cors(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, HEAD, PUT, DELETE, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "*")

    def do_OPTIONS(self) -> None:
        self.send_response(200)
        self._send_cors()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def _handle_read(self, head_only: bool) -> None:
        parsed_path = urllib.parse.urlparse(self.path).path
        if parsed_path in ("/minio/health/live", "/minio/health/ready", "/healthz", "/"):
            body = b"ok\n"
            self.send_response(200)
            self._send_cors()
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if not head_only:
                self.wfile.write(body)
            return

        parsed = _parse_bucket_key(self.path)
        if not parsed:
            self.send_response(404)
            self._send_cors()
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        bucket, key = parsed
        # Enforce private-bucket isolation: reject anonymous browser GETs without S3 SigV4 auth
        if bucket == "campusloop-private" and not self.headers.get("Authorization"):
            self.send_response(403)
            self._send_cors()
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        resolved = _resolve_object_bytes(bucket, key)
        if resolved is None:
            self.send_response(404)
            self._send_cors()
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        data, ctype = resolved
        etag = f'"{hashlib.md5(data).hexdigest()}"'
        self.send_response(200)
        self._send_cors()
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("ETag", etag)
        if bucket == "campusloop-private":
            self.send_header("Cache-Control", "no-store")
        else:
            self.send_header("Cache-Control", "public, max-age=3600")
        self.end_headers()
        if not head_only:
            self.wfile.write(data)

    def do_GET(self) -> None:
        self._handle_read(head_only=False)

    def do_HEAD(self) -> None:
        self._handle_read(head_only=True)

    def do_PUT(self) -> None:
        parsed = _parse_bucket_key(self.path)
        if not parsed:
            # Allow bucket creation (PUT /<bucket>) cleanly
            self.send_response(200)
            self._send_cors()
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        bucket, key = parsed
        dest = _safe_join(STORAGE_ROOT, bucket, key)
        if not dest:
            self.send_response(400)
            self._send_cors()
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        data = _read_request_body(self)
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(dest.suffix + ".tmp")
        tmp.write_bytes(data)
        os.replace(tmp, dest)

        etag = f'"{hashlib.md5(data).hexdigest()}"'
        self.send_response(200)
        self._send_cors()
        self.send_header("ETag", etag)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_DELETE(self) -> None:
        parsed = _parse_bucket_key(self.path)
        if parsed:
            bucket, key = parsed
            dest = _safe_join(STORAGE_ROOT, bucket, key)
            if dest and dest.is_file():
                try:
                    dest.unlink()
                except OSError:
                    pass
        self.send_response(204)
        self._send_cors()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, format: str, *args: object) -> None:  # noqa: A002
        return


class ReusableThreadingHTTPServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def main() -> int:
    global STORAGE_ROOT
    parser = argparse.ArgumentParser(description="CampusLoop Local S3/Media Shim (No-Docker mode)")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=9000)
    parser.add_argument("--storage-dir", default=str(STORAGE_ROOT))
    args = parser.parse_args()

    STORAGE_ROOT = pathlib.Path(args.storage_dir).resolve()
    STORAGE_ROOT.mkdir(parents=True, exist_ok=True)

    server = ReusableThreadingHTTPServer((args.host, args.port), LocalMediaHandler)
    print(f"[local_media_shim] serving {args.host}:{args.port} (storage={STORAGE_ROOT})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
