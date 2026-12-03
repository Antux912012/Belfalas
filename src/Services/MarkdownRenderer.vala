/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Services {

    public class RenderedSlide : GLib.Object {
        public string html { get; set; }
        public string notes { get; set; }
        public int max_step { get; set; }

        public RenderedSlide (string html, string notes, int max_step) {
            this.html = html;
            this.notes = notes;
            this.max_step = max_step;
        }
    }

    public class MarkdownRenderer : GLib.Object {
        private static bool extensions_registered = false;
        private static unowned CMarkGfm.SyntaxExtension? ext_table = null;
        private static unowned CMarkGfm.SyntaxExtension? ext_strikethrough = null;
        private static unowned CMarkGfm.SyntaxExtension? ext_autolink = null;
        private static unowned CMarkGfm.SyntaxExtension? ext_tasklist = null;
        private static GLib.Regex? notes_regex = null;
        private static GLib.Regex? script_regex = null;
        private static GLib.Regex? on_attr_regex = null;
        private static GLib.Regex? asset_src_regex = null;

        private static void ensure_init () {
            if (!extensions_registered) {
                CMarkGfm.ensure_extensions_registered ();
                ext_table = CMarkGfm.find_syntax_extension ("table");
                ext_strikethrough = CMarkGfm.find_syntax_extension ("strikethrough");
                ext_autolink = CMarkGfm.find_syntax_extension ("autolink");
                ext_tasklist = CMarkGfm.find_syntax_extension ("tasklist");
                extensions_registered = true;
            }
            if (notes_regex == null) {
                try {
                    notes_regex = new GLib.Regex ("<!--\\s*notes:\\s*([\\s\\S]*?)-->", GLib.RegexCompileFlags.CASELESS);
                    script_regex = new GLib.Regex ("<script\\b[^>]*>[\\s\\S]*?</script>", GLib.RegexCompileFlags.CASELESS);
                    on_attr_regex = new GLib.Regex ("\\s+on[a-zA-Z]+\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)", GLib.RegexCompileFlags.CASELESS);
                    asset_src_regex = new GLib.Regex ("((?:src|href)\\s*=\\s*[\"'])(assets/[a-zA-Z0-9_-]+\\.[a-zA-Z0-9]{1,8})([\"'])", GLib.RegexCompileFlags.CASELESS);
                } catch (GLib.RegexError e) {
                    warning ("Regex init error: %s", e.message);
                }
            }
        }

        public static Gee.ArrayList<string> split_slides (string markdown) {
            var slides = new Gee.ArrayList<string> ();
            string[] lines = markdown.split ("\n");
            var current = new StringBuilder ();
            bool in_fence = false;
            string fence_marker = "";

            foreach (string raw_line in lines) {
                string trimmed = raw_line.strip ();

                if (!in_fence) {
                    if (trimmed.has_prefix ("```") || trimmed.has_prefix ("~~~")) {
                        in_fence = true;
                        fence_marker = trimmed.substring (0, 3);
                        current.append (raw_line).append_c ('\n');
                        continue;
                    }
                    if (trimmed == "---") {
                        slides.add (current.str.strip ());
                        current.truncate (0);
                        continue;
                    }
                } else {
                    if (trimmed.has_prefix (fence_marker)) {
                        in_fence = false;
                        fence_marker = "";
                    }
                }

                current.append (raw_line).append_c ('\n');
            }

            slides.add (current.str.strip ());
            return slides;
        }

        public static string render_markdown_fragment (string markdown, bool allow_raw_html = false) {
            ensure_init ();
            int opts = allow_raw_html ? CMarkGfm.OPT_UNSAFE : CMarkGfm.OPT_DEFAULT;
            var parser = new CMarkGfm.Parser (opts);

            if (ext_table != null) parser.attach_syntax_extension (ext_table);
            if (ext_strikethrough != null) parser.attach_syntax_extension (ext_strikethrough);
            if (ext_autolink != null) parser.attach_syntax_extension (ext_autolink);
            if (ext_tasklist != null) parser.attach_syntax_extension (ext_tasklist);

            parser.feed (markdown, markdown.length);
            var root = parser.finish ();
            string html = CMarkGfm.render_html (root, opts, parser.get_syntax_extensions ());

            if (allow_raw_html) {
                html = sanitize_html (html);
            }
            return html;
        }

        public static string sanitize_html (string html) {
            ensure_init ();
            string clean = html;
            try {
                if (script_regex != null) {
                    clean = script_regex.replace (clean, -1, 0, "");
                }
                if (on_attr_regex != null) {
                    clean = on_attr_regex.replace (clean, -1, 0, "");
                }
            } catch (GLib.RegexError e) {
                warning ("Sanitize regex error: %s", e.message);
            }
            return clean;
        }

        public static RenderedSlide render_slide (
            string slide_md,
            AssetStore? assets,
            bool standalone_data_uris = false,
            bool allow_raw_html = false
        ) {
            ensure_init ();
            var notes_sb = new StringBuilder ();
            string without_notes = slide_md;

            if (notes_regex != null) {
                try {
                    GLib.MatchInfo mi;
                    if (notes_regex.match (slide_md, 0, out mi)) {
                        do {
                            string note = mi.fetch (1).strip ();
                            if (note.length > 0) {
                                if (notes_sb.len > 0) notes_sb.append_c ('\n');
                                notes_sb.append (note);
                            }
                        } while (mi.next ());
                    }
                    without_notes = notes_regex.replace (slide_md, -1, 0, "");
                } catch (GLib.RegexError e) {
                    warning ("Notes regex error: %s", e.message);
                }
            }

            // Split on <!-- pause --> for progressive steps
            string[] segments = without_notes.split ("<!-- pause -->");
            var html_sb = new StringBuilder ();
            int max_step = segments.length - 1;

            for (int step = 0; step < segments.length; step++) {
                string frag_html = render_markdown_fragment (segments[step].strip (), allow_raw_html);
                frag_html = rewrite_assets (frag_html, assets, standalone_data_uris);
                if (step == 0) {
                    html_sb.append (frag_html);
                } else {
                    html_sb.append_printf ("<div class=\"fragment\" data-step=\"%d\">%s</div>\n", step, frag_html);
                }
            }

            return new RenderedSlide (html_sb.str, notes_sb.str, max_step);
        }

        public static string rewrite_assets (
            string html,
            AssetStore? assets,
            bool standalone_data_uris
        ) {
            ensure_init ();
            if (asset_src_regex == null) return html;
            try {
                return asset_src_regex.replace_eval (html, -1, 0, 0, (mi, res) => {
                    string prefix = mi.fetch (1);
                    string rel_path = mi.fetch (2);
                    string suffix = mi.fetch (3);
                    string fname = rel_path.substring ("assets/".length);
                    if (!AssetStore.is_valid_filename (fname)) {
                        res.append (mi.fetch (0));
                        return false;
                    }

                    if (!standalone_data_uris) {
                        res.append (prefix);
                        res.append ("belfalas-asset://deck/");
                        res.append (fname);
                        res.append (suffix);
                    } else if (assets != null) {
                        var entry = assets.get_by_filename (fname);
                        if (entry != null) {
                            string b64 = GLib.Base64.encode (entry.data.get_data ());
                            res.append (prefix);
                            res.append_printf ("data:%s;base64,%s", entry.mime_type, b64);
                            res.append (suffix);
                        } else {
                            res.append (mi.fetch (0));
                        }
                    } else {
                        res.append (mi.fetch (0));
                    }
                    return false;
                });
            } catch (GLib.RegexError e) {
                return html;
            }
        }

        public static string sanitize_css (string css) {
            // Prevent </style> breakout from user theme.css
            return css.replace ("</style", "/* </style */").replace ("</STYLE", "/* </STYLE */");
        }

        public static string build_deck_html (
            Presentation pres,
            bool standalone_data_uris = false,
            bool allow_raw_html = false
        ) {
            var deck = pres.web_deck ?? new WebDeckModel ();
            var theme = ThemePreset.get_by_id (deck.theme_id);
            string override_style = ThemeProjector.build_web_override_css (theme, deck.theme_overrides);
            string safe_css = sanitize_css (deck.css_stylesheet);
            string escaped_title = GLib.Markup.escape_text (pres.title);

            var raw_slides = split_slides (deck.markdown_source);
            var slides_sb = new StringBuilder ();
            for (int i = 0; i < raw_slides.size; i++) {
                var rendered = render_slide (raw_slides[i], pres.assets, standalone_data_uris, allow_raw_html);
                string active_cls = (i == 0) ? " active" : "";
                slides_sb.append_printf (
                    "<section class=\"slide%s\" data-slide-index=\"%d\" data-max-step=\"%d\">\n%s\n</section>\n",
                    active_cls, i, rendered.max_step, rendered.html
                );
            }

            string csp = standalone_data_uris
                ? ""
                : "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src belfalas-asset: data:; style-src 'unsafe-inline' belfalas-asset:; font-src belfalas-asset: data:; script-src 'none'; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none';\">";

            return """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
%s
<title>%s</title>
<style>
%s
</style>
%s
</head>
<body>
<main class="deck">
%s
</main>
</body>
</html>""".printf (csp, escaped_title, safe_css, override_style, slides_sb.str);
        }
    }
}
