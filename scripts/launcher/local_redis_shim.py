#!/usr/bin/env python3
"""Minimal localhost-only RESP2 server for CampusLoop Windows No-Docker mode.

Implements the exact Redis subset used by CampusLoop (`PING`, `GET`, `TTL`,
`INCR`, `EXPIRE`, `DEL`, `EVAL` for fixed-window rate limiting, `CLIENT`,
`HELLO`, `QUIT`) with real monotonic TTL expiry so authentication rate limits
and `/ready` work cleanly on Windows hosts without Docker or native Redis.
"""
from __future__ import annotations

import argparse
import socket
import threading
import time
from typing import Any


class Store:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._data: dict[str, tuple[str, float | None]] = {}

    def _get_entry(self, key: str) -> tuple[str, float | None] | None:
        item = self._data.get(key)
        if item is None:
            return None
        val, exp = item
        if exp is not None and time.monotonic() >= exp:
            del self._data[key]
            return None
        return val, exp

    def get(self, key: str) -> str | None:
        with self._lock:
            entry = self._get_entry(key)
            return entry[0] if entry is not None else None

    def ttl(self, key: str) -> int:
        with self._lock:
            entry = self._get_entry(key)
            if entry is None:
                return -2
            _, exp = entry
            if exp is None:
                return -1
            return max(0, int(exp - time.monotonic()))

    def incr_with_window(self, key: str, window_seconds: int) -> tuple[int, int]:
        with self._lock:
            entry = self._get_entry(key)
            now = time.monotonic()
            if entry is None:
                n = 1
                exp = now + max(1, window_seconds)
                self._data[key] = (str(n), exp)
                return n, max(1, int(exp - now))
            try:
                n = int(entry[0]) + 1
            except ValueError:
                n = 1
            exp = entry[1]
            if exp is None:
                exp = now + max(1, window_seconds)
            self._data[key] = (str(n), exp)
            return n, max(0, int(exp - now))

    def expire(self, key: str, seconds: int) -> int:
        with self._lock:
            entry = self._get_entry(key)
            if entry is None:
                return 0
            self._data[key] = (entry[0], time.monotonic() + max(1, seconds))
            return 1

    def delete(self, *keys: str) -> int:
        removed = 0
        with self._lock:
            for k in keys:
                if k in self._data:
                    del self._data[k]
                    removed += 1
        return removed


def _read_line(f: Any) -> bytes | None:
    line = f.readline()
    if not line:
        return None
    return line.rstrip(b"\r\n")


def _read_command(f: Any) -> list[str] | None:
    first = _read_line(f)
    if first is None:
        return None
    if not first:
        return []
    if first.startswith(b"*"):
        count = int(first[1:])
        parts: list[str] = []
        for _ in range(count):
            hdr = _read_line(f)
            if hdr is None or not hdr.startswith(b"$"):
                return None
            length = int(hdr[1:])
            if length < 0:
                parts.append("")
                continue
            payload = f.read(length)
            f.read(2)  # CRLF
            parts.append(payload.decode("utf-8", errors="replace"))
        return parts
    return first.decode("utf-8", errors="replace").split()


def _encode(val: Any) -> bytes:
    if val is None:
        return b"$-1\r\n"
    if isinstance(val, tuple) and len(val) == 2 and val[0] == "SIMPLE":
        return f"+{val[1]}\r\n".encode("utf-8")
    if isinstance(val, tuple) and len(val) == 2 and val[0] == "ERR":
        return f"-ERR {val[1]}\r\n".encode("utf-8")
    if isinstance(val, int):
        return f":{val}\r\n".encode("utf-8")
    if isinstance(val, str):
        raw = val.encode("utf-8")
        return f"${len(raw)}\r\n".encode("utf-8") + raw + b"\r\n"
    if isinstance(val, list):
        return f"*{len(val)}\r\n".encode("utf-8") + b"".join(_encode(x) for x in val)
    return _encode(str(val))


def _handle_client(conn: socket.socket, store: Store) -> None:
    try:
        f = conn.makefile("rb")
        while True:
            cmd = _read_command(f)
            if cmd is None:
                break
            if not cmd:
                continue
            op = cmd[0].upper()
            if op == "PING":
                resp: Any = ("SIMPLE", "PONG") if len(cmd) == 1 else cmd[1]
            elif op == "QUIT":
                conn.sendall(_encode(("SIMPLE", "OK")))
                break
            elif op in ("CLIENT", "SELECT"):
                resp = ("SIMPLE", "OK")
            elif op == "HELLO":
                resp = ["server", "campusloop-local-redis", "proto", 2]
            elif op == "GET" and len(cmd) >= 2:
                resp = store.get(cmd[1])
            elif op == "TTL" and len(cmd) >= 2:
                resp = store.ttl(cmd[1])
            elif op == "INCR" and len(cmd) >= 2:
                n, _ = store.incr_with_window(cmd[1], 900)
                resp = n
            elif op == "EXPIRE" and len(cmd) >= 3:
                resp = store.expire(cmd[1], int(cmd[2]))
            elif op == "DEL" and len(cmd) >= 2:
                resp = store.delete(*cmd[1:])
            elif op == "EVAL" and len(cmd) >= 4:
                script = cmd[1]
                numkeys = int(cmd[2])
                key = cmd[3] if numkeys >= 1 and len(cmd) >= 4 else "default"
                win = int(cmd[4]) if len(cmd) >= 5 else 900
                n, ttl = store.incr_with_window(key, win)
                # auth.py uses two scripts: one returns {n, ttl}, login_failed returns n
                if "{n," in script.replace(" ", ""):
                    resp = [n, ttl]
                else:
                    resp = n
            else:
                resp = ("SIMPLE", "OK")
            conn.sendall(_encode(resp))
    except OSError:
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=6379)
    args = parser.parse_args()

    store = Store()
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((args.host, args.port))
    srv.listen(64)
    print(f"CampusLoop local RESP server listening on {args.host}:{args.port}", flush=True)
    try:
        while True:
            conn, _ = srv.accept()
            t = threading.Thread(target=_handle_client, args=(conn, store), daemon=True)
            t.start()
    except KeyboardInterrupt:
        pass
    finally:
        srv.close()


if __name__ == "__main__":
    main()
