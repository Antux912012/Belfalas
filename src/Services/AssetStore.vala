/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Services {

    public class AssetEntry : GLib.Object {
        public string id { get; set; }
        public string filename { get; set; }
        public string mime_type { get; set; }
        public GLib.Bytes data { get; set; }

        public AssetEntry (string id, string filename, string mime_type, GLib.Bytes data) {
            this.id = id;
            this.filename = filename;
            this.mime_type = mime_type;
            this.data = data;
        }
    }

    public class AssetStore : GLib.Object {
        private static GLib.Regex? filename_regex = null;
        private Gee.HashMap<string, AssetEntry> by_id = new Gee.HashMap<string, AssetEntry> ();
        private Gee.HashMap<string, AssetEntry> by_filename = new Gee.HashMap<string, AssetEntry> ();

        public static bool is_valid_filename (string? name) {
            if (name == null) return false;
            if (filename_regex == null) {
                try {
                    filename_regex = new GLib.Regex ("^[a-zA-Z0-9_-]+\\.[a-zA-Z0-9]{1,8}$");
                } catch (GLib.RegexError e) {
                    return false;
                }
            }
            return filename_regex.match (name);
        }

        public static string sanitize_extension (string? ext) {
            if (ext == null) return "png";
            string clean = ext.strip ().down ();
            if (clean.has_prefix (".")) clean = clean.substring (1);
            var sb = new StringBuilder ();
            for (int i = 0; i < clean.length && sb.len < 8; i++) {
                char c = clean[i];
                if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
                    sb.append_c (c);
                }
            }
            return sb.len > 0 ? sb.str : "png";
        }

        public static string guess_mime_type (string filename) {
            string low = filename.down ();
            if (low.has_suffix (".png")) return "image/png";
            if (low.has_suffix (".jpg") || low.has_suffix (".jpeg")) return "image/jpeg";
            if (low.has_suffix (".webp")) return "image/webp";
            if (low.has_suffix (".gif")) return "image/gif";
            if (low.has_suffix (".svg")) return "image/svg+xml";
            return "application/octet-stream";
        }

        public AssetEntry? add_bytes (GLib.Bytes data, string extension = "png", string? mime_type = null) {
            string id = GLib.Uuid.string_random ().replace ("-", "").substring (0, 12);
            string ext = sanitize_extension (extension);
            string filename = "%s.%s".printf (id, ext);
            string mime = mime_type ?? guess_mime_type (filename);
            return add_with_id (id, filename, mime, data);
        }

        public AssetEntry? add_with_id (string id, string filename, string mime_type, GLib.Bytes data) {
            if (!is_valid_filename (filename)) {
                return null;
            }
            var entry = new AssetEntry (id, filename, mime_type, data);
            by_id[id] = entry;
            by_filename[filename] = entry;
            return entry;
        }

        public AssetEntry? get_by_id (string? id) {
            if (id == null) return null;
            return by_id.get (id);
        }

        public AssetEntry? get_by_filename (string? filename) {
            if (filename == null) return null;
            return by_filename.get (filename);
        }

        public bool remove (string id) {
            var entry = by_id.get (id);
            if (entry == null) return false;
            by_id.unset (id);
            by_filename.unset (entry.filename);
            return true;
        }

        public Gee.Collection<AssetEntry> list_all () {
            return by_id.values;
        }

        public void clear () {
            by_id.clear ();
            by_filename.clear ();
        }
    }
}
