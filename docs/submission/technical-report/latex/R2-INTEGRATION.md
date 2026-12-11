# R2 Chapter Integration Guide (Top-Journal Edition)

## Scope and Verified Software Baseline

- **Maintained R2 technical chapters**:
  - `chapters/design.tex` (System Architecture and Design)
  - `chapters/implementation.tex` (System Implementation)
  - `chapters/ai-methods-and-limitations.tex` (Advisory Intelligence Methods and Limitations)
  - `chapters/technical-decisions.tex` (Key Architectural and Technical Decisions)
- **Bibliography fragment**: `r2-references.bib` (17 real, verified official specifications, IETF RFCs, and peer-reviewed SIGIR papers, 100% cited via `\cite{...}`). R1 should merge `r2-references.bib` into the shared `references.bib` or pass both to `\bibliography{references,r2-references}`.
- **Verified software baseline (evidence)**: `main@ecc22d2cb2e54de1e5ffa05ffa71b8df1ab9a1b6` (`fix: close end-to-end audit regressions`, 2026-11-25).
- **Delivered PoC revision**: `main@e947573053e6675974a69e5a051b58f9b1370409` (Launcher v1.2.1, 2026-12-08). Design figures and source line references in this guide remain tied to the evidence baseline above; screenshot panels were refreshed on 2026-11-29 (see below).

## Publication-Grade Illustrated Figures (with Editable Vector Backups)

All nine figures under `figures/design/` are supplied as **high-resolution illustrated top-journal editorial artwork (`.png` embedded in LaTeX + 300-DPI `.pdf`)** styled after Nature / NeurIPS / SIGIR scientific frameworks (warm Morandi pastel panels, tactile 2.5D domain icons, embedded mini charts/boxplots/gauges, strict UML 2.5.1 and Crow's Foot notation), alongside editable `.svg` and `.mmd` structural backups:

- `architecture.png` / `.pdf` / `.svg` — Four-tier runtime topology and authority boundaries
- `data-model.png` / `.pdf` / `.svg` — ERD Part 1: Catalog, Wanted Posts, and Peer Messaging
- `data-model-transactions.png` / `.pdf` / `.svg` — ERD Part 2: Offers, Orders, Meetups, Order Events, and Reviews
- `data-model-governance.png` / `.pdf` / `.svg` — ERD Part 3: Reports, Account Decisions, Appeals, Notifications, and Audits
- `class-diagram.png` / `.pdf` / `.svg` — UML 2.5.1 class diagram of core SQLAlchemy ORM models
- `transaction-states.png` / `.pdf` / `.svg` — Authoritative order state machine and `ecc22d2` transition guards
- `session-sequence.png` / `.pdf` / `.svg` — Same-peer multi-product chat and idempotent messaging sequence
- `order-meetup-sequence.png` / `.pdf` / `.svg` — Offer reservation, optimistic-versioned meetup, and dual completion sequence
- `ai-fallback.png` / `.pdf` / `.svg` — Three-lane advisory intelligence pipeline, fallback cascade, and `NO-GO` graduation gate

## Live Runtime Verification Screenshot Panels (`figures/screenshots/`)

Twelve publication-framed screenshot panels (17 PNG files under `figures/screenshots/`, captured at 2x Retina clarity on daily `:5174` read-only and isolated audit stacks `:5184`/`:5196` on 2026-11-29 — `ecc22d2` application code, English panels refreshed after the `f721fb4` bilingual UI polish in `f0693e5`/`13f8a15`, U1/C1 panels added in `ab6cd30`; zero secrets/cookies) are embedded across Chapters~2 and~3:

- `tr07b_theme_light_dark_pair.png` — 2x2 Light vs Dark mode parity across Student Marketplace (`/market`) and Admin Console (`/admin`, 30-day window)
- `um07a_chat_buyer_offer.png` & `um08a_order_meetup_version.png` — Peer-grouped 25-item chat + Order `#6051` versioned meetup & history
- `um09a_order_completed_review.png` — Open 4-dimension review form (`#6047`) & persisted mutual reviews (`#6046`)
- `tr06a_security_403_409_415.png` — Controlled rejection boundaries: `403` role guard, `409` stale meetup conflict, `415` malformed media rejection
- `um06b_wanted_matches_result.png` — Live async PostgreSQL outbox (`SKIP LOCKED`) wanted-post matching result
- `um04a_product_detail_actions.png` — Public MinIO gallery after server-side Pillow EXIF stripping & buyer action controls
- `tr05a_report_triage_loop.png` — Same-ID Report `#11026` closed-loop triage between Admin Console and Reporter view
- `tr05c_product_moderation_hold.png` — Same-ID Product `#2089` moderation hold across Admin and Seller views
- `tr05b_disable_423_appeal_loop.png` — Advisory risk indicators (`Missing inputs`, non-enforcement) $\to$ `423` suspended login $\to$ independent appeal review
- `tr07a_responsive_bilingual_pair.png` — Same Product `#2059` live `HY-MT1.5-1.8B` English vs preserved Chinese UI + `390x844` mobile simulation
- `tr09a_nonauthor_u1_defect_closure.png` — Cropped U1 non-author mobile walkthrough (`PR #170`, `c4db378`) finding Defect `C1` (Step 4 unchecked on completed order) paired with post-fix dark-mode verification (4/4 checked) and U1 mobile mutual review
- `tr08a_runtime_health_ready.png` — Sanitized local stack readiness (`/ready`, `/healthz`, translator, semantic scorer, 6 healthy containers)
- `um03a_market_search_filters.png` & `tr04c_search_semantic_degraded.png` — Live BGE hybrid search vs fail-closed semantic fallback banner
- `um11a_price_advice_reference.png` — Live 90-day asking-price quartiles (`CNY 20--35`, $n=7$) with caller exclusion and non-sale-price disclaimer

## Required Packages and Macros in R1's `preamble.tex`

R1 retains ownership of `main.tex`, `preamble.tex`, the unified Overleaf ZIP, and the final 40--60 page PDF. The four R2 chapters conform strictly to course typography rules (A4, single column, 2.54 cm margins, 12pt Times New Roman, 1.5x line spacing) and rely only on standard TeX Live / Overleaf packages:

- `fontspec`, `geometry`, `setspace` (with `\linespread{1.25}` fallback on minimal local MiKTeX)
- `amsmath`, `amssymb`, `array`, `booktabs`, `tabularx`, `enumitem`, `xcolor`, `tcolorbox`, `caption`, `graphicx`, `hyperref`
- Copy the color definitions (`clNavy`, `clAccent`, `clSlate`, `clRule`, `clSoftBg`, `clHeaderBg`, `clRose`, `clRoseBg`, `clRoseBd`), the two `tcolorbox` environments (`clbox`, `clgate`), and `\cltblhdr` from `r2-preview.tex` into `preamble.tex` so the entire Final Technical Report shares one cohesive top-journal visual identity.

## Compiling the R2 Preview Harness

Run from `docs/submission/technical-report/latex/`:

```text
xelatex -interaction=nonstopmode -halt-on-error r2-preview.tex
bibtex r2-preview
xelatex -interaction=nonstopmode -halt-on-error r2-preview.tex
xelatex -interaction=nonstopmode -halt-on-error r2-preview.tex
```

Do not commit temporary auxiliary files (`*.aux`, `*.log`, `*.bbl`, `*.blg`, `*.out`, `*.toc`, `*.lof`, `*.lot`).

## Ownership and Academic Integrity Boundaries

- R1 integrates these four chapters into `main.tex`, completes the remaining chapters (Introduction, Requirements, Testing and Evaluation, Project Management, Conclusions, Appendix A), and verifies the final 40--60 body page count.
- Historical test evidence retains its original software SHA; synthetic demonstration data is never presented as human evaluation or L3 transaction ground truth.
- Learned-model deployment claims remain explicitly gated at `NO_GO` / `NOT_EVALUATED`.
- AI-assisted tooling was used during technical auditing, diagram layout refinement, and prose revision in accordance with course disclosure policy; human team members retain responsibility for technical verification, non-author review, and oral defense.
