/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Engines.Beamer;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/beamer/compile-and-cleanup", () => {
        if (BeamerCompiler.find_pdflatex () == null) {
            Test.message ("pdflatex not available; skipping BeamerCompileTest");
            return;
        }

        var pres = new Presentation (EngineKind.LATEX_BEAMER);
        pres.beamer_deck.theme_id = "obsidian-studio";
        pres.beamer_deck.tex_source = """\documentclass{beamer}
\input{belfalas-theme.tex}
\begin{document}
\begin{frame}{Hello Belfalas}
  See Section~\ref{sec:one}.
\end{frame}
\section{First}\label{sec:one}
\begin{frame}{Second}
  Content.
\end{frame}
\end{document}
""";

        var compiler = new BeamerCompiler ();
        var res = compiler.compile_sync (pres);
        if (!res.success) {
            printerr ("Beamer compile failed: %s\nLog tail:\n%s\n", res.error_summary, res.log_text);
        }
        assert (res.success);
        assert (res.pdf_bytes != null);
        assert (res.pdf_bytes.get_size () > 100);

        try {
            var doc = new Poppler.Document.from_bytes (res.pdf_bytes, null);
            assert (doc.get_n_pages () == 2);
        } catch (GLib.Error e) {
            error ("Poppler failed to read compiled Beamer PDF: %s", e.message);
        }

        string? wd = compiler.workdir;
        assert (wd != null);
        compiler.cleanup ();
        assert (!FileUtils.test (wd, FileTest.EXISTS));
    });

    Test.add_func ("/beamer/compile-error-diagnostics", () => {
        if (BeamerCompiler.find_pdflatex () == null) {
            return;
        }

        var pres = new Presentation (EngineKind.LATEX_BEAMER);
        pres.beamer_deck.tex_source = """\documentclass{beamer}
\begin{document}
\begin{frame}{Broken}
  \nonexistentcommandxyz
\end{frame}
\end{document}
""";

        var compiler = new BeamerCompiler ();
        var res = compiler.compile_sync (pres);
        assert (!res.success);
        assert (res.diagnostics.size >= 1);
        compiler.cleanup ();
    });

    return Test.run ();
}
