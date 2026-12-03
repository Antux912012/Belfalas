/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;
using Belfalas.Engines.Canvas;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/canvas/render-texture-and-export-pdf", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        pres.aspect_ratio = AspectRatio.RATIO_16_9;
        var theme = ThemePreset.get_by_id ("obsidian-studio");

        var s1 = SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TITLE_COVER, pres.aspect_ratio, theme);
        s1.background_color = "linear-gradient(135deg, #18191E 0%, #24262E 100%)";

        // Create a tiny 16x16 PNG in memory and attach as IMAGE item
        var img_surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, 16, 16);
        var img_cr = new Cairo.Context (img_surf);
        img_cr.set_source_rgb (0.2, 0.5, 0.9);
        img_cr.paint ();
        var png_buf = new GLib.ByteArray ();
        img_surf.write_to_png_stream ((data) => {
            png_buf.append (data);
            return Cairo.Status.SUCCESS;
        });
        var entry = pres.assets.add_bytes (new GLib.Bytes (png_buf.data), "png");
        assert (entry != null);

        var img_item = new CanvasItemModel (CanvasItemType.IMAGE);
        img_item.asset_id = entry.id;
        img_item.x = 100.0;
        img_item.y = 100.0;
        img_item.width = 200.0;
        img_item.height = 150.0;
        img_item.border_radius = 12;
        s1.items.add (img_item);

        var s2 = SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TWO_COLUMNS, pres.aspect_ratio, theme);
        pres.slides.add (s1);
        pres.slides.add (s2);

        // Test render_to_texture
        var tex = CanvasRenderer.render_to_texture (s1, pres.assets, 640, 360, int.MAX, pres.aspect_ratio);
        assert (tex.get_width () == 640);
        assert (tex.get_height () == 360);

        // Test export_canvas_pdf
        string tmp_pdf = Path.build_filename (Environment.get_tmp_dir (), "belfalas-canvas-test.pdf");
        var dest = GLib.File.new_for_path (tmp_pdf);
        try {
            ExportService.export_canvas_pdf (pres, dest);
            assert (FileUtils.test (tmp_pdf, FileTest.IS_REGULAR));

            uint8[] pdf_bytes;
            FileUtils.get_data (tmp_pdf, out pdf_bytes);
            assert (pdf_bytes.length > 5);
            assert (pdf_bytes[0] == '%' && pdf_bytes[1] == 'P' && pdf_bytes[2] == 'D' && pdf_bytes[3] == 'F' && pdf_bytes[4] == '-');

            var doc = new Poppler.Document.from_file (dest.get_uri (), null);
            assert (doc.get_n_pages () == 2);
            double pw, ph;
            doc.get_page (0).get_size (out pw, out ph);
            assert (Math.fabs ((pw / ph) - (16.0 / 9.0)) < 0.02);
        } catch (GLib.Error e) {
            error ("Canvas PDF export failed: %s", e.message);
        } finally {
            FileUtils.unlink (tmp_pdf);
        }
    });

    return Test.run ();
}
