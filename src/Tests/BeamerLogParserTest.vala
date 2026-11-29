/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Engines.Beamer;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/beamer/log-parser-file-line-error", () => {
        string workdir = "/tmp/belfalas-test-workdir";
        string log = """This is pdfTeX, Version 3.141592653
(/tmp/belfalas-test-workdir/main.tex
/tmp/belfalas-test-workdir/main.tex:18: Undefined control sequence.
l.18 \badmacro
""";
        var diags = BeamerLogParser.parse (log, workdir);
        assert (diags.size == 1);
        assert (diags[0].file == "main.tex");
        assert (diags[0].line == 18);
        assert (diags[0].severity == DiagnosticSeverity.ERROR);
        assert (diags[0].message.contains ("Undefined control sequence"));
    });

    Test.add_func ("/beamer/log-parser-bang-and-warning", () => {
        string log = """LaTeX Warning: Reference `sec:intro' on page 1 undefined on input line 12.
! Missing $ inserted.
<inserted text>
                $
l.25 x_1
""";
        var diags = BeamerLogParser.parse (log, "");
        assert (diags.size == 2);
        assert (diags[0].severity == DiagnosticSeverity.WARNING);
        assert (diags[0].line == 12);
        assert (diags[1].severity == DiagnosticSeverity.ERROR);
        assert (diags[1].line == 25);
        assert (diags[1].message.contains ("Missing $ inserted"));
    });

    return Test.run ();
}
