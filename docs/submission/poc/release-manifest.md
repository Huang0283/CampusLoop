# CampusLoop PoC Release Manifest

> **Status**: `RELEASE READY — VERIFIED 2026-12-12` (Submission tag `v1.0-poc` / `9745d3d`; application code unchanged since `main@e947573`; final LaTeX report & manual sources synced to `main` on 2026-12-12. Independent second-machine cold installation `T3 Case C06` remains transparently tracked as open.)

## 1. Software and Material Revisions

| Field | Value |
|---|---|
| **Delivered Application SHA** | `e947573053e6675974a69e5a051b58f9b1370409` (`main@e947573`, Launcher v1.2.1; QA hardening merged in `b8224fb392f0016d56c6899ac29f9df79815ee44`) |
| **Test / Source Evidence Baseline** | `ecc22d2cb2e54de1e5ffa05ffa71b8df1ab9a1b6` (historical T-group and report source evidence; kept unchanged) |
| **Screenshot Capture** | 2026-11-29 on live local instances; manual refreshes `64aa6ff` / `c253d4f` and report refreshes `f0693e5` / `13f8a15` were captured after the `f721fb4` bilingual UI polish; U1 walkthrough and C1 closure figure added in `ab6cd30` |
| **Submission Tag & Docs Sync** | Tag `v1.0-poc` (`9745d3d`, 2026-12-12); final Overleaf report & manual sources merged into `main` (2026-12-12) |
| **Database Schema Migrations** | `0001` through `0013` (`backend/alembic/versions/`, 27 ORM classes + singleton `matching_revision`) |
| **API Contract Specification** | OpenAPI 3.1 (`openapi/campusloop.v1.yaml` -> generated `frontend/src/sdk/generated/sdk.gen.ts`) |
| **Seeded Demo Dataset Version** | `campusloop-demo-v1` (`backend/demo_assets/catalog.json`, 25 items, 81 JPEGs, 15 shared synthetic trades) |

## 2. Pinned Runtime & Dependency Lockfiles

- **Backend Python Lock**: `backend/requirements.txt` (Python 3.12; FastAPI `0.115.6`, SQLAlchemy `2.0.36`, Alembic `1.14.0`, Pydantic `2.10.3`, psycopg `3.2.3`, pgvector `0.3.6`, Redis `5.2.1`, argon2-cffi `23.1.0`, PyJWT `2.10.1`, boto3 `1.35.90`, Pillow `11.1.0`)
- **Frontend Node Lock**: `frontend/package.json` & `frontend/package-lock.json` (React `19.2.8`, TypeScript `~6.0.2`, Vite `8.3.0`, Ant Design `6.6.4`, ECharts `6.1.0`, ExcelJS `4.4.0`, Zustand `5.0.15`)
- **Container Base Images**: `pgvector/pgvector:0.8.6-pg16`, `redis:7.4-alpine`, MinIO built from pinned source tags in `Dockerfile.minio` (`RELEASE.2025-10-15T17-29-55Z` / `mc` `RELEASE.2025-08-13T08-35-41Z`)
- **Optional Local AI Models (downloaded on demand, never committed to Git)**:
  - Catalog Display Translation: `tencent/HY-MT1.5-1.8B` (pinned commit `dbad03788f49709801014c95d481a514c272ca52`)
  - Chinese Semantic Search: `BAAI/bge-small-zh-v1.5` (pinned revision `7999e1d`)
- **Config Template**: `.env.example` (zero real secrets; local secrets generated at runtime by `backend/scripts/init_local.py`)

## 3. Packaged Deliverables Inside `CampusLoop_Group5_PoC_Software.zip`

| Artifact | Path Inside PoC ZIP | Notes |
|---|---|---|
| Quick-Start Entry Guide | `START_HERE_README.txt` | Single-stack one-click instructions & demo credentials |
| Windows One-Click Launcher | `CampusLoop_Launcher.exe` | v1.2.1 (Docker Full & No-Docker Portable PG 16 modes) |
| macOS / Linux Launchers | `CampusLoop_Start_macOS.command`, `CampusLoop_Start_Linux.sh` | Pure LF cross-platform scripts |
| Formal User Manual (12 pp.) | `CampusLoop_User_Manual.pdf` | Strictly 12-page A4 PDF (XeLaTeX, ASCII `;` verified) |
| Release Manifest & Source Tree | `CampusLoop/` (`docs/submission/poc/release-manifest.md`) | Complete backend, frontend, services, migrations, scripts, seed/demo assets & tests |

## 4. Security & Hygiene Exclusions Verified by Packager

`scripts/build_poc_zip.py` enforces a strict denylist and aborts if any excluded secret or private artifact is detected:
- Real `.env` / `.env.audit` / `.env.local` files, private signing keys, JWTs, cookies, or `admins.json`
- Local runtime caches and worktrees (`.codex-tmp/`, `node_modules/`, `.venv/`, `venv/`, `__pycache__/`, `.git/`, `output/`, `.claude/`)
- Private user chats, real student emails, or unredacted personal uploads

## 5. Known Limitations & Clean-Machine Extraction Verification (T3 Gate)

- **Known Limitations**: Offline settlement only (no payment gateway/auto-refund); demo email registration without SMTP/password reset; advisory-only AI with learned-model accuracy explicitly gated at `NO-GO / NOT_EVALUATED`; first-run Docker/npm/optional-model downloads require internet access.
- **Clean-Machine Extraction Verification (`T3 Case C06`)**:
  - Maintainer-host clean extraction & Docker stack startup (`/ready` HTTP 200 `database: ok, redis: ok`, `/healthz` HTTP 200, UI `:5174` HTTP 200) and clean Windows No-Docker portable PG 16 test verified (2026-12-12).
  - Independent non-author second-machine cold installation (`T3 Case C06`, macOS/Linux optional) remains transparently tracked as open in Technical Report Chapters 6–7 (`docs/collaboration/phase-5/testing/deep-qa-audit-20261203.md`).
