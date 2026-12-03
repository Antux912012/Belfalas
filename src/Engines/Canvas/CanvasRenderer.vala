/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

    public class CanvasRenderer : GLib.Object {
        private const int MAX_IMAGE_CACHE = 32;
        private static Gee.HashMap<string, Cairo.ImageSurface>? pattern_cache = null;
        private static Gee.HashMap<string, Cairo.ImageSurface>? image_cache = null;
        private static Gee.ArrayList<string>? image_cache_order = null;

        public static void clear_image_cache () {
            if (image_cache != null) {
                image_cache.clear ();
            }
            if (image_cache_order != null) {
                image_cache_order.clear ();
            }
        }

        public static void render_slide (
            Cairo.Context cr,
            SlideModel slide,
            AssetStore? assets,
            int width,
            int height,
            int max_build_step = int.MAX,
            AspectRatio aspect_ratio = AspectRatio.RATIO_16_9
        ) {
            if (width <= 0 || height <= 0) return;

            double vw = aspect_ratio.virtual_width ();
            double vh = aspect_ratio.virtual_height ();
            double min_x = aspect_ratio.min_x ();

            double scale = Math.fmin ((double) width / vw, (double) height / vh);
            double slide_w = vw * scale;
            double slide_h = vh * scale;
            double offset_x = ((double) width - slide_w) / 2.0;
            double offset_y = ((double) height - slide_h) / 2.0;

            cr.save ();
            cr.rectangle (offset_x, offset_y, slide_w, slide_h);
            cr.clip ();

            draw_background (cr, slide, offset_x, offset_y, slide_w, slide_h);

            foreach (var item in slide.items) {
                if (item.build_step > max_build_step) {
                    continue;
                }
                double px = offset_x + (item.x - min_x) * scale;
                double py = offset_y + item.y * scale;
                double pw = item.width * scale;
                double ph = item.height * scale;

                switch (item.item_type) {
                    case CanvasItemType.SHAPE:
                        draw_shape_item (cr, item, px, py, pw, ph, scale);
                        break;
                    case CanvasItemType.IMAGE:
                        draw_image_item (cr, item, assets, px, py, pw, ph, scale);
                        break;
                    case CanvasItemType.TEXT:
                    default:
                        draw_text_item (cr, item, px, py, pw, ph, scale);
                        break;
                }
            }

            cr.restore ();
        }

        public static Gdk.Texture render_to_texture (
            SlideModel slide,
            AssetStore? assets,
            int width,
            int height,
            int max_build_step = int.MAX,
            AspectRatio aspect_ratio = AspectRatio.RATIO_16_9
        ) {
            int w = (int) Math.fmax (1, width);
            int h = (int) Math.fmax (1, height);
            var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surface);
            render_slide (cr, slide, assets, w, h, max_build_step, aspect_ratio);
            surface.flush ();

            int stride = surface.get_stride ();
            unowned uint8[] data = surface.get_data ();
            var bytes = new GLib.Bytes (data[0 : stride * h]);
            return new Gdk.MemoryTexture (
                w, h,
                Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED,
                bytes,
                stride
            );
        }

        public static void draw_background (
            Cairo.Context cr,
            SlideModel slide,
            double x,
            double y,
            double w,
            double h
        ) {
            cr.save ();
            cr.rectangle (x, y, w, h);
            fill_css_color_or_gradient (cr, slide.background_color, "#383E41", x, y, w, h);
            cr.fill ();

            if (slide.background_pattern != null && slide.background_pattern.length > 0) {
                var pat_surf = get_pattern_surface (slide.background_pattern);
                if (pat_surf != null) {
                    var pat = new Cairo.Pattern.for_surface (pat_surf);
                    pat.set_extend (Cairo.Extend.REPEAT);
                    cr.set_source (pat);
                    cr.rectangle (x, y, w, h);
                    cr.fill ();
                }
            }
            cr.restore ();
        }

        public static void draw_shape_item (
            Cairo.Context cr,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;
            cr.save ();
            double r = Math.fmin ((double) item.border_radius * scale, Math.fmin (pw, ph) / 2.0);
            rounded_rect_path (cr, px, py, pw, ph, r);
            fill_css_color_or_gradient (cr, item.background_color, "#3584E4", px, py, pw, ph);
            cr.fill ();
            cr.restore ();
        }

        public static void draw_image_item (
            Cairo.Context cr,
            CanvasItemModel item,
            AssetStore? assets,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0 || assets == null) return;
            AssetEntry? entry = assets.get_by_id (item.asset_id);
            if (entry == null) {
                entry = assets.get_by_filename (item.asset_id);
            }
            if (entry == null) return;

            var img_surf = get_image_surface (entry);
            if (img_surf == null) return;
            int iw = img_surf.get_width ();
            int ih = img_surf.get_height ();
            if (iw <= 0 || ih <= 0) return;

            cr.save ();
            double r = Math.fmin ((double) item.border_radius * scale, Math.fmin (pw, ph) / 2.0);
            if (r > 0.0) {
                rounded_rect_path (cr, px, py, pw, ph, r);
            } else {
                cr.rectangle (px, py, pw, ph);
            }
            cr.clip ();

            double s = (item.fit_mode == ImageFitMode.COVER)
                ? Math.fmax (pw / (double) iw, ph / (double) ih)
                : Math.fmin (pw / (double) iw, ph / (double) ih);
            double dw = (double) iw * s;
            double dh = (double) ih * s;
            double dx = px + (pw - dw) / 2.0;
            double dy = py + (ph - dh) / 2.0;

            cr.translate (dx, dy);
            cr.scale (s, s);
            cr.set_source_surface (img_surf, 0.0, 0.0);
            cr.paint ();
            cr.restore ();
        }

        public static void draw_text_item (
            Cairo.Context cr,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;

            cr.save ();
            cr.rectangle (px, py, pw, ph);
            cr.clip ();

            double font_px = Math.fmax (1.0, 5.3 * scale * (double) item.font_size);
            var desc = build_font_description (item.font_family, item.font_style, font_px);

            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (desc);
            layout.set_width ((int) (pw * Pango.SCALE));
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            layout.set_text (item.text, -1);

            switch (item.justification) {
                case 1:
                    layout.set_alignment (Pango.Alignment.CENTER);
                    break;
                case 2:
                    layout.set_alignment (Pango.Alignment.RIGHT);
                    break;
                case 3:
                    layout.set_justify (true);
                    layout.set_alignment (Pango.Alignment.LEFT);
                    break;
                case 0:
                default:
                    layout.set_alignment (Pango.Alignment.LEFT);
                    break;
            }

            int text_w, text_h;
            layout.get_pixel_size (out text_w, out text_h);

            double vy;
            switch (item.vertical_align) {
                case 0:
                    vy = py;
                    break;
                case 2:
                    vy = py + ph - (double) text_h;
                    break;
                case 1:
                default:
                    vy = py + (ph - (double) text_h) / 2.0;
                    break;
            }

            Gdk.RGBA rgba;
            if (!Utils.parse_rgba (item.color, out rgba)) {
                Utils.parse_rgba ("#FFFFFF", out rgba);
            }
            cr.set_source_rgba (rgba.red, rgba.green, rgba.blue, rgba.alpha);
            cr.move_to (px, vy);
            Pango.cairo_show_layout (cr, layout);
            cr.restore ();
        }

        public static Pango.FontDescription build_font_description (
            string family,
            string style,
            double font_px
        ) {
            var desc = new Pango.FontDescription ();
            desc.set_family ((family.length > 0) ? family : "Adwaita Sans");
            desc.set_absolute_size (font_px * Pango.SCALE);

            string low = style.down ();
            if (low.contains ("black") || low.contains ("heavy")) {
                desc.set_weight (Pango.Weight.HEAVY);
            } else if (low.contains ("extrabold") || low.contains ("ultrabold")) {
                desc.set_weight (Pango.Weight.ULTRABOLD);
            } else if (low.contains ("semibold") || low.contains ("demibold")) {
                desc.set_weight (Pango.Weight.SEMIBOLD);
            } else if (low.contains ("bold")) {
                desc.set_weight (Pango.Weight.BOLD);
            } else if (low.contains ("medium")) {
                desc.set_weight (Pango.Weight.MEDIUM);
            } else if (low.contains ("extralight") || low.contains ("ultralight")) {
                desc.set_weight (Pango.Weight.ULTRALIGHT);
            } else if (low.contains ("light")) {
                desc.set_weight (Pango.Weight.LIGHT);
            } else if (low.contains ("thin")) {
                desc.set_weight (Pango.Weight.THIN);
            } else {
                desc.set_weight (Pango.Weight.NORMAL);
            }

            if (low.contains ("italic")) {
                desc.set_style (Pango.Style.ITALIC);
            } else if (low.contains ("oblique")) {
                desc.set_style (Pango.Style.OBLIQUE);
            } else {
                desc.set_style (Pango.Style.NORMAL);
            }

            return desc;
        }

        public static void rounded_rect_path (
            Cairo.Context cr,
            double x,
            double y,
            double w,
            double h,
            double radius
        ) {
            double r = radius.clamp (0.0, Math.fmin (w, h) / 2.0);
            if (r <= 0.01) {
                cr.rectangle (x, y, w, h);
                return;
            }
            double deg = Math.PI / 180.0;
            cr.new_sub_path ();
            cr.arc (x + w - r, y + r, r, -90.0 * deg, 0.0 * deg);
            cr.arc (x + w - r, y + h - r, r, 0.0 * deg, 90.0 * deg);
            cr.arc (x + r, y + h - r, r, 90.0 * deg, 180.0 * deg);
            cr.arc (x + r, y + r, r, 180.0 * deg, 270.0 * deg);
            cr.close_path ();
        }

        private static void fill_css_color_or_gradient (
            Cairo.Context cr,
            string? css,
            string fallback,
            double x,
            double y,
            double w,
            double h
        ) {
            if (Gradient.is_gradient (css)) {
                var grad = Gradient.parse (css);
                if (grad != null && grad.stops.size >= 2) {
                    double theta = grad.angle_deg * Math.PI / 180.0;
                    double dx = Math.sin (theta);
                    double dy = -Math.cos (theta);
                    double cx = x + w / 2.0;
                    double cy = y + h / 2.0;
                    double half_len = (Math.fabs (w * dx) + Math.fabs (h * dy)) / 2.0;

                    var pat = new Cairo.Pattern.linear (
                        cx - dx * half_len,
                        cy - dy * half_len,
                        cx + dx * half_len,
                        cy + dy * half_len
                    );
                    foreach (var stop in grad.stops) {
                        Gdk.RGBA c;
                        if (Utils.parse_rgba (stop.color, out c)) {
                            pat.add_color_stop_rgba (stop.offset, c.red, c.green, c.blue, c.alpha);
                        }
                    }
                    cr.set_source (pat);
                    return;
                }
            }

            Gdk.RGBA rgba;
            if (!Utils.parse_rgba (css, out rgba)) {
                Utils.parse_rgba (fallback, out rgba);
            }
            cr.set_source_rgba (rgba.red, rgba.green, rgba.blue, rgba.alpha);
        }

        private static Cairo.ImageSurface? get_pattern_surface (string basename) {
            if (pattern_cache == null) {
                pattern_cache = new Gee.HashMap<string, Cairo.ImageSurface> ();
            }
            var cached = pattern_cache.get (basename);
            if (cached != null) return cached;

            string? path = Utils.find_pattern_file (basename);
            if (path == null) return null;

            var surf = new Cairo.ImageSurface.from_png (path);
            if (surf.status () != Cairo.Status.SUCCESS) {
                return null;
            }
            pattern_cache[basename] = surf;
            return surf;
        }

        private static Cairo.ImageSurface? get_image_surface (AssetEntry entry) {
            if (image_cache == null) {
                image_cache = new Gee.HashMap<string, Cairo.ImageSurface> ();
            }
            var cached = image_cache.get (entry.id);
            if (cached != null) return cached;

            try {
                var texture = Gdk.Texture.from_bytes (entry.data);
                int iw = texture.get_width ();
                int ih = texture.get_height ();
                if (iw <= 0 || ih <= 0) return null;

                var downloader = new Gdk.TextureDownloader (texture);
                downloader.set_format (Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED);
                size_t img_stride;
                GLib.Bytes img_bytes = downloader.download_bytes (out img_stride);

                var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, iw, ih);
                int dst_stride = surf.get_stride ();
                unowned uint8[] src = img_bytes.get_data ();
                unowned uint8[] dst = surf.get_data ();
                int copy_bytes = (int) Math.fmin ((double) img_stride, (double) dst_stride);
                for (int row = 0; row < ih; row++) {
                    GLib.Memory.copy (
                        &dst[row * dst_stride],
                        &src[row * (int) img_stride],
                        copy_bytes
                    );
                }
                surf.mark_dirty ();
                if (image_cache_order == null) {
                    image_cache_order = new Gee.ArrayList<string> ();
                }
                if (image_cache.size >= MAX_IMAGE_CACHE && image_cache_order.size > 0) {
                    string oldest = image_cache_order.remove_at (0);
                    image_cache.unset (oldest);
                }
                image_cache[entry.id] = surf;
                image_cache_order.add (entry.id);
                return surf;
            } catch (GLib.Error e) {
                warning ("Failed to render image asset %s: %s", entry.id, e.message);
                return null;
            }
        }
    }
}
