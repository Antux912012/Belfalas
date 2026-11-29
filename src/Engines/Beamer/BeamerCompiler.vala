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
                var err = new CompileResult ();
                err.success = false;
                err.error_summary = "pdflatex executable not found";
                return err;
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
                var err = new CompileResult ();
                err.success = false;
                err.error_summary = "pdflatex executable not found";
                return err;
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
            } catch (GLib.Error e) {
                var err = new CompileResult ();
                err.success = false;
                err.error_summary = e.message;
                return err;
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
