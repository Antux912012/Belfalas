# Belfalas

<!-- gnome51-latest-release -->
> **Latest Release (`v1.2.2` — GNOME 51 / Python 3.14):** Migrated to `org.gnome.Platform//51` with harmonized version metadata, updated Flatpak/Snapcraft packaging, and AppStream release notes.  
> [GitHub Release](https) · [Snapcraft](//github.com/Antux912012/Belfalas/releases/tag/v1.2.1-gnome51:https://snapcraft.io/belfalas)
<!-- /gnome51-latest-release -->


<p align="center">
  <img src="data/icons/io.github.Antux912012.Belfalas.svg" width="128" height="128" alt="Belfalas icon"/>
</p>

<p align="center">
  <a href="https://antux912012.github.io/Belfalas/"><img src="https://img.shields.io/badge/Website-Landing%20Page-3584e4?style=flat-square&logo=googlechrome&logoColor=white" alt="Landing Page"/></a>
  <a href="https://flatpark.org/apps/io.github.Antux912012.Belfalas/"><img src="https://img.shields.io/badge/Flatpark-io.github.Antux912012.Belfalas-4B89AC?style=flat-square&logo=flatpak&logoColor=white" alt="FlatPark"/></a>
  <a href="https://github.com/Antux912012/Belfalas/releases/tag/v1.2.0"><img src="https://img.shields.io/badge/Release-v1.2.0-blue?style=flat-square" alt="Release v1.2.0"/></a>
  <img src="https://img.shields.io/badge/GTK4%20%2F%20Libadwaita-1.8%2B-blue?style=flat-square" alt="GTK4 / Libadwaita"/>
  <img src="https://img.shields.io/badge/License-GPL--3.0--or--later-brightgreen?style=flat-square" alt="GPL-3.0-or-later"/>
</p>

<p align="center">
  <a href="https://snapcraft.io/belfalas"><img src="https://snapcraft.io/en/dark/install.svg" alt="Get it from the Snap Store"/></a>
</p>

**Belfalas** is a modern **GTK 4 / Libadwaita / Vala** presentation studio for GNU/Linux — the successor to Felipe Escoto's [Spice-Up](https://github.com/Philip-Scott/Spice-up), rebuilt from the ground up for Wayland, Flatpak, and modern hardware (tuned to stay fast from Intel 4th-gen Haswell iGPUs upward).

## Features

- **Three Authoring Engines in One App:**
  - **Visual Canvas:** Direct-manipulation slide editor with 6 built-in themes, 6 aspect-aware slide layouts, rounded/cropped images (`Contain` / `Cover` + `Shift` aspect lock), magnetic alignment snap guides, live **WCAG projector contrast auditing**, progressive element build-ins (`build_step`), and deterministic Cairo vector-PDF export.
  - **Markdown + HTML/CSS Templates:** Live split-pane editor (`GtkSourceView 5`) with `cmark-gfm` (tables, task lists, strikethrough, fenced code), 4 built-in CSS templates, a visual Inspector theme customizer (no brittle regex edits), and CSP-hardened ephemeral `WebKitGTK 6.0` preview + standalone HTML5 & PDF export.
  - **Built-in LaTeX Beamer:** Single-file `main.tex` authoring with `[+ Insert]` snippets, Inspector-managed `belfalas-theme.tex`, sandboxed `pdflatex` compilation (`openin_any=p`, `openout_any=p`, `-no-shell-escape`, `prlimit` caps), clickable log diagnostics, HiDPI `Poppler-GLib` rendering, and embedded `cached.pdf` so Beamer `.belfalas` decks present offline even without TeX Live installed.
- **Pro Presenter Cockpit:** Multi-monitor `AudienceWindow` + `PresenterWindow` with Current/Next previews, zoomable speaker notes, elapsed `HH:MM:SS` timer + wall clock, `B`/`W` blackout/whiteout, `G` slide jump, and normalized laser pointer (`L`).
- **<img src="data/icons/ai-elrond.png" width="18" height="18" alt="Elrond AI"/> Elrond AI Companion (Planned / Integrated Icon):** Branded with the official Elrond AI emblem (`data/icons/ai-elrond.png`) for upcoming slide-deck drafting and speaker-note assistance.
- **Spice-Up Compatibility:** Lossless import of legacy `.spice` presentations into the hardened `.belfalas` ZIP archive format (`libarchive`).

## Building from Source (Meson)

Using the included Podman environment (`/home/antonio/Projects/debian-vala-builder/`):

```bash
PROJECT_DIR=/home/antonio/Projects/Belfalas /home/antonio/Projects/debian-vala-builder/run.sh bash -c '
  meson setup build &&
  ninja -C build &&
  meson test -C build --print-errorlogs
'
```

### Dependencies

- `gtk4` (>= 4.14), `libadwaita-1` (>= 1.8), `valac` (>= 0.56)
- `gtksourceview-5`, `webkitgtk-6.0`, `poppler-glib`
- `libcmark-gfm`, `libcmark-gfm-extensions`, `libarchive`, `json-glib-1.0`, `gee-0.8`
- Optional runtime for LaTeX Beamer compilation: `texlive-latex-base`, `texlive-latex-recommended`, `texlive-pictures`, `texlive-fonts-recommended`

## Packaging & Installation

- **Snap Store (Snapcraft, `strict` confinement on `core26`):**
  ```bash
  sudo snap install belfalas
  ```
  Page: https://snapcraft.io/belfalas
- **Flatpak (FlatPark):**
  ```bash
  flatpak remote-add --if-not-exists flatpark https://dl.flatpark.org/flatpark.flatpakrepo
  flatpak install flatpark io.github.Antux912012.Belfalas
  ```
  Page: https://flatpark.org/apps/io.github.Antux912012.Belfalas/
- **Debian / Ubuntu (`.deb`):**
  ```bash
  dpkg-buildpackage -us -uc -b
  ```
- **Fedora / RHEL (`.rpm`):**
  ```bash
  rpmbuild -ba packaging/belfalas.spec
  ```
- **Arch Linux (AUR `PKGBUILD`):**
  ```bash
  cd packaging && makepkg -si
  ```
- **Flatpak local build:**
  ```bash
  flatpak-builder --user --disable-rofiles-fuse --force-clean --repo=repo build-flatpak io.github.Antux912012.Belfalas.yml
  ```
  Build reproducibly in an `ubuntu:latest` Podman container:
  ```bash
  podman run --rm --network=host -v "$PWD:/workspace" -w /workspace \
    localhost/ubuntu-snap-builder:latest snapcraft pack --destructive-mode
  ```

### Snapcraft & Snap Store Publishing Policy
- **Confinement & Base**: Built on `core26` with `confinement: strict`, `grade: stable`, and `extensions: [gnome]` (no `classic` confinement).
- **AppStream Metadata**: `adopt-info: belfalas` parses `io.github.Antux912012.Belfalas.metainfo.xml` and `.desktop` / vector SVG icons for Snap Store metadata and library linter compliance.
- **Minimal Interfaces (`plugs`)**:
  - `home` & `removable-media`: Open, save, and export `.belfalas`, `.pptx`/`.odp`, `.pdf`, and `.qmd`/`.tex` decks.
  - `network`: Optional user-initiated Elrond AI queries (user-supplied API keys or local Ollama/vLLM/Amazon Ergo; zero telemetry).
  - Display, OpenGL/Vulkan DRI, and desktop portals are provided automatically by the `gnome` extension.

## License & Credits

- **Belfalas** is licensed under the **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** — see [COPYING](COPYING).
- Based on concepts and `.spice` format compatibility from **Spice-Up** (© 2016–2021 Felipe Escoto).
- Background pattern PNGs in `data/patterns/` are from SubtlePatterns.com under `CC-BY-SA-3.0` — see [data/patterns/LISENCE.txt](data/patterns/LISENCE.txt).

---

<p align="center">
  <a href="https://lounge.ai/@antux912012"><img src="https://lounge.ai/api/badge/antux912012" alt="Antonio De Gaetano on AI Lounge" height="28"></a>
</p>
