# Belfalas on Web — Architecture & Product Plan

## Vision
A fast, collaborative, offline-first scientific presentation and symposium poster studio in the browser — **Google Slides / Canva ergonomics paired with Belfalas's scientific rigor** (LaTeX/Beamer, Markdown/RevealJS, Typst posters, PowerPoint/ODP parity, and reproducible Imladris provenance).

## Core Principle: Reuse, Don't Fork
- **Zero separate backend:** Run as a focused module/app alongside `imladris-on-web` (reusing its auth, Yjs CRDT collaboration, Docker/Podman/k3s deployment, and `AIR_GAPPED_MODE`).
- **Shared theme & deck schema:** Use the existing 4 Belfalas web presets (`clean-swiss`, `obsidian-studio`, `technical-mono`, `warm-monograph`) under `data/templates/web/` and the exact `belfalas-theme` / `imladris-source-sha256` frontmatter emitted by `Imladris.Core.BelfalasExportBridge`.
- **Two-way handoff:**
  1. **Imladris → Belfalas (Desktop or Web):** One-click reproducible export of `.qmd`/`.Rmd`/`.ipynb` notebooks into RevealJS slide decks or A0 Typst symposium posters with embedded SHA-256 provenance.
  2. **Belfalas → PowerPoint / ODP / PDF / HTML:** Export scientific decks for conferences and collaborators without requiring LaTeX locally.

## MVP Scope (Do NOT Overbuild)
1. **Canvas + Slide Strip Editor:** Drag/drop text, figures, code blocks, and KaTeX equations with snap guides (Canva-style simplicity).
2. **4 Scientific Presets:** Reuse `clean-swiss`, `obsidian-studio`, `technical-mono`, and `warm-monograph`.
3. **Import:** `.belfalas`, `.qmd`/`.md` (RevealJS/Marp), `.pptx`/`.odp` (best-effort), and Imladris notebook exports.
4. **Export:** Standalone HTML (offline-safe), PDF (Beamer/Typst), and `.pptx`/`.odp`.
5. **Provenance Badge:** Auto-display the source notebook filename & SHA-256 digest in the slide footer/appendix when exported from Imladris.

## Positioning Alongside Imladris
- **Imladris** remains the primary startup wedge (air-gapped reproducible scientific workbench + audit trails for labs).
- **Belfalas** (Desktop + future Web) acts as its **scientific presentation & poster companion** — multiplying Imladris's value for academic/biotech teams who already live inside Imladris without splitting focus into two separate SaaS sales motions.
