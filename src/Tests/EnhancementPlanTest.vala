/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

void cleanup_tree (string path) {
    try {
        var dir = Dir.open (path);
        string? name;
        while ((name = dir.read_name ()) != null) {
            string child = Path.build_filename (path, name);
            if (FileUtils.test (child, FileTest.IS_DIR)) {
                cleanup_tree (child);
            } else {
                FileUtils.unlink (child);
            }
        }
    } catch (FileError ignore) {}
    DirUtils.remove (path);
}

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/wp6/masters-items-bib-archive-roundtrip", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-wp6-arch-XXXXXX");
        string path = Path.build_filename (tmp_dir, "deck.belfalas");
        var file = File.new_for_path (path);

        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "Scientific Master Deck";

        var master = new SlideMasterModel ();
        master.id = "master_lab";
        master.name = "Lab Master";
        master.background_hex = "#101824";
        master.footer_text = "Belfalas Research — Slide {slide_number}/{total_slides}";
        var master_logo = new CanvasItemModel (CanvasItemType.SHAPE);
        master_logo.x = 40;
        master_logo.y = 40;
        master_logo.width = 120;
        master_logo.height = 40;
        master_logo.background_color = "#3584e4";
        master.items.add (master_logo);
        pres.masters.add (master);

        var layout = new CustomLayoutModel ();
        layout.id = "layout_split";
        layout.master_id = master.id;
        layout.name = "Split Data";
        pres.custom_layouts.add (layout);

        var bib = new BibEntry ();
        bib.key = "noether1918";
        bib.entry_type = "article";
        bib.author = "Emmy Noether";
        bib.title = "Invariante Variationsprobleme";
        bib.year = "1918";
        bib.venue = "Nachrichten von der Gesellschaft der Wissenschaften";
        bib.doi = "10.1007/BF01451842";
        pres.bibliography.add (bib);

        var slide = new SlideModel ();
        slide.master_id = master.id;
        slide.layout_id = layout.id;
        slide.transition = SlideTransition.MAGIC_MOVE;
        slide.notes = "Discuss conservation laws.";

        var eq = new CanvasItemModel (CanvasItemType.EQUATION);
        eq.latex_source = "\\frac{d}{dt} \\frac{\\partial L}{\\partial \\dot{q}} = \\frac{\\partial L}{\\partial q}";
        eq.text = eq.latex_source;
        eq.rotation_deg = 12.5;
        eq.locked = true;
        slide.items.add (eq);

        var tbl = new CanvasItemModel (CanvasItemType.TABLE);
        tbl.table_json = "[[\"Symmetry\",\"Conserved\"],[\"Time\",\"Energy\"],[\"Space\",\"Momentum\"]]";
        slide.items.add (tbl);

        var ch = new CanvasItemModel (CanvasItemType.CHART);
        ch.chart_json = "{\"kind\":\"bar\",\"title\":\"Trials\",\"labels\":[\"A\",\"B\"],\"series\":[{\"name\":\"Y\",\"values\":[10,20],\"errors\":[1,2]}]}";
        slide.items.add (ch);

        var grp = new CanvasItemModel (CanvasItemType.GROUP);
        var child = new CanvasItemModel (CanvasItemType.SHAPE);
        child.stroke_color = "#ff7800";
        child.stroke_width = 2.5;
        child.shape_kind = "diamond";
        grp.children.add (child);
        slide.items.add (grp);

        pres.slides.add (slide);

        // SHA-256 deduplication + unused canvas pruning check
        var bytes_a = new GLib.Bytes ("IDENTICAL_PNG_PAYLOAD".data);
        var bytes_b = new GLib.Bytes ("IDENTICAL_PNG_PAYLOAD".data);
        var e1 = pres.assets.add_asset_deduplicated (bytes_a, "png");
        var e2 = pres.assets.add_asset_deduplicated (bytes_b, "png");
        assert (e1 != null && e2 != null && e1.id == e2.id);

        var orphan = pres.assets.add_with_id ("orphan1", "orphan1.png", "image/png", new GLib.Bytes ("ORPHAN".data));
        assert (orphan != null);
        var used = pres.assets.add_with_id ("used1", "used1.png", "image/png", new GLib.Bytes ("USED".data));
        assert (used != null);
        var img = new CanvasItemModel (CanvasItemType.IMAGE);
        img.asset_id = "used1";
        slide.items.add (img);

        var storage = new ArchiveStorage ();
        try {
            storage.save (pres, file);
            var loaded = storage.load (file);
            assert (loaded.masters.size == 1);
            assert (loaded.masters[0].id == "master_lab");
            assert (loaded.masters[0].items.size == 1);
            assert (loaded.custom_layouts.size == 1);
            assert (loaded.bibliography.size == 1);
            assert (loaded.bibliography[0].key == "noether1918");
            assert (loaded.slides.size == 1);
            assert (loaded.slides[0].transition == SlideTransition.MAGIC_MOVE);
            assert (loaded.slides[0].master_id == "master_lab");
            assert (loaded.slides[0].items.size == 5);
            assert (loaded.slides[0].items[0].item_type == CanvasItemType.EQUATION);
            assert (loaded.slides[0].items[0].locked == true);
            assert (Math.fabs (loaded.slides[0].items[0].rotation_deg - 12.5) < 0.01);
            assert (loaded.slides[0].items[1].item_type == CanvasItemType.TABLE);
            assert (loaded.slides[0].items[2].item_type == CanvasItemType.CHART);
            assert (loaded.slides[0].items[3].item_type == CanvasItemType.GROUP);
            assert (loaded.slides[0].items[3].children.size == 1);
            assert (loaded.slides[0].items[3].children[0].shape_kind == "diamond");
            assert (loaded.assets.get_by_id ("used1") != null);
            assert (loaded.assets.get_by_id ("orphan1") == null);
        } catch (GLib.Error e) {
            error ("Unexpected error: %s", e.message);
        } finally {
            FileUtils.unlink (path);
            DirUtils.remove (tmp_dir);
        }
    });

    Test.add_func ("/wp6/export-handout-png-svg-html", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-wp6-exp-XXXXXX");
        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "Export Matrix Deck";
        var theme = ThemePreset.get_by_id ("obsidian-studio");
        var s1 = SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TITLE_COVER, AspectRatio.RATIO_16_9, theme);
        s1.notes = "Presenter note on slide 1";
        var tbl = new CanvasItemModel (CanvasItemType.TABLE);
        tbl.x = 120; tbl.y = 400; tbl.width = 500; tbl.height = 220;
        tbl.table_json = "[[\"Gene\",\"Log2FC\"],[\"TP53\",\"2.4\"]]";
        s1.items.add (tbl);
        pres.slides.add (s1);

        var s2 = SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TITLE_BULLETS, AspectRatio.RATIO_16_9, theme);
        pres.slides.add (s2);

        var pdf_handout = File.new_for_path (Path.build_filename (tmp_dir, "handout.pdf"));
        var pdf_notes = File.new_for_path (Path.build_filename (tmp_dir, "notes.pdf"));
        var html_out = File.new_for_path (Path.build_filename (tmp_dir, "deck.html"));
        var png_dir = File.new_for_path (Path.build_filename (tmp_dir, "pngs"));
        var svg_dir = File.new_for_path (Path.build_filename (tmp_dir, "svgs"));

        try {
            ExportService.export_handout_pdf (pres, pdf_handout, PdfExportMode.HANDOUT_4_UP);
            ExportService.export_canvas_pdf (pres, pdf_notes, PdfExportMode.NOTES_PAGES);
            ExportService.export_web_html (pres, html_out);
            ExportService.export_png_deck (pres, png_dir, 96);
            ExportService.export_svg_deck (pres, svg_dir);

            assert (pdf_handout.query_exists ());
            assert (pdf_notes.query_exists ());
            assert (html_out.query_exists ());
            assert (png_dir.get_child ("slide-001.png").query_exists ());
            assert (png_dir.get_child ("slide-002.png").query_exists ());
            assert (svg_dir.get_child ("slide-001.svg").query_exists ());
            assert (svg_dir.get_child ("slide-002.svg").query_exists ());

            string html;
            FileUtils.get_contents (html_out.get_path (), out html);
            assert (html.contains ("slide-counter"));
            assert (html.contains ("TP53"));
        } catch (GLib.Error e) {
            error ("Export error: %s", e.message);
        } finally {
            cleanup_tree (tmp_dir);
        }
    });

    Test.add_func ("/wp6/office-interop-multislide-odp-and-pptx", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-wp6-off-XXXXXX");
        var web = new Presentation (EngineKind.WEB_MARKDOWN);
        web.title = "Markdown Multi";
        web.web_deck.markdown_source = "# Intro\n\nFirst slide\n\n---\n\n# Methods\n\nSecond slide\n";
        var odp_file = File.new_for_path (Path.build_filename (tmp_dir, "multi.odp"));
        var pptx_file = File.new_for_path (Path.build_filename (tmp_dir, "table.pptx"));

        try {
            OfficeInteropService.export_odp (web, odp_file);
            var reimported_odp = OfficeInteropService.import_odp (odp_file);
            assert (reimported_odp.slides.size == 2);

            var canvas = new Presentation (EngineKind.CANVAS);
            var s = new SlideModel ();
            var tbl = new CanvasItemModel (CanvasItemType.TABLE);
            tbl.table_json = "[[\"Col1\",\"Col2\"],[\"V1\",\"V2\"]]";
            s.items.add (tbl);
            canvas.slides.add (s);
            OfficeInteropService.export_pptx (canvas, pptx_file);
            var reimported_pptx = OfficeInteropService.import_pptx (pptx_file);
            assert (reimported_pptx.slides.size >= 1);
        } catch (GLib.Error e) {
            error ("Interop error: %s", e.message);
        } finally {
            FileUtils.unlink (odp_file.get_path ());
            FileUtils.unlink (pptx_file.get_path ());
            DirUtils.remove (tmp_dir);
        }
    });

    Test.add_func ("/wp6/markdown-math-mermaid-and-css-uri", () => {
        var assets = new AssetStore ();
        assets.add_with_id ("bg1", "bg.png", "image/png", new GLib.Bytes ("PNG".data));
        var rendered = MarkdownRenderer.render_slide (
            "# Equations\n\n$$\\int_0^1 x^2 dx$$\n\n```mermaid\ngraph TD\nA-->B\n```\n",
            assets,
            false
        );
        assert (rendered.html.contains ("belfalas-math-display"));
        assert (rendered.html.contains ("class=\"mermaid\""));

        string css_out = MarkdownRenderer.rewrite_assets (
            "body { background-image: url(assets/bg.png); }",
            assets,
            true
        );
        assert (css_out.contains ("data:image/png;base64,"));
    });

    return Test.run ();
}
