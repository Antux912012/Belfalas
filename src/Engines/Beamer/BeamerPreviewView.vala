/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Engines.Beamer {

    public class BeamerPreviewView : Gtk.Widget {
        private Poppler.Document? document = null;
        private Gee.HashMap<string, Gdk.Texture> page_cache = new Gee.HashMap<string, Gdk.Texture> ();
        private uint thumb_idle_id = 0;
        private int thumb_next_index = 0;

        public int page_count { get; private set; default = 0; }
        public int current_page { get; private set; default = 0; }

        public signal void page_thumbnail_ready (int page_index, Gdk.Texture texture);
        public signal void page_count_changed (int page_count);

        construct {
            hexpand = true;
            vexpand = true;
        }

        public void load_pdf_bytes (GLib.Bytes? pdf_bytes) {
            cancel_thumbnail_idle ();
            page_cache.clear ();
            document = null;
            page_count = 0;

            if (pdf_bytes == null || pdf_bytes.get_size () == 0) {
                current_page = 0;
                page_count_changed (0);
                queue_draw ();
                return;
            }

            try {
                document = new Poppler.Document.from_bytes (pdf_bytes, null);
                page_count = document.get_n_pages ();
                if (current_page >= page_count) {
                    current_page = (page_count > 0) ? page_count - 1 : 0;
                }
                page_count_changed (page_count);
                queue_draw ();
                start_thumbnail_idle ();
            } catch (GLib.Error e) {
                warning ("Failed to load Poppler PDF: %s", e.message);
                page_count_changed (0);
                queue_draw ();
            }
        }

        public void show_page (int page_index) {
            if (page_count <= 0) {
                current_page = 0;
                return;
            }
            int clamped = page_index.clamp (0, page_count - 1);
            if (current_page != clamped) {
                current_page = clamped;
                queue_draw ();
            }
        }

        public Gdk.Texture? render_page_texture (
            int page_index,
            int max_w,
            int max_h,
            int scale_factor = 1
        ) {
            if (document == null || page_index < 0 || page_index >= page_count) return null;
            if (max_w <= 0 || max_h <= 0) return null;

            Poppler.Page? page = document.get_page (page_index);
            if (page == null) return null;

            double pw, ph;
            page.get_size (out pw, out ph);
            if (pw <= 0.0 || ph <= 0.0) return null;

            double fit_scale = Math.fmin ((double) max_w / pw, (double) max_h / ph);
            int target_w = (int) Math.fmax (1.0, Math.round (pw * fit_scale));
            int target_h = (int) Math.fmax (1.0, Math.round (ph * fit_scale));

            string cache_key = "%d@%d:%dx%d".printf (page_index, scale_factor, target_w, target_h);
            var cached = page_cache.get (cache_key);
            if (cached != null) return cached;

            int px_w = target_w * scale_factor.clamp (1, 4);
            int px_h = target_h * scale_factor.clamp (1, 4);
            var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, px_w, px_h);
            var cr = new Cairo.Context (surface);

            cr.set_source_rgb (1.0, 1.0, 1.0);
            cr.paint ();

            double sx = (double) px_w / pw;
            double sy = (double) px_h / ph;
            cr.scale (sx, sy);
            page.render (cr);
            surface.flush ();

            int stride = surface.get_stride ();
            unowned uint8[] data = surface.get_data ();
            var bytes = new GLib.Bytes (data[0 : stride * px_h]);
            var texture = new Gdk.MemoryTexture (
                px_w, px_h,
                Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED,
                bytes,
                stride
            );

            page_cache[cache_key] = texture;
            return texture;
        }

        private void start_thumbnail_idle () {
            if (document == null || page_count <= 0) return;
            thumb_next_index = 0;
            thumb_idle_id = GLib.Idle.add (() => {
                if (document == null || thumb_next_index >= page_count) {
                    thumb_idle_id = 0;
                    return GLib.Source.REMOVE;
                }
                int idx = thumb_next_index++;
                var tex = render_page_texture (idx, 192, 144, 1);
                if (tex != null) {
                    page_thumbnail_ready (idx, tex);
                }
                if (thumb_next_index >= page_count) {
                    thumb_idle_id = 0;
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
        }

        private void cancel_thumbnail_idle () {
            if (thumb_idle_id != 0) {
                GLib.Source.remove (thumb_idle_id);
                thumb_idle_id = 0;
            }
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            // Dark stage background
            var stage_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                size = Graphene.Size () { width = (float) w, height = (float) h }
            };
            snapshot.append_color (
                Gdk.RGBA () { red = 0.118f, green = 0.118f, blue = 0.141f, alpha = 1.0f },
                stage_rect
            );

            if (document == null || page_count <= 0) return;

            int pad = 16;
            int avail_w = (int) Math.fmax (1, w - 2 * pad);
            int avail_h = (int) Math.fmax (1, h - 2 * pad);
            int sf = get_scale_factor ().clamp (1, 4);

            var tex = render_page_texture (current_page, avail_w, avail_h, sf);
            if (tex == null) return;

            float draw_w = (float) tex.get_width () / (float) sf;
            float draw_h = (float) tex.get_height () / (float) sf;
            float dx = ((float) w - draw_w) / 2.0f;
            float dy = ((float) h - draw_h) / 2.0f;

            var page_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = dx, y = dy },
                size = Graphene.Size () { width = draw_w, height = draw_h }
            };
            snapshot.append_texture (tex, page_rect);
        }

        public override void dispose () {
            cancel_thumbnail_idle ();
            page_cache.clear ();
            document = null;
            base.dispose ();
        }
    }
}
