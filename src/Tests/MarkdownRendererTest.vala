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

    return Test.run ();
}
