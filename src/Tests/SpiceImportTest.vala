/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/spice/import-sample-fixture", () => {
        string? fixtures_dir = Environment.get_variable ("BELFALAS_FIXTURES_DIR");
        assert (fixtures_dir != null);
        string path = Path.build_filename (fixtures_dir, "sample.spice");
        var file = File.new_for_path (path);

        try {
            var pres = SpiceImporter.import_file (file);
            assert (pres.save_file == null);
            assert (pres.suggested_filename == "sample.belfalas");
            assert (pres.aspect_ratio == AspectRatio.RATIO_16_9);
            assert (pres.slides.size == 3);
            assert (pres.slides[0].background_pattern == "black-linen.png");
            assert (Gradient.is_gradient (pres.slides[0].background_color));
            assert (pres.slides[0].items.size == 2);
            assert (pres.slides[0].items[0].item_type == CanvasItemType.TEXT);
            assert (pres.slides[1].items[1].item_type == CanvasItemType.SHAPE);
        } catch (GLib.Error e) {
            error ("Spice import failed: %s", e.message);
        }
    });

    Test.add_func ("/spice/html-wrapper-and-placeholders", () => {
        string xml_wrapped = """<html><body><content id="content">
        {"aspect-ratio":1,"slides":[{"background-color":"#112233;","items":[{"type":"text","x":100,"y":100,"w":200,"h":80,"text-data":"{title}"},{"type":"text","x":100,"y":200,"w":200,"h":80,"text-data":"{subtitle}="}]}]}
        </content></body></html>""";

        try {
            var pres = SpiceImporter.import_string (xml_wrapped);
            assert (pres.aspect_ratio == AspectRatio.RATIO_4_3);
            assert (pres.slides.size == 1);
            assert (pres.slides[0].background_color == "#112233");
            assert (pres.slides[0].items[0].text == "Title");
            assert (pres.slides[0].items[1].text == "Subtitle");
        } catch (GLib.Error e) {
            error ("Wrapped spice import failed: %s", e.message);
        }
    });

    return Test.run ();
}
