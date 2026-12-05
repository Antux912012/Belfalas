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
            AspectRatio aspect_ratio = AspectRatio.RATIO_16_9,
            Presentation? pres = null,
            int slide_index = 0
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

            CustomLayoutModel? layout = (pres != null) ? pres.find_layout_by_id (slide.layout_id) : null;
            SlideMasterModel? master = (pres != null) ? pres.find_master_by_id (slide.master_id) : null;
            if (master == null && pres != null && layout != null && layout.master_id.strip () != "") {
                master = pres.find_master_by_id (layout.master_id);
            }

            int total_slides = (pres != null && pres.slides.size > 0) ? pres.slides.size : 1;
            string deck_title = (pres != null) ? pres.title : "";
            string footer_txt = (master != null) ? master.footer_text : "";

            cr.save ();
            cr.rectangle (offset_x, offset_y, slide_w, slide_h);
            cr.clip ();

            // 1) Slide / Master background + pattern
            draw_background (cr, slide, offset_x, offset_y, slide_w, slide_h, master);

            // 2) Master items + unoverridden CustomLayout structural elements
            if (master != null) {
                foreach (var mitem in master.items) {
                    render_item_internal (
                        cr, mitem, assets, offset_x, offset_y, min_x, scale,
                        max_build_step, slide_index + 1, total_slides, deck_title, footer_txt, true
                    );
                }
            }
            if (layout != null) {
                foreach (var ph in layout.placeholders) {
                    if (!is_placeholder_overridden (ph, slide.items)) {
                        render_item_internal (
                            cr, ph, assets, offset_x, offset_y, min_x, scale,
                            max_build_step, slide_index + 1, total_slides, deck_title, footer_txt, true
                        );
                    }
                }
            }

            // 3) Slide items (including GROUP recursion and rotation)
            foreach (var item in slide.items) {
                render_item_internal (
                    cr, item, assets, offset_x, offset_y, min_x, scale,
                    max_build_step, slide_index + 1, total_slides, deck_title, footer_txt, false
                );
            }

            cr.restore ();
        }

        private static bool is_placeholder_overridden (
            CanvasItemModel ph,
            Gee.ArrayList<CanvasItemModel> slide_items
        ) {
            double ph_cx = ph.x + ph.width / 2.0;
            double ph_cy = ph.y + ph.height / 2.0;
            foreach (var sitem in slide_items) {
                if (sitem.id == ph.id) return true;
                if (sitem.item_type == ph.item_type &&
                    ph_cx >= sitem.x && ph_cx <= sitem.x + sitem.width &&
                    ph_cy >= sitem.y && ph_cy <= sitem.y + sitem.height) {
                    return true;
                }
            }
            return false;
        }

        private static string substitute_master_placeholders (
            string text,
            int slide_number,
            int total_slides,
            string deck_title,
            string footer_text
        ) {
            return text
                .replace ("{slide_number}", slide_number.to_string ())
                .replace ("{total_slides}", total_slides.to_string ())
                .replace ("{title}", deck_title)
                .replace ("{footer}", footer_text);
        }

        private static void render_item_internal (
            Cairo.Context cr,
            CanvasItemModel item,
            AssetStore? assets,
            double offset_x,
            double offset_y,
            double min_x,
            double scale,
            int max_build_step,
            int slide_number,
            int total_slides,
            string deck_title,
            string footer_text,
            bool apply_placeholders
        ) {
            if (item.build_step > max_build_step) {
                return;
            }
            double px = offset_x + (item.x - min_x) * scale;
            double py = offset_y + item.y * scale;
            double pw = item.width * scale;
            double ph = item.height * scale;

            bool has_rot = Math.fabs (item.rotation_deg) > 0.001;
            if (has_rot) {
                cr.save ();
                double cx = px + pw / 2.0;
                double cy = py + ph / 2.0;
                cr.translate (cx, cy);
                cr.rotate (item.rotation_deg * Math.PI / 180.0);
                cr.translate (-cx, -cy);
            }

            switch (item.item_type) {
                case CanvasItemType.SHAPE:
                    draw_shape_item (cr, item, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.IMAGE:
                    draw_image_item (cr, item, assets, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.EQUATION:
                    draw_equation_item (cr, item, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.TABLE:
                    draw_table_item (cr, item, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.CHART:
                    draw_chart_item (cr, item, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.AUDIO:
                case CanvasItemType.VIDEO:
                    draw_media_item (cr, item, assets, px, py, pw, ph, scale);
                    break;
                case CanvasItemType.GROUP:
                    foreach (var child in item.children) {
                        render_item_internal (
                            cr, child, assets, offset_x, offset_y, min_x, scale,
                            max_build_step, slide_number, total_slides, deck_title, footer_text, apply_placeholders
                        );
                    }
                    break;
                case CanvasItemType.TEXT:
                default: {
                    string? txt = apply_placeholders
                        ? substitute_master_placeholders (item.text, slide_number, total_slides, deck_title, footer_text)
                        : null;
                    draw_text_item_with_text (cr, item, px, py, pw, ph, scale, txt);
                    break;
                }
            }

            if (has_rot) {
                cr.restore ();
            }
        }

        public static Gdk.Texture render_to_texture (
            SlideModel slide,
            AssetStore? assets,
            int width,
            int height,
            int max_build_step = int.MAX,
            AspectRatio aspect_ratio = AspectRatio.RATIO_16_9,
            Presentation? pres = null,
            int slide_index = 0
        ) {
            int w = (int) Math.fmax (1, width);
            int h = (int) Math.fmax (1, height);
            var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surface);
            render_slide (cr, slide, assets, w, h, max_build_step, aspect_ratio, pres, slide_index);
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
            double h,
            SlideMasterModel? master = null
        ) {
            string? effective_bg = slide.background_color;
            if (master != null) {
                bool slide_uses_default = (effective_bg == null || effective_bg.strip () == "" || effective_bg == "#383E41");
                if (slide_uses_default) {
                    if (master.background_gradient.strip () != "") {
                        effective_bg = master.background_gradient;
                    } else if (master.background_hex.strip () != "") {
                        effective_bg = master.background_hex;
                    }
                }
            }

            cr.save ();
            cr.rectangle (x, y, w, h);
            fill_css_color_or_gradient (cr, effective_bg, "#383E41", x, y, w, h);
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

        private static void build_shape_path (
            Cairo.Context cr,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            string kind = item.shape_kind.strip ().down ();
            if (kind == "ellipse" || kind == "circle") {
                cr.save ();
                cr.translate (px + pw / 2.0, py + ph / 2.0);
                cr.scale (pw / 2.0, ph / 2.0);
                cr.new_sub_path ();
                cr.arc (0.0, 0.0, 1.0, 0.0, 2.0 * Math.PI);
                cr.close_path ();
                cr.restore ();
                return;
            }
            if (kind == "triangle") {
                cr.new_sub_path ();
                cr.move_to (px + pw / 2.0, py);
                cr.line_to (px + pw, py + ph);
                cr.line_to (px, py + ph);
                cr.close_path ();
                return;
            }
            if (kind == "diamond") {
                cr.new_sub_path ();
                cr.move_to (px + pw / 2.0, py);
                cr.line_to (px + pw, py + ph / 2.0);
                cr.line_to (px + pw / 2.0, py + ph);
                cr.line_to (px, py + ph / 2.0);
                cr.close_path ();
                return;
            }
            if (kind == "arrow") {
                double shaft_h = ph * 0.42;
                double shaft_top = py + (ph - shaft_h) / 2.0;
                double head_x = px + pw * 0.62;
                cr.new_sub_path ();
                cr.move_to (px, shaft_top);
                cr.line_to (head_x, shaft_top);
                cr.line_to (head_x, py);
                cr.line_to (px + pw, py + ph / 2.0);
                cr.line_to (head_x, py + ph);
                cr.line_to (head_x, shaft_top + shaft_h);
                cr.line_to (px, shaft_top + shaft_h);
                cr.close_path ();
                return;
            }
            if (kind == "star") {
                double cx = px + pw / 2.0;
                double cy = py + ph / 2.0;
                double rx = pw / 2.0;
                double ry = ph / 2.0;
                cr.new_sub_path ();
                for (int i = 0; i < 10; i++) {
                    double angle = -Math.PI / 2.0 + (double) i * Math.PI / 5.0;
                    double r_fac = (i % 2 == 0) ? 1.0 : 0.42;
                    double vx = cx + Math.cos (angle) * rx * r_fac;
                    double vy = cy + Math.sin (angle) * ry * r_fac;
                    if (i == 0) cr.move_to (vx, vy);
                    else cr.line_to (vx, vy);
                }
                cr.close_path ();
                return;
            }
            double r = Math.fmin ((double) item.border_radius * scale, Math.fmin (pw, ph) / 2.0);
            if (kind == "roundrect" || kind == "rounded") {
                r = Math.fmax (r, Math.fmin (pw, ph) * 0.14);
            }
            rounded_rect_path (cr, px, py, pw, ph, r);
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
            string kind = item.shape_kind.strip ().down ();
            if (kind == "line") {
                Gdk.RGBA line_c;
                string col = (item.stroke_color.strip () != "") ? item.stroke_color : item.background_color;
                if (!Utils.parse_rgba (col, out line_c)) {
                    Utils.parse_rgba ("#3584E4", out line_c);
                }
                cr.set_source_rgba (line_c.red, line_c.green, line_c.blue, line_c.alpha);
                cr.set_line_width (Math.fmax (1.5, (item.stroke_width > 0.0 ? item.stroke_width : 4.0) * scale));
                cr.move_to (px, py + ph / 2.0);
                cr.line_to (px + pw, py + ph / 2.0);
                cr.stroke ();
                cr.restore ();
                return;
            }

            build_shape_path (cr, item, px, py, pw, ph, scale);
            fill_css_color_or_gradient (cr, item.background_color, "#3584E4", px, py, pw, ph);
            if (item.stroke_width > 0.0 && item.stroke_color.strip () != "") {
                cr.fill_preserve ();
                Gdk.RGBA sc;
                if (Utils.parse_rgba (item.stroke_color, out sc)) {
                    cr.set_source_rgba (sc.red, sc.green, sc.blue, sc.alpha);
                    cr.set_line_width (Math.fmax (1.0, item.stroke_width * scale));
                    cr.stroke ();
                } else {
                    cr.new_path ();
                }
            } else {
                cr.fill ();
            }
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
            draw_text_item_with_text (cr, item, px, py, pw, ph, scale, null);
        }

        private static void draw_text_item_with_text (
            Cairo.Context cr,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale,
            string? override_text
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
            layout.set_text (override_text ?? item.text, -1);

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

        public static string normalize_latex_for_pango (string raw) {
            var pairs = new string[,] {
                {"\\alpha", "α"}, {"\\beta", "β"}, {"\\gamma", "γ"}, {"\\delta", "δ"},
                {"\\varepsilon", "ε"}, {"\\epsilon", "ε"}, {"\\zeta", "ζ"}, {"\\eta", "η"},
                {"\\vartheta", "θ"}, {"\\theta", "θ"}, {"\\iota", "ι"}, {"\\kappa", "κ"},
                {"\\lambda", "λ"}, {"\\mu", "μ"}, {"\\nu", "ν"}, {"\\xi", "ξ"},
                {"\\pi", "π"}, {"\\rho", "ρ"}, {"\\sigma", "σ"}, {"\\tau", "τ"},
                {"\\upsilon", "υ"}, {"\\varphi", "φ"}, {"\\phi", "φ"}, {"\\chi", "χ"},
                {"\\psi", "ψ"}, {"\\omega", "ω"},
                {"\\Gamma", "Γ"}, {"\\Delta", "Δ"}, {"\\Theta", "Θ"}, {"\\Lambda", "Λ"},
                {"\\Xi", "Ξ"}, {"\\Pi", "Π"}, {"\\Sigma", "Σ"}, {"\\Upsilon", "Υ"},
                {"\\Phi", "Φ"}, {"\\Psi", "Ψ"}, {"\\Omega", "Ω"},
                {"\\implies", "⟹"}, {"\\Rightarrow", "⇒"}, {"\\Leftarrow", "⇐"}, {"\\Leftrightarrow", "⇔"},
                {"\\rightarrow", "→"}, {"\\leftarrow", "←"}, {"\\leftrightarrow", "↔"}, {"\\mapsto", "↦"},
                {"\\to", "→"}, {"\\sum", "∑"}, {"\\prod", "∏"}, {"\\iint", "∬"},
                {"\\oint", "∮"}, {"\\int", "∫"}, {"\\sqrt", "√"}, {"\\infty", "∞"},
                {"\\partial", "∂"}, {"\\nabla", "∇"}, {"\\forall", "∀"}, {"\\exists", "∃"},
                {"\\notin", "∉"}, {"\\in", "∈"}, {"\\subseteq", "⊆"}, {"\\subset", "⊂"},
                {"\\cup", "∪"}, {"\\cap", "∩"}, {"\\emptyset", "∅"}, {"\\varnothing", "∅"},
                {"\\pm", "±"}, {"\\mp", "∓"}, {"\\times", "×"}, {"\\div", "÷"}, {"\\cdot", "·"},
                {"\\leq", "≤"}, {"\\le", "≤"}, {"\\geq", "≥"}, {"\\ge", "≥"},
                {"\\neq", "≠"}, {"\\ne", "≠"}, {"\\approx", "≈"}, {"\\equiv", "≡"},
                {"\\propto", "∝"}, {"\\cdots", "⋯"}, {"\\ldots", "…"}, {"\\degree", "°"},
                {"\\left", ""}, {"\\right", ""}
            };

            string s = raw.strip ();
            if (s.has_prefix ("$$") && s.has_suffix ("$$") && s.length >= 4) {
                s = s.substring (2, s.length - 4).strip ();
            } else if (s.has_prefix ("$") && s.has_suffix ("$") && s.length >= 2) {
                s = s.substring (1, s.length - 2).strip ();
            }

            // Convert simple \frac{a}{b} -> (a)/(b)
            try {
                var frac_rx = new GLib.Regex ("\\\\[dt]?frac\\s*\\{([^{}]+)\\}\\s*\\{([^{}]+)\\}");
                for (int pass = 0; pass < 4; pass++) {
                    if (!frac_rx.match (s)) break;
                    s = frac_rx.replace (s, -1, 0, "\\1 / \\2");
                }
            } catch (GLib.RegexError e) {}

            for (int i = 0; i < pairs.length[0]; i++) {
                s = s.replace (pairs[i, 0], pairs[i, 1]);
            }

            s = s.replace ("\\mathrm{", "").replace ("\\text{", "").replace ("\\mathbf{", "")
                 .replace ("\\vec{", "").replace ("\\hat{", "").replace ("\\bar{", "");
            s = s.replace ("\\quad", "  ").replace ("\\,", " ").replace ("\\;", " ");

            string escaped = GLib.Markup.escape_text (s);
            try {
                var sup_b = new GLib.Regex ("\\^\\{([^{}]+)\\}");
                escaped = sup_b.replace (escaped, -1, 0, "<sup>\\1</sup>");
                var sup_s = new GLib.Regex ("\\^([A-Za-z0-9\\+\\-])");
                escaped = sup_s.replace (escaped, -1, 0, "<sup>\\1</sup>");
                var sub_b = new GLib.Regex ("_\\{([^{}]+)\\}");
                escaped = sub_b.replace (escaped, -1, 0, "<sub>\\1</sub>");
                var sub_s = new GLib.Regex ("_([A-Za-z0-9])");
                escaped = sub_s.replace (escaped, -1, 0, "<sub>\\1</sub>");
            } catch (GLib.RegexError e) {}

            escaped = escaped.replace ("{", "").replace ("}", "");
            return escaped;
        }

        public static void draw_equation_item (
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
            double r = Math.fmin (10.0 * scale, Math.fmin (pw, ph) / 4.0);
            rounded_rect_path (cr, px, py, pw, ph, r);
            if (item.background_color.strip () != "" && item.background_color != "#3584E4") {
                fill_css_color_or_gradient (cr, item.background_color, "#1E2028", px, py, pw, ph);
                cr.fill_preserve ();
            }
            Gdk.RGBA border_c = Gdk.RGBA ();
            if (item.stroke_color.strip () != "" && Utils.parse_rgba (item.stroke_color, out border_c)) {
                cr.set_source_rgba (border_c.red, border_c.green, border_c.blue, border_c.alpha);
                cr.set_line_width (Math.fmax (1.0, (item.stroke_width > 0.0 ? item.stroke_width : 1.5) * scale));
                cr.stroke ();
            } else {
                cr.set_source_rgba (0.45, 0.52, 0.65, 0.35);
                cr.set_line_width (Math.fmax (1.0, 1.2 * scale));
                cr.stroke ();
            }

            cr.rectangle (px, py, pw, ph);
            cr.clip ();

            string src = (item.latex_source.strip () != "") ? item.latex_source : item.text;
            string markup = normalize_latex_for_pango (src);
            double font_px = Math.fmax (6.0, 5.3 * scale * (double) (item.font_size > 0 ? item.font_size : 28));
            var desc = build_font_description ("STIX Two Math, Latin Modern Math, Cambria Math, Georgia, Serif", "Italic", font_px);

            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (desc);
            layout.set_width ((int) (Math.fmax (10.0, pw - 16.0 * scale) * Pango.SCALE));
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            layout.set_alignment (item.justification == 0 ? Pango.Alignment.CENTER
                : (item.justification == 2 ? Pango.Alignment.RIGHT : Pango.Alignment.CENTER));
            layout.set_markup (markup, -1);

            int tw, th;
            layout.get_pixel_size (out tw, out th);
            double vy = py + (ph - (double) th) / 2.0;

            Gdk.RGBA fg;
            if (!Utils.parse_rgba (item.color, out fg)) {
                Utils.parse_rgba ("#FFFFFF", out fg);
            }
            cr.set_source_rgba (fg.red, fg.green, fg.blue, fg.alpha);
            cr.move_to (px + 8.0 * scale, vy);
            Pango.cairo_show_layout (cr, layout);
            cr.restore ();
        }

        private static Gee.ArrayList<Gee.ArrayList<string>> parse_table_rows (CanvasItemModel item) {
            var rows = new Gee.ArrayList<Gee.ArrayList<string>> ();
            string raw_json = item.table_json.strip ();
            if (raw_json.length > 0) {
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (raw_json);
                    var root = parser.get_root ();
                    if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                        foreach (var rnode in root.get_array ().get_elements ()) {
                            if (rnode.get_node_type () != Json.NodeType.ARRAY) continue;
                            var row = new Gee.ArrayList<string> ();
                            foreach (var cnode in rnode.get_array ().get_elements ()) {
                                if (cnode.get_node_type () == Json.NodeType.VALUE) {
                                    row.add (cnode.get_string () ?? "");
                                } else {
                                    row.add ("");
                                }
                            }
                            if (row.size > 0) rows.add (row);
                        }
                    }
                } catch (GLib.Error e) {
                    // Fall back to text parsing
                }
            }

            if (rows.size == 0 && item.text.strip ().length > 0) {
                foreach (string line in item.text.split ("\n")) {
                    string t = line.strip ();
                    if (t.length == 0) continue;
                    var row = new Gee.ArrayList<string> ();
                    if (t.contains ("|")) {
                        if (t.has_prefix ("|")) t = t.substring (1);
                        if (t.has_suffix ("|")) t = t.substring (0, t.length - 1);
                        bool is_sep = true;
                        foreach (string cell in t.split ("|")) {
                            string cs = cell.strip ();
                            if (cs.replace ("-", "").replace (":", "").length > 0) {
                                is_sep = false;
                            }
                            row.add (cs);
                        }
                        if (is_sep) continue;
                    } else if (t.contains ("\t")) {
                        foreach (string cell in t.split ("\t")) row.add (cell.strip ());
                    } else {
                        foreach (string cell in t.split (",")) row.add (cell.strip ());
                    }
                    if (row.size > 0) rows.add (row);
                }
            }

            if (rows.size == 0) {
                var h = new Gee.ArrayList<string> ();
                h.add ("Column 1");
                h.add ("Column 2");
                var r1 = new Gee.ArrayList<string> ();
                r1.add ("A");
                r1.add ("B");
                rows.add (h);
                rows.add (r1);
            }
            return rows;
        }

        public static void draw_table_item (
            Cairo.Context cr,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;

            var rows = parse_table_rows (item);
            int nrows = rows.size;
            int ncols = 1;
            foreach (var r in rows) {
                if (r.size > ncols) ncols = r.size;
            }

            Gdk.RGBA fg;
            if (!Utils.parse_rgba (item.color, out fg)) {
                Utils.parse_rgba ("#FFFFFF", out fg);
            }
            double lum = Utils.relative_luminance (fg);
            bool dark_text = lum < 0.45;

            cr.save ();
            cr.rectangle (px, py, pw, ph);
            cr.clip ();

            double row_h = ph / (double) nrows;
            double col_w = pw / (double) ncols;
            double pad_x = Math.fmax (4.0, 10.0 * scale);
            double font_px = Math.fmax (6.0, Math.fmin (row_h * 0.45, 4.4 * scale * (double) (item.font_size > 0 ? item.font_size : 18)));

            // Base table background
            if (item.background_color.strip () != "" && item.background_color != "#3584E4") {
                fill_css_color_or_gradient (cr, item.background_color, "#24262E", px, py, pw, ph);
            } else if (dark_text) {
                cr.set_source_rgba (0.98, 0.98, 0.99, 0.95);
            } else {
                cr.set_source_rgba (0.14, 0.15, 0.18, 0.92);
            }
            cr.rectangle (px, py, pw, ph);
            cr.fill ();

            for (int r = 0; r < nrows; r++) {
                double ry = py + (double) r * row_h;
                if (r == 0) {
                    cr.set_source_rgba (0.208, 0.518, 0.894, 0.28);
                    cr.rectangle (px, ry, pw, row_h);
                    cr.fill ();
                } else if (r % 2 == 1) {
                    if (dark_text) cr.set_source_rgba (0.0, 0.0, 0.0, 0.045);
                    else cr.set_source_rgba (1.0, 1.0, 1.0, 0.045);
                    cr.rectangle (px, ry, pw, row_h);
                    cr.fill ();
                }

                var row = rows[r];
                var desc = build_font_description (item.font_family, r == 0 ? "Bold" : item.font_style, font_px);
                for (int c = 0; c < ncols; c++) {
                    double cx = px + (double) c * col_w;
                    string cell_txt = (c < row.size) ? row[c] : "";
                    if (cell_txt.length > 0) {
                        cr.save ();
                        cr.rectangle (cx + pad_x * 0.5, ry, Math.fmax (1.0, col_w - pad_x), row_h);
                        cr.clip ();

                        var layout = Pango.cairo_create_layout (cr);
                        layout.set_font_description (desc);
                        layout.set_width ((int) (Math.fmax (4.0, col_w - pad_x) * Pango.SCALE));
                        layout.set_ellipsize (Pango.EllipsizeMode.END);
                        layout.set_text (cell_txt, -1);

                        int tw, th;
                        layout.get_pixel_size (out tw, out th);
                        cr.set_source_rgba (fg.red, fg.green, fg.blue, fg.alpha);
                        cr.move_to (cx + pad_x, ry + (row_h - (double) th) / 2.0);
                        Pango.cairo_show_layout (cr, layout);
                        cr.restore ();
                    }
                }
            }

            // Grid borders
            Gdk.RGBA stroke_c = Gdk.RGBA ();
            if (item.stroke_color.strip () != "" && Utils.parse_rgba (item.stroke_color, out stroke_c)) {
                cr.set_source_rgba (stroke_c.red, stroke_c.green, stroke_c.blue, stroke_c.alpha);
            } else {
                cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.28);
            }
            cr.set_line_width (Math.fmax (0.75, 1.2 * scale));
            cr.rectangle (px, py, pw, ph);
            cr.stroke ();
            for (int r = 1; r < nrows; r++) {
                double ry = py + (double) r * row_h;
                cr.move_to (px, ry);
                cr.line_to (px + pw, ry);
                cr.stroke ();
            }
            for (int c = 1; c < ncols; c++) {
                double cx = px + (double) c * col_w;
                cr.move_to (cx, py);
                cr.line_to (cx, py + ph);
                cr.stroke ();
            }

            cr.restore ();
        }

        private class ChartSeriesData : GLib.Object {
            public string name = "";
            public Gee.ArrayList<double?> values = new Gee.ArrayList<double?> ();
            public Gee.ArrayList<double?> errors = new Gee.ArrayList<double?> ();
        }

        public static void draw_chart_item (
            Cairo.Context cr,
            CanvasItemModel item,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;

            string kind = "bar";
            string title = "";
            string primary_color = "";
            var labels = new Gee.ArrayList<string> ();
            var series_list = new Gee.ArrayList<ChartSeriesData> ();

            if (item.chart_json.strip () != "") {
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (item.chart_json);
                    var root = parser.get_root ();
                    if (root != null && root.get_node_type () == Json.NodeType.OBJECT) {
                        var obj = root.get_object ();
                        if (obj.has_member ("kind") && !obj.get_null_member ("kind")) {
                            kind = obj.get_string_member ("kind").strip ().down ();
                        }
                        if (obj.has_member ("title") && !obj.get_null_member ("title")) {
                            title = obj.get_string_member ("title") ?? "";
                        }
                        if (obj.has_member ("color") && !obj.get_null_member ("color")) {
                            primary_color = obj.get_string_member ("color") ?? "";
                        }
                        if (obj.has_member ("labels") && obj.get_member ("labels").get_node_type () == Json.NodeType.ARRAY) {
                            foreach (var ln in obj.get_array_member ("labels").get_elements ()) {
                                labels.add (ln.get_string () ?? "");
                            }
                        }
                        if (obj.has_member ("series") && obj.get_member ("series").get_node_type () == Json.NodeType.ARRAY) {
                            foreach (var sn in obj.get_array_member ("series").get_elements ()) {
                                if (sn.get_node_type () != Json.NodeType.OBJECT) continue;
                                var sobj = sn.get_object ();
                                var sd = new ChartSeriesData ();
                                if (sobj.has_member ("name") && !sobj.get_null_member ("name")) {
                                    sd.name = sobj.get_string_member ("name") ?? "";
                                }
                                if (sobj.has_member ("values") && sobj.get_member ("values").get_node_type () == Json.NodeType.ARRAY) {
                                    foreach (var vn in sobj.get_array_member ("values").get_elements ()) {
                                        sd.values.add (vn.get_double ());
                                    }
                                }
                                if (sobj.has_member ("errors") && sobj.get_member ("errors").get_node_type () == Json.NodeType.ARRAY) {
                                    foreach (var en in sobj.get_array_member ("errors").get_elements ()) {
                                        sd.errors.add (en.get_double ());
                                    }
                                }
                                series_list.add (sd);
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    // Use fallback chart
                }
            }

            if (series_list.size == 0) {
                var def_s = new ChartSeriesData ();
                def_s.name = "Series 1";
                def_s.values.add (12.0);
                def_s.values.add (28.0);
                def_s.values.add (19.0);
                series_list.add (def_s);
                if (labels.size == 0) {
                    labels.add ("A");
                    labels.add ("B");
                    labels.add ("C");
                }
            }

            int n_points = labels.size;
            foreach (var sd in series_list) {
                if (sd.values.size > n_points) n_points = sd.values.size;
            }
            if (n_points <= 0) n_points = 1;
            while (labels.size < n_points) {
                labels.add ((labels.size + 1).to_string ());
            }

            Gdk.RGBA fg;
            if (!Utils.parse_rgba (item.color, out fg)) {
                Utils.parse_rgba ("#FFFFFF", out fg);
            }
            bool dark_text = Utils.relative_luminance (fg) < 0.45;

            cr.save ();
            double rad = Math.fmin (10.0 * scale, Math.fmin (pw, ph) / 8.0);
            rounded_rect_path (cr, px, py, pw, ph, rad);
            if (item.background_color.strip () != "" && item.background_color != "#3584E4") {
                fill_css_color_or_gradient (cr, item.background_color, "#1E2028", px, py, pw, ph);
            } else if (dark_text) {
                cr.set_source_rgba (0.98, 0.98, 0.99, 0.96);
            } else {
                cr.set_source_rgba (0.14, 0.15, 0.18, 0.92);
            }
            cr.fill_preserve ();
            cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.22);
            cr.set_line_width (Math.fmax (0.8, 1.2 * scale));
            cr.stroke ();

            cr.rectangle (px, py, pw, ph);
            cr.clip ();

            double pad_l = Math.fmax (36.0, 72.0 * scale);
            double pad_r = Math.fmax (14.0, 26.0 * scale);
            double pad_t = Math.fmax (16.0, 26.0 * scale);
            double pad_b = Math.fmax (26.0, 48.0 * scale);

            double label_px = Math.fmax (6.0, 12.0 * scale * 1.4);
            if (title.strip () != "") {
                var tlayout = Pango.cairo_create_layout (cr);
                tlayout.set_font_description (build_font_description (item.font_family, "Bold", label_px * 1.25));
                tlayout.set_width ((int) (Math.fmax (10.0, pw - 20.0 * scale) * Pango.SCALE));
                tlayout.set_alignment (Pango.Alignment.CENTER);
                tlayout.set_text (title, -1);
                int tw, th;
                tlayout.get_pixel_size (out tw, out th);
                cr.set_source_rgba (fg.red, fg.green, fg.blue, fg.alpha);
                cr.move_to (px + 10.0 * scale, py + 8.0 * scale);
                Pango.cairo_show_layout (cr, tlayout);
                pad_t += (double) th + 8.0 * scale;
            }

            bool show_legend = (series_list.size > 1) || (series_list.size == 1 && series_list[0].name.strip () != "");
            if (show_legend) {
                pad_b += label_px * 1.5;
            }

            double plot_x = px + pad_l;
            double plot_y = py + pad_t;
            double plot_w = Math.fmax (20.0, pw - pad_l - pad_r);
            double plot_h = Math.fmax (20.0, ph - pad_t - pad_b);

            double min_v = (kind == "bar") ? 0.0 : double.MAX;
            double max_v = (kind == "bar") ? 0.0 : -double.MAX;
            bool any_v = false;
            foreach (var sd in series_list) {
                for (int i = 0; i < sd.values.size; i++) {
                    double v = sd.values[i];
                    double err = (i < sd.errors.size) ? Math.fabs (sd.errors[i]) : 0.0;
                    if (v - err < min_v) min_v = v - err;
                    if (v + err > max_v) max_v = v + err;
                    any_v = true;
                }
            }
            if (!any_v) { min_v = 0.0; max_v = 10.0; }
            if (Math.fabs (max_v - min_v) < 1e-6) {
                max_v = min_v + 1.0;
            }
            double span = max_v - min_v;
            if (min_v > 0.0 && kind == "bar") min_v = 0.0;
            max_v += span * 0.08;
            if (min_v < 0.0) min_v -= span * 0.05;
            double v_range = Math.fmax (1e-6, max_v - min_v);

            // Gridlines & Y labels
            int ticks = 4;
            var tick_desc = build_font_description (item.font_family, "Regular", label_px * 0.85);
            for (int t = 0; t <= ticks; t++) {
                double frac = (double) t / (double) ticks;
                double ty = plot_y + plot_h * (1.0 - frac);
                double val = min_v + v_range * frac;

                cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.14);
                cr.set_line_width (Math.fmax (0.5, 0.9 * scale));
                cr.move_to (plot_x, ty);
                cr.line_to (plot_x + plot_w, ty);
                cr.stroke ();

                string lbl = (Math.fabs (val) >= 100.0 || Math.fabs (val - Math.round (val)) < 0.05)
                    ? "%.0f".printf (val)
                    : "%.1f".printf (val);
                var ylayout = Pango.cairo_create_layout (cr);
                ylayout.set_font_description (tick_desc);
                ylayout.set_text (lbl, -1);
                int yw, yh;
                ylayout.get_pixel_size (out yw, out yh);
                cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.72);
                cr.move_to (plot_x - (double) yw - 6.0 * scale, ty - (double) yh / 2.0);
                Pango.cairo_show_layout (cr, ylayout);
            }

            // Axes
            cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.55);
            cr.set_line_width (Math.fmax (1.0, 1.4 * scale));
            cr.move_to (plot_x, plot_y);
            cr.line_to (plot_x, plot_y + plot_h);
            cr.line_to (plot_x + plot_w, plot_y + plot_h);
            cr.stroke ();

            // X labels
            double slot_w = plot_w / (double) n_points;
            for (int i = 0; i < n_points; i++) {
                double cx = (kind == "bar" || n_points == 1)
                    ? (plot_x + ((double) i + 0.5) * slot_w)
                    : (plot_x + ((double) i / (double) (n_points - 1)) * plot_w);
                var xlayout = Pango.cairo_create_layout (cr);
                xlayout.set_font_description (tick_desc);
                xlayout.set_width ((int) (Math.fmax (10.0, slot_w) * Pango.SCALE));
                xlayout.set_ellipsize (Pango.EllipsizeMode.END);
                xlayout.set_alignment (Pango.Alignment.CENTER);
                xlayout.set_text (labels[i], -1);
                int xw, xh;
                xlayout.get_pixel_size (out xw, out xh);
                cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.78);
                cr.move_to (cx - slot_w / 2.0, plot_y + plot_h + 4.0 * scale);
                Pango.cairo_show_layout (cr, xlayout);
            }

            string[] palette = { "#3584E4", "#33D17A", "#FF7800", "#9141AC", "#E01B24", "#F6D32D" };
            int n_series = series_list.size;
            double zero_y = plot_y + plot_h * (1.0 - ((0.0 - min_v) / v_range)).clamp (0.0, 1.0);

            for (int s_idx = 0; s_idx < n_series; s_idx++) {
                var sd = series_list[s_idx];
                string scol_str = (s_idx == 0 && primary_color.strip () != "")
                    ? primary_color
                    : palette[s_idx % palette.length];
                Gdk.RGBA sc;
                if (!Utils.parse_rgba (scol_str, out sc)) {
                    Utils.parse_rgba ("#3584E4", out sc);
                }

                if (kind == "bar") {
                    double group_w = slot_w * 0.72;
                    double bar_w = Math.fmax (3.0, group_w / (double) n_series);
                    for (int i = 0; i < sd.values.size; i++) {
                        double val = sd.values[i];
                        double vy = plot_y + plot_h * (1.0 - (val - min_v) / v_range);
                        double bx = plot_x + (double) i * slot_w + (slot_w - group_w) / 2.0 + (double) s_idx * bar_w;
                        double by = Math.fmin (vy, zero_y);
                        double bh = Math.fmax (1.0, Math.fabs (zero_y - vy));
                        cr.set_source_rgba (sc.red, sc.green, sc.blue, 0.9);
                        cr.rectangle (bx, by, Math.fmax (2.0, bar_w - 2.0 * scale), bh);
                        cr.fill ();

                        if (i < sd.errors.size && sd.errors[i] > 0.0) {
                            double err = sd.errors[i];
                            double ey1 = plot_y + plot_h * (1.0 - (val + err - min_v) / v_range);
                            double ey2 = plot_y + plot_h * (1.0 - (val - err - min_v) / v_range);
                            double ecx = bx + Math.fmax (2.0, bar_w - 2.0 * scale) / 2.0;
                            draw_error_bar (cr, ecx, ey1, ey2, fg, scale);
                        }
                    }
                } else {
                    if (kind != "scatter" && sd.values.size >= 2) {
                        cr.set_source_rgba (sc.red, sc.green, sc.blue, 0.95);
                        cr.set_line_width (Math.fmax (1.5, 2.6 * scale));
                        for (int i = 0; i < sd.values.size; i++) {
                            double cx = (n_points == 1)
                                ? (plot_x + plot_w / 2.0)
                                : (plot_x + ((double) i / (double) (n_points - 1)) * plot_w);
                            double cy = plot_y + plot_h * (1.0 - (sd.values[i] - min_v) / v_range);
                            if (i == 0) cr.move_to (cx, cy);
                            else cr.line_to (cx, cy);
                        }
                        cr.stroke ();
                    }

                    double pt_r = Math.fmax (2.5, 4.5 * scale);
                    for (int i = 0; i < sd.values.size; i++) {
                        double val = sd.values[i];
                        double cx = (n_points == 1)
                            ? (plot_x + plot_w / 2.0)
                            : (plot_x + ((double) i / (double) (n_points - 1)) * plot_w);
                        double cy = plot_y + plot_h * (1.0 - (val - min_v) / v_range);
                        if (i < sd.errors.size && sd.errors[i] > 0.0) {
                            double err = sd.errors[i];
                            double ey1 = plot_y + plot_h * (1.0 - (val + err - min_v) / v_range);
                            double ey2 = plot_y + plot_h * (1.0 - (val - err - min_v) / v_range);
                            draw_error_bar (cr, cx, ey1, ey2, fg, scale);
                        }
                        cr.set_source_rgba (sc.red, sc.green, sc.blue, 1.0);
                        cr.arc (cx, cy, pt_r, 0.0, 2.0 * Math.PI);
                        cr.fill ();
                    }
                }
            }

            if (show_legend) {
                double lx = plot_x;
                double ly = py + ph - label_px * 1.45;
                for (int s_idx = 0; s_idx < n_series; s_idx++) {
                    string sname = series_list[s_idx].name.strip ();
                    if (sname == "") sname = "Series %d".printf (s_idx + 1);
                    string scol_str = (s_idx == 0 && primary_color.strip () != "")
                        ? primary_color
                        : palette[s_idx % palette.length];
                    Gdk.RGBA sc;
                    if (!Utils.parse_rgba (scol_str, out sc)) {
                        Utils.parse_rgba ("#3584E4", out sc);
                    }
                    double sw = label_px * 0.8;
                    cr.set_source_rgba (sc.red, sc.green, sc.blue, 1.0);
                    cr.rectangle (lx, ly + 2.0 * scale, sw, sw);
                    cr.fill ();

                    var llayout = Pango.cairo_create_layout (cr);
                    llayout.set_font_description (tick_desc);
                    llayout.set_text (sname, -1);
                    int lw, lh;
                    llayout.get_pixel_size (out lw, out lh);
                    cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.88);
                    cr.move_to (lx + sw + 5.0 * scale, ly);
                    Pango.cairo_show_layout (cr, llayout);
                    lx += sw + (double) lw + 18.0 * scale;
                }
            }

            cr.restore ();
        }

        private static void draw_error_bar (
            Cairo.Context cr,
            double cx,
            double y1,
            double y2,
            Gdk.RGBA fg,
            double scale
        ) {
            double cap = Math.fmax (2.5, 5.0 * scale);
            cr.save ();
            cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.78);
            cr.set_line_width (Math.fmax (0.8, 1.3 * scale));
            cr.move_to (cx, y1);
            cr.line_to (cx, y2);
            cr.move_to (cx - cap, y1);
            cr.line_to (cx + cap, y1);
            cr.move_to (cx - cap, y2);
            cr.line_to (cx + cap, y2);
            cr.stroke ();
            cr.restore ();
        }

        public static void draw_media_item (
            Cairo.Context cr,
            CanvasItemModel item,
            AssetStore? assets,
            double px,
            double py,
            double pw,
            double ph,
            double scale
        ) {
            if (pw <= 0.0 || ph <= 0.0) return;

            bool is_video = (item.item_type == CanvasItemType.VIDEO);
            cr.save ();
            double rad = Math.fmin (12.0 * scale, Math.fmin (pw, ph) / 4.0);
            rounded_rect_path (cr, px, py, pw, ph, rad);
            fill_css_color_or_gradient (cr, item.background_color, "#1D222B", px, py, pw, ph);
            cr.fill_preserve ();
            cr.set_source_rgba (0.4, 0.65, 0.95, 0.55);
            cr.set_line_width (Math.fmax (1.0, 1.5 * scale));
            cr.stroke ();

            double cx = px + pw / 2.0;
            double cy = py + ph * 0.44;
            double badge_r = Math.fmax (12.0, Math.fmin (pw, ph) * 0.16);
            cr.set_source_rgba (0.208, 0.518, 0.894, 0.92);
            cr.arc (cx, cy, badge_r, 0.0, 2.0 * Math.PI);
            cr.fill ();

            cr.set_source_rgba (1.0, 1.0, 1.0, 0.95);
            if (is_video) {
                // Play triangle
                double tr = badge_r * 0.45;
                cr.move_to (cx - tr * 0.6, cy - tr);
                cr.line_to (cx + tr * 1.1, cy);
                cr.line_to (cx - tr * 0.6, cy + tr);
                cr.close_path ();
                cr.fill ();
            } else {
                // Audio waveform bars
                double bw = Math.fmax (2.0, badge_r * 0.16);
                double[] heights = { 0.45, 0.85, 1.0, 0.65, 0.4 };
                double start_x = cx - ((double) heights.length * bw * 1.6) / 2.0;
                for (int i = 0; i < heights.length; i++) {
                    double bh = badge_r * heights[i];
                    cr.rectangle (start_x + (double) i * bw * 1.7, cy - bh / 2.0, bw, bh);
                    cr.fill ();
                }
            }

            string label = item.text.strip ();
            if (label == "" && assets != null && item.media_asset_id.strip () != "") {
                var entry = assets.get_by_id (item.media_asset_id) ?? assets.get_by_filename (item.media_asset_id);
                if (entry != null) label = entry.filename;
            }
            if (label == "") {
                label = is_video ? "Video Clip" : "Audio Clip";
            }

            double font_px = Math.fmax (7.0, 15.0 * scale * 1.3);
            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (build_font_description (item.font_family, "SemiBold", font_px));
            layout.set_width ((int) (Math.fmax (10.0, pw - 16.0 * scale) * Pango.SCALE));
            layout.set_ellipsize (Pango.EllipsizeMode.END);
            layout.set_alignment (Pango.Alignment.CENTER);
            layout.set_text (label, -1);

            Gdk.RGBA fg;
            if (!Utils.parse_rgba (item.color, out fg)) {
                Utils.parse_rgba ("#FFFFFF", out fg);
            }
            cr.set_source_rgba (fg.red, fg.green, fg.blue, fg.alpha);
            cr.move_to (px + 8.0 * scale, cy + badge_r + 8.0 * scale);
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
