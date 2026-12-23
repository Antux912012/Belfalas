/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Engines.Beamer;
using Belfalas.Engines.Canvas;
using Belfalas.Engines.Web;

namespace Belfalas.Services {

    public enum PdfExportMode {
        SLIDES,
        NOTES_PAGES,
        HANDOUT_2_UP,
        HANDOUT_4_UP,
        HANDOUT_6_UP
    }

    public class ExportService : GLib.Object {

        private static void draw_pango_pdf_text (
            Cairo.Context cr,
            string text,
            string font_desc_str,
            double x,
            double y,
            double width,
            Pango.Alignment align,
            double r,
            double g,
            double b,
            double a = 1.0
        ) {
            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (Pango.FontDescription.from_string (font_desc_str));
            layout.set_width ((int) (Math.fmax (10.0, width) * Pango.SCALE));
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            layout.set_alignment (align);
            layout.set_text (text, -1);
            cr.set_source_rgba (r, g, b, a);
            cr.move_to (x, y);
            Pango.cairo_show_layout (cr, layout);
        }

        private static void render_slide_card (
            Cairo.Context cr,
            Presentation pres,
            int slide_idx,
            double card_x,
            double card_y,
            double card_w,
            double card_h
        ) {
            double ar = pres.aspect_ratio.to_double ();
            double sw = card_w;
            double sh = sw / ar;
            if (sh > card_h) {
                sh = card_h;
                sw = sh * ar;
            }
            double sx = card_x + (card_w - sw) / 2.0;
            double sy = card_y + (card_h - sh) / 2.0;

            cr.save ();
            cr.translate (sx, sy);
            CanvasRenderer.render_slide (
                cr,
                pres.slides[slide_idx],
                pres.assets,
                (int) Math.round (sw),
                (int) Math.round (sh),
                int.MAX,
                pres.aspect_ratio,
                pres,
                slide_idx
            );
            cr.restore ();

            cr.save ();
            cr.set_source_rgba (0.2, 0.22, 0.26, 0.45);
            cr.set_line_width (0.8);
            cr.rectangle (sx, sy, sw, sh);
            cr.stroke ();
            cr.restore ();
        }

        public static void export_canvas_pdf (
            Presentation pres,
            GLib.File dest,
            PdfExportMode mode = PdfExportMode.SLIDES
        ) throws GLib.Error {
            string? path = dest.get_path ();
            if (path == null) {
                throw new GLib.IOError.INVALID_ARGUMENT ("Destination must be a local file path");
            }

            if (mode == PdfExportMode.SLIDES) {
                double page_h = 540.0;
                double page_w = page_h * pres.aspect_ratio.to_double ();
                var surface = new Cairo.PdfSurface (path, page_w, page_h);
                var cr = new Cairo.Context (surface);

                for (int i = 0; i < pres.slides.size; i++) {
                    CanvasRenderer.render_slide (
                        cr,
                        pres.slides[i],
                        pres.assets,
                        (int) Math.round (page_w),
                        (int) Math.round (page_h),
                        int.MAX,
                        pres.aspect_ratio,
                        pres,
                        i
                    );
                    cr.show_page ();
                }

                surface.finish ();
                if (surface.status () != Cairo.Status.SUCCESS) {
                    throw new GLib.IOError.FAILED ("Cairo PDF export error: %s", surface.status ().to_string ());
                }
                return;
            }

            if (mode == PdfExportMode.NOTES_PAGES) {
                double pw = 595.0;
                double ph = 842.0;
                double margin = 42.0;
                double cw = pw - 2.0 * margin;
                var surface = new Cairo.PdfSurface (path, pw, ph);
                var cr = new Cairo.Context (surface);

                int total = pres.slides.size;
                for (int i = 0; i < total; i++) {
                    cr.set_source_rgb (1.0, 1.0, 1.0);
                    cr.paint ();

                    draw_pango_pdf_text (
                        cr,
                        "%s — Slide %d / %d".printf (pres.title, i + 1, total),
                        "Adwaita Sans Bold 11",
                        margin, margin * 0.65, cw, Pango.Alignment.LEFT, 0.25, 0.27, 0.32
                    );

                    double slide_box_h = 310.0;
                    render_slide_card (cr, pres, i, margin, margin + 22.0, cw, slide_box_h);

                    double notes_top = margin + 22.0 + slide_box_h + 24.0;
                    cr.set_source_rgba (0.7, 0.72, 0.76, 0.8);
                    cr.set_line_width (0.75);
                    cr.move_to (margin, notes_top - 10.0);
                    cr.line_to (pw - margin, notes_top - 10.0);
                    cr.stroke ();

                    draw_pango_pdf_text (
                        cr, "Speaker Notes", "Adwaita Sans Bold 10",
                        margin, notes_top, cw, Pango.Alignment.LEFT, 0.35, 0.38, 0.45
                    );

                    string notes = pres.slides[i].notes.strip ();
                    draw_pango_pdf_text (
                        cr,
                        notes != "" ? notes : "No speaker notes for this slide.",
                        notes != "" ? "Adwaita Sans 11" : "Adwaita Sans Italic 10",
                        margin, notes_top + 22.0, cw, Pango.Alignment.LEFT,
                        notes != "" ? 0.12 : 0.55,
                        notes != "" ? 0.13 : 0.58,
                        notes != "" ? 0.16 : 0.62
                    );
                    cr.show_page ();
                }

                surface.finish ();
                if (surface.status () != Cairo.Status.SUCCESS) {
                    throw new GLib.IOError.FAILED ("Cairo PDF export error: %s", surface.status ().to_string ());
                }
                return;
            }

            // Handout multi-up modes
            int cols = 2;
            int rows = 2;
            double pw = 842.0;
            double ph = 595.0;
            bool show_note_lines = false;
            if (mode == PdfExportMode.HANDOUT_2_UP) {
                cols = 1;
                rows = 2;
                pw = 595.0;
                ph = 842.0;
                show_note_lines = true;
            } else if (mode == PdfExportMode.HANDOUT_6_UP) {
                cols = 2;
                rows = 3;
                pw = 595.0;
                ph = 842.0;
            }

            int per_page = cols * rows;
            double margin = 36.0;
            double header_h = 26.0;
            double footer_h = 20.0;
            double gap_x = 20.0;
            double gap_y = 22.0;
            double cell_w = (pw - 2.0 * margin - gap_x * (double) (cols - 1)) / (double) cols;
            double cell_h = (ph - 2.0 * margin - header_h - footer_h - gap_y * (double) (rows - 1)) / (double) rows;

            var surface = new Cairo.PdfSurface (path, pw, ph);
            var cr = new Cairo.Context (surface);
            int total_slides = pres.slides.size;
            int total_pages = (total_slides == 0) ? 1 : ((total_slides + per_page - 1) / per_page);

            for (int p = 0; p < total_pages; p++) {
                cr.set_source_rgb (1.0, 1.0, 1.0);
                cr.paint ();

                draw_pango_pdf_text (
                    cr, pres.title, "Adwaita Sans Bold 11",
                    margin, margin - 4.0, pw - 2.0 * margin, Pango.Alignment.LEFT, 0.2, 0.22, 0.28
                );

                for (int slot = 0; slot < per_page; slot++) {
                    int s_idx = p * per_page + slot;
                    if (s_idx >= total_slides) break;
                    int r = slot / cols;
                    int c = slot % cols;
                    double cx = margin + (double) c * (cell_w + gap_x);
                    double cy = margin + header_h + (double) r * (cell_h + gap_y);
                    double label_h = 16.0;

                    if (show_note_lines) {
                        double slide_w = cell_w * 0.62;
                        render_slide_card (cr, pres, s_idx, cx, cy, slide_w, cell_h - label_h);
                        double lx = cx + slide_w + 14.0;
                        double lw = cell_w - slide_w - 14.0;
                        cr.set_source_rgba (0.72, 0.74, 0.78, 0.85);
                        cr.set_line_width (0.6);
                        for (int ln = 1; ln <= 6; ln++) {
                            double ly = cy + (double) ln * ((cell_h - label_h) / 7.0);
                            cr.move_to (lx, ly);
                            cr.line_to (lx + lw, ly);
                            cr.stroke ();
                        }
                    } else {
                        render_slide_card (cr, pres, s_idx, cx, cy, cell_w, cell_h - label_h);
                    }

                    draw_pango_pdf_text (
                        cr, "Slide %d".printf (s_idx + 1), "Adwaita Sans 9",
                        cx, cy + cell_h - label_h + 2.0, cell_w, Pango.Alignment.CENTER, 0.4, 0.43, 0.48
                    );
                }

                draw_pango_pdf_text (
                    cr, "Page %d / %d".printf (p + 1, total_pages), "Adwaita Sans 9",
                    margin, ph - margin + 4.0, pw - 2.0 * margin, Pango.Alignment.RIGHT, 0.45, 0.48, 0.52
                );
                cr.show_page ();
            }

            surface.finish ();
            if (surface.status () != Cairo.Status.SUCCESS) {
                throw new GLib.IOError.FAILED ("Cairo PDF export error: %s", surface.status ().to_string ());
            }
        }

        public static void export_handout_pdf (
            Presentation pres,
            GLib.File dest,
            PdfExportMode mode = PdfExportMode.HANDOUT_4_UP
        ) throws GLib.Error {
            export_canvas_pdf (pres, dest, mode);
        }

        public static void export_png_deck (
            Presentation pres,
            GLib.File output_dir,
            int dpi = 150
        ) throws GLib.Error {
            try {
                output_dir.make_directory_with_parents (null);
            } catch (GLib.IOError.EXISTS e) {
                // Directory already exists
            }
            int eff_dpi = (dpi > 0) ? dpi.clamp (72, 600) : Settings.get_default ().export_png_dpi.clamp (72, 600);
            int w = (int) Math.round (10.0 * (double) eff_dpi);
            int h = (int) Math.round ((double) w / pres.aspect_ratio.to_double ());

            for (int i = 0; i < pres.slides.size; i++) {
                var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
                var cr = new Cairo.Context (surface);
                CanvasRenderer.render_slide (
                    cr, pres.slides[i], pres.assets, w, h, int.MAX, pres.aspect_ratio, pres, i
                );
                surface.flush ();

                var png_buf = new GLib.ByteArray ();
                surface.write_to_png_stream ((data) => {
                    png_buf.append (data);
                    return Cairo.Status.SUCCESS;
                });
                if (surface.status () != Cairo.Status.SUCCESS) {
                    throw new GLib.IOError.FAILED ("PNG export error: %s", surface.status ().to_string ());
                }
                var out_file = output_dir.get_child ("slide-%03d.png".printf (i + 1));
                out_file.replace_contents (
                    png_buf.data, null, false, GLib.FileCreateFlags.REPLACE_DESTINATION, null
                );
            }
        }

        public static void export_svg_deck (
            Presentation pres,
            GLib.File output_dir
        ) throws GLib.Error {
            try {
                output_dir.make_directory_with_parents (null);
            } catch (GLib.IOError.EXISTS e) {
                // Directory already exists
            }
            double h = 720.0;
            double w = h * pres.aspect_ratio.to_double ();

            for (int i = 0; i < pres.slides.size; i++) {
                var svg_buf = new GLib.ByteArray ();
                var surface = new Cairo.SvgSurface.for_stream ((data) => {
                    svg_buf.append (data);
                    return Cairo.Status.SUCCESS;
                }, w, h);
                var cr = new Cairo.Context (surface);
                CanvasRenderer.render_slide (
                    cr, pres.slides[i], pres.assets, (int) Math.round (w), (int) Math.round (h),
                    int.MAX, pres.aspect_ratio, pres, i
                );
                surface.finish ();
                if (surface.status () != Cairo.Status.SUCCESS) {
                    throw new GLib.IOError.FAILED ("SVG export error: %s", surface.status ().to_string ());
                }
                var out_file = output_dir.get_child ("slide-%03d.svg".printf (i + 1));
                out_file.replace_contents (
                    svg_buf.data, null, false, GLib.FileCreateFlags.REPLACE_DESTINATION, null
                );
            }
        }

        private static string render_item_to_inline_svg (
            CanvasItemModel item,
            AssetStore? assets
        ) {
            double w = Math.fmax (40.0, item.width);
            double h = Math.fmax (40.0, item.height);
            var svg_buf = new GLib.ByteArray ();
            var surface = new Cairo.SvgSurface.for_stream ((data) => {
                svg_buf.append (data);
                return Cairo.Status.SUCCESS;
            }, w, h);
            var cr = new Cairo.Context (surface);
            switch (item.item_type) {
                case CanvasItemType.CHART:
                    CanvasRenderer.draw_chart_item (cr, item, 0.0, 0.0, w, h, 1.0);
                    break;
                case CanvasItemType.SHAPE:
                    CanvasRenderer.draw_shape_item (cr, item, 0.0, 0.0, w, h, 1.0);
                    break;
                case CanvasItemType.AUDIO:
                case CanvasItemType.VIDEO:
                    CanvasRenderer.draw_media_item (cr, item, assets, 0.0, 0.0, w, h, 1.0);
                    break;
                default:
                    break;
            }
            surface.finish ();
            var sb = new StringBuilder.sized (svg_buf.len);
            foreach (uint8 b in svg_buf.data) {
                if (b != 0) sb.append_c ((char) b);
            }
            string raw = sb.str;
            int idx = raw.index_of ("<svg");
            return (idx >= 0) ? raw.substring (idx) : raw;
        }

        private static string serialize_canvas_item_html (
            CanvasItemModel item,
            Presentation pres,
            double min_x,
            double vw,
            double vh,
            int slide_num,
            int total_slides,
            string footer_txt,
            bool apply_placeholders
        ) {
            double left_pct = ((item.x - min_x) / vw) * 100.0;
            double top_pct = (item.y / vh) * 100.0;
            double width_pct = (item.width / vw) * 100.0;
            double height_pct = (item.height / vh) * 100.0;

            string frag_cls = (item.build_step > 0) ? " fragment" : "";
            string step_attr = (item.build_step > 0) ? " data-step=\"%d\"".printf (item.build_step) : "";
            string rot_css = (Math.fabs (item.rotation_deg) > 0.001)
                ? "transform:rotate(%.2fdeg);".printf (item.rotation_deg)
                : "";
            string box_style = "left:%.3f%%;top:%.3f%%;width:%.3f%%;height:%.3f%%;%s".printf (
                left_pct, top_pct, width_pct, height_pct, rot_css
            );

            if (item.item_type == CanvasItemType.GROUP) {
                var gsb = new StringBuilder ();
                gsb.append_printf ("<div class=\"canvas-group%s\"%s style=\"position:absolute;inset:0;%s\">", frag_cls, step_attr, rot_css);
                foreach (var ch in item.children) {
                    gsb.append (serialize_canvas_item_html (ch, pres, min_x, vw, vh, slide_num, total_slides, footer_txt, apply_placeholders));
                }
                gsb.append ("</div>\n");
                return gsb.str;
            }

            if (item.item_type == CanvasItemType.TEXT) {
                string txt = item.text;
                if (apply_placeholders) {
                    txt = txt
                        .replace ("{slide_number}", slide_num.to_string ())
                        .replace ("{total_slides}", total_slides.to_string ())
                        .replace ("{title}", pres.title)
                        .replace ("{footer}", footer_txt);
                }
                string align_css = (item.justification == 1) ? "center"
                    : (item.justification == 2) ? "right"
                    : (item.justification == 3) ? "justify"
                    : "left";
                string valign_css = (item.vertical_align == 0) ? "flex-start"
                    : (item.vertical_align == 2) ? "flex-end"
                    : "center";
                string low_st = item.font_style.down ();
                string fw = low_st.contains ("bold") ? "700" : "400";
                string fs = (low_st.contains ("italic") || low_st.contains ("oblique")) ? "italic" : "normal";
                double font_cqh = (5.3 * (double) item.font_size / vh) * 100.0;
                string esc_font = GLib.Markup.escape_text (item.font_family);
                string esc_col = GLib.Markup.escape_text (item.color);
                string esc_txt = GLib.Markup.escape_text (txt).replace ("\n", "<br>");
                return "<div class=\"canvas-item canvas-text%s\"%s style=\"%sdisplay:flex;align-items:%s;justify-content:%s;text-align:%s;font-family:'%s',sans-serif;font-size:%.3fcqh;font-weight:%s;font-style:%s;color:%s;line-height:1.25;overflow:hidden;word-break:break-word;\"><div style=\"width:100%%;\">%s</div></div>\n".printf (
                    frag_cls, step_attr, box_style, valign_css,
                    align_css == "center" ? "center" : (align_css == "right" ? "flex-end" : "flex-start"),
                    align_css, esc_font, font_cqh, fw, fs, esc_col, esc_txt
                );
            }

            if (item.item_type == CanvasItemType.SHAPE) {
                string kind = item.shape_kind.strip ().down ();
                if (kind == "" || kind == "rect" || kind == "roundrect" || kind == "rounded") {
                    double br_pct = (item.border_radius > 0) ? ((double) item.border_radius / Math.fmax (1.0, item.height)) * 100.0 : 0.0;
                    if (kind == "roundrect" || kind == "rounded") br_pct = Math.fmax (br_pct, 8.0);
                    string border_css = (item.stroke_width > 0.0 && item.stroke_color.strip () != "")
                        ? "border:%.2fpx solid %s;".printf (item.stroke_width, GLib.Markup.escape_text (item.stroke_color))
                        : "";
                    return "<div class=\"canvas-item canvas-shape%s\"%s style=\"%sbackground:%s;border-radius:%.2f%%;%sbox-sizing:border-box;\"></div>\n".printf (
                        frag_cls, step_attr, box_style, GLib.Markup.escape_text (item.background_color), br_pct, border_css
                    );
                }
                string svg = render_item_to_inline_svg (item, pres.assets);
                return "<div class=\"canvas-item canvas-shape%s\"%s style=\"%s\">%s</div>\n".printf (
                    frag_cls, step_attr, box_style, svg
                );
            }

            if (item.item_type == CanvasItemType.IMAGE) {
                var entry = pres.assets.get_by_id (item.asset_id) ?? pres.assets.get_by_filename (item.asset_id);
                if (entry == null) return "";
                string b64 = GLib.Base64.encode (entry.data.get_data ());
                string fit = (item.fit_mode == ImageFitMode.COVER) ? "cover" : "contain";
                double br_pct = (item.border_radius > 0) ? ((double) item.border_radius / Math.fmax (1.0, item.height)) * 100.0 : 0.0;
                return "<img class=\"canvas-item canvas-image%s\"%s src=\"data:%s;base64,%s\" alt=\"\" style=\"%sobject-fit:%s;border-radius:%.2f%%;\">\n".printf (
                    frag_cls, step_attr, entry.mime_type, b64, box_style, fit, br_pct
                );
            }

            if (item.item_type == CanvasItemType.EQUATION) {
                string src = (item.latex_source.strip () != "") ? item.latex_source : item.text;
                double font_cqh = (5.3 * (double) (item.font_size > 0 ? item.font_size : 28) / vh) * 100.0;
                return "<div class=\"canvas-item canvas-equation belfalas-math-display%s\"%s data-tex=\"%s\" style=\"%sdisplay:flex;align-items:center;justify-content:center;font-size:%.3fcqh;color:%s;\">%s</div>\n".printf (
                    frag_cls, step_attr, GLib.Markup.escape_text (src), box_style,
                    font_cqh, GLib.Markup.escape_text (item.color), GLib.Markup.escape_text (src)
                );
            }

            if (item.item_type == CanvasItemType.TABLE) {
                var rows = new Gee.ArrayList<Gee.ArrayList<string>> ();
                if (item.table_json.strip () != "") {
                    try {
                        var parser = new Json.Parser ();
                        parser.load_from_data (item.table_json);
                        var root = parser.get_root ();
                        if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                            foreach (var rn in root.get_array ().get_elements ()) {
                                if (rn.get_node_type () != Json.NodeType.ARRAY) continue;
                                var row = new Gee.ArrayList<string> ();
                                foreach (var cn in rn.get_array ().get_elements ()) {
                                    row.add (cn.get_node_type () == Json.NodeType.VALUE ? (cn.get_string () ?? "") : "");
                                }
                                if (row.size > 0) rows.add (row);
                            }
                        }
                    } catch (GLib.Error e) {}
                }
                var tsb = new StringBuilder ();
                tsb.append_printf ("<div class=\"canvas-item canvas-table%s\"%s style=\"%soverflow:hidden;\"><table class=\"canvas-tbl\" style=\"width:100%%;height:100%%;border-collapse:collapse;color:%s;\">",
                    frag_cls, step_attr, box_style, GLib.Markup.escape_text (item.color));
                for (int r = 0; r < rows.size; r++) {
                    string tag = (r == 0) ? "th" : "td";
                    tsb.append ("<tr>");
                    foreach (string cell in rows[r]) {
                        tsb.append_printf ("<%s style=\"border:1px solid rgba(128,128,128,0.35);padding:0.35em 0.6em;text-align:left;\">%s</%s>",
                            tag, GLib.Markup.escape_text (cell), tag);
                    }
                    tsb.append ("</tr>");
                }
                tsb.append ("</table></div>\n");
                return tsb.str;
            }

            if (item.item_type == CanvasItemType.CHART) {
                string svg = render_item_to_inline_svg (item, pres.assets);
                return "<div class=\"canvas-item canvas-chart%s\"%s style=\"%s\">%s</div>\n".printf (
                    frag_cls, step_attr, box_style, svg
                );
            }

            if (item.item_type == CanvasItemType.AUDIO || item.item_type == CanvasItemType.VIDEO) {
                var entry = pres.assets.get_by_id (item.media_asset_id) ?? pres.assets.get_by_filename (item.media_asset_id);
                if (entry != null) {
                    string b64 = GLib.Base64.encode (entry.data.get_data ());
                    if (item.item_type == CanvasItemType.VIDEO) {
                        return "<video class=\"canvas-item canvas-media%s\"%s controls src=\"data:%s;base64,%s\" style=\"%sborder-radius:8px;\"></video>\n".printf (
                            frag_cls, step_attr, entry.mime_type, b64, box_style
                        );
                    }
                    return "<div class=\"canvas-item canvas-media%s\"%s style=\"%sdisplay:flex;align-items:center;justify-content:center;\"><audio controls src=\"data:%s;base64,%s\" style=\"width:95%%;\"></audio></div>\n".printf (
                        frag_cls, step_attr, box_style, entry.mime_type, b64
                    );
                }
                string svg = render_item_to_inline_svg (item, pres.assets);
                return "<div class=\"canvas-item canvas-media%s\"%s style=\"%s\">%s</div>\n".printf (
                    frag_cls, step_attr, box_style, svg
                );
            }

            return "";
        }

        private static string build_canvas_html_deck (Presentation pres) {
            double ar = pres.aspect_ratio.to_double ();
            double vw = pres.aspect_ratio.virtual_width ();
            double vh = pres.aspect_ratio.virtual_height ();
            double min_x = pres.aspect_ratio.min_x ();
            int total = pres.slides.size;

            var slides_sb = new StringBuilder ();
            for (int i = 0; i < total; i++) {
                var slide = pres.slides[i];
                var layout = pres.find_layout_by_id (slide.layout_id);
                var master = pres.find_master_by_id (slide.master_id);
                if (master == null && layout != null && layout.master_id.strip () != "") {
                    master = pres.find_master_by_id (layout.master_id);
                }

                string bg = slide.background_color;
                if (master != null && (bg == null || bg.strip () == "" || bg == "#383E41")) {
                    bg = (master.background_gradient.strip () != "") ? master.background_gradient : master.background_hex;
                }
                string bg_style = "background:%s;".printf (GLib.Markup.escape_text (bg != "" ? bg : "#383E41"));
                if (slide.background_pattern != null && slide.background_pattern != "") {
                    string? pat_path = Utils.find_pattern_file (slide.background_pattern);
                    if (pat_path != null) {
                        try {
                            uint8[] pat_bytes;
                            FileUtils.get_data (pat_path, out pat_bytes);
                            string pb64 = GLib.Base64.encode (pat_bytes);
                            bg_style += "background-image:url('data:image/png;base64,%s');background-repeat:repeat;".printf (pb64);
                        } catch (GLib.Error e) {}
                    }
                }

                int max_step = 0;
                var inner_sb = new StringBuilder ();
                string footer_txt = (master != null) ? master.footer_text : "";
                if (master != null) {
                    foreach (var mitem in master.items) {
                        if (mitem.build_step > max_step) max_step = mitem.build_step;
                        inner_sb.append (serialize_canvas_item_html (mitem, pres, min_x, vw, vh, i + 1, total, footer_txt, true));
                    }
                }
                foreach (var item in slide.items) {
                    if (item.build_step > max_step) max_step = item.build_step;
                    inner_sb.append (serialize_canvas_item_html (item, pres, min_x, vw, vh, i + 1, total, footer_txt, false));
                }

                string notes_html = "";
                if (slide.notes.strip () != "") {
                    notes_html = "<aside class=\"notes\">%s</aside>\n".printf (GLib.Markup.escape_text (slide.notes.strip ()));
                }
                string active_cls = (i == 0) ? " active" : "";
                slides_sb.append_printf (
                    "<section class=\"slide%s\" data-slide-index=\"%d\" data-max-step=\"%d\" style=\"padding:0;align-items:center;justify-content:center;background:#111318;\">\n<div class=\"canvas-stage\" style=\"position:relative;width:min(100vw,calc(100vh * %.6f));aspect-ratio:%.6f;container-type:size;overflow:hidden;%s\">\n%s</div>\n%s</section>\n",
                    active_cls, i, max_step, ar, ar, bg_style, inner_sb.str, notes_html
                );
            }

            string math_css = MarkdownRenderer.sanitize_css (MarkdownRenderer.load_web_resource_text ("belfalas-math.css"));
            string math_js = MarkdownRenderer.load_web_resource_text ("belfalas-math.js").replace ("</script", "<\\/script");
            string esc_title = GLib.Markup.escape_text (pres.title);
            return """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>%s</title>
<style>
%s
.notes { display: none; }
.canvas-stage svg { width: 100%%; height: 100%%; display: block; }
.canvas-tbl th { background: rgba(53, 132, 228, 0.25); font-weight: 700; }
.canvas-tbl tr:nth-child(even) td { background: rgba(128, 128, 128, 0.06); }
</style>
</head>
<body>
<main class="deck">
%s
</main>
<script>
%s
</script>
</body>
</html>""".printf (esc_title, math_css, slides_sb.str, math_js);
        }

        public static void export_web_html (
            Presentation pres,
            GLib.File dest,
            bool allow_raw_html = false
        ) throws GLib.Error {
            string html = (pres.engine == EngineKind.CANVAS)
                ? build_canvas_html_deck (pres)
                : MarkdownRenderer.build_deck_html (pres, true, allow_raw_html);
            string base_css = """<style id="belfalas-export-layout">
html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: var(--slide-bg, #18191E); color: var(--slide-fg, #F5F6FA); font-family: var(--font-body, sans-serif); overflow: hidden; }
main.deck { width: 100vw; height: 100vh; position: relative; }
section.slide { display: none; box-sizing: border-box; width: 100%; height: 100%; padding: 6vh 7vw; flex-direction: column; justify-content: center; }
section.slide.active { display: flex; }
section.slide h1, section.slide h2, section.slide h3 { font-family: var(--font-heading, sans-serif); color: var(--slide-fg, #F5F6FA); }
section.slide a { color: var(--slide-accent, #3584E4); }
section.slide pre, section.slide code { background: var(--code-bg, #121317); border-radius: 6px; padding: 0.2em 0.4em; }
section.slide pre { padding: 1em; overflow-x: auto; }
section.slide img { max-width: 100%; max-height: 65vh; object-fit: contain; }
.fragment { opacity: 0.0; transition: opacity 160ms ease; }
.fragment.visible { opacity: 1.0; }
#belfalas-hud { position: fixed; right: 16px; bottom: 14px; display: flex; align-items: center; gap: 8px; background: rgba(18, 20, 26, 0.72); color: #F5F6FA; padding: 6px 12px; border-radius: 999px; font-size: 13px; backdrop-filter: blur(8px); z-index: 50; user-select: none; }
#belfalas-hud button { background: transparent; border: 1px solid rgba(255,255,255,0.22); color: inherit; border-radius: 6px; padding: 2px 8px; cursor: pointer; font-size: 12px; }
#belfalas-hud button:hover { background: rgba(255,255,255,0.12); }
#belfalas-notes-drawer { position: fixed; left: 5vw; right: 5vw; bottom: 56px; max-height: 28vh; overflow-y: auto; background: rgba(18, 20, 26, 0.9); color: #F5F6FA; border: 1px solid rgba(255,255,255,0.2); border-radius: 10px; padding: 14px 18px; font-size: 15px; line-height: 1.45; white-space: pre-wrap; z-index: 49; }
#belfalas-notes-drawer.hidden { display: none; }
@media print {
  html, body, main.deck { height: auto; overflow: visible; }
  section.slide { display: flex !important; page-break-after: always; break-after: page; height: 100vh; }
  .fragment { opacity: 1.0 !important; }
  #belfalas-hud, #belfalas-notes-drawer { display: none !important; }
}
</style>""";
            string hud_html = """<div id="belfalas-notes-drawer" class="hidden"></div>
<div id="belfalas-hud">
  <button type="button" id="bf-prev" title="Previous (Left)">&lsaquo;</button>
  <span id="slide-counter">1 / 1</span>
  <button type="button" id="bf-next" title="Next (Right / Space)">&rsaquo;</button>
  <button type="button" id="bf-notes" title="Toggle Notes (N)">Notes</button>
  <button type="button" id="bf-fs" title="Toggle Fullscreen (F)">Fullscreen</button>
</div>""";
            string nav_script = """<script>
(function() {
  var idx = 0;
  var step = 0;
  var slides = document.querySelectorAll('section.slide');
  var counterEl = document.getElementById('slide-counter');
  var notesDrawer = document.getElementById('belfalas-notes-drawer');
  function maxStepOf(i) {
    if (!slides[i]) return 0;
    return parseInt(slides[i].getAttribute('data-max-step') || '0', 10) || 0;
  }
  function show(n, s) {
    if (!slides.length) return;
    idx = Math.max(0, Math.min(slides.length - 1, n));
    var ms = maxStepOf(idx);
    step = (s === undefined || s === null) ? 0 : Math.max(0, Math.min(ms, s));
    for (var i = 0; i < slides.length; i++) {
      slides[i].classList.toggle('active', i === idx);
    }
    var frags = slides[idx].querySelectorAll('.fragment[data-step]');
    for (var j = 0; j < frags.length; j++) {
      var fs = parseInt(frags[j].getAttribute('data-step') || '0', 10);
      frags[j].classList.toggle('visible', fs <= step);
    }
    if (counterEl) {
      counterEl.textContent = (idx + 1) + ' / ' + slides.length;
    }
    if (notesDrawer) {
      var aside = slides[idx].querySelector('aside.notes');
      notesDrawer.textContent = aside ? aside.textContent.trim() : 'No speaker notes for this slide.';
    }
  }
  function next() {
    if (step < maxStepOf(idx)) { show(idx, step + 1); }
    else if (idx + 1 < slides.length) { show(idx + 1, 0); }
  }
  function prev() {
    if (step > 0) { show(idx, step - 1); }
    else if (idx > 0) { show(idx - 1, maxStepOf(idx - 1)); }
  }
  function toggleNotes() {
    if (notesDrawer) notesDrawer.classList.toggle('hidden');
  }
  function toggleFullscreen() {
    if (!document.fullscreenElement) {
      if (document.documentElement.requestFullscreen) document.documentElement.requestFullscreen();
    } else if (document.exitFullscreen) {
      document.exitFullscreen();
    }
  }
  var bPrev = document.getElementById('bf-prev');
  var bNext = document.getElementById('bf-next');
  var bNotes = document.getElementById('bf-notes');
  var bFs = document.getElementById('bf-fs');
  if (bPrev) bPrev.addEventListener('click', prev);
  if (bNext) bNext.addEventListener('click', next);
  if (bNotes) bNotes.addEventListener('click', toggleNotes);
  if (bFs) bFs.addEventListener('click', toggleFullscreen);
  document.addEventListener('keydown', function(e) {
    if (e.key === 'ArrowRight' || e.key === ' ' || e.key === 'PageDown' || e.key === 'Enter') {
      e.preventDefault();
      next();
    } else if (e.key === 'ArrowLeft' || e.key === 'PageUp' || e.key === 'Backspace') {
      e.preventDefault();
      prev();
    } else if (e.key === 'Home') {
      show(0, 0);
    } else if (e.key === 'End' && slides.length) {
      show(slides.length - 1, maxStepOf(slides.length - 1));
    } else if (e.key === 'f' || e.key === 'F') {
      toggleFullscreen();
    } else if (e.key === 'n' || e.key === 'N') {
      toggleNotes();
    }
  });
  show(0, 0);
})();
</script>""";
            string full_html = html;
            int head_idx = full_html.index_of ("</head>");
            if (head_idx >= 0) {
                full_html = full_html.substring (0, head_idx)
                    + base_css + "\n</head>"
                    + full_html.substring (head_idx + 7);
            }
            int body_idx = full_html.last_index_of ("</body>");
            if (body_idx >= 0) {
                full_html = full_html.substring (0, body_idx)
                    + hud_html + "\n" + nav_script + "\n</body>"
                    + full_html.substring (body_idx + 7);
            }

            dest.replace_contents (
                full_html.data,
                null,
                false,
                GLib.FileCreateFlags.REPLACE_DESTINATION,
                null
            );
        }

        public static async void export_web_pdf (
            Presentation pres,
            GLib.File dest,
            Gtk.Window? parent = null,
            bool include_notes = false
        ) throws GLib.Error {
            var preview = new WebPreviewView ();
            preview.show_notes_in_print = include_notes;
            var web_view = preview.internal_web_view;

            GLib.Error? export_err = null;
            bool finished_load = false;
            bool resumed = false;

            ulong load_id = 0;
            ulong fail_id = 0;
            fail_id = web_view.load_failed.connect ((ev, uri, err) => {
                if (!finished_load) {
                    finished_load = true;
                    web_view.disconnect (load_id);
                    web_view.disconnect (fail_id);
                    export_err = err;
                    if (!resumed) {
                        resumed = true;
                        export_web_pdf.callback ();
                    }
                }
                return true;
            });
            load_id = web_view.load_changed.connect ((ev) => {
                if (ev == WebKit.LoadEvent.FINISHED && !finished_load) {
                    finished_load = true;
                    web_view.disconnect (load_id);
                    web_view.disconnect (fail_id);

                    var print_op = new WebKit.PrintOperation (web_view);
                    var print_settings = new Gtk.PrintSettings ();
                    print_settings.set_printer ("Print to File");
                    print_settings.set (Gtk.PRINT_SETTINGS_OUTPUT_FILE_FORMAT, "pdf");
                    print_settings.set (Gtk.PRINT_SETTINGS_OUTPUT_URI, dest.get_uri ());
                    print_settings.set_print_pages (Gtk.PrintPages.ALL);
                    print_op.set_print_settings (print_settings);

                    var page_setup = new Gtk.PageSetup ();
                    page_setup.set_orientation (Gtk.PageOrientation.LANDSCAPE);
                    double w_mm = 254.0;
                    double h_mm = w_mm / pres.aspect_ratio.to_double ();
                    var paper = new Gtk.PaperSize.custom ("belfalas-slide", "Slide", w_mm, h_mm, Gtk.Unit.MM);
                    page_setup.set_paper_size (paper);
                    page_setup.set_top_margin (0.0, Gtk.Unit.MM);
                    page_setup.set_bottom_margin (0.0, Gtk.Unit.MM);
                    page_setup.set_left_margin (0.0, Gtk.Unit.MM);
                    page_setup.set_right_margin (0.0, Gtk.Unit.MM);
                    print_op.set_page_setup (page_setup);

                    print_op.finished.connect (() => {
                        if (!resumed) {
                            resumed = true;
                            export_web_pdf.callback ();
                        }
                    });
                    print_op.failed.connect ((err) => {
                        export_err = err;
                        if (!resumed) {
                            resumed = true;
                            export_web_pdf.callback ();
                        }
                    });
                    if (FileUtils.test ("/.flatpak-info", FileTest.EXISTS) && parent != null) {
                        var resp = print_op.run_dialog (parent);
                        if (resp != WebKit.PrintOperationResponse.PRINT) {
                            export_err = new GLib.IOError.CANCELLED ("PDF export cancelled");
                            if (!resumed) {
                                resumed = true;
                                export_web_pdf.callback ();
                            }
                        }
                    } else {
                        print_op.print ();
                    }
                }
            });

            preview.load_presentation (pres, 0);
            yield;

            if (export_err != null) {
                throw export_err;
            }
        }

        public static void export_beamer_pdf (
            Presentation pres,
            GLib.File dest
        ) throws GLib.Error {
            if (pres.beamer_deck == null) {
                throw new GLib.IOError.NOT_FOUND ("No Beamer deck available.");
            }
            GLib.Bytes? pdf_bytes = pres.beamer_deck.cached_pdf_bytes;
            if (pdf_bytes == null) {
                var compiler = new BeamerCompiler ();
                var res = compiler.compile_sync (pres);
                compiler.cleanup ();
                if (!res.success || res.pdf_bytes == null) {
                    throw new GLib.IOError.FAILED (
                        res.error_summary.length > 0 ? res.error_summary : "Beamer compilation failed"
                    );
                }
                pres.beamer_deck.cached_pdf_bytes = res.pdf_bytes;
                pdf_bytes = res.pdf_bytes;
            }
            dest.replace_contents (
                pdf_bytes.get_data (),
                null,
                false,
                GLib.FileCreateFlags.REPLACE_DESTINATION,
                null
            );
        }

        public static void export_beamer_tex (
            Presentation pres,
            GLib.File dest
        ) throws GLib.Error {
            if (pres.beamer_deck == null) {
                throw new GLib.IOError.NOT_FOUND ("No Beamer deck available.");
            }
            dest.replace_contents (
                pres.beamer_deck.tex_source.data,
                null,
                false,
                GLib.FileCreateFlags.REPLACE_DESTINATION,
                null
            );

            GLib.File? parent_dir = dest.get_parent ();
            if (parent_dir != null) {
                string theme_id = (pres.beamer_deck.theme_id != null && pres.beamer_deck.theme_id.length > 0)
                    ? pres.beamer_deck.theme_id
                    : pres.theme_id;
                var theme = ThemePreset.get_by_id (theme_id);
                string theme_tex = ThemeProjector.build_beamer_theme_tex (theme);
                var theme_file = parent_dir.get_child ("belfalas-theme.tex");
                theme_file.replace_contents (
                    theme_tex.data,
                    null,
                    false,
                    GLib.FileCreateFlags.REPLACE_DESTINATION,
                    null
                );

                string bib_text = BeamerCompiler.build_bib_file (pres);
                if (bib_text.strip ().length > 0) {
                    var bib_file = parent_dir.get_child ("references.bib");
                    bib_file.replace_contents (
                        bib_text.data,
                        null,
                        false,
                        GLib.FileCreateFlags.REPLACE_DESTINATION,
                        null
                    );
                }

                var all_assets = pres.assets.list_all ();
                if (all_assets.size > 0) {
                    var assets_dir = parent_dir.get_child ("assets");
                    try {
                        assets_dir.make_directory_with_parents (null);
                    } catch (GLib.IOError.EXISTS e) {
                        // Directory already exists
                    }
                    foreach (var entry in all_assets) {
                        if (!AssetStore.is_valid_filename (entry.filename)) continue;
                        var asset_file = assets_dir.get_child (entry.filename);
                        asset_file.replace_contents (
                            entry.data.get_data (),
                            null,
                            false,
                            GLib.FileCreateFlags.REPLACE_DESTINATION,
                            null
                        );
                    }
                }
            }
        }
    }
}
