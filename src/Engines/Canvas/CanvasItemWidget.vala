/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

    /**
     * Shared native GTK Snapshot / GSK rendering helpers for slide items and backgrounds.
     */
    public class GskSlidePainter : GLib.Object {
        private static Gee.HashMap<string, Gdk.Texture>? pattern_textures = null;

        public static Gdk.Texture? get_pattern_texture (string basename) {
            if (pattern_textures == null) {
                pattern_textures = new Gee.HashMap<string, Gdk.Texture> ();
            }
            var cached = pattern_textures.get (basename);
            if (cached != null) return cached;

            string? path = Utils.find_pattern_file (basename);
            if (path == null) return null;

            try {
                var tex = Gdk.Texture.from_filename (path);
                pattern_textures[basename] = tex;
                return tex;
            } catch (GLib.Error e) {
                return null;
            }
        }

        public static void fill_css_or_gradient (
            Gtk.Snapshot snapshot,
            Graphene.Rect bounds,
            string? css,
            string fallback
        ) {
            if (Gradient.is_gradient (css)) {
                var grad = Gradient.parse (css);
                if (grad != null && grad.stops.size >= 2) {
                    double theta = grad.angle_deg * Math.PI / 180.0;
                    double dx = Math.sin (theta);
                    double dy = -Math.cos (theta);
                    double cx = bounds.origin.x + bounds.size.width / 2.0;
                    double cy = bounds.origin.y + bounds.size.height / 2.0;
                    double half_len = (Math.fabs (bounds.size.width * dx) + Math.fabs (bounds.size.height * dy)) / 2.0;

                    var start_pt = Graphene.Point () {
                        x = (float) (cx - dx * half_len),
                        y = (float) (cy - dy * half_len)
                    };
                    var end_pt = Graphene.Point () {
                        x = (float) (cx + dx * half_len),
                        y = (float) (cy + dy * half_len)
                    };

                    var stops = new Gsk.ColorStop[grad.stops.size];
                    int idx = 0;
                    foreach (var stop in grad.stops) {
                        Gdk.RGBA c;
                        if (Utils.parse_rgba (stop.color, out c)) {
                            stops[idx++] = Gsk.ColorStop () {
                                offset = (float) stop.offset.clamp (0.0, 1.0),
                                color = c
                            };
                        }
                    }
                    if (idx >= 2) {
                        snapshot.append_linear_gradient (bounds, start_pt, end_pt, stops[0:idx]);
                        return;
                    }
                }
            }

            Gdk.RGBA rgba;
            if (!Utils.parse_rgba (css, out rgba)) {
                Utils.parse_rgba (fallback, out rgba);
            }
            snapshot.append_color (rgba, bounds);
        }

        public static string resolve_slide_background_css (Presentation? pres, SlideModel slide) {
            SlideMasterModel? master = (pres != null) ? pres.find_master_by_id (slide.master_id) : null;
            string bg = slide.background_color.strip ();
            if (master != null && (bg == "" || bg.down () == "transparent" || bg == "#383E41")) {
                if (master.background_gradient.strip () != "") {
                    return master.background_gradient;
                }
                if (master.background_hex.strip () != "") {
                    return master.background_hex;
                }
            }
            return (bg != "") ? slide.background_color : "#383E41";
        }

        public static void draw_slide_background (
            Gtk.Snapshot snapshot,
            Presentation? pres,
            SlideModel slide,
            double sx,
            double sy,
            double sw,
            double sh
        ) {
            if (sw <= 0.0 || sh <= 0.0) return;
            var slide_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) sx, y = (float) sy },
                size = Graphene.Size () { width = (float) sw, height = (float) sh }
            };

            string bg_css = resolve_slide_background_css (pres, slide);
            fill_css_or_gradient (snapshot, slide_rect, bg_css, "#383E41");

            if (slide.background_pattern != null && slide.background_pattern.length > 0) {
                var pat_tex = get_pattern_texture (slide.background_pattern);
                if (pat_tex != null && pat_tex.get_width () > 0 && pat_tex.get_height () > 0) {
                    var tile_rect = Graphene.Rect () {
                        origin = Graphene.Point () { x = (float) sx, y = (float) sy },
                        size = Graphene.Size () {
                            width = (float) pat_tex.get_width (),
                            height = (float) pat_tex.get_height ()
                        }
                    };
                    snapshot.push_clip (slide_rect);
                    snapshot.push_repeat (slide_rect, tile_rect);
                    snapshot.append_texture (pat_tex, tile_rect);
                    snapshot.pop ();
                    snapshot.pop ();
                }
            }
        }

        public static void draw_shape (
            Gtk.Snapshot snapshot,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;

            float fx = (float) px;
            float fy = (float) py;
            float fw = (float) pw;
            float fh = (float) ph;

            var bounds = Graphene.Rect () {
                origin = Graphene.Point () { x = fx, y = fy },
                size = Graphene.Size () { width = fw, height = fh }
            };

            string kind = item.shape_kind.strip ().down ();
            if (kind == "line") {
                var pb = new Gsk.PathBuilder ();
                pb.move_to (fx, fy + fh * 0.5f);
                pb.line_to (fx + fw, fy + fh * 0.5f);
                var path = pb.to_path ();
                Gdk.RGBA sc;
                string col = item.stroke_color.strip () != "" ? item.stroke_color : item.background_color;
                if (!Utils.parse_rgba (col, out sc)) {
                    Utils.parse_rgba ("#3584E4", out sc);
                }
                float sw = (float) Math.fmax (2.0, (item.stroke_width > 0.0 ? item.stroke_width : 2.0) * scale);
                snapshot.append_stroke (path, new Gsk.Stroke (sw), sc);
                return;
            }
            if (kind == "triangle" || kind == "diamond" || kind == "arrow" || kind == "star") {
                var pb = new Gsk.PathBuilder ();
                if (kind == "triangle") {
                    pb.move_to (fx + fw * 0.5f, fy);
                    pb.line_to (fx + fw, fy + fh);
                    pb.line_to (fx, fy + fh);
                } else if (kind == "diamond") {
                    pb.move_to (fx + fw * 0.5f, fy);
                    pb.line_to (fx + fw, fy + fh * 0.5f);
                    pb.line_to (fx + fw * 0.5f, fy + fh);
                    pb.line_to (fx, fy + fh * 0.5f);
                } else if (kind == "arrow") {
                    float neck_y1 = fy + fh * 0.28f;
                    float neck_y2 = fy + fh * 0.72f;
                    float head_x = fx + fw * 0.62f;
                    pb.move_to (fx, neck_y1);
                    pb.line_to (head_x, neck_y1);
                    pb.line_to (head_x, fy);
                    pb.line_to (fx + fw, fy + fh * 0.5f);
                    pb.line_to (head_x, fy + fh);
                    pb.line_to (head_x, neck_y2);
                    pb.line_to (fx, neck_y2);
                } else {
                    // 5-pointed star
                    float cx = fx + fw * 0.5f;
                    float cy = fy + fh * 0.5f;
                    float rx = fw * 0.5f;
                    float ry = fh * 0.5f;
                    for (int i = 0; i < 10; i++) {
                        double ang = -Math.PI / 2.0 + i * Math.PI / 5.0;
                        float factor = (i % 2 == 0) ? 1.0f : 0.40f;
                        float px_pt = cx + (float) Math.cos (ang) * rx * factor;
                        float py_pt = cy + (float) Math.sin (ang) * ry * factor;
                        if (i == 0) pb.move_to (px_pt, py_pt);
                        else pb.line_to (px_pt, py_pt);
                    }
                }
                pb.close ();
                var path = pb.to_path ();

                snapshot.push_fill (path, Gsk.FillRule.WINDING);
                fill_css_or_gradient (snapshot, bounds, item.background_color, "#3584E4");
                snapshot.pop ();

                if (item.stroke_width > 0.0 && item.stroke_color.strip () != "") {
                    Gdk.RGBA sc;
                    if (Utils.parse_rgba (item.stroke_color, out sc)) {
                        var stroke = new Gsk.Stroke ((float) Math.fmax (1.0, item.stroke_width * scale));
                        snapshot.append_stroke (path, stroke, sc);
                    }
                }
                return;
            }

            Gsk.RoundedRect rrect;
            if (kind == "ellipse" || kind == "circle" || kind == "oval") {
                var corner = Graphene.Size () { width = fw * 0.5f, height = fh * 0.5f };
                rrect = Gsk.RoundedRect ().init (bounds, corner, corner, corner, corner);
            } else if (kind == "pill") {
                float r = (float) (Math.fmin (pw, ph) / 2.0);
                rrect = Gsk.RoundedRect ().init_from_rect (bounds, r);
            } else {
                float r = (float) Math.fmin ((double) item.border_radius * scale, Math.fmin (pw, ph) / 2.0);
                rrect = Gsk.RoundedRect ().init_from_rect (bounds, r);
            }

            snapshot.push_rounded_clip (rrect);
            fill_css_or_gradient (snapshot, bounds, item.background_color, "#3584E4");
            snapshot.pop ();

            if (item.stroke_width > 0.0 && item.stroke_color.strip () != "") {
                Gdk.RGBA sc;
                if (Utils.parse_rgba (item.stroke_color, out sc)) {
                    float sw = (float) Math.fmax (1.0, item.stroke_width * scale);
                    snapshot.append_border (
                        rrect,
                        { sw, sw, sw, sw },
                        { sc, sc, sc, sc }
                    );
                }
            }
        }

        public static void draw_text_with_context (
            Gtk.Snapshot snapshot,
            Pango.Context pango_ctx,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;

            var bounds = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) px, y = (float) py },
                size = Graphene.Size () { width = (float) pw, height = (float) ph }
            };

            double font_px = Math.fmax (1.0, 5.3 * scale * (double) item.font_size);
            var desc = CanvasRenderer.build_font_description (item.font_family, item.font_style, font_px);

            var layout = new Pango.Layout (pango_ctx);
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

            snapshot.push_clip (bounds);
            snapshot.save ();
            snapshot.translate (Graphene.Point () { x = (float) px, y = (float) vy });
            snapshot.append_layout (layout, rgba);
            snapshot.restore ();
            snapshot.pop ();
        }

        public static void draw_image (
            Gtk.Snapshot snapshot,
            CanvasItemModel item,
            AssetStore? assets,
            double px,
            double py,
            double pw,
            double ph,
            double scale,
            Gee.HashMap<string, Gdk.Texture>? tex_cache = null
        ) {
            if (pw <= 0.0 || ph <= 0.0 || assets == null || item.asset_id.length == 0) return;

            Gdk.Texture? tex = (tex_cache != null) ? tex_cache.get (item.asset_id) : null;
            if (tex == null) {
                AssetEntry? entry = assets.get_by_id (item.asset_id);
                if (entry == null) entry = assets.get_by_filename (item.asset_id);
                if (entry == null) return;
                try {
                    tex = Gdk.Texture.from_bytes (entry.data);
                    if (tex_cache != null) {
                        tex_cache[item.asset_id] = tex;
                    }
                } catch (GLib.Error e) {
                    return;
                }
            }

            int iw = tex.get_width ();
            int ih = tex.get_height ();
            if (iw <= 0 || ih <= 0) return;

            var bounds = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) px, y = (float) py },
                size = Graphene.Size () { width = (float) pw, height = (float) ph }
            };
            float r = (float) Math.fmin ((double) item.border_radius * scale, Math.fmin (pw, ph) / 2.0);
            if (r > 0.0f) {
                snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (bounds, r));
            } else {
                snapshot.push_clip (bounds);
            }

            double s = (item.fit_mode == ImageFitMode.COVER)
                ? Math.fmax (pw / (double) iw, ph / (double) ih)
                : Math.fmin (pw / (double) iw, ph / (double) ih);
            float dw = (float) ((double) iw * s);
            float dh = (float) ((double) ih * s);
            float dx = (float) px + ((float) pw - dw) * 0.5f;
            float dy = (float) py + ((float) ph - dh) * 0.5f;

            snapshot.append_texture (
                tex,
                Graphene.Rect () {
                    origin = Graphene.Point () { x = dx, y = dy },
                    size = Graphene.Size () { width = dw, height = dh }
                }
            );
            snapshot.pop ();
        }

        public static void draw_rich_item (
            Gtk.Snapshot snapshot,
            Pango.Context pango_ctx,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;

            float fx = (float) px;
            float fy = (float) py;
            float fw = (float) pw;
            float fh = (float) ph;

            var bounds = Graphene.Rect () {
                origin = Graphene.Point () { x = fx, y = fy },
                size = Graphene.Size () { width = fw, height = fh }
            };
            float radius = (float) Math.fmin (8.0 * Math.fmax (0.4, scale), Math.fmin (pw, ph) * 0.15);
            var rrect = Gsk.RoundedRect ().init_from_rect (bounds, radius);

            var card_bg = Gdk.RGBA () { red = 0.12f, green = 0.14f, blue = 0.18f, alpha = 0.90f };
            var border_c = Gdk.RGBA () { red = 0.35f, green = 0.55f, blue = 0.85f, alpha = 0.65f };
            var text_c = Gdk.RGBA () { red = 0.94f, green = 0.95f, blue = 0.98f, alpha = 1.0f };
            var muted_c = Gdk.RGBA () { red = 0.68f, green = 0.72f, blue = 0.78f, alpha = 1.0f };
            var accent_c = Gdk.RGBA () { red = 0.208f, green = 0.518f, blue = 0.894f, alpha = 1.0f };

            snapshot.push_rounded_clip (rrect);
            snapshot.append_color (card_bg, bounds);

            switch (item.item_type) {
                case CanvasItemType.EQUATION: {
                    string src = item.latex_source.strip ();
                    string label = (src != "") ? ("∑  " + src) : "∑  Equation (LaTeX)";
                    draw_centered_label (snapshot, pango_ctx, label, bounds, text_c, scale, 18.0, true);
                    break;
                }
                case CanvasItemType.TABLE: {
                    draw_table_preview (snapshot, pango_ctx, item, bounds, text_c, accent_c, scale);
                    break;
                }
                case CanvasItemType.CHART: {
                    draw_chart_preview (snapshot, pango_ctx, item, bounds, text_c, accent_c, scale);
                    break;
                }
                case CanvasItemType.AUDIO: {
                    int bars = 12;
                    float bar_area_w = fw * 0.68f;
                    float start_x = fx + (fw - bar_area_w) * 0.5f;
                    float gap = bar_area_w / (float) bars;
                    float bar_w = (float) Math.fmax (2.0, gap * 0.55);
                    float mid_y = fy + fh * 0.42f;
                    float[] heights = { 0.25f, 0.55f, 0.80f, 0.45f, 0.95f, 0.65f, 0.35f, 0.85f, 0.60f, 0.40f, 0.70f, 0.30f };
                    for (int i = 0; i < bars; i++) {
                        float bh = fh * 0.36f * heights[i % heights.length];
                        var brect = Graphene.Rect () {
                            origin = Graphene.Point () { x = start_x + i * gap, y = mid_y - bh * 0.5f },
                            size = Graphene.Size () { width = bar_w, height = bh }
                        };
                        snapshot.append_color (accent_c, brect);
                    }
                    string lbl = (item.media_asset_id.strip () != "") ? ("Audio: " + item.media_asset_id) : "Audio Clip";
                    var lbl_bounds = Graphene.Rect () {
                        origin = Graphene.Point () { x = fx, y = fy + fh * 0.65f },
                        size = Graphene.Size () { width = fw, height = fh * 0.30f }
                    };
                    draw_centered_label (snapshot, pango_ctx, lbl, lbl_bounds, muted_c, scale, 13.0, false);
                    break;
                }
                case CanvasItemType.VIDEO: {
                    snapshot.append_color (Gdk.RGBA () { red = 0.06f, green = 0.07f, blue = 0.09f, alpha = 1.0f }, bounds);
                    float pr = (float) Math.fmin (fw, fh) * 0.16f;
                    float cx = fx + fw * 0.5f;
                    float cy = fy + fh * 0.45f;
                    var circle_rect = Graphene.Rect () {
                        origin = Graphene.Point () { x = cx - pr, y = cy - pr },
                        size = Graphene.Size () { width = pr * 2.0f, height = pr * 2.0f }
                    };
                    snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (circle_rect, pr));
                    snapshot.append_color (accent_c, circle_rect);
                    snapshot.pop ();

                    var pb = new Gsk.PathBuilder ();
                    pb.move_to (cx - pr * 0.25f, cy - pr * 0.42f);
                    pb.line_to (cx + pr * 0.45f, cy);
                    pb.line_to (cx - pr * 0.25f, cy + pr * 0.42f);
                    pb.close ();
                    snapshot.append_fill (pb.to_path (), Gsk.FillRule.WINDING, text_c);

                    string lbl = (item.media_asset_id.strip () != "") ? ("Video: " + item.media_asset_id) : "Video Clip";
                    var lbl_bounds = Graphene.Rect () {
                        origin = Graphene.Point () { x = fx, y = fy + fh * 0.68f },
                        size = Graphene.Size () { width = fw, height = fh * 0.28f }
                    };
                    draw_centered_label (snapshot, pango_ctx, lbl, lbl_bounds, muted_c, scale, 13.0, false);
                    break;
                }
                default:
                    break;
            }

            snapshot.pop ();
            snapshot.append_border (
                rrect,
                { 1.0f, 1.0f, 1.0f, 1.0f },
                { border_c, border_c, border_c, border_c }
            );
        }

        private static void draw_centered_label (
            Gtk.Snapshot snapshot,
            Pango.Context pango_ctx,
            string text,
            Graphene.Rect bounds,
            Gdk.RGBA color,
            double scale,
            double base_pt,
            bool bold
        ) {
            double font_px = Math.fmax (9.0, base_pt * Math.fmax (0.45, scale) * 1.6);
            var desc = CanvasRenderer.build_font_description ("Adwaita Sans", bold ? "Bold" : "Regular", font_px);
            var layout = new Pango.Layout (pango_ctx);
            layout.set_font_description (desc);
            layout.set_width ((int) (Math.fmax (20.0f, bounds.size.width - 12.0f) * Pango.SCALE));
            layout.set_alignment (Pango.Alignment.CENTER);
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            layout.set_text (text, -1);

            int tw, th;
            layout.get_pixel_size (out tw, out th);
            float ty = bounds.origin.y + (bounds.size.height - (float) th) * 0.5f;

            snapshot.save ();
            snapshot.translate (Graphene.Point () { x = bounds.origin.x + 6.0f, y = ty });
            snapshot.append_layout (layout, color);
            snapshot.restore ();
        }

        private static void draw_table_preview (
            Gtk.Snapshot snapshot,
            Pango.Context pango_ctx,
            CanvasItemModel item,
            Graphene.Rect bounds,
            Gdk.RGBA text_c,
            Gdk.RGBA accent_c,
            double scale
        ) {
            int rows = 3;
            int cols = 3;
            string[,]? cells = null;

            if (item.table_json.strip () != "") {
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (item.table_json);
                    var root = parser.get_root ();
                    if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                        var arr = root.get_array ();
                        rows = (int) arr.get_length ().clamp (1, 12);
                        cols = 1;
                        for (uint r = 0; r < rows; r++) {
                            var row_node = arr.get_element (r);
                            if (row_node.get_node_type () == Json.NodeType.ARRAY) {
                                cols = int.max (cols, (int) row_node.get_array ().get_length ().clamp (1, 12));
                            }
                        }
                        cells = new string[rows, cols];
                        for (int r = 0; r < rows; r++) {
                            var row_arr = arr.get_array_element ((uint) r);
                            for (int c = 0; c < cols; c++) {
                                if (c < (int) row_arr.get_length ()) {
                                    cells[r, c] = row_arr.get_string_element ((uint) c) ?? "";
                                } else {
                                    cells[r, c] = "";
                                }
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    cells = null;
                }
            }

            float cell_w = bounds.size.width / (float) cols;
            float cell_h = bounds.size.height / (float) rows;
            var header_bg = Gdk.RGBA () { red = accent_c.red, green = accent_c.green, blue = accent_c.blue, alpha = 0.30f };
            var grid_c = Gdk.RGBA () { red = 1.0f, green = 1.0f, blue = 1.0f, alpha = 0.22f };

            snapshot.append_color (header_bg, Graphene.Rect () {
                origin = bounds.origin,
                size = Graphene.Size () { width = bounds.size.width, height = cell_h }
            });

            for (int r = 1; r < rows; r++) {
                snapshot.append_color (grid_c, Graphene.Rect () {
                    origin = Graphene.Point () { x = bounds.origin.x, y = bounds.origin.y + r * cell_h },
                    size = Graphene.Size () { width = bounds.size.width, height = 1.0f }
                });
            }
            for (int c = 1; c < cols; c++) {
                snapshot.append_color (grid_c, Graphene.Rect () {
                    origin = Graphene.Point () { x = bounds.origin.x + c * cell_w, y = bounds.origin.y },
                    size = Graphene.Size () { width = 1.0f, height = bounds.size.height }
                });
            }

            for (int r = 0; r < rows; r++) {
                for (int c = 0; c < cols; c++) {
                    string val = (cells != null) ? cells[r, c] : (r == 0 ? "Col %d".printf (c + 1) : "—");
                    var crect = Graphene.Rect () {
                        origin = Graphene.Point () { x = bounds.origin.x + c * cell_w, y = bounds.origin.y + r * cell_h },
                        size = Graphene.Size () { width = cell_w, height = cell_h }
                    };
                    draw_centered_label (snapshot, pango_ctx, val, crect, text_c, scale, 11.0, r == 0);
                }
            }
        }

        private static void draw_chart_preview (
            Gtk.Snapshot snapshot,
            Pango.Context pango_ctx,
            CanvasItemModel item,
            Graphene.Rect bounds,
            Gdk.RGBA text_c,
            Gdk.RGBA accent_c,
            double scale
        ) {
            double[] values = { 0.45, 0.78, 0.60, 0.92 };
            if (item.chart_json.strip () != "") {
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (item.chart_json);
                    var root = parser.get_root ();
                    Json.Array? arr = null;
                    if (root != null && root.get_node_type () == Json.NodeType.OBJECT) {
                        var obj = root.get_object ();
                        if (obj.has_member ("values")) {
                            arr = obj.get_array_member ("values");
                        }
                    } else if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                        arr = root.get_array ();
                    }
                    if (arr != null && arr.get_length () > 0) {
                        int n = (int) arr.get_length ().clamp (1, 16);
                        double[] parsed = new double[n];
                        double max_v = 1.0;
                        for (int i = 0; i < n; i++) {
                            parsed[i] = Math.fmax (0.0, arr.get_double_element ((uint) i));
                            if (parsed[i] > max_v) max_v = parsed[i];
                        }
                        for (int i = 0; i < n; i++) {
                            parsed[i] = parsed[i] / max_v;
                        }
                        values = parsed;
                    }
                } catch (GLib.Error e) {
                }
            }

            float pad_x = bounds.size.width * 0.12f;
            float pad_top = bounds.size.height * 0.16f;
            float pad_bot = bounds.size.height * 0.18f;
            float plot_w = (float) Math.fmax (10.0, bounds.size.width - 2.0 * pad_x);
            float plot_h = (float) Math.fmax (10.0, bounds.size.height - pad_top - pad_bot);
            float origin_x = bounds.origin.x + pad_x;
            float origin_y = bounds.origin.y + pad_top;

            var axis_c = Gdk.RGBA () { red = 1.0f, green = 1.0f, blue = 1.0f, alpha = 0.30f };
            snapshot.append_color (axis_c, Graphene.Rect () {
                origin = Graphene.Point () { x = origin_x, y = origin_y + plot_h },
                size = Graphene.Size () { width = plot_w, height = 1.5f }
            });

            float slot_w = plot_w / (float) values.length;
            float bar_w = (float) Math.fmax (4.0, slot_w * 0.60);
            Gdk.RGBA[] palette = {
                accent_c,
                Gdk.RGBA () { red = 0.180f, green = 0.761f, blue = 0.494f, alpha = 1.0f },
                Gdk.RGBA () { red = 0.902f, green = 0.380f, blue = 0.0f, alpha = 1.0f },
                Gdk.RGBA () { red = 0.569f, green = 0.255f, blue = 0.675f, alpha = 1.0f }
            };

            for (int i = 0; i < values.length; i++) {
                float bh = (float) (values[i].clamp (0.05, 1.0) * plot_h);
                float bx = origin_x + i * slot_w + (slot_w - bar_w) * 0.5f;
                float by = origin_y + plot_h - bh;
                var brect = Graphene.Rect () {
                    origin = Graphene.Point () { x = bx, y = by },
                    size = Graphene.Size () { width = bar_w, height = bh }
                };
                var brrect = Gsk.RoundedRect ().init_from_rect (brect, 3.0f);
                snapshot.push_rounded_clip (brrect);
                snapshot.append_color (palette[i % palette.length], brect);
                snapshot.pop ();
            }
        }

        public static void draw_item_node (
            Gtk.Snapshot snapshot,
            Pango.Context pango_ctx,
            CanvasItemModel item,
            AssetStore? assets,
            double px,
            double py,
            double pw,
            double ph,
            double scale,
            Gee.HashMap<string, Gdk.Texture>? tex_cache = null
        ) {
            bool has_rot = Math.fabs (item.rotation_deg) > 0.01;
            if (has_rot) {
                float cx = (float) (px + pw * 0.5);
                float cy = (float) (py + ph * 0.5);
                snapshot.save ();
                snapshot.translate (Graphene.Point () { x = cx, y = cy });
                snapshot.rotate ((float) item.rotation_deg);
                snapshot.translate (Graphene.Point () { x = -cx, y = -cy });
            }

            switch (item.item_type) {
                case CanvasItemType.SHAPE:
                    draw_shape (snapshot, item, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.IMAGE:
                    draw_image (snapshot, item, assets, px, py, pw, ph, scale, tex_cache);
                    break;
                case CanvasItemType.EQUATION:
                case CanvasItemType.TABLE:
                case CanvasItemType.CHART:
                case CanvasItemType.AUDIO:
                case CanvasItemType.VIDEO:
                    draw_rich_item (snapshot, pango_ctx, item, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.GROUP:
                    draw_group_item (snapshot, pango_ctx, item, assets, px, py, pw, ph, scale, tex_cache);
                    break;
                case CanvasItemType.TEXT:
                default:
                    draw_text_with_context (snapshot, pango_ctx, item, px, py, pw, ph, scale);
                    break;
            }

            if (has_rot) {
                snapshot.restore ();
            }
        }

        public static void draw_group_item (
            Gtk.Snapshot snapshot,
            Pango.Context pango_ctx,
            CanvasItemModel group,
            AssetStore? assets,
            double px,
            double py,
            double pw,
            double ph,
            double scale,
            Gee.HashMap<string, Gdk.Texture>? tex_cache = null
        ) {
            if (group.children.size == 0) return;

            double sx_ratio = (group.width > 0.001) ? (pw / (group.width * scale)) : 1.0;
            double sy_ratio = (group.height > 0.001) ? (ph / (group.height * scale)) : 1.0;
            double child_scale = scale * Math.fmin (sx_ratio, sy_ratio);

            foreach (var child in group.children) {
                double cx = px + child.x * scale * sx_ratio;
                double cy = py + child.y * scale * sy_ratio;
                double cw = child.width * scale * sx_ratio;
                double ch = child.height * scale * sy_ratio;
                draw_item_node (snapshot, pango_ctx, child, assets, cx, cy, cw, ch, child_scale, tex_cache);
            }
        }
    }

    public abstract class CanvasItemWidget : Gtk.Widget {
        public CanvasItemModel item { get; construct; }
        public AssetStore? assets { get; set; default = null; }
        public double scale { get; set; default = 1.0; }

        private bool _selected = false;
        public bool selected {
            get { return _selected; }
            set {
                if (_selected != value) {
                    _selected = value;
                    update_handles_visibility ();
                    queue_draw ();
                }
            }
        }

        private GrabberHandle[] handles;
        private Gtk.GestureDrag move_gesture;

        private double move_start_local_x = 0.0;
        private double move_start_local_y = 0.0;
        private double move_start_parent_x = 0.0;
        private double move_start_parent_y = 0.0;

        private double drag_start_x = 0.0;
        private double drag_start_y = 0.0;
        private double drag_start_w = 0.0;
        private double drag_start_h = 0.0;

        private double resize_start_parent_x = 0.0;
        private double resize_start_parent_y = 0.0;
        private double resize_start_rot_rad = 0.0;

        private double rot_center_parent_x = 0.0;
        private double rot_center_parent_y = 0.0;
        private double rot_start_angle_deg = 0.0;
        private double rot_start_deg = 0.0;

        private bool is_moving = false;
        private bool is_resizing = false;
        private bool is_rotating = false;

        public signal void item_selected (CanvasItemWidget widget);
        public signal void item_selected_with_modifiers (CanvasItemWidget widget, bool toggle_modifier);
        public signal void move_started (CanvasItemWidget widget);
        public signal void move_updated (CanvasItemWidget widget, double dx_px, double dy_px);
        public signal void move_finished (CanvasItemWidget widget, double old_x, double old_y, double old_w, double old_h);
        public signal void resize_started (CanvasItemWidget widget, int handle_id);
        public signal void resize_updated (CanvasItemWidget widget, int handle_id, double dx_px, double dy_px, bool shift_pressed);
        public signal void resize_finished (CanvasItemWidget widget, int handle_id, double old_x, double old_y, double old_w, double old_h);
        public signal void rotate_started (CanvasItemWidget widget);
        public signal void rotate_updated (CanvasItemWidget widget, double delta_angle_deg, bool shift_pressed);
        public signal void rotate_finished (CanvasItemWidget widget, double old_rotation_deg);

        protected CanvasItemWidget (CanvasItemModel item) {
            Object (item: item);
        }

        construct {
            overflow = Gtk.Overflow.VISIBLE;
            focusable = true;

            handles = new GrabberHandle[9];
            for (int i = 0; i < 9; i++) {
                int hid = i + 1;
                var h = new GrabberHandle (hid);
                h.set_parent (this);
                h.visible = false;

                h.drag_started.connect ((id) => {
                    if (item.locked) return;
                    var parent_w = get_parent ();
                    if (id == GrabberHandle.ROTATE_HANDLE_ID) {
                        is_rotating = true;
                        rot_start_deg = item.rotation_deg;
                        if (parent_w != null) {
                            Graphene.Point center_pt;
                            compute_point (
                                parent_w,
                                Graphene.Point () { x = (float) get_width () * 0.5f, y = (float) get_height () * 0.5f },
                                out center_pt
                            );
                            rot_center_parent_x = center_pt.x;
                            rot_center_parent_y = center_pt.y;

                            Graphene.Point start_pt;
                            h.compute_point (
                                parent_w,
                                Graphene.Point () { x = (float) h.drag_start_local_x, y = (float) h.drag_start_local_y },
                                out start_pt
                            );
                            rot_start_angle_deg = Math.atan2 (
                                start_pt.x - rot_center_parent_x,
                                -(start_pt.y - rot_center_parent_y)
                            ) * 180.0 / Math.PI;
                        }
                        rotate_started (this);
                    } else {
                        is_resizing = true;
                        drag_start_x = item.x;
                        drag_start_y = item.y;
                        drag_start_w = item.width;
                        drag_start_h = item.height;
                        resize_start_rot_rad = item.rotation_deg * Math.PI / 180.0;
                        if (parent_w != null) {
                            Graphene.Point start_pt;
                            h.compute_point (
                                parent_w,
                                Graphene.Point () { x = (float) h.drag_start_local_x, y = (float) h.drag_start_local_y },
                                out start_pt
                            );
                            resize_start_parent_x = start_pt.x;
                            resize_start_parent_y = start_pt.y;
                        } else {
                            resize_start_parent_x = 0.0;
                            resize_start_parent_y = 0.0;
                        }
                        resize_started (this, id);
                    }
                });

                h.drag_moved.connect ((id, dx, dy, shift) => {
                    if (item.locked) return;
                    var parent_w = get_parent ();
                    if (id == GrabberHandle.ROTATE_HANDLE_ID) {
                        if (!is_rotating || parent_w == null) return;
                        Graphene.Point cur_pt;
                        h.compute_point (
                            parent_w,
                            Graphene.Point () { x = (float) (h.drag_start_local_x + dx), y = (float) (h.drag_start_local_y + dy) },
                            out cur_pt
                        );
                        double cur_angle = Math.atan2 (
                            cur_pt.x - rot_center_parent_x,
                            -(cur_pt.y - rot_center_parent_y)
                        ) * 180.0 / Math.PI;
                        rotate_updated (this, cur_angle - rot_start_angle_deg, shift);
                    } else {
                        if (!is_resizing) return;
                        double local_dx = dx;
                        double local_dy = dy;
                        if (parent_w != null) {
                            Graphene.Point cur_pt;
                            h.compute_point (
                                parent_w,
                                Graphene.Point () { x = (float) (h.drag_start_local_x + dx), y = (float) (h.drag_start_local_y + dy) },
                                out cur_pt
                            );
                            double pdx = cur_pt.x - resize_start_parent_x;
                            double pdy = cur_pt.y - resize_start_parent_y;
                            double cos_r = Math.cos (resize_start_rot_rad);
                            double sin_r = Math.sin (resize_start_rot_rad);
                            local_dx = pdx * cos_r + pdy * sin_r;
                            local_dy = -pdx * sin_r + pdy * cos_r;
                        }
                        resize_updated (this, id, local_dx, local_dy, shift);
                    }
                });

                h.drag_finished.connect ((id, dx, dy, shift) => {
                    if (id == GrabberHandle.ROTATE_HANDLE_ID) {
                        if (!is_rotating) return;
                        is_rotating = false;
                        rotate_finished (this, rot_start_deg);
                    } else {
                        if (!is_resizing) return;
                        is_resizing = false;
                        resize_finished (this, id, drag_start_x, drag_start_y, drag_start_w, drag_start_h);
                    }
                });

                handles[i] = h;
            }

            move_gesture = new Gtk.GestureDrag ();
            move_gesture.set_button (Gdk.BUTTON_PRIMARY);
            move_gesture.set_propagation_phase (Gtk.PropagationPhase.BUBBLE);
            move_gesture.drag_begin.connect ((x, y) => {
                if (is_resizing || is_rotating || is_editing ()) return;
                var state = move_gesture.get_current_event_state ();
                bool toggle = (state & (Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.CONTROL_MASK)) != 0;
                item_selected_with_modifiers (this, toggle);
                item_selected (this);

                if (item.locked || toggle) {
                    is_moving = false;
                    return;
                }

                is_moving = true;
                move_start_local_x = x;
                move_start_local_y = y;
                var parent_w = get_parent ();
                if (parent_w != null) {
                    Graphene.Point start_pt;
                    compute_point (parent_w, Graphene.Point () { x = (float) x, y = (float) y }, out start_pt);
                    move_start_parent_x = start_pt.x;
                    move_start_parent_y = start_pt.y;
                } else {
                    move_start_parent_x = x;
                    move_start_parent_y = y;
                }

                drag_start_x = item.x;
                drag_start_y = item.y;
                drag_start_w = item.width;
                drag_start_h = item.height;
                move_started (this);
            });
            move_gesture.drag_update.connect ((offset_x, offset_y) => {
                if (!is_moving || is_resizing || is_rotating || is_editing () || item.locked) return;
                double dx_px = offset_x;
                double dy_px = offset_y;
                var parent_w = get_parent ();
                if (parent_w != null) {
                    Graphene.Point cur_pt;
                    compute_point (
                        parent_w,
                        Graphene.Point () { x = (float) (move_start_local_x + offset_x), y = (float) (move_start_local_y + offset_y) },
                        out cur_pt
                    );
                    dx_px = cur_pt.x - move_start_parent_x;
                    dy_px = cur_pt.y - move_start_parent_y;
                }
                move_updated (this, dx_px, dy_px);
            });
            move_gesture.drag_end.connect ((offset_x, offset_y) => {
                if (!is_moving) return;
                is_moving = false;
                move_finished (this, drag_start_x, drag_start_y, drag_start_w, drag_start_h);
            });
            add_controller (move_gesture);
        }

        private void update_handles_visibility () {
            bool show_handles = _selected && !item.locked;
            for (int i = 0; i < handles.length; i++) {
                if (handles[i] != null) {
                    handles[i].visible = show_handles;
                }
            }
        }

        public void refresh_handles () {
            update_handles_visibility ();
            queue_allocate ();
            queue_draw ();
        }

        public virtual void invalidate_cache () {
            queue_draw ();
        }

        protected override void size_allocate (int width, int height, int baseline) {
            int hs = GrabberHandle.HANDLE_SIZE;
            float half = (float) hs / 2.0f;
            float rot_half = (float) (hs + 2) / 2.0f;
            float fw = (float) width;
            float fh = (float) height;

            float[] hx = {
                -half, fw / 2.0f - half, fw - half, fw - half,
                fw - half, fw / 2.0f - half, -half, -half,
                fw / 2.0f - rot_half
            };
            float[] hy = {
                -half, -half, -half, fh / 2.0f - half,
                fh - half, fh - half, fh - half, fh / 2.0f - half,
                -24.0f - rot_half
            };

            for (int i = 0; i < handles.length; i++) {
                if (handles[i] != null && handles[i].visible) {
                    int size = (i == 8) ? (hs + 2) : hs;
                    int min_w, nat_w, min_h, nat_h;
                    handles[i].measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
                    handles[i].measure (Gtk.Orientation.VERTICAL, size, out min_h, out nat_h, null, null);
                    var tr = new Gsk.Transform ().translate (Graphene.Point () { x = hx[i], y = hy[i] });
                    handles[i].allocate (size, size, -1, tr);
                }
            }

            allocate_extra_children (width, height, baseline);
        }

        protected virtual bool is_editing () {
            return false;
        }

        protected virtual void allocate_extra_children (int width, int height, int baseline) {
        }

        protected virtual void draw_content (Cairo.Context cr, int width, int height) {
        }

        protected virtual void snapshot_content (Gtk.Snapshot snapshot, int width, int height) {
        }

        protected void snapshot_children (Gtk.Snapshot snapshot) {
            base.snapshot (snapshot);
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w > 0 && h > 0) {
                snapshot_content (snapshot, w, h);

                if (_selected) {
                    var bounds = Graphene.Rect () {
                        origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                        size = Graphene.Size () { width = (float) w, height = (float) h }
                    };
                    var border_rgba = item.locked
                        ? Gdk.RGBA () { red = 0.898f, green = 0.647f, blue = 0.039f, alpha = 0.95f }
                        : Gdk.RGBA () { red = 0.208f, green = 0.518f, blue = 0.894f, alpha = 0.90f };

                    if (!item.locked) {
                        var stem = Graphene.Rect () {
                            origin = Graphene.Point () { x = (float) w * 0.5f - 0.75f, y = -24.0f },
                            size = Graphene.Size () { width = 1.5f, height = 24.0f }
                        };
                        snapshot.append_color (border_rgba, stem);
                    }

                    var rrect = Gsk.RoundedRect ().init_from_rect (bounds, 0.0f);
                    snapshot.append_border (
                        rrect,
                        { 1.5f, 1.5f, 1.5f, 1.5f },
                        { border_rgba, border_rgba, border_rgba, border_rgba }
                    );

                    if (item.locked) {
                        var badge_rect = Graphene.Rect () {
                            origin = Graphene.Point () { x = (float) w - 42.0f, y = 4.0f },
                            size = Graphene.Size () { width = 38.0f, height = 16.0f }
                        };
                        var badge_rrect = Gsk.RoundedRect ().init_from_rect (badge_rect, 4.0f);
                        snapshot.push_rounded_clip (badge_rrect);
                        snapshot.append_color (border_rgba, badge_rect);
                        snapshot.pop ();

                        var layout = create_pango_layout ("LOCK");
                        var desc = CanvasRenderer.build_font_description ("Adwaita Sans", "Bold", 9.0);
                        layout.set_font_description (desc);
                        snapshot.save ();
                        snapshot.translate (Graphene.Point () { x = (float) w - 37.0f, y = 6.0f });
                        snapshot.append_layout (layout, Gdk.RGBA () { red = 0.08f, green = 0.08f, blue = 0.08f, alpha = 1.0f });
                        snapshot.restore ();
                    }
                }
            }

            base.snapshot (snapshot);
        }

        public override void dispose () {
            unowned Gtk.Widget? child = get_first_child ();
            while (child != null) {
                unowned Gtk.Widget? next = child.get_next_sibling ();
                child.unparent ();
                child = next;
            }
            base.dispose ();
        }
    }

    public class RichItemWidget : CanvasItemWidget {
        public RichItemWidget (CanvasItemModel item) {
            base (item);
        }

        protected override void snapshot_content (Gtk.Snapshot snapshot, int width, int height) {
            GskSlidePainter.draw_rich_item (
                snapshot,
                get_pango_context (),
                item,
                0.0,
                0.0,
                (double) width,
                (double) height,
                scale
            );
        }
    }

    public class GroupItemWidget : CanvasItemWidget {
        private Gee.HashMap<string, Gdk.Texture> child_tex_cache = new Gee.HashMap<string, Gdk.Texture> ();

        public GroupItemWidget (CanvasItemModel item) {
            base (item);
        }

        public override void invalidate_cache () {
            child_tex_cache.clear ();
            base.invalidate_cache ();
        }

        protected override void snapshot_content (Gtk.Snapshot snapshot, int width, int height) {
            GskSlidePainter.draw_group_item (
                snapshot,
                get_pango_context (),
                item,
                assets,
                0.0,
                0.0,
                (double) width,
                (double) height,
                scale,
                child_tex_cache
            );
        }

        public override void dispose () {
            child_tex_cache.clear ();
            base.dispose ();
        }
    }
}
