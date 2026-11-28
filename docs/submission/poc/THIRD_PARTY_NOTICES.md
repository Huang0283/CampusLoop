# Third-Party Software, Model, Font, and Media Notices

This file documents all external open-source libraries, container images, pretrained models, fonts, and demonstration media assets used by the CampusLoop Proof-of-Concept software, in accordance with JC2001 academic integrity and provenance requirements. No third-party library or pretrained model is claimed as original team implementation.

---

## 1. Backend Python Dependencies (`backend/requirements.txt`)

| Package | Pinned Version | License | Usage Scope in CampusLoop |
|---|---|---|---|
| FastAPI | `0.115.6` | MIT | Core REST/WebSocket API framework and OpenAPI 3.1 schema generation |
| Uvicorn (`standard`) | `0.32.1` | BSD-3-Clause | ASGI HTTP/WebSocket server |
| SQLAlchemy | `2.0.36` | MIT | Declarative ORM (27 models) and transactional session event hooks |
| Alembic | `1.14.0` | MIT | Schema migration engine (`0001`–`0013`) |
| psycopg (`binary`) | `3.2.3` | LGPL-3.0 | PostgreSQL 16 database driver |
| pgvector | `0.3.6` | PostgreSQL License | SQLAlchemy vector column type integration |
| Pydantic / pydantic-settings | `2.10.3` / `2.6.1` | MIT | Strict request/response validation (`extra="forbid"`) and env configuration |
| redis-py | `5.2.1` | MIT | Atomic Lua rate-limiting counters and readiness checks |
| argon2-cffi | `23.1.0` | MIT | Argon2id password hashing (RFC 9106) |
| PyJWT | `2.10.1` | MIT | HS256 short-lived access token signing and strict claim verification |
| python-multipart | `0.0.20` | Apache-2.0 | Multipart image upload parsing |
| boto3 | `1.35.90` | Apache-2.0 | S3v4 client for MinIO dual-bucket object storage |
| Pillow | `11.1.0` | MIT-CMU (HPND) | Image verification, EXIF transposition/stripping, resizing, JPEG re-encoding |
| jsonschema | `4.25.1` | MIT | Contract validation for frozen M7/M8 advisory baselines |
| pytest / httpx / ruff | `8.3.4` / `0.28.1` / `0.8.4` | MIT / BSD-3-Clause / MIT | Automated testing and linting (development only) |

---

## 2. Frontend JavaScript / TypeScript Dependencies (`frontend/package.json`)

| Package | Version Range | License | Usage Scope in CampusLoop |
|---|---|---|---|
| React / React DOM | `^19.2.8` | MIT | Single-page web application UI |
| React Router DOM | `^7.18.4` | MIT | Client-side routing and role guards |
| Ant Design (`antd`) & `@ant-design/icons` | `^6.6.4` / `^6.3.4` | MIT | Forms, tables, modals, notifications, and icon set |
| Zustand | `^5.0.15` | MIT | In-memory session and theme state stores |
| ECharts & `echarts-for-react` | `^6.1.0` / `^3.0.6` | Apache-2.0 / MIT | Administrator dashboard charts |
| ExcelJS | `^4.4.0` | MIT | Lazy-loaded `.xlsx` workbook export on Admin Dashboard and Orders |
| GSAP & `@gsap/react` | `^3.15.0` / `^2.1.2` | Standard GSAP License (No-Charge) | Landing page animation choreography |
| `@fontsource/unbounded` | `^5.3.0` | OFL-1.1 | Display heading webfont |
| Axios | `^1.20.0` | MIT | HTTP transport layer |
| `@hey-api/openapi-ts` | `^0.99.0` | MIT | Build-time TypeScript SDK code generation from OpenAPI 3.1 |
| Vite / TypeScript / Playwright / `@axe-core/playwright` | `^8.3.0` / `~6.0.2` / `^1.64.0` / `^4.14.0` | MIT / Apache-2.0 / MPL-2.0 | Build, static typing, browser E2E, and accessibility verification |

---

## 3. Infrastructure Container Images (`docker-compose.yml`, `Dockerfile.minio`)

| Service | Pinned Image / Tag | License | Purpose |
|---|---|---|---|
| PostgreSQL 16 + pgvector | `pgvector/pgvector:0.8.6-pg16` | PostgreSQL License | Authoritative ACID database and `pgvector` extension |
| Redis | `redis:7.4-alpine` | RSALv2 / SSPLv1 (Alpine MIT/GPL) | Volatile auth rate-limit counters |
| MinIO & `mc` | Built from source (`RELEASE.2025-10-15T17-29-55Z` / `RELEASE.2025-08-13T08-35-41Z`) | AGPL-3.0 | Dual-bucket S3-compatible local media storage |

---

## 4. Optional Local AI / NLP Models (Not Bundled in Repository)

| Model | Pinned Source / Revision | License | Scope & Boundaries |
|---|---|---|---|
| `BAAI/bge-small-zh-v1.5` | Hugging Face (`7999e1d`) | MIT | Optional local Chinese semantic search scorer (`:18789`, hybrid RRF); falls back to frozen M7 keyword search if absent. |
| `tencent/HY-MT1.5-1.8B` | Hugging Face (`dbad03788f49709801014c95d481a514c272ca52`) | Tencent Hunyuan Community License | Optional local EN/ZH display translator (`:18790`) for public catalog text only; never sees private chats, reports, or appeals. Requires `transformers==4.57.6` and `torch>=2.6,<3`. |

---

## 5. Demonstration Media Assets & AI-Assisted Documentation Disclosure

- **Seeded Demonstration Listing Photos (`backend/demo_assets/`)**: 81 re-encoded JPEG images across 25 synthetic items documented with exact file SHA-256 digests and curation provenance in `backend/demo_assets/catalog.json` (see also `docs/development/demo-dataset.md`). All synthetic report/appeal evidence images are explicitly watermarked `SYNTHETIC DEMO EVIDENCE` and stored in the private demo namespace. Any asset lacking verified redistribution rights is excluded from public distribution.
- **AI-Assisted Engineering Disclosure**: AI coding and writing assistants were used during code review, technical auditing, diagram layout refinement, and documentation drafting in compliance with JC2001 guidelines. Human team members remain fully responsible for verifying code accuracy, executing tests/walkthroughs, reviewing all deliverables, and defending the system orally.
