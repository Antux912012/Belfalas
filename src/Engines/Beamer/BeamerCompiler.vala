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

        public static string? find_tool (string name) {
            string? in_path = GLib.Environment.find_program_in_path (name);
            if (in_path != null && FileUtils.test (in_path, FileTest.IS_EXECUTABLE)) {
                return in_path;
            }
            string[] extra_paths = {
                "/app/texlive/bin/x86_64-linux/" + name,
                "/app/texlive/bin/aarch64-linux/" + name
            };
            foreach (string candidate in extra_paths) {
                if (FileUtils.test (candidate, FileTest.IS_EXECUTABLE)) {
                    return candidate;
                }
            }
            return null;
        }

        public static string? find_pdflatex () {
            return find_tool ("pdflatex");
        }

        public static string? find_engine (string engine_name) {
            switch (engine_name.strip ().down ()) {
                case "xelatex": return find_tool ("xelatex");
                case "lualatex": return find_tool ("lualatex");
                default: return find_tool ("pdflatex");
            }
        }

        public static string? find_biber () {
            return find_tool ("biber");
        }

        public static string? find_bibtex () {
            return find_tool ("bibtex");
        }

        /**
         * Updates a LaTeX Beamer `\use<cmd>{...}` declaration in-place, or appends it
         * right after `\documentclass[...]{beamer}` if missing.
         */
        public static string patch_use_command (string tex, string cmd_name, string value) {
            string trimmed = value.strip ();
            if (trimmed.length == 0) {
                return tex;
            }
            string needle = "\\" + cmd_name + "{";
            int idx = tex.index_of (needle);
            if (idx >= 0) {
                int end = tex.index_of_char ('}', idx + needle.length);
                if (end > idx) {
                    return tex.substring (0, idx) + needle + trimmed + "}" + tex.substring (end + 1);
                }
            }
            int dc_idx = tex.index_of ("\\documentclass");
            if (dc_idx >= 0) {
                int nl = tex.index_of_char ('\n', dc_idx);
                if (nl >= 0) {
                    return tex.substring (0, nl + 1) + needle + trimmed + "}\n" + tex.substring (nl + 1);
                }
            }
            return needle + trimmed + "}\n" + tex;
        }

        /**
         * Removes auxiliary LaTeX build artifacts in a working directory for Clean & Rebuild.
         */
        public static void clean_aux_files (string dir_path) {
            string[] exts = { ".aux", ".log", ".nav", ".out", ".snm", ".toc", ".vrb", ".bbl", ".bcf", ".blg", ".run.xml", ".fls", ".fdb_latexmk" };
            try {
                var dir = Dir.open (dir_path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    foreach (string ext in exts) {
                        if (name.has_suffix (ext)) {
                            FileUtils.unlink (Path.build_filename (dir_path, name));
                            break;
                        }
                    }
                }
            } catch (FileError e) {}
        }

        public static string build_bib_file (Presentation pres) {
            if (pres.beamer_deck != null && pres.beamer_deck.bib_source.strip () != "") {
                return pres.beamer_deck.bib_source;
            }
            if (pres.bibliography.size == 0) {
                return "";
            }
            var sb = new StringBuilder ();
            foreach (var entry in pres.bibliography) {
                if (entry.key.strip () == "") continue;
                sb.append (entry.to_bibtex ());
                sb.append_c ('\n');
            }
            return sb.str;
        }

        public static string prepare_tex_source (string raw_tex, bool handout_mode) {
            if (!handout_mode) {
                return raw_tex;
            }
            int dc_idx = raw_tex.index_of ("\\documentclass");
            if (dc_idx < 0) {
                return raw_tex;
            }
            int p = skip_ws (raw_tex, dc_idx + "\\documentclass".length);
            var sb = new StringBuilder ();
            sb.append (raw_tex.substring (0, p));

            if (p < raw_tex.length && raw_tex[p] == '[') {
                string opts;
                int after_opts = read_delimited (raw_tex, p, '[', ']', out opts);
                if (after_opts >= 0) {
                    bool has_handout = false;
                    foreach (string part in opts.split (",")) {
                        if (part.strip () == "handout") {
                            has_handout = true;
                            break;
                        }
                    }
                    if (has_handout) {
                        sb.append (raw_tex.substring (p, after_opts - p));
                    } else if (opts.strip ().length > 0) {
                        sb.append ("[handout,").append (opts).append_c (']');
                    } else {
                        sb.append ("[handout]");
                    }
                    p = after_opts;
                }
            } else {
                sb.append ("[handout]");
            }

            int after_ws = skip_ws (raw_tex, p);
            sb.append (raw_tex.substring (p, after_ws - p));
            p = after_ws;

            if (p < raw_tex.length && raw_tex[p] == '{') {
                string cls_name;
                int after_cls = read_delimited (raw_tex, p, '{', '}', out cls_name);
                if (after_cls >= 0) {
                    sb.append (raw_tex.substring (p, after_cls - p));
                    p = after_cls;
                }
            }

            if (!raw_tex.contains ("\\pgfpagesuselayout")) {
                sb.append ("\n\\usepackage{pgfpages}\n\\pgfpagesuselayout{2 on 1}[a4paper,border shrink=5mm]\n\\setbeameroption{show notes on second screen=bottom}");
            }
            sb.append (raw_tex.substring (p));
            return sb.str;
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
            string[] stale_files = {
                "main.aux", "main.bcf", "main.bbl", "main.blg",
                "main.log", "main.pdf", "main.nav", "main.snm",
                "main.toc", "main.out", "references.bib"
            };
            foreach (string fname in stale_files) {
                string fpath = Path.build_filename (dir, fname);
                if (FileUtils.test (fpath, FileTest.EXISTS)) {
                    FileUtils.unlink (fpath);
                }
            }

            string texmf_cnf = """openin_any = p
openout_any = p
shell_escape = f
max_print_line = 1000
""";
            FileUtils.set_contents (Path.build_filename (dir, "texmf.cnf"), texmf_cnf);

            var deck = pres.beamer_deck ?? new BeamerDeckModel ();
            string theme_id = (deck.theme_id != null && deck.theme_id.length > 0)
                ? deck.theme_id
                : pres.theme_id;
            var theme = ThemePreset.get_by_id (theme_id);
            string theme_tex = ThemeProjector.build_beamer_theme_tex (theme);
            FileUtils.set_contents (Path.build_filename (dir, "belfalas-theme.tex"), theme_tex);

            string tex_to_write = prepare_tex_source (deck.tex_source, deck.handout_mode);
            FileUtils.set_contents (Path.build_filename (dir, "main.tex"), tex_to_write);

            string bib_content = build_bib_file (pres);
            if (bib_content.strip () != "") {
                FileUtils.set_contents (Path.build_filename (dir, "references.bib"), bib_content);
            }

            string assets_dir = Path.build_filename (dir, "assets");
            if (FileUtils.test (assets_dir, FileTest.IS_DIR)) {
                try {
                    var asset_dir_iter = GLib.Dir.open (assets_dir);
                    string? old_name;
                    while ((old_name = asset_dir_iter.read_name ()) != null) {
                        string old_path = Path.build_filename (assets_dir, old_name);
                        if (FileUtils.test (old_path, FileTest.IS_REGULAR)) {
                            FileUtils.unlink (old_path);
                        }
                    }
                } catch (GLib.Error e) {}
            }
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

        private string[] build_tool_argv (string tool_path, string target_arg) {
            string? prlimit_path = GLib.Environment.find_program_in_path ("prlimit");
            var args = new Gee.ArrayList<string> ();
            if (prlimit_path != null) {
                args.add (prlimit_path);
                args.add ("--as=1073741824");
                args.add ("--fsize=104857600");
                args.add ("--cpu=30");
            }
            args.add (tool_path);
            args.add (target_arg);
            return args.to_array ();
        }

        private static string? detect_bib_tool (string dir, string tex_source) {
            string bcf_path = Path.build_filename (dir, "main.bcf");
            if (FileUtils.test (bcf_path, FileTest.IS_REGULAR)) {
                return find_biber ();
            }
            string aux_path = Path.build_filename (dir, "main.aux");
            bool has_bib_cmd = tex_source.contains ("\\bibliography") || tex_source.contains ("\\addbibresource");
            if (FileUtils.test (aux_path, FileTest.IS_REGULAR)) {
                try {
                    string aux_text;
                    FileUtils.get_contents (aux_path, out aux_text);
                    if (aux_text.contains ("\\bibdata") || (has_bib_cmd && aux_text.contains ("\\citation"))) {
                        return find_bibtex ();
                    }
                } catch (GLib.Error e) {}
            }
            return null;
        }

        private static bool needs_second_pass (string log_text) {
            return log_text.contains ("Rerun to get")
                || log_text.contains ("Label(s) may have changed")
                || log_text.contains ("Citation") && log_text.contains ("undefined");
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

        private async bool run_subprocess_async (
            GLib.SubprocessLauncher launcher,
            string[] argv,
            GLib.Cancellable? cancellable,
            out string stdout_text
        ) throws GLib.Error {
            var proc = launcher.spawnv (argv);
            string buf = "";
            try {
                yield proc.communicate_utf8_async (null, cancellable, out buf, null);
            } catch (GLib.Error e) {
                proc.force_exit ();
                throw e;
            }
            stdout_text = buf ?? "";
            return proc.get_successful ();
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

                string stdout_buf;
                bool ok = yield run_subprocess_async (launcher, argv, cancellable, out stdout_buf);

                string tex_src = (pres.beamer_deck != null) ? pres.beamer_deck.tex_source : "";
                string? bib_tool = ok ? detect_bib_tool (dir, tex_src) : null;
                if (bib_tool != null) {
                    string bib_out;
                    yield run_subprocess_async (launcher, build_tool_argv (bib_tool, "main"), cancellable, out bib_out);

                    string stdout_buf2;
                    ok = yield run_subprocess_async (launcher, argv, cancellable, out stdout_buf2);
                    if (stdout_buf2.length > 0) stdout_buf = stdout_buf2;

                    if (ok) {
                        string stdout_buf3;
                        ok = yield run_subprocess_async (launcher, argv, cancellable, out stdout_buf3);
                        if (stdout_buf3.length > 0) stdout_buf = stdout_buf3;
                    }
                } else {
                    string log_check = stdout_buf ?? "";
                    string log_path = Path.build_filename (dir, "main.log");
                    if (FileUtils.test (log_path, FileTest.IS_REGULAR)) {
                        try {
                            FileUtils.get_contents (log_path, out log_check);
                        } catch (GLib.Error e) {}
                    }

                    if (ok && needs_second_pass (log_check)) {
                        string stdout_buf2;
                        ok = yield run_subprocess_async (launcher, argv, cancellable, out stdout_buf2);
                        if (stdout_buf2.length > 0) stdout_buf = stdout_buf2;
                    }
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

                string tex_src = (pres.beamer_deck != null) ? pres.beamer_deck.tex_source : "";
                string? bib_tool = ok ? detect_bib_tool (dir, tex_src) : null;
                if (bib_tool != null) {
                    var bib_proc = launcher.spawnv (build_tool_argv (bib_tool, "main"));
                    string bib_out;
                    bib_proc.communicate_utf8 (null, null, out bib_out, null);

                    var proc2 = launcher.spawnv (argv);
                    string stdout_buf2;
                    proc2.communicate_utf8 (null, null, out stdout_buf2, null);
                    ok = proc2.get_successful ();
                    stdout_buf = stdout_buf2 ?? stdout_buf;

                    if (ok) {
                        var proc3 = launcher.spawnv (argv);
                        string stdout_buf3;
                        proc3.communicate_utf8 (null, null, out stdout_buf3, null);
                        ok = proc3.get_successful ();
                        stdout_buf = stdout_buf3 ?? stdout_buf;
                    }
                } else {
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
            if (deck.font_size_pt > 0) {
                doc.font_size_pt = deck.font_size_pt;
            }
            if (deck.beamer_theme != null && deck.beamer_theme.length > 0 && deck.beamer_theme != "default") {
                doc.beamer_theme = deck.beamer_theme;
            }
            if (deck.color_theme != null && deck.color_theme.length > 0 && deck.color_theme != "default") {
                doc.color_theme = deck.color_theme;
            }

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
            EQUATION,
            COLUMNS,
            COLUMN,
            TABLE,
            VERBATIM
        }

        private class BeamerListItem : GLib.Object {
            public string text { get; set; default = ""; }
            public int level { get; set; default = 0; }
            public bool is_enum { get; set; default = false; }
            public int index { get; set; default = 1; }

            public BeamerListItem (string text, int level, bool is_enum, int index) {
                this.text = text;
                this.level = level;
                this.is_enum = is_enum;
                this.index = index;
            }
        }

        private class BeamerElement : GLib.Object {
            public BeamerElemKind kind { get; set; }
            public string title { get; set; default = ""; }
            public string text { get; set; default = ""; }
            public string image_path { get; set; default = ""; }
            public double width_frac { get; set; default = 0.0; }
            public Gee.ArrayList<string> items { get; owned set; }
            public Gee.ArrayList<BeamerListItem> list_items { get; owned set; }
            public Gee.ArrayList<BeamerElement> children { get; owned set; }
            public Gee.ArrayList<Gee.ArrayList<string>> table_rows { get; owned set; }

            public BeamerElement (BeamerElemKind kind) {
                this.kind = kind;
                this.items = new Gee.ArrayList<string> ();
                this.list_items = new Gee.ArrayList<BeamerListItem> ();
                this.children = new Gee.ArrayList<BeamerElement> ();
                this.table_rows = new Gee.ArrayList<Gee.ArrayList<string>> ();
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
            public int font_size_pt { get; set; default = 11; }
            public string beamer_theme { get; set; default = "default"; }
            public string color_theme { get; set; default = "default"; }
            public Gee.ArrayList<BeamerFrame> frames { get; owned set; }

            public BeamerDoc () {
                this.frames = new Gee.ArrayList<BeamerFrame> ();
            }
        }

        private static string strip_tex_comments (string src) {
            var sb = new StringBuilder ();
            string[] lines = src.split ("\n");
            string? verbatim_end = null;
            string[] verb_envs = { "verbatim", "verbatim*", "lstlisting", "minted" };

            foreach (string line in lines) {
                if (verbatim_end != null) {
                    sb.append (line);
                    sb.append_c ('\n');
                    if (line.contains (verbatim_end)) {
                        verbatim_end = null;
                    }
                    continue;
                }

                string? opened_end = null;
                foreach (string env in verb_envs) {
                    string btag = "\\begin{" + env + "}";
                    string etag = "\\end{" + env + "}";
                    int bidx = line.index_of (btag);
                    if (bidx >= 0) {
                        int eidx = line.index_of (etag, bidx + btag.length);
                        if (eidx < 0) {
                            opened_end = etag;
                        } else {
                            // Closed on the same line: preserve whole line
                            opened_end = "";
                        }
                        break;
                    }
                }

                if (opened_end != null) {
                    sb.append (line);
                    sb.append_c ('\n');
                    if (opened_end.length > 0) {
                        verbatim_end = opened_end;
                    }
                    continue;
                }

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

        private static string? lookup_tex_symbol (string cmd) {
            switch (cmd) {
                // Greek lowercase
                case "alpha": return "α";
                case "beta": return "β";
                case "gamma": return "γ";
                case "delta": return "δ";
                case "epsilon":
                case "varepsilon": return "ε";
                case "zeta": return "ζ";
                case "eta": return "η";
                case "theta": return "θ";
                case "vartheta": return "ϑ";
                case "iota": return "ι";
                case "kappa": return "κ";
                case "lambda": return "λ";
                case "mu": return "μ";
                case "nu": return "ν";
                case "xi": return "ξ";
                case "pi": return "π";
                case "varpi": return "ϖ";
                case "rho": return "ρ";
                case "varrho": return "ϱ";
                case "sigma": return "σ";
                case "varsigma": return "ς";
                case "tau": return "τ";
                case "upsilon": return "υ";
                case "phi": return "φ";
                case "varphi": return "ϕ";
                case "chi": return "χ";
                case "psi": return "ψ";
                case "omega": return "ω";
                // Greek uppercase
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
                // Operators & relations
                case "pm": return "±";
                case "mp": return "∓";
                case "times": return "×";
                case "div": return "÷";
                case "cdot": return "·";
                case "ast": return "∗";
                case "star": return "⋆";
                case "circ": return "∘";
                case "bullet":
                case "textbullet": return "•";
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
                case "ll": return "≪";
                case "gg": return "≫";
                // Arrows
                case "rightarrow":
                case "to":
                case "textrightarrow": return "→";
                case "leftarrow":
                case "gets":
                case "textleftarrow": return "←";
                case "leftrightarrow": return "↔";
                case "Rightarrow": return "⇒";
                case "Leftarrow": return "⇐";
                case "Leftrightarrow":
                case "iff": return "⇔";
                case "implies": return "⟹";
                case "mapsto": return "↦";
                case "uparrow": return "↑";
                case "downarrow": return "↓";
                // Sets, logic & calculus
                case "infty": return "∞";
                case "partial": return "∂";
                case "nabla": return "∇";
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
                case "sum": return "∑";
                case "prod": return "∏";
                case "int": return "∫";
                case "iint": return "∬";
                case "oint": return "∮";
                case "land":
                case "wedge": return "∧";
                case "lor":
                case "vee": return "∨";
                case "lnot":
                case "neg": return "¬";
                case "therefore": return "∴";
                case "because": return "∵";
                case "dots":
                case "ldots":
                case "textellipsis": return "…";
                case "cdots": return "⋯";
                case "vdots": return "⋮";
                case "ddots": return "⋱";
                case "langle": return "⟨";
                case "rangle": return "⟩";
                case "lceil": return "⌈";
                case "rceil": return "⌉";
                case "lfloor": return "⌊";
                case "rfloor": return "⌋";
                case "checkmark": return "✓";
                case "degree":
                case "textdegree": return "°";
                case "euro":
                case "texteuro": return "€";
                default: return null;
            }
        }

        private static bool is_math_func (string cmd) {
            switch (cmd) {
                case "sin": case "cos": case "tan": case "cot": case "sec": case "csc":
                case "arcsin": case "arccos": case "arctan": case "sinh": case "cosh": case "tanh":
                case "log": case "ln": case "lg": case "exp": case "lim": case "limsup": case "liminf":
                case "max": case "min": case "sup": case "inf": case "arg": case "det": case "dim":
                case "ker": case "gcd": case "Pr": case "mod": case "bmod": case "pmod":
                    return true;
                default:
                    return false;
            }
        }

        private static int find_unescaped_char (string s, int start, char target) {
            for (int i = start; i < s.length; i++) {
                if (s[i] == target && (i == 0 || s[i - 1] != '\\')) {
                    return i;
                }
            }
            return -1;
        }

        private static int read_math_atom (string raw, int pos, out string atom) {
            atom = "";
            int p = skip_ws (raw, pos);
            if (p >= raw.length) return p;
            if (raw[p] == '{') {
                int next = read_delimited (raw, p, '{', '}', out atom);
                if (next >= 0) return next;
            }
            if (raw[p] == '\\') {
                int j = p + 1;
                while (j < raw.length && raw[j].isalpha ()) j++;
                if (j > p + 1) {
                    atom = raw.substring (p, j - p);
                    return j;
                }
            }
            int next_i = p;
            unichar uc;
            if (raw.get_next_char (ref next_i, out uc)) {
                atom = uc.to_string ();
                return next_i;
            }
            return p + 1;
        }

        private static string tex_math_to_pango (string raw) {
            var sb = new StringBuilder ();
            int i = 0;
            int n = raw.length;
            while (i < n) {
                unichar uc;
                if (!raw.get_next_char (ref i, out uc)) break;

                if (uc == (unichar) '^' || uc == (unichar) '_') {
                    string atom;
                    i = read_math_atom (raw, i, out atom);
                    string tag = (uc == (unichar) '^') ? "sup" : "sub";
                    sb.append_printf ("<%s>%s</%s>", tag, tex_math_to_pango (atom), tag);
                    continue;
                }

                if (uc == (unichar) '&') {
                    sb.append ("  ");
                    continue;
                }

                if (uc == (unichar) '\\') {
                    int after_nxt = i;
                    unichar nxt = 0;
                    if (i < n && !raw[i].isalpha () && raw.get_next_char (ref after_nxt, out nxt)) {
                        if (nxt == (unichar) '\\') {
                            sb.append_c ('\n');
                            i = after_nxt;
                            if (i < n && raw[i] == '[') {
                                string skip_opt;
                                int after_opt = read_delimited (raw, i, '[', ']', out skip_opt);
                                if (after_opt >= 0) i = after_opt;
                            }
                            continue;
                        }
                        if (nxt == (unichar) ',' || nxt == (unichar) ';' || nxt == (unichar) ':' || nxt == (unichar) ' ') {
                            sb.append_c (' ');
                            i = after_nxt;
                            continue;
                        }
                        if (nxt == (unichar) '!') {
                            i = after_nxt;
                            continue;
                        }
                        if (nxt == (unichar) '{' || nxt == (unichar) '}' || nxt == (unichar) '%'
                            || nxt == (unichar) '$' || nxt == (unichar) '&' || nxt == (unichar) '#'
                            || nxt == (unichar) '_') {
                            sb.append (GLib.Markup.escape_text (nxt.to_string ()));
                            i = after_nxt;
                            continue;
                        }
                        i = after_nxt;
                        continue;
                    }

                    int j = i;
                    while (j < n && raw[j].isalpha ()) j++;
                    string cmd = raw.substring (i, j - i);

                    if (cmd == "frac" || cmd == "dfrac" || cmd == "tfrac") {
                        string num_str, den_str;
                        int p1 = read_math_atom (raw, j, out num_str);
                        int p2 = read_math_atom (raw, p1, out den_str);
                        string num_p = tex_math_to_pango (num_str);
                        string den_p = tex_math_to_pango (den_str);
                        bool wrap_n = num_str.contains (" ") || num_str.contains ("+") || num_str.contains ("-");
                        bool wrap_d = den_str.contains (" ") || den_str.contains ("+") || den_str.contains ("-");
                        sb.append (wrap_n ? "(" + num_p + ")" : num_p);
                        sb.append_c ('/');
                        sb.append (wrap_d ? "(" + den_p + ")" : den_p);
                        i = p2;
                        continue;
                    } else if (cmd == "sqrt") {
                        int p = skip_ws (raw, j);
                        if (p < n && raw[p] == '[') {
                            string root_n;
                            int nx = read_delimited (raw, p, '[', ']', out root_n);
                            if (nx >= 0) {
                                sb.append_printf ("<sup>%s</sup>", tex_math_to_pango (root_n));
                                p = nx;
                            }
                        }
                        string arg;
                        i = read_math_atom (raw, p, out arg);
                        string inner_p = tex_math_to_pango (arg);
                        sb.append ("√");
                        if (arg.char_count () > 1 || arg.contains (" ")) {
                            sb.append_printf ("(%s)", inner_p);
                        } else {
                            sb.append (inner_p);
                        }
                        continue;
                    } else if (cmd == "text" || cmd == "mathrm" || cmd == "operatorname") {
                        int p = skip_ws (raw, j);
                        string inner;
                        int next = read_delimited (raw, p, '{', '}', out inner);
                        if (next >= 0) {
                            sb.append (tex_inline_to_pango (inner));
                            i = next;
                            continue;
                        }
                    } else if (cmd == "mathbf" || cmd == "textbf" || cmd == "boldsymbol") {
                        int p = skip_ws (raw, j);
                        string inner;
                        int next = read_delimited (raw, p, '{', '}', out inner);
                        if (next >= 0) {
                            sb.append_printf ("<b>%s</b>", tex_math_to_pango (inner));
                            i = next;
                            continue;
                        }
                    } else if (cmd == "mathit" || cmd == "mathcal") {
                        int p = skip_ws (raw, j);
                        string inner;
                        int next = read_delimited (raw, p, '{', '}', out inner);
                        if (next >= 0) {
                            sb.append_printf ("<i>%s</i>", tex_math_to_pango (inner));
                            i = next;
                            continue;
                        }
                    } else if (cmd == "mathbb") {
                        int p = skip_ws (raw, j);
                        string inner;
                        int next = read_delimited (raw, p, '{', '}', out inner);
                        if (next >= 0) {
                            string t = inner.strip ();
                            if (t == "R") sb.append ("ℝ");
                            else if (t == "N") sb.append ("ℕ");
                            else if (t == "Z") sb.append ("ℤ");
                            else if (t == "Q") sb.append ("ℚ");
                            else if (t == "C") sb.append ("ℂ");
                            else if (t == "E") sb.append ("𝔼");
                            else if (t == "P") sb.append ("ℙ");
                            else sb.append (GLib.Markup.escape_text (t));
                            i = next;
                            continue;
                        }
                    } else if (cmd == "left" || cmd == "right") {
                        int p = skip_ws (raw, j);
                        if (p < n && raw[p] == '.') {
                            i = p + 1;
                        } else {
                            i = j;
                        }
                        continue;
                    } else if (cmd == "quad" || cmd == "qquad") {
                        sb.append ("  ");
                        i = j;
                        continue;
                    } else if (cmd == "label" || cmd == "tag" || cmd == "nonumber" || cmd == "notag") {
                        if (cmd == "label" || cmd == "tag") {
                            int p = skip_ws (raw, j);
                            string dummy;
                            int next = read_delimited (raw, p, '{', '}', out dummy);
                            i = (next >= 0) ? next : j;
                        } else {
                            i = j;
                        }
                        continue;
                    }

                    string? sym = lookup_tex_symbol (cmd);
                    if (sym != null) {
                        sb.append (GLib.Markup.escape_text (sym));
                        i = j;
                        continue;
                    }
                    if (is_math_func (cmd)) {
                        sb.append (GLib.Markup.escape_text (cmd));
                        i = j;
                        continue;
                    }

                    i = (j > i) ? j : i;
                    continue;
                }

                if (uc == (unichar) '{' || uc == (unichar) '}' || uc == (unichar) '\r') {
                    continue;
                }
                if (uc == (unichar) '\n') {
                    sb.append_c (' ');
                    continue;
                }
                sb.append (GLib.Markup.escape_text (uc.to_string ()));
            }
            return sb.str.strip ();
        }

        private static string tex_inline_to_pango (string raw) {
            var sb = new StringBuilder ();
            int i = 0;
            int n = raw.length;
            while (i < n) {
                unichar uc;
                if (!raw.get_next_char (ref i, out uc)) break;

                if (uc == (unichar) '~') {
                    sb.append_c (' ');
                    continue;
                }

                if (uc == (unichar) '$') {
                    if (i < n && raw[i] == '$') {
                        int end_dd = raw.index_of ("$$", i + 1);
                        if (end_dd >= 0) {
                            sb.append (tex_math_to_pango (raw.substring (i + 1, end_dd - (i + 1))));
                            i = end_dd + 2;
                            continue;
                        }
                    } else {
                        int end_d = find_unescaped_char (raw, i, '$');
                        if (end_d >= 0) {
                            sb.append (tex_math_to_pango (raw.substring (i, end_d - i)));
                            i = end_d + 1;
                            continue;
                        }
                    }
                    sb.append_c ('$');
                    continue;
                }

                if (uc == (unichar) '\\') {
                    int after_nxt = i;
                    unichar nxt = 0;
                    if (i < n && !raw[i].isalpha () && raw.get_next_char (ref after_nxt, out nxt)) {
                        if (nxt == (unichar) '\\') {
                            sb.append_c ('\n');
                            i = after_nxt;
                            if (i < n && raw[i] == '[') {
                                string skip_opt;
                                int after_opt = read_delimited (raw, i, '[', ']', out skip_opt);
                                if (after_opt >= 0) i = after_opt;
                            }
                            continue;
                        }
                        if (nxt == (unichar) '[') {
                            int end_bm = raw.index_of ("\\]", after_nxt);
                            if (end_bm >= 0) {
                                sb.append (tex_math_to_pango (raw.substring (after_nxt, end_bm - after_nxt)));
                                i = end_bm + 2;
                                continue;
                            }
                        }
                        if (nxt == (unichar) '(') {
                            int end_pm = raw.index_of ("\\)", after_nxt);
                            if (end_pm >= 0) {
                                sb.append (tex_math_to_pango (raw.substring (after_nxt, end_pm - after_nxt)));
                                i = end_pm + 2;
                                continue;
                            }
                        }
                        if (nxt == (unichar) '&' || nxt == (unichar) '%' || nxt == (unichar) '$'
                            || nxt == (unichar) '_' || nxt == (unichar) '#' || nxt == (unichar) '{'
                            || nxt == (unichar) '}') {
                            sb.append (GLib.Markup.escape_text (nxt.to_string ()));
                            i = after_nxt;
                            continue;
                        }
                        if (nxt == (unichar) ' ' || nxt == (unichar) ',' || nxt == (unichar) ';') {
                            sb.append_c (' ');
                            i = after_nxt;
                            continue;
                        }
                        i = after_nxt;
                        continue;
                    }

                    int j = i;
                    while (j < n && raw[j].isalpha ()) j++;
                    string cmd = raw.substring (i, j - i);

                    if (cmd == "textbf" || cmd == "textit" || cmd == "emph" || cmd == "texttt" || cmd == "underline") {
                        int p = skip_ws (raw, j);
                        string inner;
                        int next = read_delimited (raw, p, '{', '}', out inner);
                        if (next >= 0) {
                            string tag = (cmd == "textbf") ? "b"
                                : (cmd == "texttt") ? "tt"
                                : (cmd == "underline") ? "u"
                                : "i";
                            sb.append_printf ("<%s>%s</%s>", tag, tex_inline_to_pango (inner), tag);
                            i = next;
                            continue;
                        }
                    } else if (cmd == "textsuperscript" || cmd == "textsubscript") {
                        int p = skip_ws (raw, j);
                        string inner;
                        int next = read_delimited (raw, p, '{', '}', out inner);
                        if (next >= 0) {
                            string tag = (cmd == "textsuperscript") ? "sup" : "sub";
                            sb.append_printf ("<%s>%s</%s>", tag, tex_inline_to_pango (inner), tag);
                            i = next;
                            continue;
                        }
                    } else if (cmd == "textcolor" || cmd == "href") {
                        int p = skip_ws (raw, j);
                        string first_arg;
                        int next1 = read_delimited (raw, p, '{', '}', out first_arg);
                        if (next1 >= 0) {
                            int p2 = skip_ws (raw, next1);
                            string second_arg;
                            int next2 = read_delimited (raw, p2, '{', '}', out second_arg);
                            if (next2 >= 0) {
                                sb.append (tex_inline_to_pango (second_arg));
                                i = next2;
                                continue;
                            }
                        }
                    } else if (cmd == "url") {
                        int p = skip_ws (raw, j);
                        string u;
                        int next = read_delimited (raw, p, '{', '}', out u);
                        if (next >= 0) {
                            sb.append_printf ("<tt>%s</tt>", GLib.Markup.escape_text (u));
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
                    } else {
                        string? sym = lookup_tex_symbol (cmd);
                        if (sym != null) {
                            sb.append (GLib.Markup.escape_text (sym));
                            i = j;
                            continue;
                        }
                    }
                    i = (j > i) ? j : i;
                    continue;
                }

                if (uc == (unichar) '-' && i < n && raw[i] == '-') {
                    if (i + 1 < n && raw[i + 1] == '-') {
                        sb.append ("—");
                        i += 2;
                    } else {
                        sb.append ("–");
                        i += 1;
                    }
                    continue;
                }
                if (uc == (unichar) '`' && i < n && raw[i] == '`') {
                    sb.append ("“");
                    i += 1;
                    continue;
                }
                if (uc == (unichar) '\'' && i < n && raw[i] == '\'') {
                    sb.append ("”");
                    i += 1;
                    continue;
                }
                if (uc == (unichar) '{' || uc == (unichar) '}' || uc == (unichar) '\r') {
                    continue;
                }
                if (uc == (unichar) '\n') {
                    sb.append_c (' ');
                    continue;
                }
                sb.append (GLib.Markup.escape_text (uc.to_string ()));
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
                        int[] pt_sizes = { 20, 17, 14, 12, 11, 10, 9, 8 };
                        foreach (int pt in pt_sizes) {
                            if (opts.contains ("%dpt".printf (pt))) {
                                doc.font_size_pt = pt;
                                break;
                            }
                        }
                    }
                }
            }

            string ut = extract_cmd_arg (src, "usetheme");
            if (ut.length > 0) doc.beamer_theme = ut;
            string uct = extract_cmd_arg (src, "usecolortheme");
            if (uct.length > 0) doc.color_theme = uct;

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
                for (int pass = 0; pass < 2; pass++) {
                    if (p < end_frm && body[p] == '<') {
                        string overlay;
                        int next = read_delimited (body, p, '<', '>', out overlay);
                        if (next >= 0 && next <= end_frm) {
                            p = skip_ws (body, next);
                        }
                    }
                    if (p < end_frm && body[p] == '[') {
                        string opts;
                        int next = read_delimited (body, p, '[', ']', out opts);
                        if (next >= 0 && next <= end_frm) {
                            if (opts.contains ("plain")) frame.is_plain = true;
                            p = skip_ws (body, next);
                        }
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

        private static int find_matching_end_env (string src, string env, int search_from) {
            string begin_tag = "\\begin{" + env + "}";
            string end_tag = "\\end{" + env + "}";
            int depth = 1;
            int pos = search_from;
            while (pos < src.length) {
                int next_b = src.index_of (begin_tag, pos);
                int next_e = src.index_of (end_tag, pos);
                if (next_e < 0) return -1;
                if (next_b >= 0 && next_b < next_e) {
                    depth++;
                    pos = next_b + begin_tag.length;
                } else {
                    depth--;
                    if (depth == 0) return next_e;
                    pos = next_e + end_tag.length;
                }
            }
            return -1;
        }

        private static double parse_column_width (string spec) {
            int idx = 0;
            while (idx < spec.length && !spec[idx].isdigit () && spec[idx] != '.') {
                idx++;
            }
            int end = idx;
            while (end < spec.length && (spec[end].isdigit () || spec[end] == '.')) {
                end++;
            }
            if (end > idx) {
                double val = double.parse (spec.substring (idx, end - idx));
                if (val > 0.05 && val <= 1.0) {
                    return val;
                }
            }
            return 0.0;
        }

        private static void parse_columns_element (string inner, Gee.ArrayList<BeamerElement> out_elems) {
            var cols_el = new BeamerElement (BeamerElemKind.COLUMNS);
            int pos = 0;
            while (pos < inner.length) {
                int col_idx = inner.index_of ("\\begin{column}", pos);
                if (col_idx < 0) break;
                int end_col = find_matching_end_env (inner, "column", col_idx + "\\begin{column}".length);
                if (end_col < 0) break;

                int p = skip_ws (inner, col_idx + "\\begin{column}".length);
                double wfrac = 0.0;
                if (p < end_col && inner[p] == '{') {
                    string wspec;
                    int nx = read_delimited (inner, p, '{', '}', out wspec);
                    if (nx >= 0) {
                        wfrac = parse_column_width (wspec);
                        p = nx;
                    }
                }
                var col_el = new BeamerElement (BeamerElemKind.COLUMN);
                col_el.width_frac = wfrac;
                parse_frame_elements (inner.substring (p, end_col - p), col_el.children);
                cols_el.children.add (col_el);
                pos = end_col + "\\end{column}".length;
            }
            if (cols_el.children.size > 0) {
                out_elems.add (cols_el);
            } else {
                parse_frame_elements (inner, out_elems);
            }
        }

        private static Gee.ArrayList<string> split_unescaped_amp (string row_str) {
            var cells = new Gee.ArrayList<string> ();
            int start = 0;
            for (int i = 0; i < row_str.length; i++) {
                if (row_str[i] == '&' && (i == 0 || row_str[i - 1] != '\\')) {
                    cells.add (row_str.substring (start, i - start).strip ());
                    start = i + 1;
                }
            }
            cells.add (row_str.substring (start).strip ());
            return cells;
        }

        private static void parse_tabular_rows (string inner, Gee.ArrayList<Gee.ArrayList<string>> out_rows) {
            string cleaned = inner.replace ("\\toprule", "")
                .replace ("\\midrule", "")
                .replace ("\\bottomrule", "")
                .replace ("\\hline", "");
            // Strip \cline{...}
            int cidx = 0;
            while ((cidx = cleaned.index_of ("\\cline", cidx)) >= 0) {
                int p = skip_ws (cleaned, cidx + "\\cline".length);
                string dummy;
                int nx = read_delimited (cleaned, p, '{', '}', out dummy);
                if (nx >= 0) {
                    cleaned = cleaned.substring (0, cidx) + cleaned.substring (nx);
                } else {
                    cidx += "\\cline".length;
                }
            }
            string[] raw_rows = cleaned.split ("\\\\");
            foreach (string r in raw_rows) {
                string t = r.strip ();
                if (t.length == 0) continue;
                out_rows.add (split_unescaped_amp (t));
            }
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

                if (body.substring (next_env).has_prefix ("\\[")) {
                    int end_bm = body.index_of ("\\]", next_env + 2);
                    if (end_bm >= 0) {
                        var el = new BeamerElement (BeamerElemKind.EQUATION);
                        el.text = body.substring (next_env + 2, end_bm - (next_env + 2)).strip ();
                        out_elems.add (el);
                        pos = end_bm + 2;
                        continue;
                    }
                }

                if (body.substring (next_env).has_prefix ("$$")) {
                    int end_dd = body.index_of ("$$", next_env + 2);
                    if (end_dd >= 0) {
                        var el = new BeamerElement (BeamerElemKind.EQUATION);
                        el.text = body.substring (next_env + 2, end_dd - (next_env + 2)).strip ();
                        out_elems.add (el);
                        pos = end_dd + 2;
                        continue;
                    }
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

                string[] envs = {
                    "itemize", "enumerate", "block", "alertblock", "exampleblock",
                    "equation*", "equation", "align*", "align", "gather*", "gather", "multline*", "multline",
                    "verbatim*", "verbatim", "lstlisting", "minted",
                    "tabular", "figure", "columns", "column"
                };
                bool matched = false;
                foreach (string env in envs) {
                    string begin_tag = "\\begin{" + env + "}";
                    if (body.substring (next_env).has_prefix (begin_tag)) {
                        string end_tag = "\\end{" + env + "}";
                        int end_idx = find_matching_end_env (body, env, next_env + begin_tag.length);
                        if (end_idx < 0) break;

                        int inner_p = skip_ws (body, next_env + begin_tag.length);
                        if (env == "columns") {
                            if (inner_p < end_idx && body[inner_p] == '[') {
                                string d; int nx = read_delimited (body, inner_p, '[', ']', out d);
                                if (nx >= 0) inner_p = nx;
                            }
                            parse_columns_element (body.substring (inner_p, end_idx - inner_p), out_elems);
                        } else if (env == "column" || env == "figure") {
                            if (env == "column" && inner_p < end_idx && body[inner_p] == '{') {
                                string d; int nx = read_delimited (body, inner_p, '{', '}', out d);
                                if (nx >= 0) inner_p = nx;
                            } else if (env == "figure" && inner_p < end_idx && body[inner_p] == '[') {
                                string d; int nx = read_delimited (body, inner_p, '[', ']', out d);
                                if (nx >= 0) inner_p = nx;
                            }
                            parse_frame_elements (body.substring (inner_p, end_idx - inner_p), out_elems);
                        } else if (env == "itemize" || env == "enumerate") {
                            var el = new BeamerElement (env == "enumerate" ? BeamerElemKind.ENUM_LIST : BeamerElemKind.BULLET_LIST);
                            parse_list_items (body.substring (inner_p, end_idx - inner_p), env == "enumerate", el.list_items, el.items);
                            if (el.list_items.size > 0) out_elems.add (el);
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
                            string block_inner = body.substring (inner_p, end_idx - inner_p).strip ();
                            el.text = block_inner;
                            parse_frame_elements (block_inner, el.children);
                            out_elems.add (el);
                        } else if (env == "equation" || env == "equation*" || env == "align" || env == "align*"
                            || env == "gather" || env == "gather*" || env == "multline" || env == "multline*") {
                            var el = new BeamerElement (BeamerElemKind.EQUATION);
                            el.text = body.substring (inner_p, end_idx - inner_p).strip ();
                            out_elems.add (el);
                        } else if (env == "tabular") {
                            if (inner_p < end_idx && body[inner_p] == '[') {
                                string d; int nx = read_delimited (body, inner_p, '[', ']', out d);
                                if (nx >= 0) inner_p = skip_ws (body, nx);
                            }
                            if (inner_p < end_idx && body[inner_p] == '{') {
                                string spec; int nx = read_delimited (body, inner_p, '{', '}', out spec);
                                if (nx >= 0) inner_p = nx;
                            }
                            var el = new BeamerElement (BeamerElemKind.TABLE);
                            parse_tabular_rows (body.substring (inner_p, end_idx - inner_p), el.table_rows);
                            if (el.table_rows.size > 0) out_elems.add (el);
                        } else if (env == "verbatim" || env == "verbatim*" || env == "lstlisting" || env == "minted") {
                            int v_start = next_env + begin_tag.length;
                            if (v_start < end_idx && body[v_start] == '[') {
                                string d; int nx = read_delimited (body, v_start, '[', ']', out d);
                                if (nx >= 0) v_start = nx;
                            }
                            if (env == "minted") {
                                int p_lang = skip_ws (body, v_start);
                                if (p_lang < end_idx && body[p_lang] == '{') {
                                    string d; int nx = read_delimited (body, p_lang, '{', '}', out d);
                                    if (nx >= 0) v_start = nx;
                                }
                            }
                            if (v_start < end_idx && body[v_start] == '\n') v_start++;
                            var el = new BeamerElement (BeamerElemKind.VERBATIM);
                            el.text = body.substring (v_start, end_idx - v_start).chomp ();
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
                "\\begin{alertblock}", "\\begin{exampleblock}",
                "\\begin{equation*}", "\\begin{equation}",
                "\\begin{align*}", "\\begin{align}",
                "\\begin{gather*}", "\\begin{gather}",
                "\\begin{multline*}", "\\begin{multline}",
                "\\begin{verbatim*}", "\\begin{verbatim}",
                "\\begin{lstlisting}", "\\begin{minted}",
                "\\begin{tabular}", "\\begin{figure}",
                "\\begin{columns}", "\\begin{column}",
                "\\includegraphics", "\\[", "$$"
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

        private static int find_next_item_cmd (string content, int start) {
            int pos = start;
            while (true) {
                int idx = content.index_of ("\\item", pos);
                if (idx < 0) return -1;
                int after = idx + "\\item".length;
                if (after < content.length && (content[after].isalpha () || content[after] == '@')) {
                    pos = after;
                    continue;
                }
                return idx;
            }
        }

        private static int find_next_list_marker (string content, int start, out int marker_kind) {
            // marker_kind: 0=item, 1=begin_itemize, 2=begin_enumerate, 3=end_itemize, 4=end_enumerate
            marker_kind = -1;
            int best = -1;

            int item_idx = find_next_item_cmd (content, start);
            if (item_idx >= 0) {
                best = item_idx;
                marker_kind = 0;
            }

            string[] tags = { "\\begin{itemize}", "\\begin{enumerate}", "\\end{itemize}", "\\end{enumerate}" };
            for (int k = 0; k < tags.length; k++) {
                int idx = content.index_of (tags[k], start);
                if (idx >= 0 && (best < 0 || idx < best)) {
                    best = idx;
                    marker_kind = k + 1;
                }
            }
            return best;
        }

        private static void parse_list_items (
            string content,
            bool top_is_enum,
            Gee.ArrayList<BeamerListItem> out_list,
            Gee.ArrayList<string> legacy_items
        ) {
            var is_enum_stack = new Gee.ArrayList<bool> ();
            var counter_stack = new Gee.ArrayList<int> ();
            is_enum_stack.add (top_is_enum);
            counter_stack.add (0);

            int pos = 0;
            while (pos < content.length) {
                int kind;
                int idx = find_next_list_marker (content, pos, out kind);
                if (idx < 0) break;

                if (kind == 0) {
                    int p = skip_ws (content, idx + "\\item".length);
                    if (p < content.length && content[p] == '<') {
                        string ov;
                        int nx = read_delimited (content, p, '<', '>', out ov);
                        if (nx >= 0) p = skip_ws (content, nx);
                    }
                    if (p < content.length && content[p] == '[') {
                        string opt;
                        int nx = read_delimited (content, p, '[', ']', out opt);
                        if (nx >= 0) p = skip_ws (content, nx);
                    }
                    int next_kind;
                    int next_idx = find_next_list_marker (content, p, out next_kind);
                    string raw = (next_idx >= 0) ? content.substring (p, next_idx - p) : content.substring (p);
                    string clean = raw.strip ();
                    int lvl = is_enum_stack.size - 1;
                    bool cur_enum = is_enum_stack[lvl];
                    int cur_num = counter_stack[lvl] + 1;
                    counter_stack[lvl] = cur_num;
                    if (clean.length > 0) {
                        out_list.add (new BeamerListItem (clean, lvl, cur_enum, cur_num));
                        legacy_items.add (clean);
                    }
                    pos = (next_idx >= 0) ? next_idx : content.length;
                } else if (kind == 1 || kind == 2) {
                    is_enum_stack.add (kind == 2);
                    counter_stack.add (0);
                    int tag_len = (kind == 1) ? "\\begin{itemize}".length : "\\begin{enumerate}".length;
                    int p = skip_ws (content, idx + tag_len);
                    if (p < content.length && content[p] == '[') {
                        string d; int nx = read_delimited (content, p, '[', ']', out d);
                        if (nx >= 0) p = nx;
                    }
                    pos = p;
                } else {
                    if (is_enum_stack.size > 1) {
                        is_enum_stack.remove_at (is_enum_stack.size - 1);
                        counter_stack.remove_at (counter_stack.size - 1);
                    }
                    int tag_len = (kind == 3) ? "\\end{itemize}".length : "\\end{enumerate}".length;
                    pos = idx + tag_len;
                }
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
            string color_hex,
            bool dry_run = false
        ) {
            var layout = Pango.cairo_create_layout (cr);
            var desc = new Pango.FontDescription ();
            desc.set_family (font_family);
            desc.set_absolute_size (size_pt * Pango.SCALE);
            layout.set_font_description (desc);
            layout.set_width ((int) (double.max (10.0, max_w) * Pango.SCALE));
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            layout.set_alignment (align);
            layout.set_markup (markup, -1);

            if (!dry_run) {
                set_hex_color (cr, color_hex);
                cr.move_to (x, y);
                Pango.cairo_show_layout (cr, layout);
            }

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

        private static string resolve_accent_color (BeamerDoc doc, ThemePreset theme) {
            string ct = doc.color_theme.down ();
            switch (ct) {
                case "crane": return "#D97706";
                case "beaver": return "#B91C1C";
                case "dolphin": return "#1D4ED8";
                case "whale": return "#1E3A8A";
                case "orchid": return "#7C3AED";
                case "rose": return "#BE185D";
                case "seagull": return "#475569";
                case "spruce": return "#15803D";
                case "albatross": return "#1E293B";
                default: return theme.accent;
            }
        }

        private static bool is_banded_beamer_theme (string beamer_theme) {
            switch (beamer_theme.down ()) {
                case "madrid":
                case "warsaw":
                case "copenhagen":
                case "boadilla":
                case "annarbor":
                case "cambridgeus":
                case "berlin":
                case "darmstadt":
                case "dresden":
                case "frankfurt":
                case "ilmenau":
                case "luebeck":
                case "malmoe":
                case "szeged":
                    return true;
                default:
                    return false;
            }
        }

        private static void render_elements_in_rect (
            Cairo.Context cr,
            Gee.ArrayList<BeamerElement> elems,
            double x,
            ref double y,
            double w,
            double max_y,
            ThemePreset theme,
            string accent_hex,
            AssetStore assets,
            double font_scale,
            ref bool overflowed,
            bool dry_run = false
        ) {
            double body_pt = 20.0 * font_scale;
            double small_pt = 17.0 * font_scale;

            foreach (var el in elems) {
                if (y >= max_y) {
                    overflowed = true;
                    break;
                }

                if (el.kind == BeamerElemKind.PARAGRAPH) {
                    string mk = tex_inline_to_pango (el.text);
                    if (mk.length > 0) {
                        double h = draw_pango_text (cr, mk, theme.font_body, body_pt,
                            x, y, w, Pango.Alignment.LEFT, theme.fg, dry_run);
                        y += h + 14.0;
                    }
                } else if (el.kind == BeamerElemKind.EQUATION) {
                    string eq = tex_math_to_pango (el.text);
                    if (eq.length > 0) {
                        double h = draw_pango_text (cr, eq, theme.font_body, body_pt,
                            x, y, w, Pango.Alignment.CENTER, accent_hex, dry_run);
                        y += h + 16.0;
                    }
                } else if (el.kind == BeamerElemKind.VERBATIM) {
                    string code = GLib.Markup.escape_text (el.text);
                    double pad = 12.0;
                    double code_h = draw_pango_text (cr, "<tt>" + code + "</tt>", "Monospace", 14.0 * font_scale,
                        x + pad, y + pad, w - 2.0 * pad, Pango.Alignment.LEFT, theme.fg, true);
                    double box_h = code_h + 2.0 * pad;
                    if (!dry_run) {
                        draw_rounded_rect (cr, x, y, w, box_h, 6.0);
                        set_hex_color (cr, theme.surface);
                        cr.fill ();
                        draw_pango_text (cr, "<tt>" + code + "</tt>", "Monospace", 14.0 * font_scale,
                            x + pad, y + pad, w - 2.0 * pad, Pango.Alignment.LEFT, theme.fg, false);
                    }
                    y += box_h + 12.0;
                } else if (el.kind == BeamerElemKind.BULLET_LIST || el.kind == BeamerElemKind.ENUM_LIST) {
                    for (int idx = 0; idx < el.list_items.size; idx++) {
                        if (y >= max_y) {
                            overflowed = true;
                            break;
                        }
                        var li = el.list_items[idx];
                        double indent = 12.0 + (double) li.level * 28.0;
                        double bullet_w = 34.0;
                        string prefix = li.is_enum
                            ? "%d. ".printf (li.index)
                            : ((li.level % 2 == 0) ? "•  " : "◦  ");
                        double item_pt = (li.level > 0) ? (body_pt * 0.9) : body_pt;
                        draw_pango_text (cr, "<b>" + GLib.Markup.escape_text (prefix) + "</b>",
                            theme.font_body, item_pt, x + indent, y, bullet_w, Pango.Alignment.LEFT, accent_hex, dry_run);
                        double h = draw_pango_text (cr, tex_inline_to_pango (li.text),
                            theme.font_body, item_pt, x + indent + bullet_w, y, w - indent - bullet_w,
                            Pango.Alignment.LEFT, theme.fg, dry_run);
                        y += h + 10.0;
                    }
                    y += 6.0;
                } else if (el.kind == BeamerElemKind.BLOCK || el.kind == BeamerElemKind.ALERT_BLOCK || el.kind == BeamerElemKind.EXAMPLE_BLOCK) {
                    string bar_color = (el.kind == BeamerElemKind.ALERT_BLOCK) ? "#E01B24"
                        : (el.kind == BeamerElemKind.EXAMPLE_BLOCK) ? "#2EC27E"
                        : accent_hex;
                    double pad = 16.0;
                    double header_h = (el.title.length > 0) ? 38.0 : 0.0;

                    double body_y = 0.0;
                    bool dummy_ov = false;
                    if (el.children.size > 0) {
                        render_elements_in_rect (cr, el.children, x + pad, ref body_y, w - 2.0 * pad,
                            1e6, theme, accent_hex, assets, font_scale * 0.9, ref dummy_ov, true);
                    } else {
                        string body_mk = tex_inline_to_pango (el.text);
                        if (body_mk.length > 0) {
                            body_y = draw_pango_text (cr, body_mk, theme.font_body, small_pt,
                                x + pad, 0.0, w - 2.0 * pad, Pango.Alignment.LEFT, theme.fg, true);
                        }
                    }
                    double box_h = header_h + body_y + 2.0 * pad;
                    if (y + box_h > max_y) {
                        overflowed = true;
                    }

                    if (!dry_run) {
                        draw_rounded_rect (cr, x, y, w, box_h, 8.0);
                        set_hex_color (cr, theme.surface);
                        cr.fill ();

                        if (header_h > 0.0) {
                            draw_rounded_rect (cr, x, y, w, header_h, 8.0);
                            set_hex_color (cr, bar_color);
                            cr.fill ();
                            draw_pango_text (cr, "<b>" + tex_inline_to_pango (el.title) + "</b>",
                                theme.font_heading, small_pt, x + pad, y + 9.0, w - 2.0 * pad,
                                Pango.Alignment.LEFT, theme.accent_fg, false);
                        }

                        double inner_y = y + header_h + pad;
                        if (el.children.size > 0) {
                            render_elements_in_rect (cr, el.children, x + pad, ref inner_y, w - 2.0 * pad,
                                max_y, theme, accent_hex, assets, font_scale * 0.9, ref overflowed, false);
                        } else {
                            string body_mk = tex_inline_to_pango (el.text);
                            if (body_mk.length > 0) {
                                draw_pango_text (cr, body_mk, theme.font_body, small_pt,
                                    x + pad, inner_y, w - 2.0 * pad, Pango.Alignment.LEFT, theme.fg, false);
                            }
                        }
                    }
                    y += box_h + 14.0;
                } else if (el.kind == BeamerElemKind.COLUMNS) {
                    int ncols = el.children.size;
                    if (ncols > 0) {
                        double gap = 24.0;
                        double avail_w = w - gap * (double) (ncols - 1);
                        double total_frac = 0.0;
                        int unspec = 0;
                        foreach (var col in el.children) {
                            if (col.width_frac > 0.0) total_frac += col.width_frac;
                            else unspec++;
                        }
                        double default_frac = (unspec > 0) ? (double.max (0.1, 1.0 - total_frac) / (double) unspec) : 0.0;
                        double norm = (total_frac + default_frac * unspec) > 1.0 ? (total_frac + default_frac * unspec) : 1.0;

                        double col_x = x;
                        double max_col_y = y;
                        foreach (var col in el.children) {
                            double frac = (col.width_frac > 0.0) ? col.width_frac : default_frac;
                            double col_w = avail_w * (frac / norm);
                            double col_y = y;
                            render_elements_in_rect (cr, col.children, col_x, ref col_y, col_w, max_y,
                                theme, accent_hex, assets, font_scale, ref overflowed, dry_run);
                            if (col_y > max_col_y) max_col_y = col_y;
                            col_x += col_w + gap;
                        }
                        y = max_col_y + 12.0;
                    }
                } else if (el.kind == BeamerElemKind.TABLE) {
                    int nrows = el.table_rows.size;
                    int ncols = 0;
                    foreach (var row in el.table_rows) {
                        if (row.size > ncols) ncols = row.size;
                    }
                    if (nrows > 0 && ncols > 0) {
                        double cell_pad = 8.0;
                        double col_w = w / (double) ncols;
                        double tbl_pt = small_pt;
                        for (int r = 0; r < nrows; r++) {
                            if (y >= max_y) {
                                overflowed = true;
                                break;
                            }
                            var row = el.table_rows[r];
                            double row_h = 0.0;
                            for (int c = 0; c < ncols; c++) {
                                string cell_txt = (c < row.size) ? tex_inline_to_pango (row[c]) : "";
                                string mk = (r == 0) ? ("<b>" + cell_txt + "</b>") : cell_txt;
                                double ch = draw_pango_text (cr, mk, theme.font_body, tbl_pt,
                                    x + c * col_w + cell_pad, y + cell_pad, col_w - 2.0 * cell_pad,
                                    Pango.Alignment.LEFT, theme.fg, true);
                                if (ch > row_h) row_h = ch;
                            }
                            double full_row_h = row_h + 2.0 * cell_pad;
                            if (!dry_run) {
                                if (r == 0) {
                                    set_hex_color (cr, accent_hex, 0.14);
                                    cr.rectangle (x, y, w, full_row_h);
                                    cr.fill ();
                                }
                                set_hex_color (cr, theme.fg_muted, 0.35);
                                cr.set_line_width (1.0);
                                cr.rectangle (x, y, w, full_row_h);
                                cr.stroke ();
                                for (int c = 1; c < ncols; c++) {
                                    cr.move_to (x + c * col_w, y);
                                    cr.line_to (x + c * col_w, y + full_row_h);
                                    cr.stroke ();
                                }
                                for (int c = 0; c < ncols; c++) {
                                    string cell_txt = (c < row.size) ? tex_inline_to_pango (row[c]) : "";
                                    string mk = (r == 0) ? ("<b>" + cell_txt + "</b>") : cell_txt;
                                    draw_pango_text (cr, mk, theme.font_body, tbl_pt,
                                        x + c * col_w + cell_pad, y + cell_pad, col_w - 2.0 * cell_pad,
                                        Pango.Alignment.LEFT, theme.fg, false);
                                }
                            }
                            y += full_row_h;
                        }
                        y += 12.0;
                    }
                } else if (el.kind == BeamerElemKind.IMAGE) {
                    var asset = find_asset_for_path (assets, el.image_path);
                    if (asset != null) {
                        double avail_h = double.max (100.0, max_y - y - 16.0);
                        if (asset.filename.down ().has_suffix (".pdf") || asset.mime_type == "application/pdf") {
                            try {
                                var pdf_doc = new Poppler.Document.from_bytes (asset.data, null);
                                if (pdf_doc.get_n_pages () > 0) {
                                    Poppler.Page? page0 = pdf_doc.get_page (0);
                                    if (page0 != null) {
                                        double pw, ph;
                                        page0.get_size (out pw, out ph);
                                        if (pw > 0.0 && ph > 0.0) {
                                            double scale = double.min (w / pw, avail_h / ph);
                                            double dw = pw * scale;
                                            double dh = ph * scale;
                                            double dx = x + (w - dw) / 2.0;
                                            if (!dry_run) {
                                                cr.save ();
                                                cr.translate (dx, y);
                                                cr.scale (scale, scale);
                                                page0.render (cr);
                                                cr.restore ();
                                            }
                                            y += dh + 14.0;
                                        }
                                    }
                                }
                            } catch (GLib.Error e) {
                                // Ignore unreadable PDF asset
                            }
                        } else {
                            try {
                                var stream = new GLib.MemoryInputStream.from_bytes (asset.data);
                                var pixbuf = new Gdk.Pixbuf.from_stream (stream);
                                double scale = double.min (w / pixbuf.width, avail_h / pixbuf.height);
                                scale = double.min (scale, 1.0);
                                double dw = pixbuf.width * scale;
                                double dh = pixbuf.height * scale;
                                double dx = x + (w - dw) / 2.0;
                                if (!dry_run) {
                                    cr.save ();
                                    cr.translate (dx, y);
                                    cr.scale (scale, scale);
                                    Gdk.cairo_set_source_pixbuf (cr, pixbuf, 0, 0);
                                    cr.paint ();
                                    cr.restore ();
                                }
                                y += dh + 14.0;
                            } catch (GLib.Error e) {
                                // Ignore unreadable image
                            }
                        }
                    }
                }
            }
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
            string accent_hex = resolve_accent_color (doc, theme);
            double font_scale = (doc.font_size_pt > 0) ? ((double) doc.font_size_pt / 11.0).clamp (0.7, 1.8) : 1.0;

            // Slide background
            set_hex_color (cr, theme.bg);
            cr.rectangle (0, 0, page_w, page_h);
            cr.fill ();

            double margin_x = 72.0;
            double content_w = page_w - 2.0 * margin_x;

            if (frame.is_title_page) {
                set_hex_color (cr, accent_hex);
                cr.rectangle (0, 0, page_w, 12.0);
                cr.fill ();

                double y = page_h * 0.28;
                string title_str = doc.title.length > 0 ? doc.title : (frame.title.length > 0 ? frame.title : "Presentation");
                double th = draw_pango_text (cr, "<b>" + tex_inline_to_pango (title_str) + "</b>",
                    theme.font_heading, 44.0 * font_scale, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg);
                y += th + 16.0;

                if (doc.subtitle.length > 0) {
                    double sh = draw_pango_text (cr, tex_inline_to_pango (doc.subtitle),
                        theme.font_body, 24.0 * font_scale, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg_muted);
                    y += sh + 28.0;
                } else {
                    y += 16.0;
                }

                set_hex_color (cr, accent_hex);
                cr.rectangle ((page_w - 140.0) / 2.0, y, 140.0, 4.0);
                cr.fill ();
                y += 28.0;

                if (doc.author.length > 0) {
                    double ah = draw_pango_text (cr, tex_inline_to_pango (doc.author),
                        theme.font_body, 20.0 * font_scale, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg);
                    y += ah + 8.0;
                }
                if (doc.institute.length > 0) {
                    double ih = draw_pango_text (cr, tex_inline_to_pango (doc.institute),
                        theme.font_body, 16.0 * font_scale, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg_muted);
                    y += ih + 8.0;
                }
                if (doc.date.length > 0) {
                    draw_pango_text (cr, tex_inline_to_pango (doc.date),
                        theme.font_body, 15.0 * font_scale, margin_x, y, content_w, Pango.Alignment.CENTER, theme.fg_muted);
                }
                return;
            }

            double cursor_y = 44.0;
            bool banded = is_banded_beamer_theme (doc.beamer_theme);
            if (!frame.is_plain) {
                set_hex_color (cr, accent_hex);
                cr.rectangle (0, 0, page_w, banded ? 12.0 : 8.0);
                cr.fill ();

                if (frame.section.length > 0) {
                    double sh = draw_pango_text (cr, tex_inline_to_pango (frame.section).up (),
                        theme.font_body, 12.0, margin_x, 22.0, content_w, Pango.Alignment.LEFT, accent_hex);
                    cursor_y = 22.0 + sh + 8.0;
                }
            }

            if (banded && (frame.title.length > 0 || frame.subtitle.length > 0)) {
                double band_y = cursor_y - 10.0;
                double title_h = (frame.title.length > 0)
                    ? draw_pango_text (cr, "<b>" + tex_inline_to_pango (frame.title) + "</b>",
                        theme.font_heading, 30.0, margin_x, cursor_y, content_w, Pango.Alignment.LEFT, theme.accent_fg, true)
                    : 0.0;
                double sub_h = (frame.subtitle.length > 0)
                    ? draw_pango_text (cr, tex_inline_to_pango (frame.subtitle),
                        theme.font_body, 17.0, margin_x, cursor_y, content_w, Pango.Alignment.LEFT, theme.accent_fg, true)
                    : 0.0;
                double band_h = title_h + (sub_h > 0.0 ? sub_h + 6.0 : 0.0) + 20.0;
                set_hex_color (cr, accent_hex);
                cr.rectangle (0, band_y, page_w, band_h);
                cr.fill ();
                if (frame.title.length > 0) {
                    draw_pango_text (cr, "<b>" + tex_inline_to_pango (frame.title) + "</b>",
                        theme.font_heading, 30.0, margin_x, cursor_y, content_w, Pango.Alignment.LEFT, theme.accent_fg, false);
                    cursor_y += title_h + 4.0;
                }
                if (frame.subtitle.length > 0) {
                    draw_pango_text (cr, tex_inline_to_pango (frame.subtitle),
                        theme.font_body, 17.0, margin_x, cursor_y, content_w, Pango.Alignment.LEFT, theme.accent_fg, false);
                }
                cursor_y = band_y + band_h + 18.0;
            } else {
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
                    set_hex_color (cr, accent_hex, 0.35);
                    cr.rectangle (margin_x, cursor_y, content_w, 2.0);
                    cr.fill ();
                    cursor_y += 22.0;
                }
            }

            double max_y = page_h - 60.0;
            bool overflowed = false;
            render_elements_in_rect (cr, frame.elements, margin_x, ref cursor_y, content_w, max_y,
                theme, accent_hex, assets, font_scale, ref overflowed, false);

            if (overflowed) {
                double bw = 136.0;
                double bh = 22.0;
                double bx = page_w - margin_x - bw;
                double by = page_h - 60.0;
                draw_rounded_rect (cr, bx, by, bw, bh, 11.0);
                set_hex_color (cr, "#F59E0B", 0.18);
                cr.fill_preserve ();
                set_hex_color (cr, "#D97706", 0.65);
                cr.set_line_width (1.0);
                cr.stroke ();
                draw_pango_text (cr, "<b>Content overflow</b>", theme.font_body, 11.0,
                    bx, by + 4.0, bw, Pango.Alignment.CENTER, "#B45309");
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
