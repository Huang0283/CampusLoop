# CampusLoop Proof-of-Concept Software — Start Here

> **Course Deliverable**: JC2001 Introduction to Software Engineering — Proof-of-Concept Software (`CampusLoop_PoC.zip`)
> **Delivered Software Revision**: `main@e947573053e6675974a69e5a051b58f9b1370409` (Launcher v1.2.1). Historical test/source evidence baseline: `main@ecc22d2cb2e54de1e5ffa05ffa71b8df1ab9a1b6`; manual screenshots were captured on 2026-11-29 from live local instances, with the English screenshots refreshed after the `f721fb4` bilingual UI polish.
> **Formal User Manual**: `docs/CampusLoop_User_Manual.pdf` (8–12 pages, covering installation, configuration, startup, and Guest / Seller / Buyer / Administrator operation)

---

## 1. Software Purpose and Supported Platforms

CampusLoop is a campus-scoped second-hand trading platform built around a single authoritative PostgreSQL 16 database (`27` SQLAlchemy 2.0 ORM tables + singleton `matching_revision`, `13` Alembic migrations), a FastAPI core API (`87` REST/WebSocket routes), a standalone `SKIP LOCKED` matching worker, Redis auth rate-limiting, dual-bucket MinIO object storage, a React + TypeScript SPA consuming an OpenAPI 3.1 generated SDK, and bounded fail-closed advisory services.

- **Primary OS**: Windows 10 / 11 (PowerShell 5.1+)
- **Also runnable on**: Linux / macOS via standard Docker Compose v2 + Node.js + Python
- **Required Runtime Tooling**:
  - Docker Engine **24+** / Docker Desktop with **Compose v2**
  - Python **3.12**
  - Node.js **20+** and `npm`

---

## 2. Dependency Preparation and Online vs. Bundled Resources

| Resource | Bundled in ZIP? | Network Needed on First Run? | Source & Fallback |
|---|---|---|---|
| Frontend, Backend, Services, Migrations, Scripts, OpenAPI, Demo Media (`81` JPEGs in `backend/demo_assets/`) | **Yes** | No | Included in repository root |
| Frontend npm packages (`frontend/package-lock.json`) | No (excluded to keep ZIP lean) | **Yes** (`npm ci --prefix frontend`) | npm registry |
| Docker images (`pgvector/pgvector:0.8.6-pg16`, `redis:7.4-alpine`, `Dockerfile.minio`, `backend/Dockerfile`) | Dockerfiles bundled | **Yes** (first pull/build) | Docker Hub / Go proxy (`goproxy.cn`) / PyPI |
| Optional Local Catalog Translator (`tencent/HY-MT1.5-1.8B`, ~4.1 GB, ~8 GB RAM FP32) | No (cached locally outside repo) | **Yes** (one-time `-Prepare`) | Hugging Face; if skipped, UI still works cleanly displaying original catalog text |
| Optional Local Chinese Semantic Search (`BAAI/bge-small-zh-v1.5`) | No (cached locally outside repo) | **Yes** (one-time setup) | Hugging Face; if skipped, `/search` degrades automatically to frozen M7 Keyword baseline (`degraded=true`) |

> **Offline Disclosure**: Because Docker base images, npm packages, PyPI wheels, and optional AI weights are downloaded on first setup, this package is **not** claimed to be a zero-network offline bundle unless pre-loaded Docker/model caches are provided separately.

---

## 3. Configuration, Secrets, and Port Allocation

1. Run from the extracted root directory (keep original relative paths intact; do not relocate folders):

```powershell
npm ci --prefix frontend
python backend/scripts/init_local.py
```

2. `init_local.py` copies `.env.example` to `.env` and generates random local secrets (`AUTH_SIGNING_KEY` and 32-byte `BASELINE_RPC_TOKEN`). **Never commit `.env` or share private tokens.**

| Service | Daily Local Port | Purpose / Health Endpoint |
|---|---|---|
| React Frontend UI | `127.0.0.1:5174` | Storefront `/market`, Login `/login`, Admin `/admin` |
| FastAPI Core API | `127.0.0.1:8001` | `GET /ready` (PostgreSQL + Redis readiness) |
| Matching Worker | `127.0.0.1:8002` | `GET /healthz` (heartbeat + queue depth) |
| PostgreSQL 16 + pgvector | `127.0.0.1:15432` | Persistent volume `campusloop-local-db` |
| Redis 7.4 | `127.0.0.1:16379` | Persistent volume `campusloop-local-redis` |
| MinIO S3 / Console | `127.0.0.1:19000` / `:19001` | Persistent volume `campusloop-local-media` (`campusloop-public` + `campusloop-private`) |
| Optional Semantic Scorer | `127.0.0.1:18789` | `GET /health` (`live-bge-small-zh-v1`) |
| Optional Display Translator | `127.0.0.1:18790` | `GET /health` (`tencent/HY-MT1.5-1.8B`, public catalog text only) |

To check for port conflicts on Windows before starting:

```powershell
Get-NetTCPConnection -LocalPort 5174,8001,8002,15432,16379,19000 -State Listen -ErrorAction SilentlyContinue
```

---

## 4. Migrations, Seeding, Idempotency, and Volume Retention

On container startup, `compose.local.yml` executes:

```sh
alembic upgrade head && python scripts/seed.py --if-empty --check && python scripts/seed_demo.py --into-local && python scripts/serve.py
```

- **First run**: applies migrations `0001`–`0013`, creates the initial catalog and default local administrator (on a brand-new empty DB), and imports the `campusloop-demo-v1` dual-account demonstration dataset (`25` items, `81` images, `15` shared completed trades, `4` other-status orders, `25` sessions, `169` messages, `28` reviews, `4` reports, `3` account decisions, `3` appeals, `86` notifications).
- **Repeated runs / restarts**: both seeders are strictly idempotent. Existing user edits, uploaded photos, changed passwords, and manual transactions remain intact inside named Docker volumes (`campusloop-local-db`, `campusloop-local-media`). **Never run `docker compose down -v`.**

---

## 5. Starting, Verifying Readiness, and Demo Identities

### Windows (Recommended One-Command Launcher)

```powershell
# Optional one-time bilingual catalog translator preparation (~4.1 GB download):
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/start-translation.ps1 -Prepare

# Start the daily stack (builds updated images by source fingerprint, preserves volumes):
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/start-local.ps1 -NoBrowser
```

### Linux / macOS (Standard Docker Compose)

```bash
python3 backend/scripts/init_local.py
docker compose -f docker-compose.yml -f compose.local.yml up -d --build --wait
VITE_API_BASE_URL=http://127.0.0.1:8001 npm --prefix frontend run dev -- --host 127.0.0.1 --port 5174
```

### Verify Health Endpoints

```powershell
Invoke-RestMethod http://127.0.0.1:8001/ready
Invoke-RestMethod http://127.0.0.1:8002/healthz
Invoke-RestMethod http://127.0.0.1:18790/health   # Only if translator started
```

Open **`http://127.0.0.1:5174/market`** and select **English** in the top-right language toggle.

### Synthetic Demonstration Accounts (Daily `:5174` Only)

| Role | Email | Initial Demo Password | Notes |
|---|---|---|---|
| **Seller · Xiao Lin** | `demo.seller@example.invalid` | `CampusDemo@2026` | Synthetic demo student account; use a Normal browser window |
| **Buyer · Xiao Zhou** | `demo.buyer@example.invalid` | `CampusDemo@2026` | Synthetic demo student account; use an Incognito window or second browser |
| **Administrator** | `admin.demo@example.com` *(fresh empty DB)* | `Demo@12345` *(fresh empty DB)* | Signs in at `/login` and redirects to `/admin`; pre-existing local DBs keep their existing admin password |

> Do **not** test destructive bans or resets against the daily `:5174` volume. For isolated write testing (`business/run2`, `:5184` / API `:18024`), use `python scripts/audit_env.py start --namespace business --run-id run2` and `ui`.

---

## 6. Core Verification Walkthrough (5 Minutes)

1. **Guest**: Browse `/market`, filter by category/condition, search a keyword, open `/product/:id`, and confirm `/admin` redirects to `/login`.
2. **Seller (`demo.seller@example.invalid`)**: Open `/my-products`, publish or inspect a listing, verify `/publish` image upload and validation.
3. **Buyer (`demo.buyer@example.invalid`, Incognito window)**: Open `/publish/price-advice` (Sports / Good / `羽毛球拍` or `badminton racket`) to verify both the 90-day asking reference and frozen M8 rule disclaimer; open `/chat` to inspect peer-grouped multi-product history and send/accept an offer; open `/transactions` to inspect versioned meetups, Order #15 review form, `/notifications`, `/report`, and `/account/decisions`.
4. **Administrator (`/admin`)**: Inspect KPI Dashboard & **Export Excel**, triage a report on `/admin/reports` (view private evidence), check listing governance on `/admin/products`, inspect orders/disputes on `/admin/orders`, load advisory **Risk indicators** on `/admin/users`, inspect `/admin/appeals`, and verify the immutable `/admin/audit` trail.

---

## 7. Stopping, Restarting, and Persistence Check

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/start-local.ps1 -Action Status
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/start-local.ps1 -Action Stop
```

After stopping and re-running `start-local.ps1 -NoBrowser`, sign back in and verify that previously created listings, chat messages, and uploaded images persist unchanged.

---

## 8. Troubleshooting & Known PoC Limitations

- **Common issues** (port conflicts, missing `.env`, `403` role mismatch, `409` meetup version conflict, `415` image rejection, semantic/translation fallback): see **Section 11** of `docs/CampusLoop_User_Manual.pdf` and U2's supplementary troubleshooting manual (if bundled under `docs/`).
- **Known PoC Boundaries**:
  - No real online payment gateway, escrow, or automatic refund (campus meetups settle offline).
  - No external university email delivery, SSO, or self-service password reset.
  - Learned predictive accuracy for search/pricing/risk remains explicitly **`NO-GO / NOT_EVALUATED`**; all advisory outputs are deterministic baselines or optional local inference helpers with `enforcementExecuted = false`.
  - Seeded 15-order dual-account records are synthetic demonstration fixtures (15 shared trades, not 30) and never represent real user evaluations or L3 training data.
  - Two historical M7 evaluation tests (`scripts/m7_evaluation/tests/test_delivery.py`) read archived review evidence under `docs/evidence/m7-evaluation/`, which the PoC ZIP omits to keep its size down; there they report 26 ok / 2 FAIL, while a full checkout (`git archive v1.0-poc`) passes all 28. The website, launcher and core test suites do not depend on that evidence.
  - The presentation video was recorded on `main@f5a5e29`; the delivered code is `v1.0-poc` (`9745d3d`, application code `e947573`). The two differ only in return navigation, API boundary validation and the launcher suite, and the on-screen texts used in the demo are identical. Later commits up to `main@fe1ae6e` change only the report and manual documents.
  - Saving a meetup proposal always adds the timeline entry "Meetup changed; both parties need to confirm again", including the first proposal, so an order can show meetup version 1 next to that entry (Order #6022 in the video). Versioning and confirmation reset work as designed; the wording is left unchanged so the video and release match.
