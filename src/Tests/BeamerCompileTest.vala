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

    Test.add_func ("/beamer/compile-builtin-pdf", () => {
        var pres = new Presentation (EngineKind.LATEX_BEAMER);
        pres.beamer_deck.theme_id = "obsidian-studio";
        pres.beamer_deck.tex_source = """\documentclass{beamer}
\title{Native Beamer Deck}
\author{Belfalas}
\begin{document}
\begin{frame}
  \titlepage
\end{frame}
\section{Overview}
\begin{frame}{Key Features}
  \begin{itemize}
    \item \textbf{Bold} and \textit{italic} text
    \item \texttt{Monospace} code
  \end{itemize}
  \begin{block}{Summary}
    Pure Vala Cairo/Pango PDF rendering.
  \end{block}
\end{frame}
\end{document}
""";

        var compiler = new BeamerCompiler ();
        var res = compiler.compile_builtin (pres);
        assert (res.success);
        assert (res.pdf_bytes != null);
        unowned uint8[] raw = res.pdf_bytes.get_data ();
        assert (raw.length > 5);
        assert (raw[0] == '%' && raw[1] == 'P' && raw[2] == 'D' && raw[3] == 'F' && raw[4] == '-');

        try {
            var doc = new Poppler.Document.from_bytes (res.pdf_bytes, null);
            assert (doc.get_n_pages () >= 2);
        } catch (GLib.Error e) {
            error ("Poppler failed to read built-in Beamer PDF: %s", e.message);
        }

        compiler.cleanup ();
    });

    return Test.run ();
}
