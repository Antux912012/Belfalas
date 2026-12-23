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
        private static GLib.Regex? style_tag_regex = null;
        private static GLib.Regex? dangerous_tag_regex = null;
        private static GLib.Regex? on_attr_regex = null;
        private static GLib.Regex? dangerous_uri_regex = null;
        private static GLib.Regex? asset_src_regex = null;
        private static GLib.Regex? css_url_regex = null;
        private static GLib.Regex? css_close_style_regex = null;
        private static GLib.Regex? css_import_regex = null;
        private static GLib.Regex? html_entity_regex = null;
        private static GLib.Regex? safe_filename_regex = null;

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
                    script_regex = new GLib.Regex ("<script\\b[^>]*>[\\s\\S]*?</script\\s*>|</?script\\b[^>]*>", GLib.RegexCompileFlags.CASELESS);
                    style_tag_regex = new GLib.Regex ("<style\\b[^>]*>[\\s\\S]*?</style\\s*>|</?style\\b[^>]*>", GLib.RegexCompileFlags.CASELESS);
                    dangerous_tag_regex = new GLib.Regex ("<(?:iframe|object|embed|svg|math|form|template)\\b[^>]*>[\\s\\S]*?</(?:iframe|object|embed|svg|math|form|template)\\s*>|</?(?:iframe|object|embed|svg|math|meta|base|link|form|template)\\b[^>]*>", GLib.RegexCompileFlags.CASELESS);
                    on_attr_regex = new GLib.Regex ("(?:[\\s/]+)(?:on[a-zA-Z]+|srcdoc)\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)", GLib.RegexCompileFlags.CASELESS);
                    dangerous_uri_regex = new GLib.Regex ("((?:href|src|action|formaction|xlink:href)\\s*=\\s*)(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", GLib.RegexCompileFlags.CASELESS);
                    asset_src_regex = new GLib.Regex ("((?:src|href)\\s*=\\s*[\"'])(assets/[a-zA-Z0-9._-]+\\.[a-zA-Z0-9]{1,8})([\"'])", GLib.RegexCompileFlags.CASELESS);
                    css_url_regex = new GLib.Regex ("(url\\(\\s*[\"']?)(assets/[a-zA-Z0-9._-]+\\.[a-zA-Z0-9]{1,8})([\"']?\\s*\\))", GLib.RegexCompileFlags.CASELESS);
                    css_close_style_regex = new GLib.Regex ("</\\s*style", GLib.RegexCompileFlags.CASELESS);
                    css_import_regex = new GLib.Regex ("@import\\b", GLib.RegexCompileFlags.CASELESS);
                    html_entity_regex = new GLib.Regex ("&#(?:[xX]([0-9a-fA-F]+)|([0-9]+));?|&(colon|newline|tab|amp|lt|gt|quot|apos|nbsp);", GLib.RegexCompileFlags.CASELESS);
                    safe_filename_regex = new GLib.Regex ("^[a-zA-Z0-9_-][a-zA-Z0-9._-]*\\.[a-zA-Z0-9]{1,8}$");
                } catch (GLib.RegexError e) {
                    warning ("Regex init error: %s", e.message);
                }
            }
        }

        public static bool is_safe_asset_filename (string? name) {
            if (name == null || name.length == 0) return false;
            if (name.contains ("..") || name.contains ("/") || name.contains ("\\")) return false;
            ensure_init ();
            if (AssetStore.is_valid_filename (name)) return true;
            return safe_filename_regex != null && safe_filename_regex.match (name);
        }

        private static string unquote_yaml_value (string val) {
            string s = val.strip ();
            if (s.length >= 2) {
                if ((s.has_prefix ("\"") && s.has_suffix ("\"")) ||
                    (s.has_prefix ("'") && s.has_suffix ("'"))) {
                    return s.substring (1, s.length - 2).strip ();
                }
            }
            return s;
        }

        private static bool try_parse_yaml_frontmatter (
            string[] lines,
            out int resume_index,
            out string title_slide_md
        ) {
            resume_index = 0;
            title_slide_md = "";

            int start = 0;
            while (start < lines.length && lines[start].strip ().length == 0) {
                start++;
            }
            if (start >= lines.length || lines[start].strip () != "---") {
                return false;
            }

            int end_idx = -1;
            for (int i = start + 1; i < lines.length; i++) {
                string t = lines[i].strip ();
                if (t == "---" || t == "...") {
                    end_idx = i;
                    break;
                }
            }
            if (end_idx < 0) {
                return false;
            }

            string title = "";
            string subtitle = "";
            string author = "";
            string date = "";
            string current_list_key = "";
            var author_list = new Gee.ArrayList<string> ();

            for (int i = start + 1; i < end_idx; i++) {
                string raw = lines[i];
                string t = raw.strip ();
                if (t.length == 0 || t.has_prefix ("#")) continue;

                if (current_list_key == "author" && (raw.has_prefix (" ") || raw.has_prefix ("\t")) && t.has_prefix ("- ")) {
                    string item = unquote_yaml_value (t.substring (2));
                    if (item.length > 0) author_list.add (item);
                    continue;
                }
                current_list_key = "";

                int colon = t.index_of_char (':');
                if (colon <= 0) continue;
                string key = t.substring (0, colon).strip ().down ();
                string val = unquote_yaml_value (t.substring (colon + 1));

                switch (key) {
                    case "title":
                        title = val;
                        break;
                    case "subtitle":
                        subtitle = val;
                        break;
                    case "author":
                        if (val.length > 0) {
                            author = val;
                        } else {
                            current_list_key = "author";
                        }
                        break;
                    case "date":
                        date = val;
                        break;
                    default:
                        break;
                }
            }

            if (author.length == 0 && author_list.size > 0) {
                author = string.joinv (", ", author_list.to_array ());
            }

            var sb = new StringBuilder ();
            if (title.length > 0) {
                sb.append ("# ").append (title).append ("\n\n");
            }
            if (subtitle.length > 0) {
                sb.append ("## ").append (subtitle).append ("\n\n");
            }
            if (author.length > 0 && date.length > 0) {
                sb.append ("**").append (author).append ("** · ").append (date).append ("\n");
            } else if (author.length > 0) {
                sb.append ("**").append (author).append ("**\n");
            } else if (date.length > 0) {
                sb.append (date).append ("\n");
            }

            title_slide_md = sb.str.strip ();
            resume_index = end_idx + 1;
            while (resume_index < lines.length && lines[resume_index].strip ().length == 0) {
                resume_index++;
            }
            return true;
        }

        private static bool is_fence_open (string trimmed, out char fence_char, out int fence_len) {
            fence_char = '\0';
            fence_len = 0;
            if (trimmed.has_prefix ("```") || trimmed.has_prefix ("~~~")) {
                fence_char = trimmed[0];
                int i = 0;
                while (i < trimmed.length && trimmed[i] == fence_char) {
                    i++;
                }
                fence_len = i;
                return fence_len >= 3;
            }
            return false;
        }

        private static bool is_fence_close (string trimmed, char fence_char, int min_len) {
            if (trimmed.length < min_len || trimmed[0] != fence_char) return false;
            int i = 0;
            while (i < trimmed.length && trimmed[i] == fence_char) {
                i++;
            }
            if (i < min_len) return false;
            return trimmed.substring (i).strip ().length == 0;
        }

        public static Gee.ArrayList<string> split_slides (string markdown) {
            var slides = new Gee.ArrayList<string> ();
            string[] lines = markdown.split ("\n");
            var current = new StringBuilder ();
            bool in_fence = false;
            char fence_char = '\0';
            int fence_len = 0;

            int start_idx = 0;
            string title_slide = "";
            if (try_parse_yaml_frontmatter (lines, out start_idx, out title_slide)) {
                if (title_slide.length > 0) {
                    slides.add (title_slide);
                }
                if (start_idx >= lines.length) {
                    if (slides.size == 0) slides.add ("");
                    return slides;
                }
            }

            for (int i = start_idx; i < lines.length; i++) {
                string raw_line = lines[i];
                string trimmed = raw_line.strip ();

                if (!in_fence) {
                    char fc;
                    int fl;
                    if (is_fence_open (trimmed, out fc, out fl)) {
                        in_fence = true;
                        fence_char = fc;
                        fence_len = fl;
                        current.append (raw_line).append_c ('\n');
                        continue;
                    }
                    if (trimmed == "---") {
                        slides.add (current.str.strip ());
                        current.truncate (0);
                        continue;
                    }
                } else {
                    if (is_fence_close (trimmed, fence_char, fence_len)) {
                        in_fence = false;
                        fence_char = '\0';
                        fence_len = 0;
                    }
                }

                current.append (raw_line).append_c ('\n');
            }

            string tail = current.str.strip ();
            if (tail.length > 0 || slides.size == 0) {
                slides.add (tail);
            }
            return slides;
        }

        private static string read_braced_arg (string s, ref int pos) {
            int n = s.length;
            while (pos < n && (s[pos] == ' ' || s[pos] == '\t')) {
                pos++;
            }
            if (pos >= n) return "";
            if (s[pos] != '{') {
                // Single-character or single-command argument
                if (s[pos] == '\\') {
                    int start = pos;
                    pos++;
                    while (pos < n && ((s[pos] >= 'a' && s[pos] <= 'z') || (s[pos] >= 'A' && s[pos] <= 'Z'))) {
                        pos++;
                    }
                    if (pos == start + 1 && pos < n) pos++;
                    return s.substring (start, pos - start);
                }
                string single = s.substring (pos, 1);
                pos++;
                return single;
            }
            pos++; // skip '{'
            int depth = 1;
            int start = pos;
            while (pos < n && depth > 0) {
                if (s[pos] == '\\' && pos + 1 < n) {
                    pos += 2;
                    continue;
                }
                if (s[pos] == '{') depth++;
                else if (s[pos] == '}') depth--;
                if (depth > 0) pos++;
            }
            string inner = s.substring (start, pos - start);
            if (pos < n && s[pos] == '}') pos++;
            return inner;
        }

        private static string? lookup_latex_symbol (string cmd) {
            switch (cmd) {
                case "alpha": return "α";
                case "beta": return "β";
                case "gamma": return "γ";
                case "delta": return "δ";
                case "epsilon":
                case "varepsilon": return "ε";
                case "zeta": return "ζ";
                case "eta": return "η";
                case "theta":
                case "vartheta": return "θ";
                case "iota": return "ι";
                case "kappa": return "κ";
                case "lambda": return "λ";
                case "mu": return "μ";
                case "nu": return "ν";
                case "xi": return "ξ";
                case "pi":
                case "varpi": return "π";
                case "rho":
                case "varrho": return "ρ";
                case "sigma":
                case "varsigma": return "σ";
                case "tau": return "τ";
                case "upsilon": return "υ";
                case "phi":
                case "varphi": return "φ";
                case "chi": return "χ";
                case "psi": return "ψ";
                case "omega": return "ω";
                case "Gamma": return "Γ";
                case "Delta": return "Δ";
                case "Theta": return "Θ";
                case "Lambda": return "Λ";
                case "Xi": return "Ξ";
                case "Pi": return "Π";
                case "Sigma": return "Σ";
                case "Upsilon": return "Υ";
                case "Phi": return "Φ";
                case "Psi": return "Ψ";
                case "Omega": return "Ω";
                case "times": return "×";
                case "div": return "÷";
                case "pm": return "±";
                case "mp": return "∓";
                case "cdot": return "·";
                case "ast": return "∗";
                case "star": return "⋆";
                case "leq":
                case "le": return "≤";
                case "geq":
                case "ge": return "≥";
                case "neq":
                case "ne": return "≠";
                case "approx": return "≈";
                case "equiv": return "≡";
                case "sim": return "∼";
                case "simeq": return "≃";
                case "cong": return "≅";
                case "propto": return "∝";
                case "infty": return "∞";
                case "partial": return "∂";
                case "nabla": return "∇";
                case "sum": return "∑";
                case "prod": return "∏";
                case "int": return "∫";
                case "iint": return "∬";
                case "oint": return "∮";
                case "forall": return "∀";
                case "exists": return "∃";
                case "nexists": return "∄";
                case "in": return "∈";
                case "notin": return "∉";
                case "ni": return "∋";
                case "subset": return "⊂";
                case "supset": return "⊃";
                case "subseteq": return "⊆";
                case "supseteq": return "⊇";
                case "cup": return "∪";
                case "cap": return "∩";
                case "emptyset":
                case "varnothing": return "∅";
                case "land":
                case "wedge": return "∧";
                case "lor":
                case "vee": return "∨";
                case "lnot":
                case "neg": return "¬";
                case "to":
                case "rightarrow": return "→";
                case "leftarrow": return "←";
                case "leftrightarrow": return "↔";
                case "Rightarrow": return "⇒";
                case "Leftarrow": return "⇐";
                case "Leftrightarrow":
                case "iff": return "⇔";
                case "mapsto": return "↦";
                case "dots":
                case "ldots": return "…";
                case "cdots": return "⋯";
                case "vdots": return "⋮";
                case "ddots": return "⋱";
                case "degree": return "°";
                case "angle": return "∠";
                case "perp": return "⊥";
                case "parallel": return "∥";
                case "hbar": return "ℏ";
                case "ell": return "ℓ";
                case "Re": return "ℜ";
                case "Im": return "ℑ";
                case "aleph": return "ℵ";
                case "quad": return " ";
                case "qquad": return "  ";
                default: return null;
            }
        }

        private static string render_latex_inner (string tex) {
            var sb = new StringBuilder ();
            int i = 0;
            int n = tex.length;

            while (i < n) {
                char c = tex[i];

                if (c == '\\' && i + 1 < n) {
                    char next = tex[i + 1];
                    if (next == '\\') {
                        sb.append ("<br>");
                        i += 2;
                        continue;
                    }
                    if (next == '{' || next == '}' || next == '%' || next == '_' || next == '&' || next == '$' || next == '#') {
                        sb.append (GLib.Markup.escape_text (next.to_string ()));
                        i += 2;
                        continue;
                    }
                    if (next == ',' || next == ';' || next == ':' || next == ' ') {
                        sb.append (" ");
                        i += 2;
                        continue;
                    }

                    int start = i + 1;
                    int end = start;
                    while (end < n && ((tex[end] >= 'a' && tex[end] <= 'z') || (tex[end] >= 'A' && tex[end] <= 'Z'))) {
                        end++;
                    }
                    if (end == start) {
                        sb.append (GLib.Markup.escape_text (tex.substring (i, 1)));
                        i++;
                        continue;
                    }

                    string cmd = tex.substring (start, end - start);
                    i = end;

                    if (cmd == "frac" || cmd == "dfrac" || cmd == "tfrac") {
                        string num = render_latex_inner (read_braced_arg (tex, ref i));
                        string den = render_latex_inner (read_braced_arg (tex, ref i));
                        sb.append_printf ("<span class=\"math-frac\"><span class=\"math-num\">%s</span><span class=\"math-den\">%s</span></span>", num, den);
                        continue;
                    }
                    if (cmd == "sqrt") {
                        string inner = render_latex_inner (read_braced_arg (tex, ref i));
                        sb.append_printf ("√(%s)", inner);
                        continue;
                    }
                    if (cmd == "text" || cmd == "mathrm" || cmd == "operatorname") {
                        string inner = GLib.Markup.escape_text (read_braced_arg (tex, ref i));
                        sb.append_printf ("<span class=\"math-text\">%s</span>", inner);
                        continue;
                    }
                    if (cmd == "mathbf" || cmd == "boldsymbol") {
                        string inner = render_latex_inner (read_braced_arg (tex, ref i));
                        sb.append_printf ("<strong>%s</strong>", inner);
                        continue;
                    }
                    if (cmd == "mathit" || cmd == "mathcal" || cmd == "mathbb") {
                        string inner = render_latex_inner (read_braced_arg (tex, ref i));
                        sb.append (inner);
                        continue;
                    }
                    if (cmd == "left" || cmd == "right") {
                        continue;
                    }

                    string? sym = lookup_latex_symbol (cmd);
                    if (sym != null) {
                        sb.append (sym);
                    } else {
                        sb.append (GLib.Markup.escape_text (cmd));
                    }
                    continue;
                }

                if (c == '^' && i + 1 < n) {
                    i++;
                    string arg = read_braced_arg (tex, ref i);
                    sb.append_printf ("<sup>%s</sup>", render_latex_inner (arg));
                    continue;
                }

                if (c == '_' && i + 1 < n) {
                    i++;
                    string arg = read_braced_arg (tex, ref i);
                    sb.append_printf ("<sub>%s</sub>", render_latex_inner (arg));
                    continue;
                }

                if (c == '{' || c == '}') {
                    i++;
                    continue;
                }

                // Append regular UTF-8 character safely
                int char_len = tex.get_char (i).to_utf8 (null);
                if (char_len <= 0 || i + char_len > n) char_len = 1;
                sb.append (GLib.Markup.escape_text (tex.substring (i, char_len)));
                i += char_len;
            }

            return sb.str;
        }

        private static string render_latex_math (string tex, bool is_display) {
            string clean = tex.strip ();
            string inner = render_latex_inner (clean);
            string esc_tex = GLib.Markup.escape_text (clean);
            if (is_display) {
                return "<div class=\"math-display belfalas-math-display\" data-tex=\"%s\">%s</div>".printf (esc_tex, inner);
            }
            return "<span class=\"math-inline belfalas-math-inline\" data-tex=\"%s\">%s</span>".printf (esc_tex, inner);
        }

        private static string preprocess_math_outside_fences (
            string markdown,
            Gee.ArrayList<string> math_tokens,
            Gee.ArrayList<string>? mermaid_tokens = null
        ) {
            var out_sb = new StringBuilder ();
            string[] lines = markdown.split ("\n");
            bool in_fence = false;
            bool in_mermaid = false;
            char fence_char = '\0';
            int fence_len = 0;

            var non_fence_buf = new StringBuilder ();
            var mermaid_buf = new StringBuilder ();

            for (int li = 0; li < lines.length; li++) {
                string raw_line = lines[li];
                string trimmed = raw_line.strip ();

                if (!in_fence) {
                    char fc;
                    int fl;
                    if (is_fence_open (trimmed, out fc, out fl)) {
                        if (non_fence_buf.len > 0) {
                            out_sb.append (replace_math_in_prose (non_fence_buf.str, math_tokens));
                            non_fence_buf.truncate (0);
                        }
                        in_fence = true;
                        fence_char = fc;
                        fence_len = fl;
                        string info = trimmed.substring (fl).strip ().down ();
                        if (mermaid_tokens != null && (info == "mermaid" || info.has_prefix ("mermaid "))) {
                            in_mermaid = true;
                            mermaid_buf.truncate (0);
                        } else {
                            in_mermaid = false;
                            out_sb.append (raw_line);
                            if (li < lines.length - 1) out_sb.append_c ('\n');
                        }
                        continue;
                    }
                    non_fence_buf.append (raw_line);
                    if (li < lines.length - 1) non_fence_buf.append_c ('\n');
                } else {
                    if (is_fence_close (trimmed, fence_char, fence_len)) {
                        if (in_mermaid && mermaid_tokens != null) {
                            int midx = mermaid_tokens.size;
                            mermaid_tokens.add ("<pre class=\"mermaid\">%s</pre>".printf (
                                GLib.Markup.escape_text (mermaid_buf.str.chomp ())
                            ));
                            out_sb.append_printf ("BELFALASMERMAID%dTOKEN", midx);
                            if (li < lines.length - 1) out_sb.append_c ('\n');
                            mermaid_buf.truncate (0);
                            in_mermaid = false;
                        } else {
                            out_sb.append (raw_line);
                            if (li < lines.length - 1) out_sb.append_c ('\n');
                        }
                        in_fence = false;
                        fence_char = '\0';
                        fence_len = 0;
                    } else if (in_mermaid) {
                        mermaid_buf.append (raw_line).append_c ('\n');
                    } else {
                        out_sb.append (raw_line);
                        if (li < lines.length - 1) out_sb.append_c ('\n');
                    }
                }
            }

            if (in_mermaid && mermaid_tokens != null && mermaid_buf.len > 0) {
                int midx = mermaid_tokens.size;
                mermaid_tokens.add ("<pre class=\"mermaid\">%s</pre>".printf (
                    GLib.Markup.escape_text (mermaid_buf.str.chomp ())
                ));
                out_sb.append_printf ("BELFALASMERMAID%dTOKEN", midx);
            }

            if (non_fence_buf.len > 0) {
                out_sb.append (replace_math_in_prose (non_fence_buf.str, math_tokens));
            }

            return out_sb.str;
        }

        private static string replace_math_in_prose (string text, Gee.ArrayList<string> math_tokens) {
            var sb = new StringBuilder ();
            int i = 0;
            int n = text.length;

            while (i < n) {
                // Protect inline code spans `...`
                if (text[i] == '`') {
                    int tick_count = 0;
                    while (i + tick_count < n && text[i + tick_count] == '`') {
                        tick_count++;
                    }
                    int close = -1;
                    int j = i + tick_count;
                    while (j < n) {
                        if (text[j] == '`') {
                            int c_count = 0;
                            while (j + c_count < n && text[j + c_count] == '`') {
                                c_count++;
                            }
                            if (c_count == tick_count) {
                                close = j + c_count;
                                break;
                            }
                            j += c_count;
                            continue;
                        }
                        j++;
                    }
                    if (close > 0) {
                        sb.append (text.substring (i, close - i));
                        i = close;
                        continue;
                    }
                    sb.append (text.substring (i, tick_count));
                    i += tick_count;
                    continue;
                }

                // Escaped \$
                if (text[i] == '\\' && i + 1 < n && text[i + 1] == '$') {
                    sb.append ("\\$");
                    i += 2;
                    continue;
                }

                // Display math $$...$$
                if (text[i] == '$' && i + 1 < n && text[i + 1] == '$') {
                    int close = text.index_of ("$$", i + 2);
                    if (close > i + 2) {
                        string tex = text.substring (i + 2, close - (i + 2));
                        int idx = math_tokens.size;
                        math_tokens.add (render_latex_math (tex, true));
                        sb.append_printf ("BELFALASMATH%dTOKEN", idx);
                        i = close + 2;
                        continue;
                    }
                }

                // Inline math $...$
                if (text[i] == '$' && i + 1 < n && text[i + 1] != '$' && text[i + 1] != ' ' && text[i + 1] != '\t' && text[i + 1] != '\n') {
                    int j = i + 1;
                    int close = -1;
                    while (j < n && text[j] != '\n') {
                        if (text[j] == '\\' && j + 1 < n) {
                            j += 2;
                            continue;
                        }
                        if (text[j] == '$') {
                            if (j > i + 1 && text[j - 1] != ' ' && text[j - 1] != '\t') {
                                bool followed_by_digit = (j + 1 < n && text[j + 1] >= '0' && text[j + 1] <= '9');
                                if (!followed_by_digit) {
                                    close = j;
                                    break;
                                }
                            }
                        }
                        j++;
                    }
                    if (close > i + 1) {
                        string tex = text.substring (i + 1, close - (i + 1));
                        int idx = math_tokens.size;
                        math_tokens.add (render_latex_math (tex, false));
                        sb.append_printf ("BELFALASMATH%dTOKEN", idx);
                        i = close + 1;
                        continue;
                    }
                }

                int char_len = text.get_char (i).to_utf8 (null);
                if (char_len <= 0 || i + char_len > n) char_len = 1;
                sb.append (text.substring (i, char_len));
                i += char_len;
            }

            return sb.str;
        }

        public static string render_markdown_fragment (string markdown, bool allow_raw_html = false) {
            ensure_init ();
            var math_tokens = new Gee.ArrayList<string> ();
            var mermaid_tokens = new Gee.ArrayList<string> ();
            string prepped = preprocess_math_outside_fences (markdown, math_tokens, mermaid_tokens);

            int opts = allow_raw_html ? CMarkGfm.OPT_UNSAFE : CMarkGfm.OPT_DEFAULT;
            var parser = new CMarkGfm.Parser (opts);

            if (ext_table != null) parser.attach_syntax_extension (ext_table);
            if (ext_strikethrough != null) parser.attach_syntax_extension (ext_strikethrough);
            if (ext_autolink != null) parser.attach_syntax_extension (ext_autolink);
            if (ext_tasklist != null) parser.attach_syntax_extension (ext_tasklist);

            parser.feed (prepped, prepped.length);
            var root = parser.finish ();
            string html = CMarkGfm.render_html (root, opts, parser.get_syntax_extensions ());

            if (allow_raw_html) {
                html = sanitize_html (html);
            }

            for (int i = 0; i < math_tokens.size; i++) {
                string tok = "BELFALASMATH%dTOKEN".printf (i);
                if (math_tokens[i].has_prefix ("<div ")) {
                    html = html.replace ("<p>" + tok + "</p>", math_tokens[i]);
                }
                html = html.replace (tok, math_tokens[i]);
            }
            for (int i = 0; i < mermaid_tokens.size; i++) {
                string tok = "BELFALASMERMAID%dTOKEN".printf (i);
                html = html.replace ("<p>" + tok + "</p>", mermaid_tokens[i]);
                html = html.replace (tok, mermaid_tokens[i]);
            }
            return html;
        }

        private static string decode_html_entities (string raw) {
            if (!raw.contains ("&") || html_entity_regex == null) return raw;
            try {
                return html_entity_regex.replace_eval (raw, -1, 0, 0, (mi, res) => {
                    string? hex = mi.fetch (1);
                    string? dec = mi.fetch (2);
                    string? named = mi.fetch (3);
                    if (hex != null && hex.length > 0) {
                        uint64 code = 0;
                        if (uint64.try_parse (hex, out code, null, 16) && code > 0 && code <= 0x10FFFF) {
                            res.append (((unichar) code).to_string ());
                            return false;
                        }
                    } else if (dec != null && dec.length > 0) {
                        uint64 code = 0;
                        if (uint64.try_parse (dec, out code, null, 10) && code > 0 && code <= 0x10FFFF) {
                            res.append (((unichar) code).to_string ());
                            return false;
                        }
                    } else if (named != null && named.length > 0) {
                        switch (named.down ()) {
                            case "colon": res.append_c (':'); return false;
                            case "newline": res.append_c ('\n'); return false;
                            case "tab": res.append_c ('\t'); return false;
                            case "amp": res.append_c ('&'); return false;
                            case "lt": res.append_c ('<'); return false;
                            case "gt": res.append_c ('>'); return false;
                            case "quot": res.append_c ('"'); return false;
                            case "apos": res.append_c ('\''); return false;
                            case "nbsp": res.append_c (' '); return false;
                        }
                    }
                    res.append (mi.fetch (0));
                    return false;
                });
            } catch (GLib.RegexError e) {
                return raw;
            }
        }

        private static bool is_dangerous_uri (string raw_val) {
            string decoded = decode_html_entities (raw_val);
            var cleaned = new StringBuilder ();
            for (int i = 0; i < decoded.length; i++) {
                char c = decoded[i];
                if (c > ' ' && c != 0x7f) {
                    cleaned.append_c (c);
                }
            }
            string lower = cleaned.str.down ();
            return lower.has_prefix ("javascript:") ||
                   lower.has_prefix ("vbscript:") ||
                   lower.has_prefix ("data:text/html") ||
                   lower.has_prefix ("data:image/svg+xml");
        }

        public static string sanitize_html (string html) {
            ensure_init ();
            string clean = html;
            try {
                for (int pass = 0; pass < 5; pass++) {
                    string prev = clean;
                    if (script_regex != null) {
                        clean = script_regex.replace (clean, -1, 0, "");
                    }
                    if (style_tag_regex != null) {
                        clean = style_tag_regex.replace (clean, -1, 0, "");
                    }
                    if (dangerous_tag_regex != null) {
                        clean = dangerous_tag_regex.replace (clean, -1, 0, "");
                    }
                    if (on_attr_regex != null) {
                        clean = on_attr_regex.replace (clean, -1, 0, " ");
                    }
                    if (dangerous_uri_regex != null) {
                        clean = dangerous_uri_regex.replace_eval (clean, -1, 0, 0, (mi, res) => {
                            string? val = mi.fetch (2);
                            if (val == null || val.length == 0) val = mi.fetch (3);
                            if (val == null || val.length == 0) val = mi.fetch (4);
                            if (val != null && is_dangerous_uri (val)) {
                                res.append (mi.fetch (1));
                                res.append ("\"#\"");
                            } else {
                                res.append (mi.fetch (0));
                            }
                            return false;
                        });
                    }
                    if (clean == prev) break;
                }
            } catch (GLib.RegexError e) {
                warning ("Sanitize regex error: %s", e.message);
            }
            return clean;
        }

        private static bool is_notes_fence_open (string trimmed) {
            if (!trimmed.has_prefix (":::")) return false;
            string rest = trimmed.substring (3).strip ().down ();
            return rest == "{.notes}" || rest == "notes";
        }

        private static bool is_colon_fence_close (string trimmed) {
            if (!trimmed.has_prefix (":::")) return false;
            for (int i = 0; i < trimmed.length; i++) {
                if (trimmed[i] != ':') return false;
            }
            return true;
        }

        private static string extract_notes_outside_fences (string slide_md, out string notes_out) {
            var notes_sb = new StringBuilder ();
            var out_sb = new StringBuilder ();
            string[] lines = slide_md.split ("\n");

            bool in_fence = false;
            char fence_char = '\0';
            int fence_len = 0;
            bool in_notes_div = false;
            var notes_div_buf = new StringBuilder ();
            bool in_html_notes = false;
            var html_notes_buf = new StringBuilder ();

            for (int i = 0; i < lines.length; i++) {
                string raw_line = lines[i];
                string trimmed = raw_line.strip ();

                if (in_fence) {
                    out_sb.append (raw_line);
                    if (i < lines.length - 1) out_sb.append_c ('\n');
                    if (is_fence_close (trimmed, fence_char, fence_len)) {
                        in_fence = false;
                        fence_char = '\0';
                        fence_len = 0;
                    }
                    continue;
                }

                if (in_notes_div) {
                    if (is_colon_fence_close (trimmed)) {
                        string note = notes_div_buf.str.strip ();
                        if (note.length > 0) {
                            if (notes_sb.len > 0) notes_sb.append_c ('\n');
                            notes_sb.append (note);
                        }
                        notes_div_buf.truncate (0);
                        in_notes_div = false;
                    } else {
                        if (notes_div_buf.len > 0) notes_div_buf.append_c ('\n');
                        notes_div_buf.append (raw_line);
                    }
                    continue;
                }

                if (in_html_notes) {
                    int end_comment = raw_line.index_of ("-->");
                    if (end_comment >= 0) {
                        html_notes_buf.append (raw_line.substring (0, end_comment));
                        string note = html_notes_buf.str.strip ();
                        if (note.length > 0) {
                            if (notes_sb.len > 0) notes_sb.append_c ('\n');
                            notes_sb.append (note);
                        }
                        html_notes_buf.truncate (0);
                        in_html_notes = false;
                        string after = raw_line.substring (end_comment + 3);
                        if (after.strip ().length > 0) {
                            out_sb.append (after);
                            if (i < lines.length - 1) out_sb.append_c ('\n');
                        }
                    } else {
                        html_notes_buf.append (raw_line).append_c ('\n');
                    }
                    continue;
                }

                char fc;
                int fl;
                if (is_fence_open (trimmed, out fc, out fl)) {
                    in_fence = true;
                    fence_char = fc;
                    fence_len = fl;
                    out_sb.append (raw_line);
                    if (i < lines.length - 1) out_sb.append_c ('\n');
                    continue;
                }

                if (is_notes_fence_open (trimmed)) {
                    in_notes_div = true;
                    notes_div_buf.truncate (0);
                    continue;
                }

                string line_rest = raw_line;
                if (notes_regex != null) {
                    try {
                        GLib.MatchInfo mi;
                        if (notes_regex.match (line_rest, 0, out mi)) {
                            do {
                                string note = mi.fetch (1).strip ();
                                if (note.length > 0) {
                                    if (notes_sb.len > 0) notes_sb.append_c ('\n');
                                    notes_sb.append (note);
                                }
                            } while (mi.next ());
                            line_rest = notes_regex.replace (line_rest, -1, 0, "");
                        }
                    } catch (GLib.RegexError e) {
                        warning ("Notes regex error: %s", e.message);
                    }
                }

                // Check for multi-line <!-- notes: ... without closing --> on same line
                string lower_rest = line_rest.down ();
                int start_idx = lower_rest.index_of ("<!--");
                if (start_idx >= 0) {
                    string after_open = lower_rest.substring (start_idx + 4).strip ();
                    if (after_open.has_prefix ("notes:")) {
                        int colon_idx = line_rest.index_of_char (':', start_idx + 4);
                        string before = line_rest.substring (0, start_idx);
                        if (before.strip ().length > 0) {
                            out_sb.append (before);
                            if (i < lines.length - 1) out_sb.append_c ('\n');
                        }
                        html_notes_buf.truncate (0);
                        html_notes_buf.append (line_rest.substring (colon_idx + 1)).append_c ('\n');
                        in_html_notes = true;
                        continue;
                    }
                }

                if (line_rest.strip ().length > 0 || raw_line.strip ().length == 0) {
                    out_sb.append (line_rest);
                    if (i < lines.length - 1) out_sb.append_c ('\n');
                }
            }

            notes_out = notes_sb.str.strip ();
            return out_sb.str;
        }

        private static Gee.ArrayList<string> split_pauses_outside_fences (string md) {
            var segments = new Gee.ArrayList<string> ();
            var current = new StringBuilder ();
            string[] lines = md.split ("\n");
            bool in_fence = false;
            char fence_char = '\0';
            int fence_len = 0;

            for (int i = 0; i < lines.length; i++) {
                string raw_line = lines[i];
                string trimmed = raw_line.strip ();

                if (in_fence) {
                    current.append (raw_line);
                    if (i < lines.length - 1) current.append_c ('\n');
                    if (is_fence_close (trimmed, fence_char, fence_len)) {
                        in_fence = false;
                        fence_char = '\0';
                        fence_len = 0;
                    }
                    continue;
                }

                char fc;
                int fl;
                if (is_fence_open (trimmed, out fc, out fl)) {
                    in_fence = true;
                    fence_char = fc;
                    fence_len = fl;
                    current.append (raw_line);
                    if (i < lines.length - 1) current.append_c ('\n');
                    continue;
                }

                if (raw_line.contains ("<!-- pause -->")) {
                    string[] parts = raw_line.split ("<!-- pause -->");
                    for (int p = 0; p < parts.length; p++) {
                        if (p > 0) {
                            segments.add (current.str);
                            current.truncate (0);
                        }
                        current.append (parts[p]);
                    }
                    if (i < lines.length - 1) current.append_c ('\n');
                } else {
                    current.append (raw_line);
                    if (i < lines.length - 1) current.append_c ('\n');
                }
            }

            segments.add (current.str);
            return segments;
        }

        public static RenderedSlide render_slide (
            string slide_md,
            AssetStore? assets,
            bool standalone_data_uris = false,
            bool allow_raw_html = false
        ) {
            ensure_init ();
            string notes_text;
            string without_notes = extract_notes_outside_fences (slide_md, out notes_text);

            // Split on <!-- pause --> outside code fences for progressive steps
            var segments = split_pauses_outside_fences (without_notes);
            var html_sb = new StringBuilder ();
            int max_step = segments.size - 1;

            for (int step = 0; step < segments.size; step++) {
                string frag_html = render_markdown_fragment (segments[step].strip (), allow_raw_html);
                frag_html = rewrite_assets (frag_html, assets, standalone_data_uris);
                if (step == 0) {
                    html_sb.append (frag_html);
                } else {
                    html_sb.append_printf ("<div class=\"fragment\" data-step=\"%d\">%s</div>\n", step, frag_html);
                }
            }

            return new RenderedSlide (html_sb.str, notes_text, max_step);
        }

        private static string rewrite_asset_matches (
            GLib.Regex? rx,
            string input,
            AssetStore? assets,
            bool standalone_data_uris
        ) {
            if (rx == null) return input;
            try {
                return rx.replace_eval (input, -1, 0, 0, (mi, res) => {
                    string prefix = mi.fetch (1);
                    string rel_path = mi.fetch (2);
                    string suffix = mi.fetch (3);
                    string fname = rel_path.substring ("assets/".length);
                    if (!is_safe_asset_filename (fname)) {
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
                return input;
            }
        }

        public static string rewrite_assets (
            string html,
            AssetStore? assets,
            bool standalone_data_uris
        ) {
            ensure_init ();
            string out_str = rewrite_asset_matches (asset_src_regex, html, assets, standalone_data_uris);
            out_str = rewrite_asset_matches (css_url_regex, out_str, assets, standalone_data_uris);
            return out_str;
        }

        public static GLib.Bytes? load_web_resource_bytes (string filename) {
            if (!is_safe_asset_filename (filename)) return null;
            string res_path = "%s/web/%s".printf (Belfalas.Config.RESOURCE_PATH, filename);
            try {
                return GLib.resources_lookup_data (res_path, GLib.ResourceLookupFlags.NONE);
            } catch (GLib.Error e) {
                // Fallback to disk data directories (useful in unit tests or uninstalled runs)
            }

            string? dev_dir = GLib.Environment.get_variable ("BELFALAS_DATADIR");
            if (dev_dir != null && dev_dir.length > 0) {
                string direct = Path.build_filename (dev_dir, "web", filename);
                if (FileUtils.test (direct, FileTest.IS_REGULAR)) {
                    try {
                        uint8[] raw;
                        FileUtils.get_data (direct, out raw);
                        return new GLib.Bytes (raw);
                    } catch (GLib.Error e) {}
                }
            }

            foreach (string dir in GLib.Environment.get_system_data_dirs ()) {
                string candidate = Path.build_filename (dir, "belfalas", "web", filename);
                if (FileUtils.test (candidate, FileTest.IS_REGULAR)) {
                    try {
                        uint8[] raw;
                        FileUtils.get_data (candidate, out raw);
                        return new GLib.Bytes (raw);
                    } catch (GLib.Error e) {}
                }
            }

            string compiled = Path.build_filename (Belfalas.Config.DATADIR, "belfalas", "web", filename);
            if (FileUtils.test (compiled, FileTest.IS_REGULAR)) {
                try {
                    uint8[] raw;
                    FileUtils.get_data (compiled, out raw);
                    return new GLib.Bytes (raw);
                } catch (GLib.Error e) {}
            }
            return null;
        }

        public static string load_web_resource_text (string filename) {
            var bytes = load_web_resource_bytes (filename);
            if (bytes == null) return "";
            unowned uint8[] raw = bytes.get_data ();
            var sb = new StringBuilder.sized (raw.length);
            foreach (uint8 b in raw) {
                if (b != 0) sb.append_c ((char) b);
            }
            return sb.str;
        }

        public static string sanitize_css (string css) {
            // Prevent </style> breakout and external @import from user theme.css
            ensure_init ();
            string clean = css;
            try {
                if (css_close_style_regex != null) {
                    clean = css_close_style_regex.replace (clean, -1, 0, "/* blocked-close-style */");
                }
                if (css_import_regex != null) {
                    clean = css_import_regex.replace (clean, -1, 0, "/* blocked-import */");
                }
            } catch (GLib.RegexError e) {
                clean = clean.replace ("</style", "/* blocked-close-style */").replace ("</STYLE", "/* blocked-close-style */");
            }
            return clean;
        }

        public static string build_deck_html (
            Presentation pres,
            bool standalone_data_uris = false,
            bool allow_raw_html = false
        ) {
            var deck = pres.web_deck ?? new WebDeckModel ();
            var theme = ThemePreset.get_by_id (deck.theme_id);
            string override_style = ThemeProjector.build_web_override_css (theme, deck.theme_overrides);
            string safe_css = rewrite_assets (sanitize_css (deck.css_stylesheet), pres.assets, standalone_data_uris);
            string escaped_title = GLib.Markup.escape_text (pres.title);

            var raw_slides = split_slides (deck.markdown_source);
            var slides_sb = new StringBuilder ();
            for (int i = 0; i < raw_slides.size; i++) {
                var rendered = render_slide (raw_slides[i], pres.assets, standalone_data_uris, allow_raw_html);
                string active_cls = (i == 0) ? " active" : "";
                string notes_html = "";
                if (rendered.notes.strip ().length > 0) {
                    notes_html = "<aside class=\"notes\">%s</aside>\n".printf (
                        GLib.Markup.escape_text (rendered.notes.strip ())
                    );
                }
                slides_sb.append_printf (
                    "<section class=\"slide%s\" data-slide-index=\"%d\" data-max-step=\"%d\">\n%s%s</section>\n",
                    active_cls, i, rendered.max_step, rendered.html, notes_html
                );
            }

            string builtin_css = """.notes { display: none; }
.math-inline { font-family: "Cambria Math", "Latin Modern Math", "STIX Two Math", Georgia, serif; font-style: italic; }
.math-display { text-align: center; margin: 0.8em 0; font-family: "Cambria Math", "Latin Modern Math", "STIX Two Math", Georgia, serif; font-size: 1.15em; }
.math-frac { display: inline-flex; flex-direction: column; vertical-align: middle; text-align: center; font-size: 0.85em; margin: 0 0.15em; }
.math-num { border-bottom: 1px solid currentColor; padding: 0 0.2em; }
.math-den { padding: 0 0.2em; }
.math-text { font-style: normal; }""";

            string csp = standalone_data_uris
                ? ""
                : "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src belfalas-asset: data:; media-src belfalas-asset: data:; style-src 'unsafe-inline' belfalas-asset:; font-src belfalas-asset: data:; script-src belfalas-asset:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none';\">";

            string head_assets;
            string body_scripts;
            if (!standalone_data_uris) {
                head_assets = "<link rel=\"stylesheet\" href=\"belfalas-asset://vendor/belfalas-math.css\">";
                body_scripts = "<script defer src=\"belfalas-asset://vendor/belfalas-math.js\"></script>\n<script defer src=\"belfalas-asset://vendor/belfalas-mermaid.js\"></script>";
            } else {
                string math_css = sanitize_css (load_web_resource_text ("belfalas-math.css"));
                string math_js = load_web_resource_text ("belfalas-math.js").replace ("</script", "<\\/script");
                string mmd_js = load_web_resource_text ("belfalas-mermaid.js").replace ("</script", "<\\/script");
                head_assets = (math_css.length > 0) ? ("<style>\n" + math_css + "\n</style>") : "";
                var bs = new StringBuilder ();
                if (math_js.length > 0) bs.append ("<script>\n").append (math_js).append ("\n</script>\n");
                if (mmd_js.length > 0) bs.append ("<script>\n").append (mmd_js).append ("\n</script>");
                body_scripts = bs.str;
            }

            return """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
%s
<title>%s</title>
%s
<style>
%s
%s
</style>
%s
</head>
<body>
<main class="deck">
%s
</main>
%s
</body>
</html>""".printf (csp, escaped_title, head_assets, builtin_css, safe_css, override_style, slides_sb.str, body_scripts);
        }
    }
}
