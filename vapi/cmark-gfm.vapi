/* SPDX-License-Identifier: GPL-3.0-or-later */
[CCode (cheader_filename = "cmark-gfm.h,cmark-gfm-core-extensions.h,cmark-gfm-extension_api.h")]
namespace CMarkGfm {
    [CCode (cname = "CMARK_OPT_DEFAULT")]
    public const int OPT_DEFAULT;

    [CCode (cname = "CMARK_OPT_UNSAFE")]
    public const int OPT_UNSAFE;

    [CCode (cname = "cmark_gfm_core_extensions_ensure_registered")]
    public void ensure_extensions_registered ();

    [Compact]
    [CCode (cname = "cmark_syntax_extension")]
    public class SyntaxExtension {
    }

    [CCode (cname = "cmark_find_syntax_extension")]
    public unowned SyntaxExtension? find_syntax_extension (string name);

    [Compact]
    [CCode (cname = "cmark_llist")]
    public class LList {
    }

    [Compact]
    [CCode (cname = "cmark_node", free_function = "cmark_node_free")]
    public class Node {
    }

    [Compact]
    [CCode (cname = "cmark_parser", free_function = "cmark_parser_free")]
    public class Parser {
        [CCode (cname = "cmark_parser_new")]
        public Parser (int options);

        [CCode (cname = "cmark_parser_attach_syntax_extension")]
        public int attach_syntax_extension (SyntaxExtension extension);

        [CCode (cname = "cmark_parser_feed")]
        public void feed (string buffer, size_t len);

        [CCode (cname = "cmark_parser_finish")]
        public Node finish ();

        [CCode (cname = "cmark_parser_get_syntax_extensions")]
        public unowned LList? get_syntax_extensions ();
    }

    [CCode (cname = "cmark_render_html")]
    public string render_html (Node root, int options, LList? extensions);
}
