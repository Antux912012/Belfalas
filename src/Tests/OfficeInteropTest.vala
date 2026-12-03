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
        bool has_soffice = (Environment.find_program_in_path ("soffice") != null);
        try {
            OfficeInteropService.export_ppt (pres, file);
            assert (has_soffice);
            assert (FileUtils.test (tmp, FileTest.IS_REGULAR));
        } catch (OfficeInteropError.TOOL_MISSING e) {
            assert (!has_soffice);
        } catch (GLib.Error e) {
            assert_not_reached ();
        } finally {
            FileUtils.unlink (tmp);
        }
    });

    return Test.run ();
}
