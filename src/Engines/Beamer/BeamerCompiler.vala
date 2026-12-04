/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Beamer {

    public class CompileResult : GLib.Object {
        public bool success { get; set; default = false; }
        public GLib.Bytes? pdf_bytes { get; set; default = null; }
        public string log_text { get; set; default = ""; }
        public Gee.ArrayList<CompileDiagnostic> diagnostics { get; owned set; }
        public string error_summary { get; set; default = ""; }

        public CompileResult () {
            this.diagnostics = new Gee.ArrayList<CompileDiagnostic> ();
        }
    }

    public class BeamerCompiler : GLib.Object {
        public string? workdir { get; private set; default = null; }

        public static bool is_flatpak () {
            return FileUtils.test ("/.flatpak-info", FileTest.EXISTS);
        }

        public static string? find_pdflatex () {
            string? in_path = GLib.Environment.find_program_in_path ("pdflatex");
            if (in_path != null && FileUtils.test (in_path, FileTest.IS_EXECUTABLE)) {
                return in_path;
            }
            string[] extra_paths = {
                "/app/texlive/bin/x86_64-linux/pdflatex",
                "/app/texlive/bin/aarch64-linux/pdflatex"
            };
            foreach (string candidate in extra_paths) {
                if (FileUtils.test (candidate, FileTest.IS_EXECUTABLE)) {
                    return candidate;
                }
            }
            return null;
        }

        private string ensure_workdir () throws GLib.Error {
            if (workdir != null && FileUtils.test (workdir, FileTest.IS_DIR)) {
                return workdir;
            }
            string cache_root = Path.build_filename (GLib.Environment.get_user_cache_dir (), "belfalas");
            if (DirUtils.create_with_parents (cache_root, 0700) != 0) {
                throw new GLib.IOError.FAILED ("Cannot create cache root: %s", cache_root);
            }
            Posix.chmod (cache_root, 0700);

            string dir = Path.build_filename (
                cache_root,
                "beamer-" + GLib.Uuid.string_random ().replace ("-", "").substring (0, 12)
            );
            if (DirUtils.create_with_parents (dir, 0700) != 0) {
                throw new GLib.IOError.FAILED ("Cannot create Beamer workdir: %s", dir);
            }
            Posix.chmod (dir, 0700);
            workdir = dir;
            return dir;
        }

        private void prepare_inputs (string dir, Presentation pres) throws GLib.Error {
            string texmf_cnf = """openin_any = p
openout_any = p
shell_escape = f
max_print_line = 1000
""";
            FileUtils.set_contents (Path.build_filename (dir, "texmf.cnf"), texmf_cnf);

            var deck = pres.beamer_deck ?? new BeamerDeckModel ();
            var theme = ThemePreset.get_by_id (deck.theme_id);
            string theme_tex = ThemeProjector.build_beamer_theme_tex (theme).replace ("\\\\", "\\");
            FileUtils.set_contents (Path.build_filename (dir, "belfalas-theme.tex"), theme_tex);
            FileUtils.set_contents (Path.build_filename (dir, "main.tex"), deck.tex_source);

            string assets_dir = Path.build_filename (dir, "assets");
            DirUtils.create_with_parents (assets_dir, 0700);
            foreach (var entry in pres.assets.list_all ()) {
                if (!AssetStore.is_valid_filename (entry.filename)) continue;
                string dest = Path.build_filename (assets_dir, entry.filename);
                FileUtils.set_data (dest, entry.data.get_data ());
            }
        }

        private string[] build_argv (string pdflatex_path) {
            string? prlimit_path = GLib.Environment.find_program_in_path ("prlimit");
            var args = new Gee.ArrayList<string> ();
            if (prlimit_path != null) {
                args.add (prlimit_path);
                args.add ("--as=1073741824");
                args.add ("--fsize=104857600");
                args.add ("--cpu=30");
            }
            args.add (pdflatex_path);
            args.add ("-interaction=nonstopmode");
            args.add ("-halt-on-error");
            args.add ("-file-line-error");
            args.add ("-no-shell-escape");
            args.add ("main.tex");
            return args.to_array ();
        }

        private GLib.SubprocessLauncher build_launcher (string dir) {
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_MERGE
            );
            launcher.set_cwd (dir);
            launcher.setenv ("TEXMFCNF", dir + ":", true);
            launcher.setenv ("TEXINPUTS", dir + ":", true);
            return launcher;
        }

        private static bool needs_second_pass (string log_text) {
            return log_text.contains ("Rerun to get")
                || log_text.contains ("Label(s) may have changed");
        }

        private CompileResult finalize_result (string dir, bool proc_ok, string stdout_text) {
            var res = new CompileResult ();
            string log_path = Path.build_filename (dir, "main.log");
            string log_text = stdout_text;
            if (FileUtils.test (log_path, FileTest.IS_REGULAR)) {
                try {
                    string disk_log;
                    FileUtils.get_contents (log_path, out disk_log);
                    if (disk_log.length > 0) {
                        log_text = disk_log;
                    }
                } catch (GLib.Error e) {
                    // Fallback to stdout_text
                }
            }

            res.log_text = log_text;
            res.diagnostics = BeamerLogParser.parse (log_text, dir);

            string pdf_path = Path.build_filename (dir, "main.pdf");
            if (proc_ok && FileUtils.test (pdf_path, FileTest.IS_REGULAR)) {
                try {
                    uint8[] data;
                    FileUtils.get_data (pdf_path, out data);
                    res.pdf_bytes = new GLib.Bytes (data);
                    res.success = true;
                } catch (GLib.Error e) {
                    res.success = false;
                    res.error_summary = "Failed to read compiled PDF: " + e.message;
                }
            } else {
                res.success = false;
                foreach (var d in res.diagnostics) {
                    if (d.severity == DiagnosticSeverity.ERROR) {
                        res.error_summary = (d.line > 0)
                            ? "%s:%d: %s".printf (d.file, d.line, d.message)
                            : d.message;
                        break;
                    }
                }
                if (res.error_summary.length == 0) {
                    res.error_summary = "LaTeX compilation failed";
                }
            }
            return res;
        }

        public async CompileResult compile_async (
            Presentation pres,
            GLib.Cancellable? cancellable = null
        ) {
            string? pdflatex = find_pdflatex ();
            if (pdflatex == null) {
                return compile_builtin (pres);
            }

            try {
                string dir = ensure_workdir ();
                prepare_inputs (dir, pres);
                string[] argv = build_argv (pdflatex);
                var launcher = build_launcher (dir);

                var proc = launcher.spawnv (argv);
                string stdout_buf;
                yield proc.communicate_utf8_async (null, cancellable, out stdout_buf, null);
                bool ok = proc.get_successful ();

                string log_check = stdout_buf ?? "";
                string log_path = Path.build_filename (dir, "main.log");
                if (FileUtils.test (log_path, FileTest.IS_REGULAR)) {
                    try {
                        FileUtils.get_contents (log_path, out log_check);
                    } catch (GLib.Error e) {}
                }

                if (ok && needs_second_pass (log_check)) {
                    var proc2 = launcher.spawnv (argv);
                    string stdout_buf2;
                    yield proc2.communicate_utf8_async (null, cancellable, out stdout_buf2, null);
                    ok = proc2.get_successful ();
                    stdout_buf = stdout_buf2 ?? stdout_buf;
                }

                return finalize_result (dir, ok, stdout_buf ?? "");
            } catch (GLib.SpawnError e) {
                return compile_builtin (pres);
            } catch (GLib.Error e) {
                var err = new CompileResult ();
                err.success = false;
                err.error_summary = e.message;
                return err;
            }
        }

        public CompileResult compile_sync (Presentation pres) {
            string? pdflatex = find_pdflatex ();
            if (pdflatex == null) {
                return compile_builtin (pres);
            }

            try {
                string dir = ensure_workdir ();
                prepare_inputs (dir, pres);
                string[] argv = build_argv (pdflatex);
                var launcher = build_launcher (dir);

                var proc = launcher.spawnv (argv);
                string stdout_buf;
                proc.communicate_utf8 (null, null, out stdout_buf, null);
                bool ok = proc.get_successful ();

                string log_check = stdout_buf ?? "";
                string log_path = Path.build_filename (dir, "main.log");
                if (FileUtils.test (log_path, FileTest.IS_REGULAR)) {
                    try {
                        FileUtils.get_contents (log_path, out log_check);
                    } catch (GLib.Error e) {}
                }

                if (ok && needs_second_pass (log_check)) {
                    var proc2 = launcher.spawnv (argv);
                    string stdout_buf2;
                    proc2.communicate_utf8 (null, null, out stdout_buf2, null);
                    ok = proc2.get_successful ();
                    stdout_buf = stdout_buf2 ?? stdout_buf;
                }

                return finalize_result (dir, ok, stdout_buf ?? "");
            } catch (GLib.SpawnError e) {
                return compile_builtin (pres);
            } catch (GLib.Error e) {
                var err = new CompileResult ();
                err.success = false;
                err.error_summary = e.message;
                return err;
            }
        }

        public CompileResult compile_builtin (Presentation pres) {
            var res = new CompileResult ();
            var deck = pres.beamer_deck ?? new BeamerDeckModel ();
            string theme_id = (deck.theme_id != null && deck.theme_id.length > 0)
                ? deck.theme_id
                : pres.theme_id;
            var theme = ThemePreset.get_by_id (theme_id);
            var doc = parse_beamer_source (deck.tex_source, pres);

            double page_w = doc.aspect_4_3 ? 1024.0 : 1280.0;
            double page_h = doc.aspect_4_3 ? 768.0 : 720.0;

            try {
                string dir = ensure_workdir ();
                string pdf_path = Path.build_filename (dir, "main.pdf");
                var surface = new Cairo.PdfSurface (pdf_path, page_w, page_h);
                var cr = new Cairo.Context (surface);

                int total = doc.frames.size;
                for (int i = 0; i < total; i++) {
                    if (i > 0) {
                        cr.show_page ();
                    }
                    render_beamer_frame (cr, doc, doc.frames[i], i + 1, total, page_w, page_h, theme, pres.assets);
                }

                surface.finish ();
                if (surface.status () != Cairo.Status.SUCCESS) {
                    res.success = false;
                    res.error_summary = "Built-in Beamer PDF error: " + surface.status ().to_string ();
                    return res;
                }

                uint8[] data;
                FileUtils.get_data (pdf_path, out data);
                res.pdf_bytes = new GLib.Bytes (data);
                res.success = true;
                res.log_text = "Compiled %d slide(s) with built-in Belfalas Beamer PDF engine.\n".printf (total);
            } catch (GLib.Error e) {
                res.success = false;
                res.error_summary = "Built-in Beamer PDF error: " + e.message;
            }
            return res;
        }

        private enum BeamerElemKind {
            PARAGRAPH,
            BULLET_LIST,
            ENUM_LIST,
            BLOCK,
            ALERT_BLOCK,
            EXAMPLE_BLOCK,
            IMAGE,
            EQUATION
        }

        private class BeamerElement : GLib.Object {
            public BeamerElemKind kind { get; set; }
            public string title { get; set; default = ""; }
            public string text { get; set; default = ""; }
            public string image_path { get; set; default = ""; }
            public Gee.ArrayList<string> items { get; owned set; }

            public BeamerElement (BeamerElemKind kind) {
                this.kind = kind;
                this.items = new Gee.ArrayList<string> ();
            }
        }

        private class BeamerFrame : GLib.Object {
            public string title { get; set; default = ""; }
            public string subtitle { get; set; default = ""; }
            public string section { get; set; default = ""; }
            public bool is_title_page { get; set; default = false; }
            public bool is_plain { get; set; default = false; }
            public Gee.ArrayList<BeamerElement> elements { get; owned set; }

            public BeamerFrame () {
                this.elements = new Gee.ArrayList<BeamerElement> ();
            }
        }

        private class BeamerDoc : GLib.Object {
            public string title { get; set; default = ""; }
            public string subtitle { get; set; default = ""; }
            public string author { get; set; default = ""; }
            public string institute { get; set; default = ""; }
            public string date { get; set; default = ""; }
            public bool aspect_4_3 { get; set; default = false; }
            public Gee.ArrayList<BeamerFrame> frames { get; owned set; }

            public BeamerDoc () {
                this.frames = new Gee.ArrayList<BeamerFrame> ();
            }
        }

        private static string strip_tex_comments (string src) {
            var sb = new StringBuilder ();
            string[] lines = src.split ("\n");
            foreach (string line in lines) {
                bool escaped = false;
                int cut = -1;
                for (int i = 0; i < line.length; i++) {
                    char c = line[i];
                    if (escaped) {
                        escaped = false;
                        continue;
                    }
                    if (c == '\\') {
                        escaped = true;
                        continue;
                    }
                    if (c == '%') {
                        cut = i;
                        break;
                    }
                }
                sb.append (cut >= 0 ? line.substring (0, cut) : line);
                sb.append_c ('\n');
            }
            return sb.str;
        }

        private static int skip_ws (string s, int pos) {
            while (pos < s.length && (s[pos] == ' ' || s[pos] == '\t' || s[pos] == '\n' || s[pos] == '\r')) {
                pos++;
            }
            return pos;
        }

        private static int read_delimited (string s, int pos, char open_ch, char close_ch, out string content) {
            content = "";
            if (pos >= s.length || s[pos] != open_ch) return -1;
            int depth = 0;
            int start = pos + 1;
            for (int i = pos; i < s.length; i++) {
                if (i > pos && s[i - 1] == '\\') continue;
                if (s[i] == open_ch) depth++;
                else if (s[i] == close_ch) {
                    depth--;
                    if (depth == 0) {
                        content = s.substring (start, i - start);
                        return i + 1;
                    }
                }
            }
            return -1;
        }

        private static string extract_cmd_arg (string src, string cmd) {
            string needle = "\\" + cmd;
            int idx = 0;
            while ((idx = src.index_of (needle, idx)) >= 0) {
                int after = idx + needle.length;
                if (after < src.length && src[after].isalpha ()) {
                    idx = after;
                    continue;
                }
                int p = skip_ws (src, after);
                if (p < src.length && src[p] == '*') p = skip_ws (src, p + 1);
                if (p < src.length && src[p] == '[') {
                    string opt;
                    int next = read_delimited (src, p, '[', ']', out opt);
                    if (next < 0) return "";
                    p = skip_ws (src, next);
                }
                if (p < src.length && src[p] == '{') {
                    string val;
                    if (read_delimited (src, p, '{', '}', out val) >= 0) {
                        return val.strip ();
                    }
                }
                idx = after;
            }
            return "";
        }

        private static string tex_inline_to_pango (string raw) {
            var sb = new StringBuilder ();
            int i = 0;
            int n = raw.length;
            while (i < n) {
                char c = raw[i];
                if (c == '~') {
                    sb.append_c (' ');
                    i++;
                    continue;
                }
                if (c == '\\') {
                    if (i + 1 < n) {
                        char nxt = raw[i + 1];
                        if (nxt == '\\') {
                            sb.append_c ('\n');
                            i += 2;
                            if (i < n && raw[i] == '[') {
                                string skip_opt;
                                int after_opt = read_delimited (raw, i, '[', ']', out skip_opt);
                                if (after_opt >= 0) i = after_opt;
                            }
                            continue;
                        }
                        if (nxt == '&' || nxt == '%' || nxt == '$' || nxt == '_' || nxt == '#' || nxt == '{' || nxt == '}') {
                            sb.append (GLib.Markup.escape_text (nxt.to_string ()));
                            i += 2;
                            continue;
                        }
                        if (nxt == ' ') {
                            sb.append_c (' ');
                            i += 2;
                            continue;
                        }
                    }
                    int j = i + 1;
                    while (j < n && raw[j].isalpha ()) j++;
                    string cmd = raw.substring (i + 1, j - (i + 1));
                    if (cmd == "textbf" || cmd == "textit" || cmd == "emph" || cmd == "texttt") {
                        int p = skip_ws (raw, j);
                        string inner;
                        int next = read_delimited (raw, p, '{', '}', out inner);
                        if (next >= 0) {
                            string tag = (cmd == "textbf") ? "b" : (cmd == "texttt") ? "tt" : "i";
                            sb.append_printf ("<%s>%s</%s>", tag, tex_inline_to_pango (inner), tag);
                            i = next;
                            continue;
                        }
                    } else if (cmd == "pause" || cmd == "centering" || cmd == "noindent" || cmd == "newline" || cmd == "bigskip" || cmd == "medskip" || cmd == "smallskip") {
                        if (cmd == "newline") sb.append_c ('\n');
                        i = j;
                        if (i < n && raw[i] == ' ') i++;
                        continue;
                    } else if (cmd == "vspace" || cmd == "hspace" || cmd == "label") {
                        int p = skip_ws (raw, j);
                        if (p < n && raw[p] == '*') p = skip_ws (raw, p + 1);
                        string dummy;
                        int next = read_delimited (raw, p, '{', '}', out dummy);
                        i = (next >= 0) ? next : j;
                        continue;
                    } else if (cmd == "ref" || cmd == "cite") {
                        int p = skip_ws (raw, j);
                        string key;
                        int next = read_delimited (raw, p, '{', '}', out key);
                        if (next >= 0) {
                            sb.append (GLib.Markup.escape_text ("[" + key + "]"));
                            i = next;
                            continue;
                        }
                    } else if (cmd == "caption") {
                        int p = skip_ws (raw, j);
                        string cap;
                        int next = read_delimited (raw, p, '{', '}', out cap);
                        if (next >= 0) {
                            sb.append (tex_inline_to_pango (cap));
                            i = next;
                            continue;
                        }
                    } else if (cmd == "today") {
                        var now = new GLib.DateTime.now_local ();
                        sb.append (GLib.Markup.escape_text (now.format ("%Y-%m-%d")));
                        i = j;
                        continue;
                    }
                    i = (j > i + 1) ? j : i + 1;
                    continue;
                }
                if (c == '{' || c == '}') {
                    i++;
                    continue;
                }
                if (c == '\r') {
                    i++;
                    continue;
                }
                if (c == '\n') {
                    sb.append_c (' ');
                    i++;
                    continue;
                }
                sb.append (GLib.Markup.escape_text (c.to_string ()));
                i++;
            }
            return sb.str.strip ();
        }

        private static BeamerDoc parse_beamer_source (string raw_src, Presentation pres) {
            string src = strip_tex_comments (raw_src);
            var doc = new BeamerDoc ();

            doc.aspect_4_3 = (pres.aspect_ratio == AspectRatio.RATIO_4_3);
            int dc_idx = src.index_of ("\\documentclass");
            if (dc_idx >= 0) {
                int p = skip_ws (src, dc_idx + "\\documentclass".length);
                if (p < src.length && src[p] == '[') {
                    string opts;
                    if (read_delimited (src, p, '[', ']', out opts) >= 0) {
                        if (opts.contains ("aspectratio=43")) doc.aspect_4_3 = true;
                        else if (opts.contains ("aspectratio=169")) doc.aspect_4_3 = false;
                    }
                }
            }

            doc.title = extract_cmd_arg (src, "title");
            doc.subtitle = extract_cmd_arg (src, "subtitle");
            doc.author = extract_cmd_arg (src, "author");
            doc.institute = extract_cmd_arg (src, "institute");
            doc.date = extract_cmd_arg (src, "date");

            int doc_start = src.index_of ("\\begin{document}");
            int doc_end = src.index_of ("\\end{document}");
            string body = (doc_start >= 0)
                ? src.substring (doc_start + "\\begin{document}".length,
                    (doc_end > doc_start) ? doc_end - (doc_start + "\\begin{document}".length) : -1)
                : src;

            string current_section = "";
            int pos = 0;
            while (pos < body.length) {
                int sec_idx = body.index_of ("\\section", pos);
                int frm_idx = body.index_of ("\\begin{frame}", pos);
                if (frm_idx < 0) break;

                if (sec_idx >= 0 && sec_idx < frm_idx) {
                    string sec_val = extract_cmd_arg (body.substring (sec_idx, frm_idx - sec_idx), "section");
                    if (sec_val.length > 0) current_section = sec_val;
                    pos = sec_idx + "\\section".length;
                    continue;
                }

                int end_frm = body.index_of ("\\end{frame}", frm_idx);
                if (end_frm < 0) break;

                int inner_start = frm_idx + "\\begin{frame}".length;
                var frame = new BeamerFrame ();
                frame.section = current_section;

                int p = skip_ws (body, inner_start);
                if (p < end_frm && body[p] == '[') {
                    string opts;
                    int next = read_delimited (body, p, '[', ']', out opts);
                    if (next >= 0 && next <= end_frm) {
                        if (opts.contains ("plain")) frame.is_plain = true;
                        p = skip_ws (body, next);
                    }
                }
                if (p < end_frm && body[p] == '{') {
                    string ftitle;
                    int next = read_delimited (body, p, '{', '}', out ftitle);
                    if (next >= 0 && next <= end_frm) {
                        frame.title = ftitle.strip ();
                        p = skip_ws (body, next);
                    }
                }
                if (p < end_frm && body[p] == '{') {
                    string fsub;
                    int next = read_delimited (body, p, '{', '}', out fsub);
                    if (next >= 0 && next <= end_frm) {
                        frame.subtitle = fsub.strip ();
                        p = skip_ws (body, next);
                    }
                }

                string frame_body = body.substring (p, end_frm - p);
                if (frame_body.contains ("\\titlepage") || frame_body.contains ("\\maketitle")) {
                    frame.is_title_page = true;
                }
                string ft = extract_cmd_arg (frame_body, "frametitle");
                if (ft.length > 0) frame.title = ft;
                string fst = extract_cmd_arg (frame_body, "framesubtitle");
                if (fst.length > 0) frame.subtitle = fst;

                parse_frame_elements (frame_body, frame.elements);
                doc.frames.add (frame);

                pos = end_frm + "\\end{frame}".length;
            }

            if (doc.frames.size == 0) {
                var fallback = new BeamerFrame ();
                fallback.is_title_page = true;
                if (doc.title.length == 0) {
                    doc.title = pres.title;
                }
                doc.frames.add (fallback);
            }

            return doc;
        }

        private static void parse_frame_elements (string body, Gee.ArrayList<BeamerElement> out_elems) {
            int pos = 0;
            int n = body.length;
            while (pos < n) {
                int next_env = find_next_token (body, pos);
                if (next_env < 0) {
                    add_paragraph_chunks (body.substring (pos), out_elems);
                    break;
                }
                if (next_env > pos) {
                    add_paragraph_chunks (body.substring (pos, next_env - pos), out_elems);
                }

                if (body.substring (next_env).has_prefix ("\\includegraphics")) {
                    int p = skip_ws (body, next_env + "\\includegraphics".length);
                    if (p < n && body[p] == '[') {
                        string dummy;
                        int after_opt = read_delimited (body, p, '[', ']', out dummy);
                        if (after_opt >= 0) p = skip_ws (body, after_opt);
                    }
                    string img_path;
                    int after_path = read_delimited (body, p, '{', '}', out img_path);
                    if (after_path >= 0) {
                        var el = new BeamerElement (BeamerElemKind.IMAGE);
                        el.image_path = img_path.strip ();
                        out_elems.add (el);
                        pos = after_path;
                        continue;
                    }
                }

                string[] envs = { "itemize", "enumerate", "block", "alertblock", "exampleblock", "equation", "figure", "columns", "column" };
                bool matched = false;
                foreach (string env in envs) {
                    string begin_tag = "\\begin{" + env + "}";
                    if (body.substring (next_env).has_prefix (begin_tag)) {
                        string end_tag = "\\end{" + env + "}";
                        int end_idx = body.index_of (end_tag, next_env + begin_tag.length);
                        if (end_idx < 0) break;

                        int inner_p = skip_ws (body, next_env + begin_tag.length);
                        if (env == "columns" || env == "column" || env == "figure") {
                            if (env == "columns" && inner_p < end_idx && body[inner_p] == '[') {
                                string d; int nx = read_delimited (body, inner_p, '[', ']', out d);
                                if (nx >= 0) inner_p = nx;
                            } else if (env == "column" && inner_p < end_idx && body[inner_p] == '{') {
                                string d; int nx = read_delimited (body, inner_p, '{', '}', out d);
                                if (nx >= 0) inner_p = nx;
                            }
                            parse_frame_elements (body.substring (inner_p, end_idx - inner_p), out_elems);
                        } else if (env == "itemize" || env == "enumerate") {
                            var el = new BeamerElement (env == "enumerate" ? BeamerElemKind.ENUM_LIST : BeamerElemKind.BULLET_LIST);
                            parse_list_items (body.substring (inner_p, end_idx - inner_p), el.items);
                            if (el.items.size > 0) out_elems.add (el);
                        } else if (env == "block" || env == "alertblock" || env == "exampleblock") {
                            string btitle = "";
                            if (inner_p < end_idx && body[inner_p] == '{') {
                                int nx = read_delimited (body, inner_p, '{', '}', out btitle);
                                if (nx >= 0) inner_p = nx;
                            }
                            var kind = (env == "alertblock") ? BeamerElemKind.ALERT_BLOCK
                                : (env == "exampleblock") ? BeamerElemKind.EXAMPLE_BLOCK
                                : BeamerElemKind.BLOCK;
                            var el = new BeamerElement (kind);
                            el.title = btitle.strip ();
                            el.text = body.substring (inner_p, end_idx - inner_p).strip ();
                            out_elems.add (el);
                        } else if (env == "equation") {
                            var el = new BeamerElement (BeamerElemKind.EQUATION);
                            el.text = body.substring (inner_p, end_idx - inner_p).strip ();
                            out_elems.add (el);
                        }

                        pos = end_idx + end_tag.length;
                        matched = true;
                        break;
                    }
                }
                if (!matched) {
                    pos = next_env + 1;
                }
            }
        }

        private static int find_next_token (string body, int start) {
            string[] tokens = {
                "\\begin{itemize}", "\\begin{enumerate}", "\\begin{block}",
                "\\begin{alertblock}", "\\begin{exampleblock}", "\\begin{equation}",
                "\\begin{figure}", "\\begin{columns}", "\\begin{column}",
                "\\includegraphics"
            };
            int best = -1;
            foreach (string tok in tokens) {
                int idx = body.index_of (tok, start);
                if (idx >= 0 && (best < 0 || idx < best)) {
                    best = idx;
                }
            }
            return best;
        }

        private static void parse_list_items (string content, Gee.ArrayList<string> items) {
            int pos = 0;
            while (true) {
                int idx = content.index_of ("\\item", pos);
                if (idx < 0) break;
                int item_start = idx + "\\item".length;
                int p = skip_ws (content, item_start);
                if (p < content.length && content[p] == '[') {
                    string opt;
                    int nx = read_delimited (content, p, '[', ']', out opt);
                    if (nx >= 0) p = nx;
                }
                int next_item = content.index_of ("\\item", p);
                string raw = (next_item >= 0)
                    ? content.substring (p, next_item - p)
                    : content.substring (p);
                string clean = raw.strip ();
                if (clean.length > 0) items.add (clean);
                if (next_item < 0) break;
                pos = next_item;
            }
        }

        private static void add_paragraph_chunks (string raw, Gee.ArrayList<BeamerElement> out_elems) {
            string cleaned = strip_frame_meta_commands (raw);
            string[] blocks = cleaned.split ("\n\n");
            foreach (string blk in blocks) {
                string t = blk.strip ();
                if (t.length == 0) continue;
                var el = new BeamerElement (BeamerElemKind.PARAGRAPH);
                el.text = t;
                out_elems.add (el);
            }
        }

        private static string strip_frame_meta_commands (string s) {
            string res = s;
            string[] cmds = { "frametitle", "framesubtitle" };
            foreach (string cmd in cmds) {
                string needle = "\\" + cmd;
                int idx = 0;
                while ((idx = res.index_of (needle, idx)) >= 0) {
                    int p = skip_ws (res, idx + needle.length);
                    string dummy;
                    int next = read_delimited (res, p, '{', '}', out dummy);
                    if (next >= 0) {
                        res = res.substring (0, idx) + res.substring (next);
                    } else {
                        idx += needle.length;
                    }
                }
            }
            res = res.replace ("\\titlepage", "").replace ("\\maketitle", "");
            return res;
        }

        private static void set_hex_color (Cairo.Context cr, string hex, double alpha = 1.0) {
            var rgba = Gdk.RGBA ();
            if (!rgba.parse (hex)) {
                rgba.parse ("#1A202C");
            }
            cr.set_source_rgba (rgba.red, rgba.green, rgba.blue, alpha);
        }

        private static void draw_rounded_rect (Cairo.Context cr, double x, double y, double w, double h, double r) {
            double rad = double.min (r, double.min (w / 2.0, h / 2.0));
            cr.new_sub_path ();
            cr.arc (x + w - rad, y + rad, rad, -Math.PI / 2.0, 0);
            cr.arc (x + w - rad, y + h - rad, rad, 0, Math.PI / 2.0);
            cr.arc (x + rad, y + h - rad, rad, Math.PI / 2.0, Math.PI);
            cr.arc (x + rad, y + rad, rad, Math.PI, 3.0 * Math.PI / 2.0);
            cr.close_path ();
        }

        private static double draw_pango_text (
            Cairo.Context cr,
            string markup,
            string font_family,
            double size_pt,
            double x,
            double y,
            double max_w,
            Pango.Alignment align,
            string color_hex
        ) {
            var layout = Pango.cairo_create_layout (cr);
            var desc = new Pango.FontDescription ();
            desc.set_family (font_family);
            desc.set_absolute_size (size_pt * Pango.SCALE);
            layout.set_font_description (desc);
            layout.set_width ((int) (max_w * Pango.SCALE));
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            layout.set_alignment (align);
            layout.set_markup (markup, -1);

            set_hex_color (cr, color_hex);
            cr.move_to (x, y);
            Pango.cairo_show_layout (cr, layout);

            int pw, ph;
            layout.get_pixel_size (out pw, out ph);
            return (double) ph;
        }

        private static AssetEntry? find_asset_for_path (AssetStore assets, string raw_path) {
            string base_name = Path.get_basename (raw_path);
            foreach (var entry in assets.list_all ()) {
                if (entry.filename == raw_path || entry.filename == base_name || ("assets/" + entry.filename) == raw_path) {
                    return entry;
                }
            }
            return null;
        }

        private static void render_beamer_frame (
            Cairo.Context cr,
            BeamerDoc doc,
            BeamerFrame frame,
            int page_num,
            int total_pages,
            double page_w,
            double page_h,
            ThemePreset theme,
            AssetStore assets
        ) {
            // Slide background
            set_hex_color (cr, theme.bg);
            cr.rectangle (0, 0, page_w, page_h);
            cr.fill ();

            double margin_x = 72.0;
            double content_w = page_w - 2.0 * margin_x;

            if (frame.is_title_page) {
                // Accent top bar
                set_hex_color (cr, theme.accent);
                cr.rectangle (0, 0, page_w, 12.0);
                cr.fill ();

                double y = page_h * 0.28;
                string title_str = doc.title.length > 0 ? doc.title : (frame.title.length > 0 ? frame.title : "Presentation");
                double th = draw_pango_text (cr, "<b>" + tex_inline_to_pango (title_str) + "</b>",
                    theme.font_heading, 44.0, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg);
                y += th + 16.0;

                if (doc.subtitle.length > 0) {
                    double sh = draw_pango_text (cr, tex_inline_to_pango (doc.subtitle),
                        theme.font_body, 24.0, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg_muted);
                    y += sh + 28.0;
                } else {
                    y += 16.0;
                }

                // Accent divider
                set_hex_color (cr, theme.accent);
                cr.rectangle ((page_w - 140.0) / 2.0, y, 140.0, 4.0);
                cr.fill ();
                y += 28.0;

                if (doc.author.length > 0) {
                    double ah = draw_pango_text (cr, tex_inline_to_pango (doc.author),
                        theme.font_body, 20.0, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg);
                    y += ah + 8.0;
                }
                if (doc.institute.length > 0) {
                    double ih = draw_pango_text (cr, tex_inline_to_pango (doc.institute),
                        theme.font_body, 16.0, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg_muted);
                    y += ih + 8.0;
                }
                if (doc.date.length > 0) {
                    draw_pango_text (cr, tex_inline_to_pango (doc.date),
                        theme.font_body, 15.0, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg_muted);
                }
                return;
            }

            double cursor_y = 44.0;
            if (!frame.is_plain) {
                // Header accent stripe
                set_hex_color (cr, theme.accent);
                cr.rectangle (0, 0, page_w, 8.0);
                cr.fill ();

                if (frame.section.length > 0) {
                    double sh = draw_pango_text (cr, tex_inline_to_pango (frame.section).up (),
                        theme.font_body, 12.0, margin_x, 22.0, content_w, Pango.Alignment.LEFT, theme.accent);
                    cursor_y = 22.0 + sh + 8.0;
                }
            }

            if (frame.title.length > 0) {
                double th = draw_pango_text (cr, "<b>" + tex_inline_to_pango (frame.title) + "</b>",
                    theme.font_heading, 32.0, margin_x, cursor_y, content_w, Pango.Alignment.LEFT, theme.fg);
                cursor_y += th + 6.0;
            }
            if (frame.subtitle.length > 0) {
                double sth = draw_pango_text (cr, tex_inline_to_pango (frame.subtitle),
                    theme.font_body, 18.0, margin_x, cursor_y, content_w, Pango.Alignment.LEFT, theme.fg_muted);
                cursor_y += sth + 12.0;
            }

            if (frame.title.length > 0 || frame.subtitle.length > 0) {
                set_hex_color (cr, theme.accent, 0.35);
                cr.rectangle (margin_x, cursor_y, content_w, 2.0);
                cr.fill ();
                cursor_y += 22.0;
            }

            double max_y = page_h - 60.0;
            foreach (var el in frame.elements) {
                if (cursor_y >= max_y) break;

                if (el.kind == BeamerElemKind.PARAGRAPH) {
                    string mk = tex_inline_to_pango (el.text);
                    if (mk.length > 0) {
                        double h = draw_pango_text (cr, mk, theme.font_body, 20.0,
                            margin_x, cursor_y, content_w, Pango.Alignment.LEFT, theme.fg);
                        cursor_y += h + 14.0;
                    }
                } else if (el.kind == BeamerElemKind.EQUATION) {
                    string eq = GLib.Markup.escape_text (el.text);
                    double h = draw_pango_text (cr, "<tt>" + eq + "</tt>", theme.font_body, 20.0,
                        margin_x, cursor_y, content_w, Pango.Alignment.CENTER, theme.accent);
                    cursor_y += h + 16.0;
                } else if (el.kind == BeamerElemKind.BULLET_LIST || el.kind == BeamerElemKind.ENUM_LIST) {
                    for (int idx = 0; idx < el.items.size && cursor_y < max_y; idx++) {
                        string prefix = (el.kind == BeamerElemKind.ENUM_LIST)
                            ? "%d. ".printf (idx + 1)
                            : "•  ";
                        draw_pango_text (cr, "<b>" + GLib.Markup.escape_text (prefix) + "</b>",
                            theme.font_body, 20.0, margin_x + 12.0, cursor_y, 36.0, Pango.Alignment.LEFT, theme.accent);
                        double h = draw_pango_text (cr, tex_inline_to_pango (el.items[idx]),
                            theme.font_body, 20.0, margin_x + 48.0, cursor_y, content_w - 48.0, Pango.Alignment.LEFT, theme.fg);
                        cursor_y += h + 10.0;
                    }
                    cursor_y += 6.0;
                } else if (el.kind == BeamerElemKind.BLOCK || el.kind == BeamerElemKind.ALERT_BLOCK || el.kind == BeamerElemKind.EXAMPLE_BLOCK) {
                    string bar_color = (el.kind == BeamerElemKind.ALERT_BLOCK) ? "#E01B24"
                        : (el.kind == BeamerElemKind.EXAMPLE_BLOCK) ? "#2EC27E"
                        : theme.accent;
                    double pad = 16.0;
                    double body_h = 0.0;
                    string body_mk = tex_inline_to_pango (el.text);
                    if (body_mk.length > 0) {
                        var tmp_layout = Pango.cairo_create_layout (cr);
                        var desc = new Pango.FontDescription ();
                        desc.set_family (theme.font_body);
                        desc.set_absolute_size (18.0 * Pango.SCALE);
                        tmp_layout.set_font_description (desc);
                        tmp_layout.set_width ((int) ((content_w - 2 * pad) * Pango.SCALE));
                        tmp_layout.set_wrap (Pango.WrapMode.WORD_CHAR);
                        tmp_layout.set_markup (body_mk, -1);
                        int pw, ph;
                        tmp_layout.get_pixel_size (out pw, out ph);
                        body_h = (double) ph;
                    }
                    double header_h = (el.title.length > 0) ? 38.0 : 0.0;
                    double box_h = header_h + body_h + 2.0 * pad;

                    draw_rounded_rect (cr, margin_x, cursor_y, content_w, box_h, 8.0);
                    set_hex_color (cr, theme.surface);
                    cr.fill ();

                    if (header_h > 0.0) {
                        draw_rounded_rect (cr, margin_x, cursor_y, content_w, header_h, 8.0);
                        set_hex_color (cr, bar_color);
                        cr.fill ();
                        draw_pango_text (cr, "<b>" + tex_inline_to_pango (el.title) + "</b>",
                            theme.font_heading, 17.0, margin_x + pad, cursor_y + 9.0, content_w - 2 * pad,
                            Pango.Alignment.LEFT, theme.accent_fg);
                    }
                    if (body_mk.length > 0) {
                        draw_pango_text (cr, body_mk, theme.font_body, 18.0,
                            margin_x + pad, cursor_y + header_h + pad, content_w - 2 * pad,
                            Pango.Alignment.LEFT, theme.fg);
                    }
                    cursor_y += box_h + 14.0;
                } else if (el.kind == BeamerElemKind.IMAGE) {
                    var asset = find_asset_for_path (assets, el.image_path);
                    if (asset != null) {
                        try {
                            var stream = new GLib.MemoryInputStream.from_bytes (asset.data);
                            var pixbuf = new Gdk.Pixbuf.from_stream (stream);
                            double avail_h = double.max (100.0, max_y - cursor_y - 16.0);
                            double scale = double.min (content_w / pixbuf.width, avail_h / pixbuf.height);
                            scale = double.min (scale, 1.0);
                            double dw = pixbuf.width * scale;
                            double dh = pixbuf.height * scale;
                            double dx = margin_x + (content_w - dw) / 2.0;

                            cr.save ();
                            cr.translate (dx, cursor_y);
                            cr.scale (scale, scale);
                            Gdk.cairo_set_source_pixbuf (cr, pixbuf, 0, 0);
                            cr.paint ();
                            cr.restore ();
                            cursor_y += dh + 14.0;
                        } catch (GLib.Error e) {
                            // Ignore unreadable image
                        }
                    }
                }
            }

            if (!frame.is_plain) {
                // Footer bar
                set_hex_color (cr, theme.surface);
                cr.rectangle (0, page_h - 34.0, page_w, 34.0);
                cr.fill ();

                string left_foot = doc.author.length > 0 ? doc.author : doc.title;
                if (left_foot.length > 0) {
                    draw_pango_text (cr, tex_inline_to_pango (left_foot), theme.font_body, 12.0,
                        margin_x, page_h - 24.0, content_w * 0.7, Pango.Alignment.LEFT, theme.fg_muted);
                }
                draw_pango_text (cr, "%d / %d".printf (page_num, total_pages), theme.font_body, 12.0,
                    margin_x, page_h - 24.0, content_w, Pango.Alignment.RIGHT, theme.fg_muted);
            }
        }

        public void cleanup () {
            if (workdir != null && FileUtils.test (workdir, FileTest.IS_DIR)) {
                remove_dir_recursive (workdir);
                workdir = null;
            }
        }

        private static void remove_dir_recursive (string path) {
            try {
                var dir = GLib.Dir.open (path, 0);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    string child = Path.build_filename (path, name);
                    if (FileUtils.test (child, FileTest.IS_DIR)) {
                        remove_dir_recursive (child);
                    } else {
                        FileUtils.unlink (child);
                    }
                }
            } catch (GLib.FileError e) {
                // ignore
            }
            DirUtils.remove (path);
        }

        ~BeamerCompiler () {
            cleanup ();
        }
    }
}
