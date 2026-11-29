/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Services {

    public class ArchiveStorage : GLib.Object, IProjectStorage {
        private const size_t MAX_MANIFEST_BYTES = 10 * 1024 * 1024;
        private const size_t MAX_TEXT_BYTES = 5 * 1024 * 1024;
        private const size_t MAX_CACHED_PDF_BYTES = 25 * 1024 * 1024;
        private const size_t MAX_ASSET_BYTES = 50 * 1024 * 1024;
        private const size_t MAX_TOTAL_BYTES = 200 * 1024 * 1024;
        private const int MAX_ENTRIES = 1000;

        private static bool is_allowed_path (string? path, out size_t max_bytes) {
            max_bytes = 0;
            if (path == null || path.length == 0) return false;
            if (path.has_prefix ("/") || path.contains ("..") || path.contains ("\\")) {
                return false;
            }
            // Reject embedded NUL bytes
            if (path.data.length != path.length) return false;

            switch (path) {
                case "manifest.json":
                    max_bytes = MAX_MANIFEST_BYTES;
                    return true;
                case "preview.png":
                    max_bytes = MAX_ASSET_BYTES;
                    return true;
                case "web/slides.md":
                case "web/template.html":
                case "web/theme.css":
                case "beamer/main.tex":
                    max_bytes = MAX_TEXT_BYTES;
                    return true;
                case "beamer/cached.pdf":
                    max_bytes = MAX_CACHED_PDF_BYTES;
                    return true;
                default:
                    if (path.has_prefix ("assets/")) {
                        string fname = path.substring ("assets/".length);
                        if (AssetStore.is_valid_filename (fname)) {
                            max_bytes = MAX_ASSET_BYTES;
                            return true;
                        }
                    }
                    return false;
            }
        }

        private static GLib.Bytes read_entry_bytes (
            Archive.Read archive,
            size_t max_entry_bytes,
            ref size_t total_bytes
        ) throws StorageError {
            var builder = new GLib.ByteArray ();
            uint8[] buf = new uint8[65536];

            while (true) {
                ssize_t n = archive.read_data (buf);
                if (n < 0) {
                    throw new StorageError.INVALID_ARCHIVE ("Failed reading archive entry: %s", archive.error_string ());
                }
                if (n == 0) break;

                size_t chunk = (size_t) n;
                if (builder.len + chunk > max_entry_bytes) {
                    throw new StorageError.SIZE_LIMIT_EXCEEDED ("Archive entry exceeds maximum allowed size");
                }
                if (total_bytes + chunk > MAX_TOTAL_BYTES) {
                    throw new StorageError.SIZE_LIMIT_EXCEEDED ("Archive total uncompressed size exceeds 200 MB limit");
                }
                total_bytes += chunk;
                builder.append (buf[0:chunk]);
            }

            return GLib.ByteArray.free_to_bytes ((owned) builder);
        }

        public Presentation load (GLib.File file) throws GLib.Error {
            string? path = file.get_path ();
            if (path == null) {
                throw new StorageError.IO_FAILED ("Archive file must have a local filesystem path");
            }

            var archive = new Archive.Read ();
            archive.support_format_zip ();

            if (archive.open_filename (path, 65536) != Archive.Result.OK) {
                throw new StorageError.INVALID_ARCHIVE ("Could not open ZIP archive: %s", archive.error_string ());
            }

            var entries = new Gee.HashMap<string, GLib.Bytes> ();
            int entry_count = 0;
            size_t total_bytes = 0;

            unowned Archive.Entry entry;
            Archive.Result res;
            while ((res = archive.next_header (out entry)) == Archive.Result.OK) {
                entry_count++;
                if (entry_count > MAX_ENTRIES) {
                    throw new StorageError.SIZE_LIMIT_EXCEEDED ("Archive exceeds maximum of %d entries", MAX_ENTRIES);
                }

                string? entry_path = entry.pathname ();
                // Reject non-regular files (symlinks, directories, FIFOs, devices)
                if (((Posix.mode_t) entry.filetype () & Posix.S_IFMT) != Posix.S_IFREG) {
                    throw new StorageError.SECURITY_VIOLATION ("Non-regular archive entry rejected: %s", entry_path ?? "<null>");
                }

                size_t max_bytes;
                if (!is_allowed_path (entry_path, out max_bytes)) {
                    throw new StorageError.SECURITY_VIOLATION ("Disallowed archive path: %s", entry_path ?? "<null>");
                }

                entries[entry_path] = read_entry_bytes (archive, max_bytes, ref total_bytes);
            }

            if (res != Archive.Result.EOF) {
                throw new StorageError.INVALID_ARCHIVE ("Corrupt ZIP archive: %s", archive.error_string ());
            }

            if (!entries.has_key ("manifest.json")) {
                throw new StorageError.INVALID_ARCHIVE ("Missing manifest.json in archive");
            }

            var manifest_bytes = entries["manifest.json"];
            string manifest_str = (string) manifest_bytes.get_data ();
            // Ensure null-terminated string of exact length
            manifest_str = manifest_str.substring (0, (long) manifest_bytes.get_size ());

            var parser = new Json.Parser ();
            parser.load_from_data (manifest_str, (ssize_t) manifest_bytes.get_size ());
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                throw new StorageError.INVALID_ARCHIVE ("manifest.json root must be a JSON object");
            }

            var obj = root.get_object ();
            string schema_ver = obj.has_member ("schema_version") ? obj.get_string_member ("schema_version") : "1.0";
            if (!is_compatible_version (schema_ver)) {
                throw new StorageError.UNSUPPORTED_VERSION ("Unsupported presentation schema version: %s", schema_ver);
            }

            var engine = EngineKind.from_string_id (
                obj.has_member ("engine") ? obj.get_string_member ("engine") : "canvas"
            );
            var pres = new Presentation (engine);
            pres.schema_version = schema_ver;
            pres.aspect_ratio = AspectRatio.from_string_id (
                obj.has_member ("aspect_ratio") ? obj.get_string_member ("aspect_ratio") : "16:9"
            );
            pres.theme_id = obj.has_member ("theme_id") ? obj.get_string_member ("theme_id") : "obsidian-studio";
            pres.title = obj.has_member ("title") ? obj.get_string_member ("title") : "Untitled Presentation";
            pres.author = obj.has_member ("author") ? obj.get_string_member ("author") : "";
            pres.current_slide_index = obj.has_member ("current_slide_index") ? (int) obj.get_int_member ("current_slide_index") : 0;
            pres.preview_slide_index = obj.has_member ("preview_slide_index") ? (int) obj.get_int_member ("preview_slide_index") : 0;
            pres.save_file = file;
            pres.suggested_filename = file.get_basename () ?? "presentation.belfalas";
            pres.dirty = false;

            if (entries.has_key ("preview.png")) {
                pres.preview_png = entries["preview.png"];
            }

            // Load assets metadata
            var asset_meta = new Gee.HashMap<string, Json.Object> ();
            if (obj.has_member ("assets") && obj.get_member ("assets").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var node in obj.get_array_member ("assets").get_elements ()) {
                    if (node.get_node_type () != Json.NodeType.OBJECT) continue;
                    var aobj = node.get_object ();
                    if (aobj.has_member ("filename")) {
                        asset_meta[aobj.get_string_member ("filename")] = aobj;
                    }
                }
            }

            foreach (var kv in entries.entries) {
                if (kv.key.has_prefix ("assets/")) {
                    string fname = kv.key.substring ("assets/".length);
                    string id = fname;
                    int dot = fname.last_index_of_char ('.');
                    if (dot > 0) id = fname.substring (0, dot);
                    string mime = AssetStore.guess_mime_type (fname);
                    if (asset_meta.has_key (fname)) {
                        var m = asset_meta[fname];
                        if (m.has_member ("id")) id = m.get_string_member ("id");
                        if (m.has_member ("mime_type")) mime = m.get_string_member ("mime_type");
                    }
                    pres.assets.add_with_id (id, fname, mime, kv.value);
                }
            }

            // Load slides
            if (obj.has_member ("slides") && obj.get_member ("slides").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var snode in obj.get_array_member ("slides").get_elements ()) {
                    if (snode.get_node_type () != Json.NodeType.OBJECT) continue;
                    pres.slides.add (parse_slide (snode.get_object ()));
                }
            }

            // Load Web deck
            if (engine == EngineKind.WEB_MARKDOWN) {
                var web = pres.web_deck ?? new WebDeckModel ();
                if (obj.has_member ("web") && obj.get_member ("web").get_node_type () == Json.NodeType.OBJECT) {
                    var wobj = obj.get_object_member ("web");
                    if (wobj.has_member ("theme_id")) web.theme_id = wobj.get_string_member ("theme_id");
                    if (wobj.has_member ("theme_overrides") && wobj.get_member ("theme_overrides").get_node_type () == Json.NodeType.OBJECT) {
                        var ov = wobj.get_object_member ("theme_overrides");
                        foreach (string k in ov.get_members ()) {
                            web.theme_overrides[k] = ov.get_string_member (k);
                        }
                    }
                }
                if (entries.has_key ("web/slides.md")) web.markdown_source = bytes_to_utf8 (entries["web/slides.md"]);
                if (entries.has_key ("web/template.html")) web.html_template = bytes_to_utf8 (entries["web/template.html"]);
                if (entries.has_key ("web/theme.css")) web.css_stylesheet = bytes_to_utf8 (entries["web/theme.css"]);
                pres.web_deck = web;
            }

            // Load Beamer deck
            if (engine == EngineKind.LATEX_BEAMER) {
                var beamer = pres.beamer_deck ?? new BeamerDeckModel ();
                beamer.trusted_for_autocompile = false; // Untrusted until user clicks Compile
                if (obj.has_member ("beamer") && obj.get_member ("beamer").get_node_type () == Json.NodeType.OBJECT) {
                    var bobj = obj.get_object_member ("beamer");
                    if (bobj.has_member ("theme_id")) beamer.theme_id = bobj.get_string_member ("theme_id");
                    if (bobj.has_member ("beamer_theme")) beamer.beamer_theme = bobj.get_string_member ("beamer_theme");
                    if (bobj.has_member ("color_theme")) beamer.color_theme = bobj.get_string_member ("color_theme");
                    if (bobj.has_member ("font_size_pt")) beamer.font_size_pt = (int) bobj.get_int_member ("font_size_pt");
                    if (bobj.has_member ("per_page_notes") && bobj.get_member ("per_page_notes").get_node_type () == Json.NodeType.OBJECT) {
                        var notes_obj = bobj.get_object_member ("per_page_notes");
                        foreach (string k in notes_obj.get_members ()) {
                            int page_idx;
                            if (int.try_parse (k, out page_idx)) {
                                beamer.per_page_notes[page_idx] = notes_obj.get_string_member (k);
                            }
                        }
                    }
                }
                if (entries.has_key ("beamer/main.tex")) beamer.tex_source = bytes_to_utf8 (entries["beamer/main.tex"]);
                if (entries.has_key ("beamer/cached.pdf")) beamer.cached_pdf_bytes = entries["beamer/cached.pdf"];
                pres.beamer_deck = beamer;
            }

            return pres;
        }

        private static bool is_compatible_version (string version) {
            string[] parts = version.strip ().split (".");
            if (parts.length == 0) return false;
            int major;
            if (!int.try_parse (parts[0], out major)) return false;
            return major <= 1;
        }

        private static string bytes_to_utf8 (GLib.Bytes b) {
            unowned uint8[] data = b.get_data ();
            if (data.length == 0) return "";
            var sb = new StringBuilder ();
            sb.append_len ((string) data, data.length);
            return sb.str;
        }

        private static SlideModel parse_slide (Json.Object sobj) {
            var slide = new SlideModel ();
            if (sobj.has_member ("id")) slide.id = sobj.get_string_member ("id");
            if (sobj.has_member ("background_color")) slide.background_color = sobj.get_string_member ("background_color");
            if (sobj.has_member ("background_pattern") && !sobj.get_null_member ("background_pattern")) {
                string pat = sobj.get_string_member ("background_pattern");
                if (Utils.is_valid_pattern_name (pat)) {
                    slide.background_pattern = pat;
                }
            }
            if (sobj.has_member ("transition")) {
                slide.transition = SlideTransition.from_string_id (sobj.get_string_member ("transition"));
            }
            if (sobj.has_member ("notes")) slide.notes = sobj.get_string_member ("notes");

            if (sobj.has_member ("items") && sobj.get_member ("items").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var inode in sobj.get_array_member ("items").get_elements ()) {
                    if (inode.get_node_type () != Json.NodeType.OBJECT) continue;
                    slide.items.add (parse_item (inode.get_object ()));
                }
            }
            return slide;
        }

        private static CanvasItemModel parse_item (Json.Object iobj) {
            var type = CanvasItemType.from_string_id (
                iobj.has_member ("type") ? iobj.get_string_member ("type") : "text"
            );
            var item = new CanvasItemModel (type);
            if (iobj.has_member ("id")) item.id = iobj.get_string_member ("id");
            if (iobj.has_member ("build_step")) item.build_step = ((int) iobj.get_int_member ("build_step")).clamp (0, 20);
            if (iobj.has_member ("x")) item.x = iobj.get_double_member ("x");
            if (iobj.has_member ("y")) item.y = iobj.get_double_member ("y");
            if (iobj.has_member ("width")) item.width = Math.fmax (40.0, iobj.get_double_member ("width"));
            if (iobj.has_member ("height")) item.height = Math.fmax (40.0, iobj.get_double_member ("height"));

            if (iobj.has_member ("text")) item.text = iobj.get_string_member ("text");
            if (iobj.has_member ("font_family")) item.font_family = iobj.get_string_member ("font_family");
            if (iobj.has_member ("font_size")) item.font_size = ((int) iobj.get_int_member ("font_size")).clamp (4, 500);
            if (iobj.has_member ("font_style")) item.font_style = iobj.get_string_member ("font_style");
            if (iobj.has_member ("color")) item.color = iobj.get_string_member ("color");
            if (iobj.has_member ("justification")) item.justification = ((int) iobj.get_int_member ("justification")).clamp (0, 3);
            if (iobj.has_member ("vertical_align")) item.vertical_align = ((int) iobj.get_int_member ("vertical_align")).clamp (0, 2);

            if (iobj.has_member ("background_color")) item.background_color = iobj.get_string_member ("background_color");
            if (iobj.has_member ("border_radius")) item.border_radius = ((int) iobj.get_int_member ("border_radius")).clamp (0, 50);

            if (iobj.has_member ("asset_id")) item.asset_id = iobj.get_string_member ("asset_id");
            if (iobj.has_member ("fit_mode")) item.fit_mode = ImageFitMode.from_string_id (iobj.get_string_member ("fit_mode"));

            return item;
        }

        public void save (Presentation pres, GLib.File target_file) throws GLib.Error {
            string? target_path = target_file.get_path ();
            if (target_path == null) {
                throw new StorageError.IO_FAILED ("Target file must have a local filesystem path");
            }

            string parent_dir = Path.get_dirname (target_path);
            string base_name = Path.get_basename (target_path);
            string tmp_path = Path.build_filename (parent_dir, ".%s.tmp.%s".printf (base_name, GLib.Uuid.string_random ()));
            var tmp_file = GLib.File.new_for_path (tmp_path);

            var writer = new Archive.Write ();
            writer.set_format_zip ();
            if (writer.open_filename (tmp_path) != Archive.Result.OK) {
                throw new StorageError.IO_FAILED ("Could not open temp archive for writing: %s", writer.error_string ());
            }

            try {
                string manifest_json = serialize_manifest (pres);
                write_zip_entry (writer, "manifest.json", new GLib.Bytes (manifest_json.data));

                if (pres.preview_png != null) {
                    write_zip_entry (writer, "preview.png", pres.preview_png);
                }

                foreach (var asset in pres.assets.list_all ()) {
                    if (AssetStore.is_valid_filename (asset.filename)) {
                        write_zip_entry (writer, "assets/" + asset.filename, asset.data);
                    }
                }

                if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                    write_zip_entry (writer, "web/slides.md", new GLib.Bytes (pres.web_deck.markdown_source.data));
                    write_zip_entry (writer, "web/template.html", new GLib.Bytes (pres.web_deck.html_template.data));
                    write_zip_entry (writer, "web/theme.css", new GLib.Bytes (pres.web_deck.css_stylesheet.data));
                }

                if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                    write_zip_entry (writer, "beamer/main.tex", new GLib.Bytes (pres.beamer_deck.tex_source.data));
                    if (pres.beamer_deck.cached_pdf_bytes != null &&
                        pres.beamer_deck.cached_pdf_bytes.get_size () <= MAX_CACHED_PDF_BYTES) {
                        write_zip_entry (writer, "beamer/cached.pdf", pres.beamer_deck.cached_pdf_bytes);
                    }
                }

                if (writer.close () != Archive.Result.OK) {
                    throw new StorageError.IO_FAILED ("Failed closing ZIP archive: %s", writer.error_string ());
                }

                tmp_file.move (target_file, GLib.FileCopyFlags.OVERWRITE);
                pres.save_file = target_file;
                pres.dirty = false;
            } catch (GLib.Error e) {
                try {
                    if (tmp_file.query_exists ()) tmp_file.delete ();
                } catch (GLib.Error ignore) {}
                throw e;
            }
        }

        private static void write_zip_entry (Archive.Write writer, string path, GLib.Bytes bytes) throws StorageError {
            var entry = new Archive.Entry ();
            entry.set_pathname (path);
            entry.set_filetype ((Archive.FileType) Posix.S_IFREG);
            entry.set_perm (0644);
            entry.set_size ((Archive.int64_t) bytes.get_size ());

            if (writer.write_header (entry) != Archive.Result.OK) {
                throw new StorageError.IO_FAILED ("Failed writing ZIP header for %s: %s", path, writer.error_string ());
            }
            unowned uint8[] data = bytes.get_data ();
            if (data.length > 0) {
                ssize_t written = writer.write_data (data);
                if (written < 0) {
                    throw new StorageError.IO_FAILED ("Failed writing ZIP data for %s: %s", path, writer.error_string ());
                }
            }
        }

        private static string serialize_manifest (Presentation pres) {
            var builder = new Json.Builder ();
            builder.begin_object ();

            builder.set_member_name ("schema_version");
            builder.add_string_value (pres.schema_version);
            builder.set_member_name ("engine");
            builder.add_string_value (pres.engine.to_string_id ());
            builder.set_member_name ("aspect_ratio");
            builder.add_string_value (pres.aspect_ratio.to_string_id ());
            builder.set_member_name ("theme_id");
            builder.add_string_value (pres.theme_id);
            builder.set_member_name ("title");
            builder.add_string_value (pres.title);
            builder.set_member_name ("author");
            builder.add_string_value (pres.author);
            builder.set_member_name ("current_slide_index");
            builder.add_int_value (pres.current_slide_index);
            builder.set_member_name ("preview_slide_index");
            builder.add_int_value (pres.preview_slide_index);

            builder.set_member_name ("assets");
            builder.begin_array ();
            foreach (var asset in pres.assets.list_all ()) {
                builder.begin_object ();
                builder.set_member_name ("id");
                builder.add_string_value (asset.id);
                builder.set_member_name ("filename");
                builder.add_string_value (asset.filename);
                builder.set_member_name ("mime_type");
                builder.add_string_value (asset.mime_type);
                builder.end_object ();
            }
            builder.end_array ();

            builder.set_member_name ("slides");
            builder.begin_array ();
            foreach (var slide in pres.slides) {
                builder.begin_object ();
                builder.set_member_name ("id");
                builder.add_string_value (slide.id);
                builder.set_member_name ("background_color");
                builder.add_string_value (slide.background_color);
                builder.set_member_name ("background_pattern");
                if (slide.background_pattern != null) {
                    builder.add_string_value (slide.background_pattern);
                } else {
                    builder.add_null_value ();
                }
                builder.set_member_name ("transition");
                builder.add_string_value (slide.transition.to_string_id ());
                builder.set_member_name ("notes");
                builder.add_string_value (slide.notes);

                builder.set_member_name ("items");
                builder.begin_array ();
                foreach (var item in slide.items) {
                    builder.begin_object ();
                    builder.set_member_name ("id");
                    builder.add_string_value (item.id);
                    builder.set_member_name ("build_step");
                    builder.add_int_value (item.build_step);
                    builder.set_member_name ("type");
                    builder.add_string_value (item.item_type.to_string_id ());
                    builder.set_member_name ("x");
                    builder.add_double_value (item.x);
                    builder.set_member_name ("y");
                    builder.add_double_value (item.y);
                    builder.set_member_name ("width");
                    builder.add_double_value (item.width);
                    builder.set_member_name ("height");
                    builder.add_double_value (item.height);

                    if (item.item_type == CanvasItemType.TEXT) {
                        builder.set_member_name ("text");
                        builder.add_string_value (item.text);
                        builder.set_member_name ("font_family");
                        builder.add_string_value (item.font_family);
                        builder.set_member_name ("font_size");
                        builder.add_int_value (item.font_size);
                        builder.set_member_name ("font_style");
                        builder.add_string_value (item.font_style);
                        builder.set_member_name ("color");
                        builder.add_string_value (item.color);
                        builder.set_member_name ("justification");
                        builder.add_int_value (item.justification);
                        builder.set_member_name ("vertical_align");
                        builder.add_int_value (item.vertical_align);
                    } else if (item.item_type == CanvasItemType.SHAPE) {
                        builder.set_member_name ("background_color");
                        builder.add_string_value (item.background_color);
                        builder.set_member_name ("border_radius");
                        builder.add_int_value (item.border_radius);
                    } else if (item.item_type == CanvasItemType.IMAGE) {
                        builder.set_member_name ("asset_id");
                        builder.add_string_value (item.asset_id);
                        builder.set_member_name ("fit_mode");
                        builder.add_string_value (item.fit_mode.to_string_id ());
                        builder.set_member_name ("border_radius");
                        builder.add_int_value (item.border_radius);
                    }

                    builder.end_object ();
                }
                builder.end_array ();
                builder.end_object ();
            }
            builder.end_array ();

            if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                builder.set_member_name ("web");
                builder.begin_object ();
                builder.set_member_name ("theme_id");
                builder.add_string_value (pres.web_deck.theme_id);
                builder.set_member_name ("theme_overrides");
                builder.begin_object ();
                foreach (var kv in pres.web_deck.theme_overrides.entries) {
                    builder.set_member_name (kv.key);
                    builder.add_string_value (kv.value);
                }
                builder.end_object ();
                builder.end_object ();
            }

            if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                builder.set_member_name ("beamer");
                builder.begin_object ();
                builder.set_member_name ("theme_id");
                builder.add_string_value (pres.beamer_deck.theme_id);
                builder.set_member_name ("beamer_theme");
                builder.add_string_value (pres.beamer_deck.beamer_theme);
                builder.set_member_name ("color_theme");
                builder.add_string_value (pres.beamer_deck.color_theme);
                builder.set_member_name ("font_size_pt");
                builder.add_int_value (pres.beamer_deck.font_size_pt);
                builder.set_member_name ("per_page_notes");
                builder.begin_object ();
                foreach (var kv in pres.beamer_deck.per_page_notes.entries) {
                    builder.set_member_name (kv.key.to_string ());
                    builder.add_string_value (kv.value);
                }
                builder.end_object ();
                builder.end_object ();
            }

            builder.end_object ();

            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            gen.pretty = true;
            return gen.to_data (null);
        }
    }
}
