/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Engines.Beamer {

    public enum DiagnosticSeverity {
        ERROR,
        WARNING
    }

    public class CompileDiagnostic : GLib.Object {
        public string file { get; set; }
        public int line { get; set; }
        public DiagnosticSeverity severity { get; set; }
        public string message { get; set; }

        public CompileDiagnostic (
            string file,
            int line,
            DiagnosticSeverity severity,
            string message
        ) {
            this.file = file;
            this.line = line;
            this.severity = severity;
            this.message = message;
        }
    }

    public class BeamerLogParser : GLib.Object {
        private static GLib.Regex? file_line_regex = null;
        private static GLib.Regex? bang_regex = null;
        private static GLib.Regex? bang_line_regex = null;
        private static GLib.Regex? warning_regex = null;
        private static GLib.Regex? warning_line_regex = null;
        private static GLib.Regex? overfull_regex = null;
        private static GLib.Regex? overfull_line_regex = null;

        private static void ensure_regexes () {
            if (file_line_regex != null) return;
            try {
                file_line_regex = new GLib.Regex ("^(.+?):(\\d+):\\s+(.*)$");
                bang_regex = new GLib.Regex ("^!\\s+(.*)$");
                bang_line_regex = new GLib.Regex ("^l\\.(\\d+)\\s*(.*)$");
                warning_regex = new GLib.Regex ("^(?:LaTeX|Package\\s+\\S+|Class\\s+\\S+)\\s+Warning:\\s+(.*)$");
                warning_line_regex = new GLib.Regex ("on input line (\\d+)");
                overfull_regex = new GLib.Regex ("^(Overfull \\\\(?:hbox|vbox)\\s+.*)$");
                overfull_line_regex = new GLib.Regex ("at lines? (\\d+)");
            } catch (GLib.RegexError e) {
                warning ("BeamerLogParser regex error: %s", e.message);
            }
        }

        private static string normalize_file (string raw_file, string workdir) {
            string f = raw_file.strip ();
            if (workdir.length > 0) {
                string prefix = workdir.has_suffix ("/") ? workdir : (workdir + "/");
                if (f.has_prefix (prefix)) {
                    f = f.substring (prefix.length);
                }
            }
            if (f.has_prefix ("./")) {
                f = f.substring (2);
            }
            return (f.length > 0) ? f : "main.tex";
        }

        private static void update_file_stack (
            string line,
            string workdir,
            Gee.ArrayList<string> file_stack,
            Gee.ArrayList<bool> paren_was_file
        ) {
            int n = line.length;
            for (int i = 0; i < n; i++) {
                char c = line[i];
                if (c == '(') {
                    int start = i + 1;
                    int j = start;
                    while (j < n && line[j] != ' ' && line[j] != '\t' && line[j] != ')' && line[j] != '(') {
                        j++;
                    }
                    string tok = line.substring (start, j - start);
                    bool looks_like_file = tok.length > 0 && (tok.contains (".") || tok.has_prefix ("/"));
                    if (looks_like_file) {
                        file_stack.add (normalize_file (tok, workdir));
                        paren_was_file.add (true);
                    } else {
                        paren_was_file.add (false);
                    }
                } else if (c == ')') {
                    if (paren_was_file.size > 0) {
                        bool was_file = paren_was_file.remove_at (paren_was_file.size - 1);
                        if (was_file && file_stack.size > 0) {
                            file_stack.remove_at (file_stack.size - 1);
                        }
                    }
                }
            }
        }

        private static string collect_error_context (string[] lines, int start_idx, out int line_num) {
            line_num = 0;
            for (int j = start_idx + 1; j < lines.length && j <= start_idx + 8; j++) {
                string next_line = lines[j].strip ();
                if (next_line.length == 0) continue;
                GLib.MatchInfo? lmi = null;
                if (bang_line_regex != null && bang_line_regex.match (next_line, 0, out lmi) && lmi != null) {
                    line_num = int.parse (lmi.fetch (1));
                    string ctx = lmi.fetch (2).strip ();
                    if (j + 1 < lines.length) {
                        string cont = lines[j + 1].strip ();
                        if (cont.length > 0 && !cont.has_prefix ("!") && !cont.has_prefix ("l.")) {
                            ctx = (ctx.length > 0) ? (ctx + " " + cont) : cont;
                        }
                    }
                    return ctx;
                }
            }
            return "";
        }

        public static Gee.ArrayList<CompileDiagnostic> parse (string log_text, string workdir = "") {
            ensure_regexes ();
            var result = new Gee.ArrayList<CompileDiagnostic> ();
            var file_stack = new Gee.ArrayList<string> ();
            var paren_was_file = new Gee.ArrayList<bool> ();
            string[] lines = log_text.split ("\n");

            for (int i = 0; i < lines.length; i++) {
                string raw_line = lines[i];
                string line = raw_line.strip ();
                if (line.length == 0) continue;

                string active_file = (file_stack.size > 0) ? file_stack[file_stack.size - 1] : "main.tex";
                GLib.MatchInfo? mi = null;

                // 1. -file-line-error format: file.tex:42: Error message
                if (file_line_regex != null && file_line_regex.match (line, 0, out mi) && mi != null) {
                    string f = normalize_file (mi.fetch (1), workdir);
                    int ln = int.parse (mi.fetch (2));
                    string msg = mi.fetch (3).strip ();
                    int ctx_ln = 0;
                    string ctx = collect_error_context (lines, i, out ctx_ln);
                    if (ctx.length > 0) {
                        msg = "%s (%s)".printf (msg, ctx);
                    }
                    result.add (new CompileDiagnostic (f, ln, DiagnosticSeverity.ERROR, msg));
                    continue;
                }

                // 2. Classic TeX ! error format
                if (bang_regex != null && bang_regex.match (line, 0, out mi) && mi != null) {
                    string msg = mi.fetch (1).strip ();
                    int ln = 0;
                    string ctx = collect_error_context (lines, i, out ln);
                    if (ctx.length > 0) {
                        msg = "%s (%s)".printf (msg, ctx);
                    }
                    result.add (new CompileDiagnostic (active_file, ln, DiagnosticSeverity.ERROR, msg));
                    continue;
                }

                // 3. LaTeX / Package / Class warnings
                if (warning_regex != null && warning_regex.match (line, 0, out mi) && mi != null) {
                    string msg = mi.fetch (1).strip ();
                    int ln = 0;
                    GLib.MatchInfo? wmi = null;
                    if (warning_line_regex != null && warning_line_regex.match (msg, 0, out wmi) && wmi != null) {
                        ln = int.parse (wmi.fetch (1));
                    }
                    result.add (new CompileDiagnostic (active_file, ln, DiagnosticSeverity.WARNING, msg));
                    continue;
                }

                // 4. Overfull \hbox / \vbox warnings
                if (overfull_regex != null && overfull_regex.match (line, 0, out mi) && mi != null) {
                    string msg = mi.fetch (1).strip ();
                    int ln = 0;
                    GLib.MatchInfo? omi = null;
                    if (overfull_line_regex != null && overfull_line_regex.match (msg, 0, out omi) && omi != null) {
                        ln = int.parse (omi.fetch (1));
                    }
                    result.add (new CompileDiagnostic (active_file, ln, DiagnosticSeverity.WARNING, msg));
                    continue;
                }

                update_file_stack (raw_line, workdir, file_stack, paren_was_file);
            }

            return result;
        }
    }
}
