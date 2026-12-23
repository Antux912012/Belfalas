/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/markdown/split-outside-fences", () => {
        string md = """# Slide 1
```yaml
---
key: value
---
```
---
# Slide 2
<!-- notes: Speaker note here -->
First bullet
<!-- pause -->
Second bullet
""";
        var slides = MarkdownRenderer.split_slides (md);
        assert (slides.size == 2);
        assert (slides[0].contains ("key: value"));

        var rendered = MarkdownRenderer.render_slide (slides[1], null);
        assert (rendered.notes == "Speaker note here");
        assert (rendered.max_step == 1);
        assert (rendered.html.contains ("data-step=\"1\""));
    });

    Test.add_func ("/markdown/gfm-extensions-and-sanitization", () => {
        string md = """| Col A | Col B |
|---|---|
| ~~old~~ | [link](https://example.org) |

- [x] Done

<script>alert(1)</script><img src="x" onerror="alert(2)">
""";
        string html = MarkdownRenderer.render_markdown_fragment (md, true);
        assert (html.contains ("<table>"));
        assert (html.contains ("<del>old</del>"));
        assert (html.contains ("type=\"checkbox\""));
        assert (!html.contains ("<script>"));
        assert (!html.contains ("onerror"));
    });

    Test.add_func ("/markdown/asset-rewriting", () => {
        var assets = new AssetStore ();
        assets.add_with_id ("pic1", "pic1.png", "image/png", new GLib.Bytes ("PNG".data));

        var rendered_preview = MarkdownRenderer.render_slide ("![alt](assets/pic1.png)", assets, false);
        assert (rendered_preview.html.contains ("belfalas-asset://deck/pic1.png"));

        var rendered_export = MarkdownRenderer.render_slide ("![alt](assets/pic1.png)", assets, true);
        assert (rendered_export.html.contains ("data:image/png;base64,"));
    });

    Test.add_func ("/markdown/sanitizer-xss-hardening", () => {
        string css = "body { color: red; } </Style><script>alert(1)</script> @import url(https://evil.test/x.css);";
        string safe_css = MarkdownRenderer.sanitize_css (css);
        assert (!safe_css.down ().contains ("</style"));
        assert (!safe_css.down ().contains ("@import"));

        string nested = "<scr<script>ipt>alert(1)</script>";
        string safe_nested = MarkdownRenderer.sanitize_html (nested);
        assert (!safe_nested.down ().contains ("<script"));

        string slash_on = "<img/onerror=alert(1) src=\"x\">";
        string safe_slash = MarkdownRenderer.sanitize_html (slash_on);
        assert (!safe_slash.down ().contains ("onerror"));

        string srcdoc_iframe = "<iframe srcdoc=\"<script>alert(1)</script>\"></iframe><div srcdoc=evil>ok</div>";
        string safe_srcdoc = MarkdownRenderer.sanitize_html (srcdoc_iframe);
        assert (!safe_srcdoc.down ().contains ("<iframe"));
        assert (!safe_srcdoc.down ().contains ("srcdoc"));

        string tags = "<svg onload=alert(1)><circle/></svg><meta http-equiv=\"refresh\" content=\"0\"><base href=\"https://evil.test/\"><form action=\"javascript:alert(1)\"></form>";
        string safe_tags = MarkdownRenderer.sanitize_html (tags);
        assert (!safe_tags.down ().contains ("<svg"));
        assert (!safe_tags.down ().contains ("<meta"));
        assert (!safe_tags.down ().contains ("<base"));
        assert (!safe_tags.down ().contains ("<form"));

        string entity_uri = "<a href=\"&#106;avascript:alert(1)\">click</a><a href=\"&#x6a;avascript:alert(2)\">x</a><img src=\"data:image/svg+xml;base64,PHN2Zz4=\">";
        string safe_uri = MarkdownRenderer.sanitize_html (entity_uri);
        assert (!safe_uri.down ().contains ("javascript:"));
        assert (!safe_uri.down ().contains ("data:image/svg+xml"));
    });

    return Test.run ();
}
