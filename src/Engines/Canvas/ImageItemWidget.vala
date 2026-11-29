/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

    public class ImageItemWidget : CanvasItemWidget {
        private string? cached_asset_id = null;
        private Cairo.ImageSurface? cached_surface = null;
        private GLib.Bytes? cached_bytes = null;
        private int cached_w = 0;
        private int cached_h = 0;

        public ImageItemWidget (CanvasItemModel item) {
            base (item);
        }

        public override void invalidate_cache () {
            cached_asset_id = null;
            cached_surface = null;
            cached_bytes = null;
            cached_w = 0;
            cached_h = 0;
            base.invalidate_cache ();
        }

        private void ensure_surface () {
            if (cached_surface != null && cached_asset_id == item.asset_id) {
                return;
            }
            cached_surface = null;
            cached_bytes = null;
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

                var downloader = new Gdk.TextureDownloader (texture);
                downloader.set_format (Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED);
                size_t stride;
                cached_bytes = downloader.download_bytes (out stride);
                cached_surface = new Cairo.ImageSurface.for_data (
                    (uchar[]) cached_bytes.get_data (),
                    Cairo.Format.ARGB32,
                    iw,
                    ih,
                    (int) stride
                );
                cached_w = iw;
                cached_h = ih;
            } catch (GLib.Error e) {
                warning ("Failed to decode image %s: %s", item.asset_id, e.message);
            }
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            ensure_surface ();
            if (cached_surface == null || cached_w <= 0 || cached_h <= 0) {
                // Draw placeholder frame
                cr.save ();
                cr.rectangle (0.0, 0.0, (double) width, (double) height);
                cr.set_source_rgba (0.5, 0.5, 0.5, 0.25);
                cr.fill ();
                cr.restore ();
                return;
            }

            double pw = (double) width;
            double ph = (double) height;
            double r = Math.fmin ((double) item.border_radius * scale, Math.fmin (pw, ph) / 2.0);

            cr.save ();
            if (r > 0.0) {
                CanvasRenderer.rounded_rect_path (cr, 0.0, 0.0, pw, ph, r);
            } else {
                cr.rectangle (0.0, 0.0, pw, ph);
            }
            cr.clip ();

            double s = (item.fit_mode == ImageFitMode.COVER)
                ? Math.fmax (pw / (double) cached_w, ph / (double) cached_h)
                : Math.fmin (pw / (double) cached_w, ph / (double) cached_h);
            double dw = (double) cached_w * s;
            double dh = (double) cached_h * s;
            double dx = (pw - dw) / 2.0;
            double dy = (ph - dh) / 2.0;

            cr.translate (dx, dy);
            cr.scale (s, s);
            cr.set_source_surface (cached_surface, 0.0, 0.0);
            cr.paint ();
            cr.restore ();
        }

        public override void dispose () {
            cached_surface = null;
            cached_bytes = null;
            base.dispose ();
        }
    }
}
