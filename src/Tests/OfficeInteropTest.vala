/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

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

    return Test.run ();
}
