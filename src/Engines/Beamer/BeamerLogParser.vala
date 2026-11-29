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

        private static void ensure_regexes () {
            if (file_line_regex != null) return;
            try {
                file_line_regex = new GLib.Regex ("^(.+?):(\\d+):\\s+(.*)$");
                bang_regex = new GLib.Regex ("^!\\s+(.*)$");
                bang_line_regex = new GLib.Regex ("^l\\.(\\d+)\\s");
                warning_regex = new GLib.Regex ("^(?:LaTeX|Package\\s+\\S+|Class\\s+\\S+)\\s+Warning:\\s+(.*)$");
                warning_line_regex = new GLib.Regex ("on input line (\\d+)");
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

        public static Gee.ArrayList<CompileDiagnostic> parse (string log_text, string workdir = "") {
            ensure_regexes ();
            var result = new Gee.ArrayList<CompileDiagnostic> ();
            string[] lines = log_text.split ("\n");

            for (int i = 0; i < lines.length; i++) {
                string line = lines[i].strip ();
                if (line.length == 0) continue;

                GLib.MatchInfo? mi = null;

                // 1. -file-line-error format: file.tex:42: Error message
                if (file_line_regex != null && file_line_regex.match (line, 0, out mi) && mi != null) {
                    string f = normalize_file (mi.fetch (1), workdir);
                    int ln = int.parse (mi.fetch (2));
                    string msg = mi.fetch (3).strip ();
                    result.add (new CompileDiagnostic (f, ln, DiagnosticSeverity.ERROR, msg));
                    continue;
                }

                // 2. Classic TeX ! error format
                if (bang_regex != null && bang_regex.match (line, 0, out mi) && mi != null) {
                    string msg = mi.fetch (1).strip ();
                    int ln = 0;
                    // Look ahead up to 5 lines for l.<line>
                    for (int j = i + 1; j < lines.length && j <= i + 5; j++) {
                        string next_line = lines[j].strip ();
                        GLib.MatchInfo? lmi = null;
                        if (bang_line_regex != null && bang_line_regex.match (next_line, 0, out lmi) && lmi != null) {
                            ln = int.parse (lmi.fetch (1));
                            break;
                        }
                    }
                    result.add (new CompileDiagnostic ("main.tex", ln, DiagnosticSeverity.ERROR, msg));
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
                    result.add (new CompileDiagnostic ("main.tex", ln, DiagnosticSeverity.WARNING, msg));
                }
            }

            return result;
        }
    }
}
