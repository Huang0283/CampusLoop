#!/usr/bin/env python3
"""Helper for Portable PostgreSQL 16.6 lifecycle in Windows No-Docker mode.

Subcommands:
  extract   <jar_path> <out_dir>
  start     <pg_ctl_exe> <pgdata_dir> <log_file> <port>
  stop      <pg_ctl_exe> <pgdata_dir> [mode]
  ensure-db <port>

Using a dedicated Python helper avoids Windows PowerShell 5.1 inline `-c` double-quote stripping
and prevents PowerShell `Start-Process -Wait` from hanging on handles inherited by `postgres.exe`.
"""
from __future__ import annotations

import pathlib
import subprocess
import sys
import tarfile
import zipfile


def _win_detached_flags() -> int:
    if sys.platform != "win32":
        return 0
    return (
        getattr(subprocess, "CREATE_NO_WINDOW", 0)
        | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
        | getattr(subprocess, "DETACHED_PROCESS", 0)
    )


def cmd_extract(jar_arg: str, out_arg: str) -> int:
    jar_path = pathlib.Path(jar_arg)
    out_dir = pathlib.Path(out_arg)
    out_dir.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(jar_path, "r") as zf:
        txz_name = next((n for n in zf.namelist() if n.endswith(".txz")), None)
        if not txz_name:
            print("ERROR: No .txz archive found inside Portable PostgreSQL JAR.", file=sys.stderr)
            return 2
        with zf.open(txz_name) as raw:
            with tarfile.open(fileobj=raw, mode="r:xz") as tf:
                tf.extractall(out_dir)
    postgres_exe = out_dir / "bin" / "postgres.exe"
    if not postgres_exe.is_file():
        print(f"ERROR: Expected {postgres_exe} after extraction.", file=sys.stderr)
        return 3
    print("PORTABLE_PG_EXTRACTED_OK")
    return 0


def cmd_start(pg_ctl: str, pgdata: str, log_file: str, port_arg: str) -> int:
    port = int(port_arg)
    pathlib.Path(log_file).parent.mkdir(parents=True, exist_ok=True)
    # Use pg_ctl (which safely drops Windows Administrator token via CreateRestrictedToken)
    # with -W (--no-wait) and detached/DEVNULL handles so neither PowerShell nor Python ever hangs.
    args = [
        pg_ctl,
        "-D",
        pgdata,
        "-l",
        log_file,
        "-o",
        f"-h 127.0.0.1 -p {port}",
        "-W",
        "start",
    ]
    proc = subprocess.Popen(
        args,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        close_fds=True,
        creationflags=_win_detached_flags(),
    )
    rc = proc.wait(timeout=15)
    if rc != 0:
        print(f"ERROR: pg_ctl start exited with {rc}", file=sys.stderr)
        return rc
    print(f"PORTABLE_PG_START_TRIGGERED:{port}")
    return 0


def cmd_stop(pg_ctl: str, pgdata: str, mode: str = "fast") -> int:
    args = [pg_ctl, "-D", pgdata, "-m", mode, "stop"]
    proc = subprocess.Popen(
        args,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        close_fds=True,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0) if sys.platform == "win32" else 0,
    )
    return proc.wait(timeout=15)


def cmd_ensure_db(port_arg: str) -> int:
    import psycopg

    port = int(port_arg)
    try:
        with psycopg.connect(
            host="127.0.0.1",
            port=port,
            user="campusloop",
            dbname="postgres",
            connect_timeout=5,
            autocommit=True,
        ) as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1 FROM pg_database WHERE datname = 'campusloop'")
                if cur.fetchone() is None:
                    cur.execute("CREATE DATABASE campusloop OWNER campusloop")
                    print("CREATED_CAMPUSLOOP_DB")
                else:
                    print("EXISTING_CAMPUSLOOP_DB")
        return 0
    except Exception as exc:
        print(f"PG_ERR: {exc}", file=sys.stderr)
        return 2


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: portable_pg_helper.py <extract|start|stop|ensure-db> ...", file=sys.stderr)
        return 1
    cmd = sys.argv[1]
    if cmd == "extract" and len(sys.argv) == 4:
        return cmd_extract(sys.argv[2], sys.argv[3])
    if cmd == "start" and len(sys.argv) == 6:
        return cmd_start(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
    if cmd == "stop" and len(sys.argv) in (4, 5):
        mode = sys.argv[4] if len(sys.argv) == 5 else "fast"
        return cmd_stop(sys.argv[2], sys.argv[3], mode)
    if cmd == "ensure-db" and len(sys.argv) == 3:
        return cmd_ensure_db(sys.argv[2])
    print(f"Invalid arguments: {sys.argv[1:]}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
