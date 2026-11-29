/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Services {

    public class ThemeProjector : GLib.Object {
        private static GLib.Regex? font_regex = null;

        private class ThemeIdCommand : UndoableCommand {
            private Presentation pres;
            private string old_id;
            private string new_id;

            public ThemeIdCommand (Presentation pres, string new_id) {
                base ("Set Theme ID");
                this.pres = pres;
                this.old_id = pres.theme_id;
                this.new_id = new_id;
            }

            public override void execute () {
                pres.theme_id = new_id;
            }

            public override void undo () {
                pres.theme_id = old_id;
            }
        }

        public static BatchCommand build_canvas_theme_command (Presentation pres, ThemePreset theme) {
            var batch = new BatchCommand ("Apply Theme: " + theme.name);
            batch.add (new ThemeIdCommand (pres, theme.id));

            foreach (var slide in pres.slides) {
                batch.add (new SlideBgCommand (slide, theme.bg));
                foreach (var item in slide.items) {
                    if (item.item_type == CanvasItemType.TEXT) {
                        batch.add (new ItemColorCommand (item, theme.fg, false));
                        string target_font = (item.font_size >= 26) ? theme.font_heading : theme.font_body;
                        batch.add (new ItemFontCommand (item, target_font));
                    } else if (item.item_type == CanvasItemType.SHAPE) {
                        batch.add (new ItemColorCommand (item, theme.surface, true));
                    }
                }
            }

            return batch;
        }

        public static bool is_valid_css_font (string? font) {
            if (font == null || font.strip ().length == 0) return false;
            if (font_regex == null) {
                try {
                    font_regex = new GLib.Regex ("^[a-zA-Z0-9 ,'\"_-]+$");
                } catch (GLib.RegexError e) {
                    return false;
                }
            }
            return font_regex.match (font.strip ());
        }

        public static string build_web_override_css (
            ThemePreset theme,
            Gee.HashMap<string, string>? overrides = null
        ) {
            string bg = theme.bg;
            string surface = theme.surface;
            string fg = theme.fg;
            string fg_muted = theme.fg_muted;
            string accent = theme.accent;
            string accent_fg = theme.accent_fg;
            string code_bg = theme.code_bg;
            string font_heading = "\"%s\", \"Liberation Sans\", \"DejaVu Sans\", sans-serif".printf (theme.font_heading);
            string font_body = "\"%s\", \"Liberation Sans\", \"DejaVu Sans\", sans-serif".printf (theme.font_body);

            if (overrides != null) {
                Gdk.RGBA tmp;
                if (overrides.has_key ("--slide-bg") && Utils.parse_rgba (overrides["--slide-bg"], out tmp)) {
                    bg = overrides["--slide-bg"].strip ();
                }
                if (overrides.has_key ("--slide-surface") && Utils.parse_rgba (overrides["--slide-surface"], out tmp)) {
                    surface = overrides["--slide-surface"].strip ();
                }
                if (overrides.has_key ("--slide-fg") && Utils.parse_rgba (overrides["--slide-fg"], out tmp)) {
                    fg = overrides["--slide-fg"].strip ();
                }
                if (overrides.has_key ("--slide-fg-muted") && Utils.parse_rgba (overrides["--slide-fg-muted"], out tmp)) {
                    fg_muted = overrides["--slide-fg-muted"].strip ();
                }
                if (overrides.has_key ("--slide-accent") && Utils.parse_rgba (overrides["--slide-accent"], out tmp)) {
                    accent = overrides["--slide-accent"].strip ();
                }
                if (overrides.has_key ("--code-bg") && Utils.parse_rgba (overrides["--code-bg"], out tmp)) {
                    code_bg = overrides["--code-bg"].strip ();
                }
                if (overrides.has_key ("--font-heading") && is_valid_css_font (overrides["--font-heading"])) {
                    font_heading = overrides["--font-heading"].strip ();
                }
                if (overrides.has_key ("--font-body") && is_valid_css_font (overrides["--font-body"])) {
                    font_body = overrides["--font-body"].strip ();
                }
            }

            return """<style id="belfalas-theme-overrides">
:root {
  --slide-bg: %s;
  --slide-surface: %s;
  --slide-fg: %s;
  --slide-fg-muted: %s;
  --slide-accent: %s;
  --slide-accent-fg: %s;
  --code-bg: %s;
  --font-heading: %s;
  --font-body: %s;
}
</style>""".printf (bg, surface, fg, fg_muted, accent, accent_fg, code_bg, font_heading, font_body);
        }

        private static string validated_hex6 (string color, string fallback) {
            string candidate = Utils.is_valid_hex6 (color) ? color : fallback;
            return candidate.substring (1).up ();
        }

        public static string build_beamer_theme_tex (ThemePreset theme) {
            string bg_hex = validated_hex6 (theme.bg, "#FFFFFF");
            string surface_hex = validated_hex6 (theme.surface, "#F3F4F6");
            string fg_hex = validated_hex6 (theme.fg, "#111111");
            string muted_hex = validated_hex6 (theme.fg_muted, "#374151");
            string accent_hex = validated_hex6 (theme.accent, "#1A5FB4");
            string accent_fg_hex = validated_hex6 (theme.accent_fg, "#FFFFFF");

            string font_pkg;
            switch (theme.beamer_font_pkg) {
                case "helvet":
                    font_pkg = "\\usepackage[scaled=0.95]{helvet}\n\\renewcommand{\\familydefault}{\\sfdefault}";
                    break;
                case "palatino":
                    font_pkg = "\\usepackage{palatino}";
                    break;
                case "lmodern":
                default:
                    font_pkg = "\\usepackage{lmodern}";
                    break;
            }

            return """%% Managed by Belfalas — do not edit manually
\\usepackage[T1]{fontenc}
%s
\\usepackage{xcolor}
\\definecolor{belfalasBg}{HTML}{%s}
\\definecolor{belfalasSurface}{HTML}{%s}
\\definecolor{belfalasFg}{HTML}{%s}
\\definecolor{belfalasMuted}{HTML}{%s}
\\definecolor{belfalasAccent}{HTML}{%s}
\\definecolor{belfalasAccentFg}{HTML}{%s}

\\setbeamercolor{background canvas}{bg=belfalasBg}
\\setbeamercolor{normal text}{fg=belfalasFg,bg=belfalasBg}
\\setbeamercolor{structure}{fg=belfalasAccent}
\\setbeamercolor{title}{fg=belfalasFg}
\\setbeamercolor{subtitle}{fg=belfalasMuted}
\\setbeamercolor{author}{fg=belfalasMuted}
\\setbeamercolor{date}{fg=belfalasMuted}
\\setbeamercolor{frametitle}{fg=belfalasFg,bg=belfalasBg}
\\setbeamercolor{block title}{fg=belfalasAccentFg,bg=belfalasAccent}
\\setbeamercolor{block body}{fg=belfalasFg,bg=belfalasSurface}
\\setbeamercolor{itemize item}{fg=belfalasAccent}
\\setbeamercolor{enumerate item}{fg=belfalasAccent}

\\setbeamertemplate{navigation symbols}{}
\\setbeamertemplate{frametitle}{%
  \\vspace*{0.4em}%
  {\\Large\\bfseries\\insertframetitle\\par}%
  \\vspace*{0.15em}%
  {\\color{belfalasAccent}\\rule{2.5em}{1.5pt}\\par}%
}
""".printf (font_pkg, bg_hex, surface_hex, fg_hex, muted_hex, accent_hex, accent_fg_hex);
        }
    }
}
