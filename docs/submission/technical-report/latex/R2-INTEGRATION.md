# R2 Chapter Integration Guide (Top-Journal Edition)

## Scope and Verified Software Baseline

- **Maintained R2 technical chapters**:
  - `chapters/design.tex` (System Architecture and Design)
  - `chapters/implementation.tex` (System Implementation)
  - `chapters/ai-methods-and-limitations.tex` (Advisory Intelligence Methods and Limitations)
  - `chapters/technical-decisions.tex` (Key Architectural and Technical Decisions)
- **Bibliography fragment**: `r2-references.bib` (17 real, verified official specifications, IETF RFCs, and peer-reviewed SIGIR papers, 100% cited via `\cite{...}`). R1 should merge `r2-references.bib` into the shared `references.bib` or pass both to `\bibliography{references,r2-references}`.
- **Verified software baseline (evidence)**: `main@ecc22d2cb2e54de1e5ffa05ffa71b8df1ab9a1b6` (`fix: close end-to-end audit regressions`, 2026-11-25).
- **Delivered PoC submission**: tag `v1.0-poc` (`main@9745d3d`; application code unchanged since `main@e947573053e6675974a69e5a051b58f9b1370409`). Screenshot panels were captured on 2026-11-29 (`ecc22d2`, English panels refreshed after `f721fb4`).

## Dual-Edition Diagrams (JC2001 Vector UML Edition + Nature Illustrated Edition)

All **13 system modeling and architecture figures** (aligned strictly with JC2001 Lectures 5--8, Ian Sommerville 10th ed., and OMG UML 2.5.1) are delivered in **two complete, 1-to-1 matched editions**, selectable in LaTeX via the `\designfig{<stem>}` macro (`\def\USEVECTORFIGS{1}` for clean vector UML vs. default Nature illustrated):

1. **Edition 1 — Clean JC2001 Course-Standard Vector UML (`figures/design-vector/*.svg`, true-vector `*.pdf`, `*.png`)**: pure white canvas, Aberdeen Navy/Sky textbook vector notation, exact 3-compartment UML classes, upward hollow-triangle generalisation, hollow-diamond aggregation, solid-diamond composition, `<<include>>`/`<<extend>>` use cases, fork/join activity diagram, dual-final-node state machine, and 3D deployment nodes.
2. **Edition 2 — Nature / Top-Journal Illustrated Artwork (`figures/design/*.png` + 300-DPI `*.pdf`)**: refined warm Morandi pastel editorial panels and flat domain icons preserving the exact same strict UML 2.5.1 / Sommerville semantics.

Complete 13-figure inventory across both editions:

- `context-model` — System Context Model & Operational Boundaries (Sommerville Ch. 5; explicit out-of-scope offline payment & external SSO)
- `use-case-diagram` — Composite UML 2.5.1 Use Case Diagram (4 external actors, no DB actor, `<<include>>` base→included & `<<extend>>` extension→base)
- `architecture` — Four-tier runtime topology and authority boundaries
- `layered-deployment-views` — Sommerville 4-Layer Architectural Pattern + UML 2.5.1 Physical Deployment Nodes (4+1 Views)
- `class-diagram` — Strict 3-compartment UML 2.5.1 Class Diagram (`TimestampMixin` generalisation, `Product` ◇— `ProductImage` aggregation, `Order` ◆— `Meetup` composition, associations)
- `data-model` — ERD Part 1: Catalog, Wanted Posts, and Peer Messaging (Crow's Foot)
- `data-model-transactions` — ERD Part 2: Offers, Orders, Meetups, Order Events, and Reviews (Migration 0003 partial unique index)
- `data-model-governance` — ERD Part 3: Reports, Account Decisions, Appeals, Notifications, and Audits (Migrations 0011–0013)
- `trade-activity-diagram` — End-to-End Campus Trade Business Process (UML Activity Diagram with decision guards & dual-party fork/join bars)
- `transaction-states` — Authoritative order state machine (`COMPLETED` and `CANCELLED` both terminate at UML final nodes)
- `session-sequence` — Same-peer multi-product chat and idempotent messaging UML sequence diagram (`alt` 3-way guard)
- `order-meetup-sequence` — Offer reservation, optimistic-versioned meetup, and dual completion UML sequence diagram
- `ai-fallback` — Three-lane advisory intelligence pipeline (Pipe-and-Filter + Fail-Soft fallback + explicit `NO-GO` graduation gate)

### Compiling Both Preview Editions

```text
# 1) Default: Nature / Top-Journal Illustrated Edition
xelatex -interaction=nonstopmode -halt-on-error r2-preview.tex
bibtex r2-preview
xelatex -interaction=nonstopmode -halt-on-error r2-preview.tex
xelatex -interaction=nonstopmode -halt-on-error r2-preview.tex

# 2) Clean JC2001 Vector UML Edition
xelatex -interaction=nonstopmode -halt-on-error -jobname=r2-preview-vector "\def\USEVECTORFIGS{1}\input{r2-preview.tex}"
bibtex r2-preview-vector
xelatex -interaction=nonstopmode -halt-on-error -jobname=r2-preview-vector "\def\USEVECTORFIGS{1}\input{r2-preview.tex}"
xelatex -interaction=nonstopmode -halt-on-error -jobname=r2-preview-vector "\def\USEVECTORFIGS{1}\input{r2-preview.tex}"
```

## Live Runtime Verification Screenshot Panels (`figures/screenshots/`)

Twelve publication-framed screenshot panels (17 PNG files under `figures/screenshots/`, captured at 2x Retina clarity on daily `:5174` read-only and isolated audit stacks `:5184`/`:5196` at `main@ecc22d2`, zero secrets/cookies) are embedded across Chapters~2 and~3:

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
