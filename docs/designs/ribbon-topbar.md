# Belfalas GTK4/Libadwaita Ribbon Top Bar & Library Modernization

- **Status:** Implemented
- **Owner:** Antonio De Gaetano (`@Antux912012`)
- **Affected Components:**
  - `src/Widgets/RibbonFactory.vala` (new)
  - `src/Window.vala`
  - `src/Application.vala`
  - `src/Services/StudioCoordinator.vala`
  - `src/Services/Settings.vala`
  - `data/io.github.Antux912012.Belfalas.gschema.xml`
  - `data/style.css`
  - `src/meson.build`
  - `meson.build`
  - `io.github.Antux912012.Belfalas.yml`
  - `snap/snapcraft.yaml`

## 1. Problem Statement & User Goal

Belfalas currently scatters presentation authoring controls across three places: a minimal `Adw.HeaderBar`, a Canvas-only horizontal toolbar inside `StudioCoordinator`, and deep sub-sections inside `InspectorPanel` and the primary hamburger menu. Meanwhile, sister application **Imladris** uses a two-tier `Adw.ToolbarView` top bar: a segmented category switcher in `Adw.HeaderBar` paired with a collapsible, horizontally scrollable `Gtk.Stack` ribbon deck below it.

The goal is to:
1. Rework Belfalas's top bar into a **GTK4 / Libadwaita Ribbon Top Bar** following Imladris's architecture, consolidating presentation options (Home, Insert, Design, Arrange, View) onto the top bar across all three engines (Canvas, Web/Markdown, LaTeX Beamer).
2. Remove the redundant Canvas-only toolbar from `StudioCoordinator` so the slide stage gains vertical space.
3. Update Belfalas to current GTK4 (`>= 4.18`) and Libadwaita (`>= 1.8`) APIs and policies—replacing deprecated `Gtk.ShortcutsWindow` with `Adw.ShortcutsDialog`, using Libadwaita CSS custom properties (`--*`) instead of `@` named colors, and verifying Flatpak (`org.gnome.Platform` 50) and Snap (`core26`, `strict`) compliance.

## 2. Non-Goals & Scope Boundaries

- **No changes to slide rendering, export formats, or file schemas** (`.belfalas`, `.spice`, `.pptx`, `.odp`).
- **No removal of `InspectorPanel`**: `InspectorPanel` remains the detailed property editor for selected item geometry, WCAG contrast, and fine-grained attributes; the ribbon exposes high-frequency presentation and authoring actions.
- **No `Imladris` Package Manager or Python/R REPL tabs**: Ribbon categories are tailored to presentation authoring (`Home`, `Insert`, `Design`, `Arrange`, `View`).

## 3. Architecture & Data Flow

```text
+-----------------------------------------------------------------------+
| Adw.ToolbarView (top_bar_style = FLAT)                                |
|  +-- top_master_box (Gtk.Box VERTICAL)                                |
|       |-- Tier 1: Adw.HeaderBar                                       |
|       |    |-- start: slides_toggle, undo/redo_box                    |
|       |    |-- title_widget: Gtk.Stack (welcome_title <-> ribbon_tabs)|
|       |    |     ribbon_tabs: [Home | Insert | Design | Arrange |View]|
|       |    |-- end: Present (suggested), Elrond AI, Ribbon Collapse,  |
|       |             Primary Menu                                      |
|       |-- Tier 2: Gtk.Revealer (ribbon_revealer, SLIDE_DOWN)          |
|            +-- Gtk.ScrolledWindow (vscroll=NEVER, hscroll=AUTOMATIC)  |
|                 +-- Gtk.Stack (ribbon_stack, CROSSFADE)               |
|                      |-- "Home":   New/Open/Save/Export, Slide Ops,   |
|                      |             Find, Slide Sorter, Present        |
|                      |-- "Insert": Text, Shape, Image, Equation,      |
|                      |             Table, Chart, Diagram, Citation    |
|                      |-- "Design": Theme, Aspect Ratio, Layout,       |
|                      |             Dark Stage, Grid, Snap, Beamer     |
|                      |-- "Arrange":Group, Ungroup, Lock, Z-Order,     |
|                      |             Copy, Paste, Delete                |
|                      |-- "View":   Slides, Inspector, Notes, Sorter,  |
|                                    Elrond AI, Command Palette         |
+-----------------------------------------------------------------------+
```

### Engine-Aware Sensitivity & Context
- **Welcome state (`presentation == null`):** `title_stack` shows `Adw.WindowTitle("Belfalas", "")`; `ribbon_revealer.reveal_child = false`; Studio-only header buttons (`Present`, `Elrond AI`, `collapse_ribbon_btn`) are hidden.
- **Studio state (`presentation != null`):** `title_stack` shows `ribbon_tabs_box`; `ribbon_revealer.reveal_child = Settings.show_ribbon_toolbar`.
- **Engine adaptation:**
  - Canvas-only actions (`insert-shape`, `insert-table`, `insert-chart`, `group-items`, `ungroup-items`, `lock-item`, `bring-forward`, `send-backward`, `toggle-grid`, `toggle-snap`) are enabled only when `presentation.engine == EngineKind.CANVAS`.
  - `insert-text`, `insert-image`, `math-studio`, `mermaid-studio`, `citation-picker` adapt or dispatch to the active engine (`Canvas`, `WebStudioView`, or `BeamerStudioView`).
  - `Design` tab exposes presentation-wide Theme Preset, Aspect Ratio (`16:9`, `16:10`, `4:3`), Dark Stage toggle, Grid/Snap toggles, and Beamer Recompile when in Beamer mode.

## 4. Interface Contracts & Schemas

- **GSettings (`data/io.github.Antux912012.Belfalas.gschema.xml`):**
  - Add key `show-ribbon-toolbar` (`type="b"`, `<default>true</default>`).
  - `Services.Settings` exposes `bool show_ribbon_toolbar { get; set; }` with safe in-memory fallback when schema is absent (e.g. unit tests).
- **Window Actions (`win.*`):**
  - `win.toggle-ribbon` (`<Control>F1` or `F10`? `<Control>F1` matching Imladris): toggles `show_ribbon_toolbar` and `ribbon_revealer.reveal_child`.
  - `win.toggle-dark-stage`: toggles `Settings.canvas_dark_stage` and invokes `apply_stage_appearance()`.
  - `win.set-aspect-ratio` (parameterized `"s"` or direct dropdown): updates `presentation.aspect_ratio`, marks dirty, refreshes canvas/preview.
  - Existing actions (`win.new`, `win.open`, `win.save`, `win.save-as`, `win.export`, `win.undo`, `win.redo`, `win.insert-text`, `win.insert-shape`, `win.insert-image`, `win.insert-table`, `win.insert-chart`, `win.math-studio`, `win.mermaid-studio`, `win.citation-picker`, `win.group-items`, `win.ungroup-items`, `win.lock-item`, `win.bring-forward`, `win.send-backward`, `win.toggle-grid`, `win.toggle-snap`, `win.copy-item`, `win.paste-item`, `win.delete-item`, `win.find-replace`, `win.slide-sorter`, `win.elrond-ai`, `win.command-palette`, `win.present`, `win.present-from-beginning`) are bound directly to ribbon buttons via `RibbonFactory`.
- **GTK4 / Libadwaita Modernization:**
  - `Application.show_shortcuts_dialog ()` migrates from deprecated `Gtk.ShortcutsWindow` to `Adw.ShortcutsDialog` + `Adw.ShortcutsSection` + `Adw.ShortcutsItem`.
  - `meson.build` updates minimum versions to `gtk4 >= 4.18` and `libadwaita-1 >= 1.8` (supported by `org.gnome.Platform` 50, Debian Testing/Sid, Fedora 43+, and Ubuntu `core26`).
  - `data/style.css` uses `--*` CSS custom properties exclusively (zero `@` color references).

## 5. Failure Modes, Edge Cases & Security/Sandbox Impact

1. **Narrow Window / Mobile Breakpoint (`<= 720sp`):**
   - `ribbon_scroller` (`hscrollbar_policy = AUTOMATIC`) prevents the ribbon from inflating window minimum width.
   - `ribbon_tabs_box` uses compact padding in `.compact` mode so all 5 tabs fit cleanly.
2. **Reduced Motion / Animation Physics:**
   - `ribbon_revealer.transition_duration` and `ribbon_stack.transition_duration` are driven by `Window.apply_animation_physics ()` (respecting `gtk-enable-animations` and `AnimationPhysics.INSTANT`).
3. **Engine Switching / Unloaded Presentation:**
   - All ribbon controls guard against `presentation == null` and check `presentation.engine` before mutating state.
4. **Flatpak & Snap Sandbox:**
   - No new host permissions, D-Bus names, or filesystem overrides are introduced.
   - `Gtk.FileDialog` continues to handle all file access via XDG Desktop Portals.
   - `io.github.Antux912012.Belfalas.yml` targets `org.gnome.Platform` `'50'` with strict portal confinement.
   - `snap/snapcraft.yaml` targets `base: core26`, `confinement: strict`, `grade: stable`, `extensions: [gnome]`, and explicit `icon:`.

## 6. Verification & Acceptance Criteria

1. **Build:** `meson compile -C build` succeeds with zero errors in `localhost/debian-vala-builder:latest` (GTK 4.24.1, Libadwaita 1.10.0).
2. **Unit Tests:** All 14+ tests in `meson test -C build` pass, including new assertions for `Settings.show_ribbon_toolbar` and `RibbonFactory` widget construction.
3. **Metadata & Packaging Validation:**
   - `appstreamcli validate` (if available) / XML well-formedness check on `.metainfo.xml.in` and `.gschema.xml`.
   - Flatpak manifest (`io.github.Antux912012.Belfalas.yml`) and Snap manifest (`snap/snapcraft.yaml`) audited against latest GNOME/Flathub/Snapcraft policies.
