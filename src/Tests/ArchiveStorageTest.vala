/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

void write_raw_zip_entry (string zip_path, string entry_name, Archive.FileType ftype, string content) {
    var writer = new Archive.Write ();
    writer.set_format_zip ();
    assert (writer.open_filename (zip_path) == Archive.Result.OK);

    var entry = new Archive.Entry ();
    entry.set_pathname (entry_name);
    entry.set_filetype (ftype);
    entry.set_perm (0644);
    entry.set_size ((Archive.int64_t) content.data.length);
    if (ftype == (Archive.FileType) Posix.S_IFLNK) {
        entry.set_symlink ("/etc/passwd");
    }
    assert (writer.write_header (entry) == Archive.Result.OK);
    if (ftype == (Archive.FileType) Posix.S_IFREG && content.data.length > 0) {
        writer.write_data (content.data);
    }
    assert (writer.close () == Archive.Result.OK);
}

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/storage/roundtrip-canvas-and-beamer", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-test-XXXXXX");
        string path = Path.build_filename (tmp_dir, "deck.belfalas");
        var file = File.new_for_path (path);

        var pres = new Presentation (EngineKind.LATEX_BEAMER);
        pres.title = "Test Deck";
        pres.beamer_deck.tex_source = "\\documentclass{beamer}\n\\begin{document}\n\\frame{Hello}\n\\end{document}\n";
        pres.beamer_deck.cached_pdf_bytes = new GLib.Bytes ("%PDF-1.4\n".data);
        pres.assets.add_with_id ("img1", "img1.png", "image/png", new GLib.Bytes ("PNGDATA".data));

        var storage = new ArchiveStorage ();
        try {
            storage.save (pres, file);
            var loaded = storage.load (file);
            assert (loaded.title == "Test Deck");
            assert (loaded.engine == EngineKind.LATEX_BEAMER);
            assert (loaded.beamer_deck != null);
            assert (!loaded.beamer_deck.trusted_for_autocompile);
            assert (loaded.beamer_deck.cached_pdf_bytes != null);
            assert (loaded.assets.get_by_id ("img1") != null);
        } catch (GLib.Error e) {
            error ("Unexpected error: %s", e.message);
        } finally {
            FileUtils.unlink (path);
            DirUtils.remove (tmp_dir);
        }
    });

    Test.add_func ("/storage/reject-zip-slip", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-slip-XXXXXX");
        string path = Path.build_filename (tmp_dir, "evil.belfalas");
        write_raw_zip_entry (path, "../evil.txt", (Archive.FileType) Posix.S_IFREG, "pwned");

        var storage = new ArchiveStorage ();
        bool rejected = false;
        try {
            storage.load (File.new_for_path (path));
        } catch (StorageError.SECURITY_VIOLATION e) {
            rejected = true;
        } catch (GLib.Error e) {
            error ("Wrong error: %s", e.message);
        } finally {
            FileUtils.unlink (path);
            DirUtils.remove (tmp_dir);
        }
        assert (rejected);
    });

    Test.add_func ("/storage/reject-symlink", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-sym-XXXXXX");
        string path = Path.build_filename (tmp_dir, "sym.belfalas");
        write_raw_zip_entry (path, "manifest.json", (Archive.FileType) Posix.S_IFLNK, "");

        var storage = new ArchiveStorage ();
        bool rejected = false;
        try {
            storage.load (File.new_for_path (path));
        } catch (StorageError.SECURITY_VIOLATION e) {
            rejected = true;
        } catch (GLib.Error e) {
            error ("Wrong error: %s", e.message);
        } finally {
            FileUtils.unlink (path);
            DirUtils.remove (tmp_dir);
        }
        assert (rejected);
    });

    Test.add_func ("/storage/roundtrip-fonts-and-asset-dedup", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-font-XXXXXX");
        string path = Path.build_filename (tmp_dir, "fonts.belfalas");
        var file = File.new_for_path (path);

        var pres = new Presentation (EngineKind.CANVAS);
        pres.title = "Font Deck";
        var slide = new SlideModel ();
        pres.slides.add (slide);
        var font_bytes = new GLib.Bytes ("FAKE_TTF_FONT_DATA".data);
        var f_entry = pres.assets.add_asset_deduplicated (font_bytes, "ttf", "font/ttf");
        assert (f_entry != null);
        // O(1) dedup returns existing entry for identical payload
        var f_dup = pres.assets.add_asset_deduplicated (font_bytes, "ttf", "font/ttf");
        assert (f_dup == f_entry);

        // Replace and remove consistency on AssetStore
        pres.assets.add_with_id ("rep1", "old_name.png", "image/png", new GLib.Bytes ("AAA".data));
        pres.assets.add_with_id ("rep1", "new_name.png", "image/png", new GLib.Bytes ("BBB".data));
        assert (pres.assets.get_by_filename ("old_name.png") == null);
        assert (pres.assets.get_by_filename ("new_name.png") != null);
        assert (pres.assets.remove ("rep1"));
        assert (pres.assets.get_by_id ("rep1") == null);

        var storage = new ArchiveStorage ();
        try {
            storage.save (pres, file);
            var loaded = storage.load (file);
            var loaded_font = loaded.assets.get_by_id (f_entry.id);
            assert (loaded_font != null);
            assert (loaded_font.mime_type == "font/ttf");
            assert (loaded_font.filename == f_entry.filename);
        } catch (GLib.Error e) {
            error ("Unexpected error: %s", e.message);
        } finally {
            FileUtils.unlink (path);
            DirUtils.remove (tmp_dir);
        }
    });

    Test.add_func ("/storage/recursion-depth-cap-and-slide-clamp", () => {
        string tmp_dir = DirUtils.make_tmp ("belfalas-depth-XXXXXX");
        string path = Path.build_filename (tmp_dir, "deep.belfalas");

        var sb = new StringBuilder ();
        sb.append ("{\"schema_version\":\"1.0\",\"engine\":\"canvas\",\"current_slide_index\":999,\"preview_slide_index\":-5,\"slides\":[{\"items\":[");
        int nesting = 50;
        for (int i = 0; i < nesting; i++) {
            sb.append ("{\"type\":\"group\",\"children\":[");
        }
        sb.append ("{\"type\":\"text\",\"text\":\"leaf\"}");
        for (int i = 0; i < nesting; i++) {
            sb.append ("]}");
        }
        sb.append ("]}]}");

        write_raw_zip_entry (path, "manifest.json", (Archive.FileType) Posix.S_IFREG, sb.str);

        var storage = new ArchiveStorage ();
        try {
            var loaded = storage.load (File.new_for_path (path));
            assert (loaded.slides.size == 1);
            assert (loaded.current_slide_index == 0);
            assert (loaded.preview_slide_index == 0);

            int depth = 0;
            var cur = loaded.slides[0].items[0];
            while (cur.children.size > 0) {
                cur = cur.children[0];
                depth++;
            }
            assert (depth <= 32);
        } catch (GLib.Error e) {
            error ("Unexpected error: %s", e.message);
        } finally {
            FileUtils.unlink (path);
            DirUtils.remove (tmp_dir);
        }
    });

    return Test.run ();
}
