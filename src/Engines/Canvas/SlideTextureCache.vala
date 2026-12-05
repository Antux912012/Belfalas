/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Engines.Canvas {

    /**
     * LRU cache of GPU-rendered (or Cairo fallback) Gdk.Texture snapshots per slide revision.
     */
    public class SlideTextureCache : GLib.Object {
        public const int MAX_ENTRIES = 48;

        private Gee.HashMap<string, Gdk.Texture> cache = new Gee.HashMap<string, Gdk.Texture> ();
        private Gee.ArrayList<string> lru_order = new Gee.ArrayList<string> ();
        private Gee.HashMap<string, Gdk.Texture> asset_tex_cache = new Gee.HashMap<string, Gdk.Texture> ();

        public Gdk.Texture get_or_render (
            Presentation pres,
            SlideModel slide,
            int width,
            int height,
            int max_build_step = int.MAX,
            Gtk.Widget? widget_for_renderer = null
        ) {
            int w = int.max (1, width);
            int h = int.max (1, height);
            string rev = compute_revision_hash (slide);
            var master = pres.find_master_by_id (slide.master_id);
            string master_rev = (master != null) ? (master.id + ":" + master.background_hex + ":" + master.background_gradient) : "";
            string key = "%s:%s:%s:%s:%dx%d:%d".printf (
                slide.id,
                rev,
                pres.aspect_ratio.to_string_id (),
                master_rev,
                w,
                h,
                max_build_step
            );

            var existing = cache.get (key);
            if (existing != null) {
                lru_order.remove (key);
                lru_order.add (key);
                return existing;
            }

            Gdk.Texture? tex = null;
            unowned Gtk.Native? native = (widget_for_renderer != null) ? widget_for_renderer.get_native () : null;
            unowned Gsk.Renderer? renderer = (native != null) ? native.get_renderer () : null;

            if (renderer != null && widget_for_renderer != null) {
                tex = render_via_gsk (pres, slide, master, w, h, max_build_step, widget_for_renderer, renderer);
            }

            if (tex == null) {
                tex = CanvasRenderer.render_to_texture (
                    slide,
                    pres.assets,
                    w,
                    h,
                    max_build_step,
                    pres.aspect_ratio
                );
            }

            if (cache.size >= MAX_ENTRIES && lru_order.size > 0) {
                string oldest = lru_order.remove_at (0);
                cache.unset (oldest);
            }
            cache[key] = tex;
            lru_order.add (key);
            return tex;
        }

        private Gdk.Texture? render_via_gsk (
            Presentation pres,
            SlideModel slide,
            SlideMasterModel? master,
            int w,
            int h,
            int max_build_step,
            Gtk.Widget widget,
            Gsk.Renderer renderer
        ) {
            double vw = pres.aspect_ratio.virtual_width ();
            double vh = pres.aspect_ratio.virtual_height ();
            double min_x = pres.aspect_ratio.min_x ();

            double scale = Math.fmin ((double) w / vw, (double) h / vh);
            double slide_w = vw * scale;
            double slide_h = vh * scale;
            double offset_x = ((double) w - slide_w) / 2.0;
            double offset_y = ((double) h - slide_h) / 2.0;

            var snap = new Gtk.Snapshot ();
            var slide_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) offset_x, y = (float) offset_y },
                size = Graphene.Size () { width = (float) slide_w, height = (float) slide_h }
            };
            snap.push_clip (slide_rect);
            GskSlidePainter.draw_slide_background (snap, pres, slide, offset_x, offset_y, slide_w, slide_h);

            var pango_ctx = widget.get_pango_context ();
            if (master != null) {
                foreach (var mitem in master.items) {
                    double px = offset_x + (mitem.x - min_x) * scale;
                    double py = offset_y + mitem.y * scale;
                    double pw = mitem.width * scale;
                    double ph = mitem.height * scale;
                    GskSlidePainter.draw_item_node (snap, pango_ctx, mitem, pres.assets, px, py, pw, ph, scale, asset_tex_cache);
                }
            }

            foreach (var item in slide.items) {
                if (item.build_step > max_build_step) continue;
                double px = offset_x + (item.x - min_x) * scale;
                double py = offset_y + item.y * scale;
                double pw = item.width * scale;
                double ph = item.height * scale;
                GskSlidePainter.draw_item_node (snap, pango_ctx, item, pres.assets, px, py, pw, ph, scale, asset_tex_cache);
            }
            snap.pop ();

            var viewport = Graphene.Rect () {
                origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                size = Graphene.Size () { width = (float) w, height = (float) h }
            };
            var node = snap.free_to_node ();
            if (node == null) return null;
            return renderer.render_texture (node, viewport);
        }

        public void invalidate_slide (string slide_id) {
            string prefix = slide_id + ":";
            var to_remove = new Gee.ArrayList<string> ();
            foreach (var key in lru_order) {
                if (key.has_prefix (prefix)) {
                    to_remove.add (key);
                }
            }
            foreach (var key in to_remove) {
                cache.unset (key);
                lru_order.remove (key);
            }
        }

        public void clear () {
            cache.clear ();
            lru_order.clear ();
            asset_tex_cache.clear ();
        }

        public static string compute_revision_hash (SlideModel slide) {
            var chk = new GLib.Checksum (GLib.ChecksumType.SHA256);
            string head = "%s|%s|%s|%s|%s|%s|%d\n".printf (
                slide.id,
                slide.background_color,
                slide.background_pattern ?? "",
                slide.master_id,
                slide.layout_id,
                slide.transition.to_string_id (),
                slide.items.size
            );
            chk.update (head.data, head.length);
            foreach (var item in slide.items) {
                hash_item (chk, item);
            }
            string digest = chk.get_string ();
            return (digest.length > 16) ? digest.substring (0, 16) : digest;
        }

        private static void hash_item (GLib.Checksum chk, CanvasItemModel item) {
            string s = "%s|%d|%.2f,%.2f,%.2f,%.2f,%.2f|%d|%s|%s|%d|%s|%s|%d,%d|%s|%d|%s|%.2f|%s|%s|%d|%s|%s|%s|%s|%d\n".printf (
                item.id,
                (int) item.item_type,
                item.x,
                item.y,
                item.width,
                item.height,
                item.rotation_deg,
                item.build_step,
                item.text,
                item.font_family,
                item.font_size,
                item.font_style,
                item.color,
                item.justification,
                item.vertical_align,
                item.background_color,
                item.border_radius,
                item.stroke_color,
                item.stroke_width,
                item.shape_kind,
                item.asset_id,
                (int) item.fit_mode,
                item.media_asset_id,
                item.latex_source,
                item.table_json,
                item.chart_json,
                item.children.size
            );
            chk.update (s.data, s.length);
            foreach (var ch in item.children) {
                hash_item (chk, ch);
            }
        }
    }
}
