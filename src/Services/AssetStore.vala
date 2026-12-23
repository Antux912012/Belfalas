/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Services {

    public class AssetEntry : GLib.Object {
        public string id { get; set; }
        public string filename { get; set; }
        public string mime_type { get; set; }
        public GLib.Bytes data { get; set; }
        public string sha256 { get; set; default = ""; }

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
        private Gee.HashMap<string, AssetEntry> by_sha256 = new Gee.HashMap<string, AssetEntry> ();

        public static bool is_valid_filename (string? name) {
            if (name == null || name.length == 0) return false;
            if (name.contains ("..") || name.contains ("/") || name.contains ("\\")) return false;
            if (filename_regex == null) {
                try {
                    filename_regex = new GLib.Regex ("^[a-zA-Z0-9._-]+\\.[a-zA-Z0-9]{1,8}$");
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
            if (low.has_suffix (".ttf")) return "font/ttf";
            if (low.has_suffix (".otf")) return "font/otf";
            if (low.has_suffix (".woff")) return "font/woff";
            if (low.has_suffix (".woff2")) return "font/woff2";
            if (low.has_suffix (".mp4")) return "video/mp4";
            if (low.has_suffix (".webm")) return "video/webm";
            if (low.has_suffix (".mp3")) return "audio/mpeg";
            if (low.has_suffix (".ogg") || low.has_suffix (".oga")) return "audio/ogg";
            if (low.has_suffix (".wav")) return "audio/wav";
            return "application/octet-stream";
        }

        /**
         * Adds raw asset bytes while deduplicating identical payloads by SHA-256 hash.
         */
        public AssetEntry? add_asset_deduplicated (GLib.Bytes data, string extension = "png", string? mime_type = null) {
            string sha = GLib.Checksum.compute_for_bytes (GLib.ChecksumType.SHA256, data);
            var existing = by_sha256.get (sha);
            if (existing != null) {
                return existing;
            }

            string ext = sanitize_extension (extension);
            string id = "asset_" + sha.substring (0, 12);
            string filename = "%s.%s".printf (id, ext);
            string mime = (mime_type != null && mime_type != "") ? mime_type : guess_mime_type (filename);
            return insert_entry (id, filename, mime, data, sha);
        }

        public AssetEntry? add_bytes (GLib.Bytes data, string extension = "png", string? mime_type = null) {
            string id = GLib.Uuid.string_random ().replace ("-", "").substring (0, 12);
            string ext = sanitize_extension (extension);
            string filename = "%s.%s".printf (id, ext);
            string mime = mime_type ?? guess_mime_type (filename);
            return add_with_id (id, filename, mime, data);
        }

        private AssetEntry? insert_entry (
            string id,
            string filename,
            string mime_type,
            GLib.Bytes data,
            string? known_sha256
        ) {
            if (!is_valid_filename (filename)) {
                return null;
            }
            var old = by_id.get (id);
            if (old != null) {
                if (by_filename.get (old.filename) == old) {
                    by_filename.unset (old.filename);
                }
                if (old.sha256 != "" && by_sha256.get (old.sha256) == old) {
                    by_sha256.unset (old.sha256);
                }
            }

            string sha = (known_sha256 != null && known_sha256 != "")
                ? known_sha256
                : GLib.Checksum.compute_for_bytes (GLib.ChecksumType.SHA256, data);

            var entry = new AssetEntry (id, filename, mime_type, data);
            entry.sha256 = sha;
            by_id[id] = entry;
            by_filename[filename] = entry;
            if (!by_sha256.has_key (sha)) {
                by_sha256[sha] = entry;
            }
            if (old != null && old.sha256 != "" && old.sha256 != sha && !by_sha256.has_key (old.sha256)) {
                foreach (var other in by_id.values) {
                    if (other.sha256 == old.sha256) {
                        by_sha256[other.sha256] = other;
                        break;
                    }
                }
            }
            return entry;
        }

        public AssetEntry? add_with_id (string id, string filename, string mime_type, GLib.Bytes data) {
            return insert_entry (id, filename, mime_type, data, null);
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
            if (by_filename.get (entry.filename) == entry) {
                by_filename.unset (entry.filename);
            }
            if (entry.sha256 != "" && by_sha256.get (entry.sha256) == entry) {
                by_sha256.unset (entry.sha256);
                foreach (var other in by_id.values) {
                    if (other.sha256 == entry.sha256) {
                        by_sha256[other.sha256] = other;
                        break;
                    }
                }
            }
            return true;
        }

        public Gee.Collection<AssetEntry> list_all () {
            return by_id.values;
        }

        public void clear () {
            by_id.clear ();
            by_filename.clear ();
            by_sha256.clear ();
        }
    }
}
