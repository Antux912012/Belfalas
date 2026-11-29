/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Services {

    /**
     * Lightweight texture cache keyed by "<slide_id>:<revision>" so static
     * slide thumbnails are not re-rasterized on sidebar scrolls or updates.
     */
    public class SlideThumbnailCache : GLib.Object {
        private Gee.HashMap<string, Gdk.Texture> cache = new Gee.HashMap<string, Gdk.Texture> ();

        public static string make_key (string slide_id, int revision) {
            return "%s:%d".printf (slide_id, revision);
        }

        public Gdk.Texture? get_or_null (string key) {
            return cache.get (key);
        }

        public void put (string key, Gdk.Texture tex) {
            cache.set (key, tex);
        }

        public void invalidate (string slide_id) {
            string prefix = "%s:".printf (slide_id);
            var to_remove = new Gee.ArrayList<string> ();
            foreach (string key in cache.keys) {
                if (key == slide_id || key.has_prefix (prefix)) {
                    to_remove.add (key);
                }
            }
            foreach (string key in to_remove) {
                cache.unset (key);
            }
        }

        public void clear () {
            cache.clear ();
        }
    }
}
