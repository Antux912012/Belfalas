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
        private const int MAX_GROUP_DEPTH = 32;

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
                case "beamer/references.bib":
                    max_bytes = MAX_TEXT_BYTES;
                    return true;
                default:
                    if (path.has_prefix ("assets/") || path.has_prefix ("fonts/")) {
                        string fname = path.has_prefix ("assets/")
                            ? path.substring ("assets/".length)
                            : path.substring ("fonts/".length);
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
            string manifest_str = bytes_to_utf8 (manifest_bytes);

            var parser = new Json.Parser ();
            parser.load_from_data (manifest_str, (ssize_t) manifest_str.length);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                throw new StorageError.INVALID_ARCHIVE ("manifest.json root must be a JSON object");
            }

            var obj = root.get_object ();
            string schema_ver = json_str (obj, "schema_version", "1.0");
            if (!is_compatible_version (schema_ver)) {
                throw new StorageError.UNSUPPORTED_VERSION ("Unsupported presentation schema version: %s", schema_ver);
            }

            var engine = EngineKind.from_string_id (
                json_str (obj, "engine", "canvas")
            );
            var pres = new Presentation (engine);
            pres.schema_version = schema_ver;
            pres.aspect_ratio = AspectRatio.from_string_id (
                json_str (obj, "aspect_ratio", "16:9")
            );
            pres.theme_id = json_str (obj, "theme_id", "obsidian-studio");
            pres.title = json_str (obj, "title", "Untitled Presentation");
            pres.author = json_str (obj, "author", "");
            pres.current_slide_index = json_int (obj, "current_slide_index", 0);
            pres.preview_slide_index = json_int (obj, "preview_slide_index", 0);
            pres.save_file = file;
            pres.suggested_filename = file.get_basename () ?? "presentation.belfalas";
            pres.dirty = false;

            if (entries.has_key ("preview.png")) {
                pres.preview_png = entries["preview.png"];
            }

            // Load assets metadata
            var asset_meta = new Gee.HashMap<string, Json.Object> ();
            if (obj.has_member ("assets") && !obj.get_null_member ("assets") &&
                obj.get_member ("assets").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var node in obj.get_array_member ("assets").get_elements ()) {
                    if (node.get_node_type () != Json.NodeType.OBJECT) continue;
                    var aobj = node.get_object ();
                    string? fname = json_str_nullable (aobj, "filename");
                    if (fname != null && fname.length > 0) {
                        asset_meta[fname] = aobj;
                    }
                }
            }

            foreach (var kv in entries.entries) {
                string? fname = null;
                if (kv.key.has_prefix ("assets/")) {
                    fname = kv.key.substring ("assets/".length);
                } else if (kv.key.has_prefix ("fonts/")) {
                    fname = kv.key.substring ("fonts/".length);
                }
                if (fname != null && fname.length > 0) {
                    string id = fname;
                    int dot = fname.last_index_of_char ('.');
                    if (dot > 0) id = fname.substring (0, dot);
                    string mime = AssetStore.guess_mime_type (fname);
                    if (asset_meta.has_key (fname)) {
                        var m = asset_meta[fname];
                        id = json_str (m, "id", id);
                        mime = json_str (m, "mime_type", mime);
                    }
                    pres.assets.add_with_id (id, fname, mime, kv.value);
                }
            }

            // Load slides
            if (obj.has_member ("slides") && !obj.get_null_member ("slides") &&
                obj.get_member ("slides").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var snode in obj.get_array_member ("slides").get_elements ()) {
                    if (snode.get_node_type () != Json.NodeType.OBJECT) continue;
                    pres.slides.add (parse_slide (snode.get_object ()));
                }
            }

            if (pres.engine == EngineKind.CANVAS) {
                if (pres.slides.size > 0) {
                    pres.current_slide_index = pres.current_slide_index.clamp (0, pres.slides.size - 1);
                    pres.preview_slide_index = pres.preview_slide_index.clamp (0, pres.slides.size - 1);
                } else {
                    pres.current_slide_index = 0;
                    pres.preview_slide_index = 0;
                }
            } else {
                if (pres.current_slide_index < 0) pres.current_slide_index = 0;
                if (pres.preview_slide_index < 0) pres.preview_slide_index = 0;
            }

            if (obj.has_member ("masters") && !obj.get_null_member ("masters") &&
                obj.get_member ("masters").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var mnode in obj.get_array_member ("masters").get_elements ()) {
                    if (mnode.get_node_type () == Json.NodeType.OBJECT) {
                        pres.masters.add (parse_master (mnode.get_object ()));
                    }
                }
            }

            if (obj.has_member ("custom_layouts") && !obj.get_null_member ("custom_layouts") &&
                obj.get_member ("custom_layouts").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var lnode in obj.get_array_member ("custom_layouts").get_elements ()) {
                    if (lnode.get_node_type () == Json.NodeType.OBJECT) {
                        pres.custom_layouts.add (parse_custom_layout (lnode.get_object ()));
                    }
                }
            }

            if (obj.has_member ("bibliography") && !obj.get_null_member ("bibliography") &&
                obj.get_member ("bibliography").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var bnode in obj.get_array_member ("bibliography").get_elements ()) {
                    if (bnode.get_node_type () == Json.NodeType.OBJECT) {
                        pres.bibliography.add (parse_bib_entry (bnode.get_object ()));
                    }
                }
            }

            // Load Web deck
            if (engine == EngineKind.WEB_MARKDOWN) {
                var web = pres.web_deck ?? new WebDeckModel ();
                if (obj.has_member ("web") && !obj.get_null_member ("web") &&
                    obj.get_member ("web").get_node_type () == Json.NodeType.OBJECT) {
                    var wobj = obj.get_object_member ("web");
                    web.theme_id = json_str (wobj, "theme_id", web.theme_id);
                    if (wobj.has_member ("theme_overrides") && !wobj.get_null_member ("theme_overrides") &&
                        wobj.get_member ("theme_overrides").get_node_type () == Json.NodeType.OBJECT) {
                        var ov = wobj.get_object_member ("theme_overrides");
                        foreach (string k in ov.get_members ()) {
                            string? val = json_str_nullable (ov, k);
                            if (val != null) {
                                web.theme_overrides[k] = val;
                            }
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
                if (obj.has_member ("beamer") && !obj.get_null_member ("beamer") &&
                    obj.get_member ("beamer").get_node_type () == Json.NodeType.OBJECT) {
                    var bobj = obj.get_object_member ("beamer");
                    beamer.theme_id = json_str (bobj, "theme_id", beamer.theme_id);
                    beamer.beamer_theme = json_str (bobj, "beamer_theme", beamer.beamer_theme);
                    beamer.color_theme = json_str (bobj, "color_theme", beamer.color_theme);
                    beamer.font_size_pt = json_int (bobj, "font_size_pt", beamer.font_size_pt);
                    beamer.handout_mode = json_bool (bobj, "handout_mode", false);
                    beamer.bib_source = json_str (bobj, "bib_source", "");
                    if (bobj.has_member ("per_page_notes") && !bobj.get_null_member ("per_page_notes") &&
                        bobj.get_member ("per_page_notes").get_node_type () == Json.NodeType.OBJECT) {
                        var notes_obj = bobj.get_object_member ("per_page_notes");
                        foreach (string k in notes_obj.get_members ()) {
                            int page_idx = 0;
                            string? note_val = json_str_nullable (notes_obj, k);
                            if (note_val != null && int.try_parse (k, out page_idx)) {
                                beamer.per_page_notes[page_idx] = note_val;
                            }
                        }
                    }
                }
                if (entries.has_key ("beamer/main.tex")) beamer.tex_source = bytes_to_utf8 (entries["beamer/main.tex"]);
                if (entries.has_key ("beamer/references.bib")) beamer.bib_source = bytes_to_utf8 (entries["beamer/references.bib"]);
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
            unowned string raw = (string) data;
            if (!raw.validate ((ssize_t) data.length)) {
                return raw.make_valid ((ssize_t) data.length);
            }
            var sb = new StringBuilder.sized (data.length);
            sb.append_len (raw, (ssize_t) data.length);
            return sb.str;
        }

        private static string? json_str_nullable (Json.Object obj, string member) {
            if (!obj.has_member (member) || obj.get_null_member (member)) return null;
            var node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) return null;
            return node.get_string ();
        }

        private static string json_str (Json.Object obj, string member, string fallback) {
            return json_str_nullable (obj, member) ?? fallback;
        }

        private static int json_int (Json.Object obj, string member, int fallback) {
            if (!obj.has_member (member) || obj.get_null_member (member)) return fallback;
            var node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) return fallback;
            return (int) node.get_int ();
        }

        private static double finite_double (double val, double fallback) {
            return val.is_finite () ? val : fallback;
        }

        private static double json_double (Json.Object obj, string member, double fallback) {
            if (!obj.has_member (member) || obj.get_null_member (member)) return fallback;
            var node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) return fallback;
            return finite_double (node.get_double (), fallback);
        }

        private static bool json_bool (Json.Object obj, string member, bool fallback) {
            if (!obj.has_member (member) || obj.get_null_member (member)) return fallback;
            var node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) return fallback;
            return node.get_boolean ();
        }

        private static SlideMasterModel parse_master (Json.Object mobj) {
            var m = new SlideMasterModel ();
            m.id = json_str (mobj, "id", m.id);
            m.name = json_str (mobj, "name", m.name);
            m.background_hex = json_str (mobj, "background_hex", m.background_hex);
            m.background_gradient = json_str (mobj, "background_gradient", "");
            m.title_font = json_str (mobj, "title_font", m.title_font);
            m.body_font = json_str (mobj, "body_font", m.body_font);
            m.accent_hex = json_str (mobj, "accent_hex", m.accent_hex);
            m.footer_text = json_str (mobj, "footer_text", "");
            m.show_slide_number = json_bool (mobj, "show_slide_number", true);
            if (mobj.has_member ("items") && !mobj.get_null_member ("items") &&
                mobj.get_member ("items").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var inode in mobj.get_array_member ("items").get_elements ()) {
                    if (inode.get_node_type () == Json.NodeType.OBJECT) {
                        m.items.add (parse_item (inode.get_object ()));
                    }
                }
            }
            return m;
        }

        private static CustomLayoutModel parse_custom_layout (Json.Object lobj) {
            var layout = new CustomLayoutModel ();
            layout.id = json_str (lobj, "id", layout.id);
            layout.master_id = json_str (lobj, "master_id", "");
            layout.name = json_str (lobj, "name", layout.name);
            if (lobj.has_member ("placeholders") && !lobj.get_null_member ("placeholders") &&
                lobj.get_member ("placeholders").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var pnode in lobj.get_array_member ("placeholders").get_elements ()) {
                    if (pnode.get_node_type () == Json.NodeType.OBJECT) {
                        layout.placeholders.add (parse_item (pnode.get_object ()));
                    }
                }
            }
            return layout;
        }

        private static BibEntry parse_bib_entry (Json.Object bobj) {
            var bib = new BibEntry ();
            bib.key = json_str (bobj, "key", "");
            bib.entry_type = json_str (bobj, "entry_type", "article");
            bib.author = json_str (bobj, "author", "");
            bib.title = json_str (bobj, "title", "");
            bib.year = json_str (bobj, "year", "");
            bib.venue = json_str (bobj, "venue", "");
            bib.doi = json_str (bobj, "doi", "");
            return bib;
        }

        private static SlideModel parse_slide (Json.Object sobj) {
            var slide = new SlideModel ();
            slide.id = json_str (sobj, "id", slide.id);
            slide.master_id = json_str (sobj, "master_id", "");
            slide.layout_id = json_str (sobj, "layout_id", "");
            slide.background_color = json_str (sobj, "background_color", slide.background_color);
            string? pat = json_str_nullable (sobj, "background_pattern");
            if (pat != null && Utils.is_valid_pattern_name (pat)) {
                slide.background_pattern = pat;
            }
            slide.transition = SlideTransition.from_string_id (
                json_str (sobj, "transition", "none")
            );
            slide.transition_duration_ms = json_int (sobj, "transition_duration_ms", 350).clamp (50, 5000);
            slide.notes = json_str (sobj, "notes", "");

            if (sobj.has_member ("items") && !sobj.get_null_member ("items") &&
                sobj.get_member ("items").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var inode in sobj.get_array_member ("items").get_elements ()) {
                    if (inode.get_node_type () != Json.NodeType.OBJECT) continue;
                    slide.items.add (parse_item (inode.get_object ()));
                }
            }
            return slide;
        }

        private static CanvasItemModel parse_item (Json.Object iobj, int depth = 0) {
            var type = CanvasItemType.from_string_id (
                json_str (iobj, "type", "text")
            );
            var item = new CanvasItemModel (type);
            item.id = json_str (iobj, "id", item.id);
            item.build_step = json_int (iobj, "build_step", 0).clamp (0, 20);
            item.build_animation = BuildAnimation.from_string (
                json_str (iobj, "build_animation", "appear")
            );
            item.build_duration_ms = json_int (iobj, "build_duration_ms", 250).clamp (50, 5000);
            item.x = finite_double (json_double (iobj, "x", item.x), item.x);
            item.y = finite_double (json_double (iobj, "y", item.y), item.y);
            item.width = Math.fmax (40.0, finite_double (json_double (iobj, "width", item.width), item.width));
            item.height = Math.fmax (40.0, finite_double (json_double (iobj, "height", item.height), item.height));
            item.rotation_deg = finite_double (json_double (iobj, "rotation_deg", 0.0), 0.0);
            item.locked = json_bool (iobj, "locked", false);

            item.text = json_str (iobj, "text", item.text);
            item.font_family = json_str (iobj, "font_family", item.font_family);
            item.font_size = json_int (iobj, "font_size", item.font_size).clamp (4, 500);
            item.font_style = json_str (iobj, "font_style", item.font_style);
            item.color = json_str (iobj, "color", item.color);
            item.justification = json_int (iobj, "justification", item.justification).clamp (0, 3);
            item.vertical_align = json_int (iobj, "vertical_align", item.vertical_align).clamp (0, 2);

            item.background_color = json_str (iobj, "background_color", item.background_color);
            item.stroke_color = json_str (iobj, "stroke_color", item.stroke_color);
            item.stroke_width = Math.fmax (0.0, finite_double (json_double (iobj, "stroke_width", item.stroke_width), item.stroke_width));
            item.shape_kind = json_str (iobj, "shape_kind", item.shape_kind);
            item.border_radius = json_int (iobj, "border_radius", item.border_radius).clamp (0, 50);

            item.asset_id = json_str (iobj, "asset_id", item.asset_id);
            item.media_asset_id = json_str (iobj, "media_asset_id", item.media_asset_id);
            item.fit_mode = ImageFitMode.from_string_id (json_str (iobj, "fit_mode", "contain"));
            item.latex_source = json_str (iobj, "latex_source", item.latex_source);
            item.table_json = json_str (iobj, "table_json", item.table_json);
            item.chart_json = json_str (iobj, "chart_json", item.chart_json);

            if (depth < MAX_GROUP_DEPTH &&
                iobj.has_member ("children") && !iobj.get_null_member ("children") &&
                iobj.get_member ("children").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var cnode in iobj.get_array_member ("children").get_elements ()) {
                    if (cnode.get_node_type () == Json.NodeType.OBJECT) {
                        item.children.add (parse_item (cnode.get_object (), depth + 1));
                    }
                }
            }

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
                var active_assets = collect_referenced_assets (pres);
                string manifest_json = serialize_manifest (pres, active_assets);
                write_zip_entry (writer, "manifest.json", new GLib.Bytes (manifest_json.data));

                if (pres.preview_png != null) {
                    write_zip_entry (writer, "preview.png", pres.preview_png);
                }

                foreach (var asset in pres.assets.list_all ()) {
                    if (!active_assets.contains (asset.id)) continue;
                    if (AssetStore.is_valid_filename (asset.filename)) {
                        string dir = asset.mime_type.has_prefix ("font/") ? "fonts/" : "assets/";
                        write_zip_entry (writer, dir + asset.filename, asset.data);
                    }
                }

                if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                    write_zip_entry (writer, "web/slides.md", new GLib.Bytes (pres.web_deck.markdown_source.data));
                    write_zip_entry (writer, "web/template.html", new GLib.Bytes (pres.web_deck.html_template.data));
                    write_zip_entry (writer, "web/theme.css", new GLib.Bytes (pres.web_deck.css_stylesheet.data));
                }

                if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                    write_zip_entry (writer, "beamer/main.tex", new GLib.Bytes (pres.beamer_deck.tex_source.data));
                    if (pres.beamer_deck.bib_source.strip () != "") {
                        write_zip_entry (writer, "beamer/references.bib", new GLib.Bytes (pres.beamer_deck.bib_source.data));
                    }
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
                if (written < 0 || (size_t) written != data.length) {
                    throw new StorageError.IO_FAILED ("Failed writing ZIP data for %s: %s", path, writer.error_string ());
                }
            }
        }

        private static void collect_item_assets (CanvasItemModel item, Gee.HashSet<string> ids) {
            if (item.asset_id != "") ids.add (item.asset_id);
            if (item.media_asset_id != "") ids.add (item.media_asset_id);
            foreach (var child in item.children) {
                collect_item_assets (child, ids);
            }
        }

        private static Gee.HashSet<string> collect_referenced_assets (Presentation pres) {
            var ids = new Gee.HashSet<string> ();
            if (pres.engine != EngineKind.CANVAS) {
                // Keep all user-managed assets in source-based decks unless pruned explicitly
                foreach (var asset in pres.assets.list_all ()) {
                    ids.add (asset.id);
                }
                return ids;
            }
            foreach (var asset in pres.assets.list_all ()) {
                if (asset.mime_type.has_prefix ("font/")) {
                    ids.add (asset.id);
                }
            }
            foreach (var slide in pres.slides) {
                foreach (var it in slide.items) collect_item_assets (it, ids);
            }
            foreach (var master in pres.masters) {
                foreach (var it in master.items) collect_item_assets (it, ids);
            }
            foreach (var layout in pres.custom_layouts) {
                foreach (var ph in layout.placeholders) collect_item_assets (ph, ids);
            }
            return ids;
        }

        private static string serialize_manifest (Presentation pres, Gee.HashSet<string>? active_assets = null) {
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
                if (active_assets != null && !active_assets.contains (asset.id)) continue;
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

            builder.set_member_name ("masters");
            builder.begin_array ();
            foreach (var master in pres.masters) {
                builder.begin_object ();
                builder.set_member_name ("id");
                builder.add_string_value (master.id);
                builder.set_member_name ("name");
                builder.add_string_value (master.name);
                builder.set_member_name ("background_hex");
                builder.add_string_value (master.background_hex);
                builder.set_member_name ("background_gradient");
                builder.add_string_value (master.background_gradient);
                builder.set_member_name ("title_font");
                builder.add_string_value (master.title_font);
                builder.set_member_name ("body_font");
                builder.add_string_value (master.body_font);
                builder.set_member_name ("accent_hex");
                builder.add_string_value (master.accent_hex);
                builder.set_member_name ("footer_text");
                builder.add_string_value (master.footer_text);
                builder.set_member_name ("show_slide_number");
                builder.add_boolean_value (master.show_slide_number);
                builder.set_member_name ("items");
                builder.begin_array ();
                foreach (var mit in master.items) {
                    serialize_item (builder, mit);
                }
                builder.end_array ();
                builder.end_object ();
            }
            builder.end_array ();

            builder.set_member_name ("custom_layouts");
            builder.begin_array ();
            foreach (var layout in pres.custom_layouts) {
                builder.begin_object ();
                builder.set_member_name ("id");
                builder.add_string_value (layout.id);
                builder.set_member_name ("master_id");
                builder.add_string_value (layout.master_id);
                builder.set_member_name ("name");
                builder.add_string_value (layout.name);
                builder.set_member_name ("placeholders");
                builder.begin_array ();
                foreach (var ph in layout.placeholders) {
                    serialize_item (builder, ph);
                }
                builder.end_array ();
                builder.end_object ();
            }
            builder.end_array ();

            builder.set_member_name ("bibliography");
            builder.begin_array ();
            foreach (var bib in pres.bibliography) {
                builder.begin_object ();
                builder.set_member_name ("key");
                builder.add_string_value (bib.key);
                builder.set_member_name ("entry_type");
                builder.add_string_value (bib.entry_type);
                builder.set_member_name ("author");
                builder.add_string_value (bib.author);
                builder.set_member_name ("title");
                builder.add_string_value (bib.title);
                builder.set_member_name ("year");
                builder.add_string_value (bib.year);
                builder.set_member_name ("venue");
                builder.add_string_value (bib.venue);
                builder.set_member_name ("doi");
                builder.add_string_value (bib.doi);
                builder.end_object ();
            }
            builder.end_array ();

            builder.set_member_name ("slides");
            builder.begin_array ();
            foreach (var slide in pres.slides) {
                builder.begin_object ();
                builder.set_member_name ("id");
                builder.add_string_value (slide.id);
                builder.set_member_name ("master_id");
                builder.add_string_value (slide.master_id);
                builder.set_member_name ("layout_id");
                builder.add_string_value (slide.layout_id);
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
                builder.set_member_name ("transition_duration_ms");
                builder.add_int_value (slide.transition_duration_ms);
                builder.set_member_name ("notes");
                builder.add_string_value (slide.notes);

                builder.set_member_name ("items");
                builder.begin_array ();
                foreach (var item in slide.items) {
                    serialize_item (builder, item);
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
                builder.set_member_name ("handout_mode");
                builder.add_boolean_value (pres.beamer_deck.handout_mode);
                builder.set_member_name ("bib_source");
                builder.add_string_value (pres.beamer_deck.bib_source);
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

        private static void serialize_item (Json.Builder builder, CanvasItemModel item) {
            builder.begin_object ();
            builder.set_member_name ("id");
            builder.add_string_value (item.id);
            builder.set_member_name ("build_step");
            builder.add_int_value (item.build_step);
            builder.set_member_name ("build_animation");
            builder.add_string_value (item.build_animation.to_string ());
            builder.set_member_name ("build_duration_ms");
            builder.add_int_value (item.build_duration_ms);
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
            builder.set_member_name ("rotation_deg");
            builder.add_double_value (item.rotation_deg);
            builder.set_member_name ("locked");
            builder.add_boolean_value (item.locked);

            if (item.item_type == CanvasItemType.TEXT || item.item_type == CanvasItemType.EQUATION ||
                item.item_type == CanvasItemType.TABLE || item.item_type == CanvasItemType.CHART) {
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
            }
            if (item.item_type == CanvasItemType.SHAPE || item.item_type == CanvasItemType.TABLE ||
                item.item_type == CanvasItemType.CHART || item.item_type == CanvasItemType.EQUATION) {
                builder.set_member_name ("background_color");
                builder.add_string_value (item.background_color);
                builder.set_member_name ("stroke_color");
                builder.add_string_value (item.stroke_color);
                builder.set_member_name ("stroke_width");
                builder.add_double_value (item.stroke_width);
                builder.set_member_name ("shape_kind");
                builder.add_string_value (item.shape_kind);
                builder.set_member_name ("border_radius");
                builder.add_int_value (item.border_radius);
            }
            if (item.item_type == CanvasItemType.IMAGE || item.item_type == CanvasItemType.AUDIO ||
                item.item_type == CanvasItemType.VIDEO) {
                builder.set_member_name ("asset_id");
                builder.add_string_value (item.asset_id);
                builder.set_member_name ("media_asset_id");
                builder.add_string_value (item.media_asset_id);
                builder.set_member_name ("fit_mode");
                builder.add_string_value (item.fit_mode.to_string_id ());
                builder.set_member_name ("border_radius");
                builder.add_int_value (item.border_radius);
            }
            if (item.latex_source != "") {
                builder.set_member_name ("latex_source");
                builder.add_string_value (item.latex_source);
            }
            if (item.table_json != "") {
                builder.set_member_name ("table_json");
                builder.add_string_value (item.table_json);
            }
            if (item.chart_json != "") {
                builder.set_member_name ("chart_json");
                builder.add_string_value (item.chart_json);
            }
            if (item.children.size > 0) {
                builder.set_member_name ("children");
                builder.begin_array ();
                foreach (var child in item.children) {
                    serialize_item (builder, child);
                }
                builder.end_array ();
            }

            builder.end_object ();
        }
    }
}
