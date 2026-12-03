/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

    public class ImageItemWidget : CanvasItemWidget {
        private string? cached_asset_id = null;
        private Gdk.Texture? cached_texture = null;
        private int cached_w = 0;
        private int cached_h = 0;

        public ImageItemWidget (CanvasItemModel item) {
            base (item);
        }

        public override void invalidate_cache () {
            cached_asset_id = null;
            cached_texture = null;
            cached_w = 0;
            cached_h = 0;
            base.invalidate_cache ();
        }

        private void ensure_texture () {
            if (cached_texture != null && cached_asset_id == item.asset_id) {
                return;
            }
            cached_texture = null;
            cached_asset_id = item.asset_id;
            cached_w = 0;
            cached_h = 0;

            if (assets == null || item.asset_id.length == 0) return;
            AssetEntry? entry = assets.get_by_id (item.asset_id);
            if (entry == null) entry = assets.get_by_filename (item.asset_id);
            if (entry == null) return;

            try {
                var texture = Gdk.Texture.from_bytes (entry.data);
                int iw = texture.get_width ();
                int ih = texture.get_height ();
                if (iw <= 0 || ih <= 0) return;

                cached_texture = texture;
                cached_w = iw;
                cached_h = ih;
            } catch (GLib.Error e) {
                warning ("Failed to decode image %s: %s", item.asset_id, e.message);
            }
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w > 0 && h > 0) {
                ensure_texture ();
                var bounds = Graphene.Rect () {
                    origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                    size = Graphene.Size () { width = (float) w, height = (float) h }
                };

                if (cached_texture == null || cached_w <= 0 || cached_h <= 0) {
                    snapshot.append_color (
                        Gdk.RGBA () { red = 0.5f, green = 0.5f, blue = 0.5f, alpha = 0.25f },
                        bounds
                    );
                } else {
                    float pw = (float) w;
                    float ph = (float) h;
                    float r = (float) Math.fmin ((double) item.border_radius * scale, Math.fmin ((double) pw, (double) ph) / 2.0);

                    if (r > 0.0f) {
                        var rrect = Gsk.RoundedRect ().init_from_rect (bounds, r);
                        snapshot.push_rounded_clip (rrect);
                    } else {
                        snapshot.push_clip (bounds);
                    }

                    double s = (item.fit_mode == ImageFitMode.COVER)
                        ? Math.fmax ((double) pw / (double) cached_w, (double) ph / (double) cached_h)
                        : Math.fmin ((double) pw / (double) cached_w, (double) ph / (double) cached_h);
                    float dw = (float) ((double) cached_w * s);
                    float dh = (float) ((double) cached_h * s);
                    float dx = (pw - dw) / 2.0f;
                    float dy = (ph - dh) / 2.0f;

                    var tex_rect = Graphene.Rect () {
                        origin = Graphene.Point () { x = dx, y = dy },
                        size = Graphene.Size () { width = dw, height = dh }
                    };
                    snapshot.append_texture (cached_texture, tex_rect);
                    snapshot.pop ();
                }

                if (selected) {
                    var sel_rgba = Gdk.RGBA () { red = 0.208f, green = 0.518f, blue = 0.894f, alpha = 0.9f };
                    var sel_rrect = Gsk.RoundedRect ().init_from_rect (bounds, 0.0f);
                    snapshot.append_border (
                        sel_rrect,
                        { 1.5f, 1.5f, 1.5f, 1.5f },
                        { sel_rgba, sel_rgba, sel_rgba, sel_rgba }
                    );
                }
            }

            snapshot_children (snapshot);
        }

        public override void dispose () {
            cached_texture = null;
            base.dispose ();
        }
    }
}
