#!/usr/bin/env python3
"""Safe, repeatable CampusLoop PoC & Overleaf ZIP packager.

Defaults to --dry-run so source archives are inspected before creation and never
accidentally leak secrets (.env, tokens, admins.json) or giant local caches
(.codex-tmp, node_modules, .venv, .git, output).

Examples:
  # Preview what CampusLoop_PoC.zip will contain (writes nothing):
  python scripts/build_poc_zip.py --dry-run

  # Build Overleaf ZIP for the 8-12 page User Manual:
  python scripts/build_poc_zip.py --overleaf-manual .codex-tmp/poc-preview/CampusLoop_User_Manual_Overleaf.zip

  # Build full PoC ZIP once final bug-fix SHA is frozen:
  python scripts/build_poc_zip.py --output .codex-tmp/poc-preview/CampusLoop_PoC.zip \
      --manual-pdf .codex-tmp/poc-preview/CampusLoop_User_Manual.pdf
"""

from __future__ import annotations

import argparse
import hashlib
import os
import pathlib
import sys
import zipfile

REPO_ROOT = pathlib.Path(__file__).resolve().parents[1]

# Top-level source directories and files required for a clean runnable PoC.
INCLUDE_ROOT_FILES = [
    ".env.example",
    "docker-compose.yml",
    "compose.local.yml",
    "Dockerfile.minio",
    "README.md",
]

INCLUDE_DIRS = [
    "backend",
    "frontend",
    "services",
    "scripts",
    "schemas",
    "contracts",
    "data",
    "openapi",
]

# Strictly excluded directories and sensitive filenames (never included in PoC ZIP).
EXCLUDED_DIR_NAMES = {
    ".git",
    ".codex-tmp",
    ".claude",
    ".venv",
    "venv",
    "node_modules",
    "dist",
    "__pycache__",
    ".pytest_cache",
    ".ruff_cache",
    ".mypy_cache",
    "playwright-report",
    "test-results",
    "output",
}

FORBIDDEN_FILE_NAMES = {
    ".env",
    ".env.local",
    ".env.audit",
    ".env.production",
    "admins.json",
    "private-config.json",
    "id_rsa",
    "id_ed25519",
}

EXCLUDED_EXTENSIONS = {".pyc", ".pyo", ".log"}


def is_excluded(rel_path: pathlib.Path) -> bool:
    for part in rel_path.parts[:-1]:
        if part in EXCLUDED_DIR_NAMES:
            return True
    name = rel_path.name
    if name in FORBIDDEN_FILE_NAMES:
        return True
    if name.startswith(".env.") and name != ".env.example":
        return True
    if rel_path.suffix.lower() in EXCLUDED_EXTENSIONS:
        return True
    return False


def collect_poc_entries(manual_pdf: pathlib.Path | None) -> list[tuple[pathlib.Path, str]]:
    entries: list[tuple[pathlib.Path, str]] = []

    # Top-level PoC submission docs mapped to archive root / licenses / docs.
    poc_doc_map = [
        (REPO_ROOT / "docs/submission/poc/README_START_HERE.md", "README_START_HERE.md"),
        (REPO_ROOT / "docs/submission/poc/release-manifest.md", "release-manifest.md"),
        (REPO_ROOT / "docs/submission/poc/THIRD_PARTY_NOTICES.md", "licenses/THIRD_PARTY_NOTICES.md"),
    ]
    for src, arc in poc_doc_map:
        if not src.exists():
            raise FileNotFoundError(f"Required PoC document missing: {src}")
        entries.append((src, arc))

    if manual_pdf is not None:
        if not manual_pdf.exists():
            raise FileNotFoundError(f"User manual PDF not found: {manual_pdf}")
        entries.append((manual_pdf, "docs/CampusLoop_User_Manual.pdf"))

    # Runnable source files preserved at their exact relative paths so scripts work out of the box.
    for fname in INCLUDE_ROOT_FILES:
        src = REPO_ROOT / fname
        if src.exists():
            entries.append((src, fname))

    for dname in INCLUDE_DIRS:
        base = REPO_ROOT / dname
        if not base.exists():
            continue
        for root, dirs, files in os.walk(base):
            dirs[:] = sorted(d for d in dirs if d not in EXCLUDED_DIR_NAMES)
            for f in sorted(files):
                full = pathlib.Path(root) / f
                rel = full.relative_to(REPO_ROOT)
                if is_excluded(rel):
                    continue
                entries.append((full, rel.as_posix()))

    # Safety assertion: ensure zero forbidden filenames slipped in.
    for _, arc in entries:
        arc_name = pathlib.PurePosixPath(arc).name
        if arc_name in FORBIDDEN_FILE_NAMES or (
            arc_name.startswith(".env.") and arc_name != ".env.example"
        ):
            raise RuntimeError(f"Refusing to package forbidden sensitive file: {arc}")

    return entries


def build_overleaf_manual_zip(output: pathlib.Path) -> tuple[int, str]:
    latex_root = REPO_ROOT / "docs/submission/manuals/latex"
    if not (latex_root / "user-manual.tex").exists():
        raise FileNotFoundError(f"Missing user-manual.tex under {latex_root}")
    skip_ext = {".aux", ".log", ".out", ".toc", ".lof", ".lot", ".bbl", ".blg", ".fls", ".fdb_latexmk", ".synctex.gz", ".pdf"}
    output.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for path in sorted(latex_root.rglob("*")):
            if path.is_dir():
                continue
            if path.suffix.lower() in skip_ext:
                continue
            rel = path.relative_to(latex_root).as_posix()
            zf.write(path, rel)
            count += 1
    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    return count, digest


def main() -> int:
    parser = argparse.ArgumentParser(description="CampusLoop PoC & User Manual Overleaf ZIP packager")
    parser.add_argument("--dry-run", action="store_true", help="Inspect PoC archive manifest without creating ZIP")
    parser.add_argument("--output", type=pathlib.Path, help="Output path for CampusLoop_PoC.zip")
    parser.add_argument("--manual-pdf", type=pathlib.Path, help="Path to compiled 8-12 page CampusLoop_User_Manual.pdf")
    parser.add_argument("--overleaf-manual", type=pathlib.Path, help="Output path for CampusLoop_User_Manual_Overleaf.zip")
    args = parser.parse_args()

    if args.overleaf_manual:
        count, digest = build_overleaf_manual_zip(args.overleaf_manual)
        print(f"Built Overleaf ZIP: {args.overleaf_manual} ({count} files, SHA-256={digest})")

    if args.dry_run or args.output:
        entries = collect_poc_entries(args.manual_pdf)
        total_bytes = sum(src.stat().st_size for src, _ in entries)
        print(f"PoC package manifest: {len(entries)} files, {total_bytes / (1024 * 1024):.2f} MiB uncompressed")
        by_top: dict[str, int] = {}
        for _, arc in entries:
            top = arc.split("/", 1)[0]
            by_top[top] = by_top.get(top, 0) + 1
        for top, cnt in sorted(by_top.items()):
            print(f"  {top:26s}: {cnt:4d} files")

        if args.output and not args.dry_run:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            with zipfile.ZipFile(args.output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
                for src, arc in entries:
                    zf.write(src, arc)
            digest = hashlib.sha256(args.output.read_bytes()).hexdigest()
            size_mb = args.output.stat().st_size / (1024 * 1024)
            print(f"Built PoC ZIP: {args.output} ({size_mb:.2f} MiB, SHA-256={digest})")
        elif args.dry_run:
            print("DRY-RUN PASS: zero sensitive files matched; no PoC ZIP written.")

    if not any([args.dry_run, args.output, args.overleaf_manual]):
        parser.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
