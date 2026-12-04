/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

void verify_zip_contains (string path, string[] required_entries) {
    var reader = new Archive.Read ();
    reader.support_format_zip ();
    assert (reader.open_filename (path, 16384) == Archive.Result.OK);

    var found = new Gee.HashSet<string> ();
    unowned Archive.Entry entry;
    while (reader.next_header (out entry) == Archive.Result.OK) {
        string? name = entry.pathname ();
        if (name != null) {
            found.add (name);
        }
        reader.read_data_skip ();
    }

    foreach (string req in required_entries) {
        assert (found.contains (req));
    }
}

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/office/odp-roundtrip", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "ODP Test Deck";
        pres.slides.clear ();
        var slide = new SlideModel ();
        var txt = new CanvasItemModel (CanvasItemType.TEXT);
        txt.text = "Hello OpenDocument";
        slide.items.add (txt);
        pres.slides.add (slide);

        string tmp = Path.build_filename (Environment.get_tmp_dir (), "belfalas-test.odp");
        var file = GLib.File.new_for_path (tmp);
        try {
            OfficeInteropService.export_odp (pres, file);
            verify_zip_contains (tmp, { "mimetype", "content.xml", "styles.xml", "META-INF/manifest.xml" });
            var loaded = OfficeInteropService.import_odp (file);
            assert (loaded.slides.size == 1);
            assert (loaded.slides[0].items.size == 1);
            assert (loaded.slides[0].items[0].text == "Hello OpenDocument");
        } catch (GLib.Error e) {
            assert_not_reached ();
        } finally {
            FileUtils.unlink (tmp);
        }
    });

    Test.add_func ("/office/pptx-roundtrip", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "PPTX Test Deck";
        pres.slides.clear ();
        var slide = new SlideModel ();
        var txt = new CanvasItemModel (CanvasItemType.TEXT);
        txt.text = "Hello PowerPoint";
        slide.items.add (txt);
        pres.slides.add (slide);

        string tmp = Path.build_filename (Environment.get_tmp_dir (), "belfalas-test.pptx");
        var file = GLib.File.new_for_path (tmp);
        try {
            OfficeInteropService.export_pptx (pres, file);
            verify_zip_contains (tmp, { "[Content_Types].xml", "_rels/.rels", "ppt/presentation.xml", "ppt/slides/slide1.xml" });
            var loaded = OfficeInteropService.import_pptx (file);
            assert (loaded.slides.size == 1);
            assert (loaded.slides[0].items.size == 1);
            assert (loaded.slides[0].items[0].text == "Hello PowerPoint");
        } catch (GLib.Error e) {
            assert_not_reached ();
        } finally {
            FileUtils.unlink (tmp);
        }
    });

    Test.add_func ("/office/keynote-roundtrip", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "Keynote Test Deck";
        pres.slides.clear ();
        var slide = new SlideModel ();
        var txt = new CanvasItemModel (CanvasItemType.TEXT);
        txt.text = "Hello Keynote";
        slide.items.add (txt);
        pres.slides.add (slide);

        string tmp = Path.build_filename (Environment.get_tmp_dir (), "belfalas-test.key");
        var file = GLib.File.new_for_path (tmp);
        try {
            OfficeInteropService.export_keynote (pres, file);
            var loaded = OfficeInteropService.import_keynote (file);
            assert (loaded.slides.size == 1);
            assert (loaded.slides[0].items.size == 1);
            assert (loaded.slides[0].items[0].item_type == CanvasItemType.IMAGE);
        } catch (GLib.Error e) {
            assert_not_reached ();
        } finally {
            FileUtils.unlink (tmp);
        }
    });

    Test.add_func ("/office/ppt-ole2-roundtrip", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "OLE2 PPT Test Deck";
        pres.author = "Belfalas";
        pres.slides.clear ();
        var slide = new SlideModel ();
        var txt = new CanvasItemModel (CanvasItemType.TEXT);
        txt.text = "Hello Native OLE2 PowerPoint";
        slide.items.add (txt);
        pres.slides.add (slide);

        string tmp = Path.build_filename (Environment.get_tmp_dir (), "belfalas-test-ole2.ppt");
        var file = GLib.File.new_for_path (tmp);
        try {
            OfficeInteropService.export_ppt_ole2 (pres, file);
            uint8[] raw;
            FileUtils.get_data (tmp, out raw);
            assert (raw.length >= 512);
            assert (raw[0] == 0xD0 && raw[1] == 0xCF && raw[2] == 0x11 && raw[3] == 0xE0);
            assert (raw[4] == 0xA1 && raw[5] == 0xB1 && raw[6] == 0x1A && raw[7] == 0xE1);

            var loaded = OfficeInteropService.import_ppt_ole2 (file);
            assert (loaded.slides.size == 1);
            assert (loaded.slides[0].items.size == 1);
            assert (loaded.slides[0].items[0].text == "Hello Native OLE2 PowerPoint");
        } catch (GLib.Error e) {
            error ("OLE2 PPT roundtrip failed: %s", e.message);
        } finally {
            FileUtils.unlink (tmp);
        }
    });

    Test.add_func ("/office/ppt-export", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "PPT Test Deck";
        pres.slides.clear ();
        var slide = new SlideModel ();
        var txt = new CanvasItemModel (CanvasItemType.TEXT);
        txt.text = "Hello Legacy PPT";
        slide.items.add (txt);
        pres.slides.add (slide);

        string tmp = Path.build_filename (Environment.get_tmp_dir (), "belfalas-test.ppt");
        var file = GLib.File.new_for_path (tmp);
        try {
            OfficeInteropService.export_ppt (pres, file);
            assert (FileUtils.test (tmp, FileTest.IS_REGULAR));
        } catch (GLib.Error e) {
            assert_not_reached ();
        } finally {
            FileUtils.unlink (tmp);
        }
    });

    return Test.run ();
}
