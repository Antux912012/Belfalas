# Belfalas Enhancement & UI Harmonization Plan (ASD-STE100)

**Target Repository:** `/run/media/antonio/DevDisk/Projects/Belfalas`  
**Reference UI Repository:** `/run/media/antonio/DevDisk/Projects/imladris`  
**Review Team:** PowerPoint/Scientific Architect, WPS Office/Interop Architect, Apple Keynote & Vulkan/OpenGL Architect, Imladris/GNOME/Pantheon UI Expert.  
**Execution Rule:** Follow Work Packages `WP1` through `WP6` in sequence. Run `WP2`, `WP3`, and `WP4` in parallel after `WP1` finishes. Do not modify files outside the assigned Work Package.

---

## WP1: Core Data Models, Assets & Storage
**Owner Scope:** `src/Models/`, `src/Services/ArchiveStorage.vala`, `src/Services/AssetStore.vala`

1. **Add Slide Master & Layout Models:**
   - Create `SlideMasterModel` and `CustomLayoutModel` in `src/Models/SlideLayoutPreset.vala` (or `src/Models/SlideMasterModel.vala`).
   - Add `id`, `name`, `background_hex`, `background_gradient`, `items` (`Gee.ArrayList<CanvasItemModel>`), and placeholder roles (`title`, `body`, `footer`, `slide_number`, `locked`).
   - Add `Gee.ArrayList<SlideMasterModel> masters` to `Presentation` (`src/Models/Presentation.vala`).
   - Add `string layout_id` and `string master_id` to `SlideModel` (`src/Models/SlideModel.vala`).
2. **Extend `CanvasItemModel` (`src/Models/CanvasItemModel.vala`):**
   - Add `EQUATION`, `TABLE`, `CHART`, `AUDIO`, `VIDEO`, and `GROUP` to `CanvasItemType`.
   - Add properties: `double rotation_deg`, `bool locked`, `string stroke_color`, `double stroke_width`, `string shape_kind`, `string latex_source`, `string chart_json`, `string table_json`, `string media_asset_id`, and `Gee.ArrayList<CanvasItemModel> children`.
3. **Add `SlideTransition.MAGIC_MOVE` (`src/Models/AspectRatio.vala`):**
   - Add `MAGIC_MOVE` to the `SlideTransition` enum.
4. **Add BibTeX Store (`src/Models/Presentation.vala`, `src/Models/BeamerDeckModel.vala`):**
   - Add `BibEntry` (`key`, `entry_type`, `author`, `title`, `year`, `venue`, `doi`) and `Gee.ArrayList<BibEntry> bibliography` to `Presentation`.
   - Add `string bib_source` to `BeamerDeckModel`.
5. **Upgrade `AssetStore.vala` & `ArchiveStorage.vala`:**
   - Add mime types in `AssetStore.guess_mime_type` for fonts (`.ttf`, `.otf`, `.woff`, `.woff2`) and media (`.mp4`, `.webm`, `.mp3`, `.ogg`, `.wav`).
   - Align `AssetStore.is_valid_filename` with `MarkdownRenderer.is_safe_asset_filename` to allow dots in file stems.
   - Allow `fonts/*` in `ArchiveStorage.is_allowed_path`.
   - Add SHA-256 asset deduplication and unused-asset pruning in `ArchiveStorage.save`.
   - Serialize and parse all new `CanvasItemModel`, `SlideMasterModel`, and `BibEntry` fields in `ArchiveStorage.vala`.

---

## WP2: Vulkan/OpenGL GSK Pipeline & Keynote-Grade Canvas
**Owner Scope:** `src/Application.vala`, `src/Engines/Canvas/`, `src/Widgets/AudienceWindow.vala`, `src/Widgets/PresenterWindow.vala`, `src/Services/StudioCoordinator.vala`  
**Depends On:** `WP1`

1. **Probe Active GSK Renderer (`src/Application.vala`, `src/Widgets/PreferencesDialog.vala`):**
   - Add `Gsk.Renderer` detection on window realization (`win.get_renderer ()`).
   - Report the active backend (`Vulkan`, `NGL`, `GL`, `Cairo`) in `PreferencesDialog.vala`.
   - Log a clear warning and fall back cleanly if `GSK_RENDERER=vulkan` fails to realize.
2. **Convert Canvas Widgets to Native `Gtk.Snapshot` / `Gsk.RenderNode`:**
   - `ShapeItemWidget.vala`: Replace `snapshot.append_cairo` with `Gsk.RoundedRect`, `snapshot.push_rounded_clip`, `snapshot.append_color`, `snapshot.append_linear_gradient`, and `snapshot.append_border`. Keep `CanvasRenderer.vala` Cairo code for PDF/PNG export only.
   - `TextItemWidget.vala`: Cache a `Pango.Layout` per `(text, font, width, scale)` and render with `snapshot.append_layout (layout, rgba)`.
   - `GrabberHandle.vala`: Replace `append_cairo` with `Gsk.RoundedRect`, `append_color`, and `append_border`.
   - `CanvasView.vala`: Replace hard-rect shadow with `snapshot.append_outset_shadow`. Replace `append_cairo` background and selection fills with `append_color`, `append_linear_gradient`, and `append_border`.
   - `AudienceWindow.vala`: Replace `Gtk.DrawingArea` in `blank_overlay` with a `Gtk.Widget` using `snapshot.append_color`.
3. **Add `SlideTextureCache` (`src/Engines/Canvas/CanvasRenderer.vala`, `src/Services/StudioCoordinator.vala`):**
   - Cache `Gdk.Texture` instances keyed by `(slide.id, revision_hash, width, height, max_build_step)` via `Gsk.Renderer.render_texture`.
   - Evict old entries with an LRU cap and invalidate on `slide_modified`.
   - Pre-render `slide_idx + 1` in `StudioCoordinator.start_presentation` during idle time.
4. **Upgrade Slide Transitions to 60/120Hz `Gdk.FrameClock` (`src/Widgets/AudienceWindow.vala`):**
   - Replace `Gtk.Stack` + single `AnimatedSlideSlot` with a dual-layer `TransitionStage` widget driven by `add_tick_callback` and `Gdk.FrameClock.get_frame_time ()`.
   - Implement 3D `CUBE_ROTATE` with `Gsk.Transform.perspective` and `rotate_3d` on outgoing and incoming nodes.
   - Implement `MAGIC_MOVE` by matching items across slides by `id` (or `asset_id` / `text`) and interpolating `x`, `y`, `width`, `height`, `rotation_deg`, and `opacity`.
5. **Add Canvas Authoring Ergonomics (`src/Engines/Canvas/`):**
   - **Grid & Smart Guides (`CanvasView.vala`):** Add `grid_enabled`, `grid_size`, and `snap_to_grid` in `Settings.vala`. Render grid dots in `CanvasView.snapshot`. Add equal-spacing distribution guides and size-matching resize guides.
   - **Multi-Select & Marquee (`CanvasView.vala`, `CanvasItemWidget.vala`):** Replace `selected_item` with `Gee.ArrayList<CanvasItemModel> selected_items`. Support `Shift`/`Ctrl` click-toggle and background rubber-band `Gtk.GestureDrag`.
   - **Grouping, Rotation, Lock, Z-Order (`CanvasLayout.vala`, `CanvasItemWidget.vala`, `CanvasView.vala`):** Support `GROUP` bounds, top-center rotation `GrabberHandle` (`Shift` 15° snap), `locked` guard on move/resize/delete/edit (`Ctrl+L`), and in-place child reorder (`insert_after` / `insert_before`) with `Ctrl+[` / `Ctrl+]` shortcuts.
6. **Upgrade Presenter Laser & Live Ink (`src/Widgets/PresenterWindow.vala`, `src/Widgets/AudienceWindow.vala`, `src/Services/StudioCoordinator.vala`):**
   - Normalize `PresenterWindow.update_pad_coords` against the `CONTAIN`-fitted slide rectangle inside `cur_overlay`.
   - Add a fading trail buffer to `LaserOverlayWidget`.
   - Add Pen, Highlighter, Color, Undo, and Clear controls in `PresenterWindow.vala`.
   - Store per-slide ink strokes in `StudioCoordinator` and render them with `Gsk.Path` + `snapshot.append_stroke` in `InkOverlayWidget`.

---

## WP3: Scientific Authoring, Office Interop & Export
**Owner Scope:** `src/Services/MarkdownRenderer.vala`, `src/Engines/Web/`, `src/Engines/Beamer/`, `src/Services/OfficeInteropService.vala`, `src/Services/ExportService.vala`  
**Depends On:** `WP1`

1. **Bundle Offline KaTeX & Mermaid (`src/Services/MarkdownRenderer.vala`, `src/Engines/Web/WebPreviewView.vala`):**
   - Bundle offline KaTeX and Mermaid JS/CSS assets under `data/web/` and expose them via `belfalas-asset://`.
   - Update CSP in `MarkdownRenderer.build_deck_html` to allow local non-inline scripts (`script-src belfalas-asset:`) and local media (`media-src belfalas-asset: data:;`).
   - Render `$$...$$` math and ` ```mermaid ` blocks natively in `MarkdownRenderer.vala`.
   - Rewrite CSS `url(assets/...)` references to `data:` URIs in `MarkdownRenderer.rewrite_assets` when `standalone_data_uris` is `true`.
2. **Add BibTeX/Biber & Handout Mode to Beamer (`src/Engines/Beamer/BeamerCompiler.vala`):**
   - Run `biber` or `bibtex` followed by extra `pdflatex` passes when `.bib` or `.bcf` files exist.
   - Add a handout option (`\usepackage{pgfpages}` / `\setbeameroption{show notes}`) to `BeamerCompiler`.
3. **Render Equations, Tables & Charts on Canvas (`src/Engines/Canvas/CanvasRenderer.vala`):**
   - Add Cairo/Pango rendering for `TABLE` (cell grid, header fill, borders), `CHART` (bar, line, scatter, error bars from CSV/JSON), and `EQUATION` (cached SVG/texture).
   - Composite `SlideMasterModel` background/items → `CustomLayoutModel` items → `SlideModel` items, resolving `{slide_number}`, `{total_slides}`, and `{title}`.
4. **Upgrade `OfficeInteropService.vala`:**
   - Replace manual `<`/`>` scanning in `import_pptx` and `import_odp` with `GLib.MarkupParser` using an element stack.
   - Parse `ppt/theme/theme1.xml` (`clrScheme`, `fontScheme`), `ppt/slideMasters/`, `ppt/slideLayouts/`, `<p:grpSp>` transforms, `<a:rPr>` run formatting, and `<a:tbl>` native tables.
   - Emit `<style:style>` text/paragraph properties in `export_odp` and support multi-slide export for `WEB_MARKDOWN` and `LATEX_BEAMER` decks.
5. **Extend `ExportService.vala`:**
   - Add `PdfExportMode` (`SLIDES`, `NOTES_PAGES`, `HANDOUT_2_UP`, `HANDOUT_4_UP`, `HANDOUT_6_UP`) to `export_canvas_pdf` and `export_handout_pdf`.
   - Enable `@media print` notes visibility in `export_web_pdf` when handout/notes mode is active.
   - Add `export_png_deck` (`Cairo.ImageSurface.write_to_png`) and `export_svg_deck` (`Cairo.SvgSurface`).
   - Extend `export_web_html` to serialize `CANVAS` slides and upgrade `nav_script` for `.fragment[data-step]` stepping, slide counter, fullscreen (`F`), and notes drawer (`N`).

---

## WP4: Imladris UI & GNOME / Pantheon HIG Harmonization
**Owner Scope:** `src/Window.vala`, `src/Widgets/`, `data/style.css`, `src/Application.vala`  
**Depends On:** `WP1`

1. **Port Core Imladris Widgets to `src/Widgets/`:**
   - Create `CommandPaletteDialog.vala` (from `imladris/src/ui/CommandPaletteDialog.vala`) bound to `win.command-palette` (`<Control>k`, `<Control><Shift>p`). Index file, slide, layout, export, studio, and Elrond actions.
   - Create `ThemeSelectorWidget.vala` and `AccentColorSelectorWidget.vala` (from `imladris/src/ui/`) supporting all 4 color schemes and all 9 GNOME accent colors (`blue`, `teal`, `green`, `yellow`, `orange`, `red`, `pink`, `purple`, `slate`).
   - Expand `Application.apply_accent_color_css` (`src/Application.vala`) to all 9 accents. Update `PreferencesDialog.vala` to use both widgets with dynamic `accent_row.subtitle`, and add an **Export & Interop** group.
   - Convert `ElrondAssistantDialog.vala` into a dockable `ElrondChatPanel.vala` (from `imladris/src/ui/ElrondChatPanel.vala`) hosted inside `Window.vala` `right_split` via `Adw.ViewStack` + `Adw.ViewSwitcher` alongside `InspectorPanel`.
   - Port `MathChemEditorDialog.vala` and `MermaidFlowStudioDialog.vala` (from `imladris/src/ui/`) and wire them to Command Palette and studio toolbars.
2. **Fix GNOME HIG & Pantheon DE HIG Inconsistencies:**
   - `Window.vala`: Hide `elrond_btn` on the Welcome screen (`load_presentation`), toggle `undo_box.visible` instead of individual buttons, change `win.elrond-ai` shortcut from `<Control>i` to `<Control><Shift>e`, and use `Adw.ButtonContent` on `present_btn` so `compact` mode preserves tooltips and child structure.
   - `SlideSidebar.vala` & `InspectorPanel.vala`: Replace manual `Gtk.Box` + `Gtk.Separator` chrome with `Adw.ToolbarView` + flat `Adw.HeaderBar` (`show_start_title_buttons = false`, `show_end_title_buttons = false`).
   - `InspectorPanel.vala`: Replace manual `linked` `Slide`/`Item` `Gtk.ToggleButton`s with `Adw.ViewSwitcher`, and show `Adw.StatusPage.compact` when no item is selected.
   - `WelcomeView.vala`: Merge duplicate `Open…` and `Import Deck / Imladris` hero buttons into one `Open or Import…` pill button.
   - `Application.vala`: Replace custom `show_shortcuts_dialog` rows with `Gtk.ShortcutsWindow` / `Gtk.ShortcutsShortcut`.
   - `data/style.css`: Replace `.belfalas-accent-dot` with `theme-swatch-button` and `accent-swatch-button` classes matching Imladris.

---

## WP5: Authoring Productivity Views (Slide Sorter, Find & Replace, Master Editor)
**Owner Scope:** `src/Widgets/SlideSorterView.vala`, `src/Window.vala`, `src/Engines/Web/WebStudioView.vala`, `src/Engines/Beamer/BeamerStudioView.vala`, `src/Widgets/InspectorPanel.vala`  
**Depends On:** `WP1`, `WP4`

1. **Add `SlideSorterView.vala`:**
   - Build a `Gtk.FlowBox` grid using `SlideTextureCache` / `BeamerPreviewView.render_page_texture`.
   - Support drag-and-drop slide reordering, multi-select, and bulk delete, duplicate, or transition assignment.
   - Toggle between Canvas/Studio view and Slide Sorter from `Window.vala` and Command Palette.
2. **Add Deck-Wide Find & Replace:**
   - Add a `Gtk.SearchBar` Find & Replace bar in `Window.vala` searching `SlideModel.items` text and `SlideModel.notes`.
   - Wire `GtkSource.SearchContext` and `GtkSource.SearchSettings` to `md_buffer`/`css_buffer` in `WebStudioView.vala` and `tex_buffer` in `BeamerStudioView.vala`.
3. **Add Master / Layout Editor & Citation Picker:**
   - Add a Master/Layout edit toggle in `Window.vala` / `SlideSidebar.vala` and an **Apply Layout** selector in `InspectorPanel.vala`.
   - Add a BibTeX/DOI citation picker dialog inserting `\cite{key}` or `[@key]` and generating a References slide.

---

## WP6: Verification & Build Matrix
**Depends On:** `WP2`, `WP3`, `WP4`, `WP5`

1. Run `meson compile` and `meson test` in `localhost/imladris-fedora-builder:latest` or `localhost/debian-vala-builder:latest`.
2. Add unit tests in `src/Tests/` for `SlideMasterModel`, `CanvasItemModel` (`TABLE`, `CHART`, `EQUATION`, `rotation_deg`, `locked`), `OfficeInteropService` (`GLib.MarkupParser` PPTX/ODP round-trip), and `ExportService` (`PdfExportMode` handouts).
3. Validate `.desktop` and `.metainfo.xml` with `desktop-file-validate` and `appstreamcli validate --no-net`.
4. Verify runtime rendering with `GSK_RENDERER=vulkan`, `GSK_RENDERER=ngl`, and `GSK_RENDERER=cairo`, checking `Adw.AboutDialog`, `CommandPaletteDialog`, docked `ElrondChatPanel`, `SlideSorterView`, and `TransitionStage` (`MAGIC_MOVE` and 3D `CUBE_ROTATE`).
