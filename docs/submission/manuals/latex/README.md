# CampusLoop Formal User Manual — LaTeX / Overleaf Project

- **Main entry file**: `user-manual.tex`
- **Shared style package**: `manual-style.sty` (reusable by U2's supplementary `admin-manual.tex`, `deployment-manual.tex`, and `troubleshooting.tex`)
- **Target length**: **8–12 pages A4 PDF** (currently compiles to **12 pages total**, covering Installation, Configuration, Startup, Guest, Seller Xiao Lin, Buyer Xiao Zhou, Administrator, Mobile, Failure Recovery, and Known Limitations).
- **Submission tag / docs baseline**: `v1.0-poc` (`main@9745d3d`; application code unchanged since `main@e947573053e6675974a69e5a051b58f9b1370409`)
- **Test/source evidence baseline**: `main@ecc22d2cb2e54de1e5ffa05ffa71b8df1ab9a1b6` (historical; kept unchanged)
- **Screenshot capture**: 2026-11-29 on live local instances (`ecc22d2` application code); 12 English screenshots were refreshed after the `f721fb4` bilingual UI polish (`64aa6ff`) and the 409 meetup conflict panel in `c253d4f`

## Overleaf & Local XeLaTeX Compilation

1. Upload `CampusLoop_User_Manual_Overleaf.zip` (or the contents of `docs/submission/manuals/latex/`) into a new Overleaf project.
2. In Overleaf **Menu -> Settings -> Compiler**, select **XeLaTeX** (required by `fontspec` for Times New Roman).
3. Set **Main document** to `user-manual.tex` and click **Recompile**.

Local command (run from `docs/submission/manuals/latex/`):

```powershell
xelatex -interaction=nonstopmode -halt-on-error user-manual.tex
xelatex -interaction=nonstopmode -halt-on-error user-manual.tex
```

## Plugging In Real Screenshots (Zero LaTeX Edits Required)

`user-manual.tex` uses `\IfFileExists{figures/screenshots/<filename>}{...}{<placeholder>}` for all **21 screenshot slots**.
Simply drop the verified English-UI `.png` screenshots (exported by U1/U2 and indexed in `docs/collaboration/phase-5/experience/screenshot-index.md`) into `figures/screenshots/` using the exact filenames listed in `figures/screenshots/README.md`, then recompile twice with XeLaTeX. Each placeholder automatically swaps into the live framed screenshot while preserving the 12-page layout.
