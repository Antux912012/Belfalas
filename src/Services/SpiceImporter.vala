/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Services {

    public errordomain SpiceImportError {
        FILE_TOO_LARGE,
        INVALID_FORMAT,
        IMAGE_TOO_LARGE
    }

    public class SpiceImporter : GLib.Object {
        private const size_t MAX_SPICE_BYTES = 100 * 1024 * 1024;
        private const size_t MAX_IMAGE_BYTES = 50 * 1024 * 1024;
        private const int MAX_IMAGE_DIM = 8192;

        public static Presentation import_file (GLib.File file) throws GLib.Error {
            var info = file.query_info (GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE);
            int64 size = info.get_size ();
            if (size > (int64) MAX_SPICE_BYTES) {
                throw new SpiceImportError.FILE_TOO_LARGE ("Spice file exceeds 100 MB limit");
            }

            uint8[] raw_bytes;
            file.load_contents (null, out raw_bytes, null);
            if (raw_bytes.length > MAX_SPICE_BYTES) {
                throw new SpiceImportError.FILE_TOO_LARGE ("Spice file exceeds 100 MB limit");
            }

            string content = bytes_to_string (raw_bytes);
            string base_name = file.get_basename () ?? "presentation.spice";
            string stem = strip_extension (base_name);

            var pres = import_string (content);
            pres.title = stem;
            pres.save_file = null;
            pres.suggested_filename = stem + ".belfalas";
            pres.dirty = true;
            return pres;
        }

        public static Presentation import_string (string raw_content) throws GLib.Error {
            string json_str = extract_json_payload (raw_content);

            var parser = new Json.Parser ();
            parser.load_from_data (json_str, -1);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                throw new SpiceImportError.INVALID_FORMAT ("Invalid .spice JSON root");
            }

            var obj = root.get_object ();
            var pres = new Presentation (EngineKind.CANVAS);

            int ar_int = get_int_or (obj, "aspect-ratio", 2);
            pres.aspect_ratio = AspectRatio.from_spice_int (ar_int);
            pres.current_slide_index = get_int_or (obj, "current-slide", 0);
            pres.preview_slide_index = get_int_or (obj, "preview-slide", 0);

            if (obj.has_member ("slides") && obj.get_member ("slides").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var snode in obj.get_array_member ("slides").get_elements ()) {
                    if (snode.get_node_type () != Json.NodeType.OBJECT) continue;
                    pres.slides.add (parse_spice_slide (snode.get_object (), pres.assets));
                }
            }

            if (pres.slides.size > 0) {
                pres.current_slide_index = pres.current_slide_index.clamp (0, pres.slides.size - 1);
                pres.preview_slide_index = pres.preview_slide_index.clamp (0, pres.slides.size - 1);
            } else {
                pres.current_slide_index = 0;
                pres.preview_slide_index = 0;
            }

            return pres;
        }

        private static string extract_json_payload (string raw) throws SpiceImportError {
            string trimmed = raw.strip ();
            if (!trimmed.has_prefix ("<")) {
                return trimmed;
            }

            const string START_TAG = "<content id=\"content\">";
            const string END_TAG = "</content>";
            int start_idx = trimmed.index_of (START_TAG);
            if (start_idx < 0) {
                throw new SpiceImportError.INVALID_FORMAT ("Missing <content id=\"content\"> in .spice HTML wrapper");
            }
            int body_start = start_idx + START_TAG.length;
            int end_idx = trimmed.index_of (END_TAG, body_start);
            if (end_idx < 0) {
                throw new SpiceImportError.INVALID_FORMAT ("Missing </content> in .spice HTML wrapper");
            }
            return trimmed.substring (body_start, end_idx - body_start).strip ();
        }

        private static SlideModel parse_spice_slide (Json.Object sobj, AssetStore assets) {
            var slide = new SlideModel ();

            string bg = clean_color (get_string_or (sobj, "background-color", "#383E41"), "#383E41");
            slide.background_color = bg;

            string? pat = get_nullable_string (sobj, "background-pattern");
            if (pat != null && pat.strip ().length > 0) {
                string base_pat = Path.get_basename (pat.strip ());
                if (Utils.is_valid_pattern_name (base_pat)) {
                    slide.background_pattern = base_pat;
                }
            }

            slide.transition = SlideTransition.from_spice_int (get_int_or (sobj, "transition", 0));
            slide.notes = get_string_or (sobj, "notes", "");

            if (sobj.has_member ("items") && sobj.get_member ("items").get_node_type () == Json.NodeType.ARRAY) {
                foreach (var inode in sobj.get_array_member ("items").get_elements ()) {
                    if (inode.get_node_type () != Json.NodeType.OBJECT) continue;
                    var item = parse_spice_item (inode.get_object (), assets);
                    if (item != null) {
                        slide.items.add (item);
                    }
                }
            }

            return slide;
        }

        private static CanvasItemModel? parse_spice_item (Json.Object iobj, AssetStore assets) {
            string type_str = get_string_or (iobj, "type", "text").down ();
            CanvasItemType kind;
            if (type_str == "color" || type_str == "shape") {
                kind = CanvasItemType.SHAPE;
            } else if (type_str == "image") {
                kind = CanvasItemType.IMAGE;
            } else {
                kind = CanvasItemType.TEXT;
            }

            var item = new CanvasItemModel (kind);
            item.x = get_double_or (iobj, "x", 0.0);
            item.y = get_double_or (iobj, "y", 0.0);
            item.width = Math.fmax (40.0, get_double_or (iobj, "w", get_double_or (iobj, "width", 200.0)));
            item.height = Math.fmax (40.0, get_double_or (iobj, "h", get_double_or (iobj, "height", 100.0)));

            if (kind == CanvasItemType.TEXT) {
                string raw_text_data = get_string_or (iobj, "text-data", "");
                string fallback_text = get_string_or (iobj, "text", "");
                item.text = decode_spice_text (raw_text_data, fallback_text);
                item.font_family = get_string_or (iobj, "font", "Adwaita Sans");
                item.font_size = get_int_or (iobj, "font-size", 24).clamp (4, 500);
                item.font_style = get_string_or (iobj, "font-style", "Regular");
                item.color = clean_color (get_string_or (iobj, "color", "#FFFFFF"), "#FFFFFF");
                item.justification = get_int_or (iobj, "justification", 0).clamp (0, 3);
                item.vertical_align = get_int_or (iobj, "align", 1).clamp (0, 2);
            } else if (kind == CanvasItemType.SHAPE) {
                string bg = get_string_or (iobj, "background_color", get_string_or (iobj, "background-color", "#3584E4"));
                item.background_color = clean_color (bg, "#3584E4");
                item.border_radius = get_int_or (iobj, "border-radius", 0).clamp (0, 50);
            } else if (kind == CanvasItemType.IMAGE) {
                string b64 = get_string_or (iobj, "image-data", "");
                if (b64.length == 0) {
                    // Legacy file:// URIs are ignored safely
                    return null;
                }
                uint8[] decoded = GLib.Base64.decode (b64);
                if (decoded.length == 0 || decoded.length > MAX_IMAGE_BYTES) {
                    return null;
                }
                int w = 0, h = 0;
                string ext = detect_image_format (decoded, out w, out h);
                if (w > MAX_IMAGE_DIM || h > MAX_IMAGE_DIM) {
                    return null;
                }
                var bytes = new GLib.Bytes (decoded);
                var entry = assets.add_bytes (bytes, ext);
                if (entry == null) return null;
                item.asset_id = entry.id;
                item.border_radius = get_int_or (iobj, "border-radius", 0).clamp (0, 50);
            }

            return item;
        }

        private static string decode_spice_text (string text_data, string fallback_text) {
            if (text_data.length == 0) return fallback_text;

            // Upstream Spice-Up sometimes writes literal template placeholders without base64
            if (text_data == "{title}") return "Title";
            if (text_data == "{subtitle}" || text_data == "{subtitle}=") return "Subtitle";

            uint8[] decoded = GLib.Base64.decode (text_data);
            if (decoded.length == 0) return fallback_text;

            string s = bytes_to_string (decoded);
            if (!s.validate ()) return fallback_text;
            return s;
        }

        private static string clean_color (string raw, string fallback) {
            string s = raw.strip ();
            if (s.has_suffix (";")) {
                s = s.substring (0, s.length - 1).strip ();
            }
            if (Gradient.parse (s) != null) return s;
            Gdk.RGBA rgba;
            if (Utils.parse_rgba (s, out rgba)) return s;
            return fallback;
        }

        private static string detect_image_format (uint8[] data, out int width, out int height) {
            width = 0;
            height = 0;
            // PNG: 89 50 4E 47 0D 0A 1A 0A, IHDR width@16..19, height@20..23 (big-endian)
            if (data.length >= 24 &&
                data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47) {
                width = (data[16] << 24) | (data[17] << 16) | (data[18] << 8) | data[19];
                height = (data[20] << 24) | (data[21] << 16) | (data[22] << 8) | data[23];
                return "png";
            }
            // GIF: GIF87a / GIF89a, width@6..7, height@8..9 (little-endian)
            if (data.length >= 10 &&
                data[0] == 'G' && data[1] == 'I' && data[2] == 'F') {
                width = data[6] | (data[7] << 8);
                height = data[8] | (data[9] << 8);
                return "gif";
            }
            // JPEG: FF D8
            if (data.length >= 4 && data[0] == 0xFF && data[1] == 0xD8) {
                parse_jpeg_dimensions (data, out width, out height);
                return "jpg";
            }
            return "png";
        }

        private static void parse_jpeg_dimensions (uint8[] data, out int width, out int height) {
            width = 0;
            height = 0;
            int i = 2;
            while (i + 4 < data.length) {
                if (data[i] != 0xFF) break;
                uint8 marker = data[i + 1];
                if (marker == 0xD9 || marker == 0xDA) break;
                int seg_len = (data[i + 2] << 8) | data[i + 3];
                if (seg_len < 2 || i + 2 + seg_len > data.length) break;
                // SOF0..SOF3, SOF5..SOF7, SOF9..SOF11, SOF13..SOF15
                if ((marker >= 0xC0 && marker <= 0xC3) ||
                    (marker >= 0xC5 && marker <= 0xC7) ||
                    (marker >= 0xC9 && marker <= 0xCB) ||
                    (marker >= 0xCD && marker <= 0xCF)) {
                    if (i + 9 < data.length) {
                        height = (data[i + 5] << 8) | data[i + 6];
                        width = (data[i + 7] << 8) | data[i + 8];
                    }
                    return;
                }
                i += 2 + seg_len;
            }
        }

        private static string bytes_to_string (uint8[] data) {
            if (data.length == 0) return "";
            var sb = new StringBuilder ();
            sb.append_len ((string) data, data.length);
            return sb.str;
        }

        private static string strip_extension (string filename) {
            int dot = filename.last_index_of_char ('.');
            if (dot > 0) return filename.substring (0, dot);
            return filename;
        }

        private static int get_int_or (Json.Object obj, string key, int def) {
            if (!obj.has_member (key)) return def;
            var node = obj.get_member (key);
            if (node.get_node_type () != Json.NodeType.VALUE) return def;
            var t = node.get_value_type ();
            if (t == typeof (int64)) return (int) node.get_int ();
            if (t == typeof (double)) return (int) node.get_double ();
            return def;
        }

        private static double get_double_or (Json.Object obj, string key, double def) {
            if (!obj.has_member (key)) return def;
            var node = obj.get_member (key);
            if (node.get_node_type () != Json.NodeType.VALUE) return def;
            var t = node.get_value_type ();
            if (t == typeof (double)) return node.get_double ();
            if (t == typeof (int64)) return (double) node.get_int ();
            return def;
        }

        private static string get_string_or (Json.Object obj, string key, string def) {
            if (!obj.has_member (key)) return def;
            var node = obj.get_member (key);
            if (node.get_node_type () != Json.NodeType.VALUE) return def;
            if (node.get_value_type () == typeof (string)) return node.get_string () ?? def;
            return def;
        }

        private static string? get_nullable_string (Json.Object obj, string key) {
            if (!obj.has_member (key)) return null;
            var node = obj.get_member (key);
            if (node.get_node_type () == Json.NodeType.NULL) return null;
            if (node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == typeof (string)) {
                return node.get_string ();
            }
            return null;
        }
    }
}
