/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public enum SlideLayoutKind {
        BLANK,
        TITLE_COVER,
        TITLE_BULLETS,
        TWO_COLUMNS,
        QUOTE,
        IMAGE_CAPTION;

        public string to_string_id () {
            switch (this) {
                case BLANK: return "blank";
                case TITLE_COVER: return "title-cover";
                case TITLE_BULLETS: return "title-bullets";
                case TWO_COLUMNS: return "two-columns";
                case QUOTE: return "quote";
                case IMAGE_CAPTION: return "image-caption";
                default: return "blank";
            }
        }

        public string display_name () {
            switch (this) {
                case BLANK: return "Blank";
                case TITLE_COVER: return "Title Cover";
                case TITLE_BULLETS: return "Title + Bullets";
                case TWO_COLUMNS: return "Two Columns";
                case QUOTE: return "Quote";
                case IMAGE_CAPTION: return "Image + Caption";
                default: return "Blank";
            }
        }

        public static SlideLayoutKind[] all () {
            return {
                TITLE_COVER,
                TITLE_BULLETS,
                TWO_COLUMNS,
                QUOTE,
                IMAGE_CAPTION,
                BLANK
            };
        }
    }

    /**
     * Master template defining shared background and locked theme items.
     */
    public class SlideMasterModel : GLib.Object {
        public string id { get; set; default = GLib.Uuid.string_random (); }
        public string name { get; set; default = "Default Master"; }
        public string background_hex { get; set; default = "#ffffff"; }
        public string background_gradient { get; set; default = ""; }
        public string title_font { get; set; default = "Sans Bold 32"; }
        public string body_font { get; set; default = "Sans 20"; }
        public string accent_hex { get; set; default = "#3584e4"; }
        public string footer_text { get; set; default = ""; }
        public bool show_slide_number { get; set; default = true; }
        public Gee.ArrayList<CanvasItemModel> items { get; set; }

        public SlideMasterModel () {
            items = new Gee.ArrayList<CanvasItemModel> ();
        }

        public SlideMasterModel clone_master () {
            var copy = new SlideMasterModel ();
            copy.id = id;
            copy.name = name;
            copy.background_hex = background_hex;
            copy.background_gradient = background_gradient;
            copy.title_font = title_font;
            copy.body_font = body_font;
            copy.accent_hex = accent_hex;
            copy.footer_text = footer_text;
            copy.show_slide_number = show_slide_number;
            foreach (var it in items) {
                copy.items.add (it.clone_item ());
            }
            return copy;
        }
    }

    /**
     * Custom placeholder layout inheriting from a SlideMasterModel.
     */
    public class CustomLayoutModel : GLib.Object {
        public string id { get; set; default = GLib.Uuid.string_random (); }
        public string master_id { get; set; default = ""; }
        public string name { get; set; default = "Custom Layout"; }
        public Gee.ArrayList<CanvasItemModel> placeholders { get; set; }

        public CustomLayoutModel () {
            placeholders = new Gee.ArrayList<CanvasItemModel> ();
        }

        public CustomLayoutModel clone_layout () {
            var copy = new CustomLayoutModel ();
            copy.id = id;
            copy.master_id = master_id;
            copy.name = name;
            foreach (var ph in placeholders) {
                copy.placeholders.add (ph.clone_item ());
            }
            return copy;
        }
    }

    public class SlideLayoutPreset : GLib.Object {

        public static SlideModel create_canvas_slide (
            SlideLayoutKind kind,
            AspectRatio ar,
            ThemePreset theme
        ) {
            var slide = new SlideModel ();
            slide.background_color = theme.bg;

            double min_x = ar.min_x ();
            double vw = ar.virtual_width ();
            double vh = ar.virtual_height (); // 1500.0
            double pad_x = vw * 0.08;
            double inner_w = vw - 2.0 * pad_x;
            double content_x = min_x + pad_x;

            switch (kind) {
                case SlideLayoutKind.BLANK:
                    break;

                case SlideLayoutKind.TITLE_COVER: {
                    var bar = new CanvasItemModel (CanvasItemType.SHAPE);
                    bar.x = content_x;
                    bar.y = vh * 0.34;
                    bar.width = Math.fmax (120.0, vw * 0.08);
                    bar.height = 40.0; // MIN_SIZE = 40
                    bar.background_color = theme.accent;
                    bar.border_radius = 8;
                    slide.items.add (bar);

                    var title = new CanvasItemModel (CanvasItemType.TEXT);
                    title.x = content_x;
                    title.y = vh * 0.40;
                    title.width = inner_w;
                    title.height = 240.0;
                    title.text = "Presentation Title";
                    title.font_family = theme.font_heading;
                    title.font_size = 38;
                    title.font_style = "Bold";
                    title.color = theme.fg;
                    title.justification = 0;
                    title.vertical_align = 1;
                    slide.items.add (title);

                    var sub = new CanvasItemModel (CanvasItemType.TEXT);
                    sub.x = content_x;
                    sub.y = vh * 0.58;
                    sub.width = inner_w * 0.85;
                    sub.height = 140.0;
                    sub.text = "Subtitle or presenter name";
                    sub.font_family = theme.font_body;
                    sub.font_size = 20;
                    sub.font_style = "Regular";
                    sub.color = theme.fg_muted;
                    sub.justification = 0;
                    sub.vertical_align = 0;
                    slide.items.add (sub);
                    break;
                }

                case SlideLayoutKind.TITLE_BULLETS: {
                    var title = new CanvasItemModel (CanvasItemType.TEXT);
                    title.x = content_x;
                    title.y = 110.0;
                    title.width = inner_w;
                    title.height = 160.0;
                    title.text = "Slide Title";
                    title.font_family = theme.font_heading;
                    title.font_size = 30;
                    title.font_style = "Bold";
                    title.color = theme.fg;
                    title.justification = 0;
                    title.vertical_align = 1;
                    slide.items.add (title);

                    var card = new CanvasItemModel (CanvasItemType.SHAPE);
                    card.x = content_x;
                    card.y = 310.0;
                    card.width = inner_w;
                    card.height = vh - 430.0;
                    card.background_color = theme.surface;
                    card.border_radius = 12;
                    slide.items.add (card);

                    var body = new CanvasItemModel (CanvasItemType.TEXT);
                    body.x = content_x + 60.0;
                    body.y = 360.0;
                    body.width = inner_w - 120.0;
                    body.height = vh - 530.0;
                    body.text = "• First key point\n• Second key point\n• Third key point";
                    body.font_family = theme.font_body;
                    body.font_size = 18;
                    body.font_style = "Regular";
                    body.color = theme.fg;
                    body.justification = 0;
                    body.vertical_align = 0;
                    slide.items.add (body);
                    break;
                }

                case SlideLayoutKind.TWO_COLUMNS: {
                    var title = new CanvasItemModel (CanvasItemType.TEXT);
                    title.x = content_x;
                    title.y = 110.0;
                    title.width = inner_w;
                    title.height = 160.0;
                    title.text = "Comparison";
                    title.font_family = theme.font_heading;
                    title.font_size = 30;
                    title.font_style = "Bold";
                    title.color = theme.fg;
                    title.justification = 0;
                    title.vertical_align = 1;
                    slide.items.add (title);

                    double gap = vw * 0.04;
                    double col_w = (inner_w - gap) / 2.0;
                    double col_y = 310.0;
                    double col_h = vh - 430.0;

                    var left_card = new CanvasItemModel (CanvasItemType.SHAPE);
                    left_card.x = content_x;
                    left_card.y = col_y;
                    left_card.width = col_w;
                    left_card.height = col_h;
                    left_card.background_color = theme.surface;
                    left_card.border_radius = 12;
                    slide.items.add (left_card);

                    var left_text = new CanvasItemModel (CanvasItemType.TEXT);
                    left_text.x = content_x + 48.0;
                    left_text.y = col_y + 48.0;
                    left_text.width = col_w - 96.0;
                    left_text.height = col_h - 96.0;
                    left_text.text = "Left Column\n\n• Point A\n• Point B";
                    left_text.font_family = theme.font_body;
                    left_text.font_size = 17;
                    left_text.color = theme.fg;
                    left_text.justification = 0;
                    left_text.vertical_align = 0;
                    slide.items.add (left_text);

                    double right_x = content_x + col_w + gap;
                    var right_card = new CanvasItemModel (CanvasItemType.SHAPE);
                    right_card.x = right_x;
                    right_card.y = col_y;
                    right_card.width = col_w;
                    right_card.height = col_h;
                    right_card.background_color = theme.surface;
                    right_card.border_radius = 12;
                    slide.items.add (right_card);

                    var right_text = new CanvasItemModel (CanvasItemType.TEXT);
                    right_text.x = right_x + 48.0;
                    right_text.y = col_y + 48.0;
                    right_text.width = col_w - 96.0;
                    right_text.height = col_h - 96.0;
                    right_text.text = "Right Column\n\n• Point C\n• Point D";
                    right_text.font_family = theme.font_body;
                    right_text.font_size = 17;
                    right_text.color = theme.fg;
                    right_text.justification = 0;
                    right_text.vertical_align = 0;
                    slide.items.add (right_text);
                    break;
                }

                case SlideLayoutKind.QUOTE: {
                    var accent_line = new CanvasItemModel (CanvasItemType.SHAPE);
                    accent_line.x = content_x;
                    accent_line.y = vh * 0.30;
                    accent_line.width = 40.0;
                    accent_line.height = vh * 0.36;
                    accent_line.background_color = theme.accent;
                    accent_line.border_radius = 6;
                    slide.items.add (accent_line);

                    var quote = new CanvasItemModel (CanvasItemType.TEXT);
                    quote.x = content_x + 80.0;
                    quote.y = vh * 0.28;
                    quote.width = inner_w - 80.0;
                    quote.height = 420.0;
                    quote.text = "“Simplicity is about subtracting the obvious and adding the meaningful.”";
                    quote.font_family = theme.font_heading;
                    quote.font_size = 28;
                    quote.font_style = "Italic";
                    quote.color = theme.fg;
                    quote.justification = 0;
                    quote.vertical_align = 1;
                    slide.items.add (quote);

                    var attr = new CanvasItemModel (CanvasItemType.TEXT);
                    attr.x = content_x + 80.0;
                    attr.y = vh * 0.62;
                    attr.width = inner_w - 80.0;
                    attr.height = 100.0;
                    attr.text = "— Attribution";
                    attr.font_family = theme.font_body;
                    attr.font_size = 16;
                    attr.color = theme.fg_muted;
                    attr.justification = 0;
                    attr.vertical_align = 0;
                    slide.items.add (attr);
                    break;
                }

                case SlideLayoutKind.IMAGE_CAPTION: {
                    double frame_w = inner_w * 0.56;
                    double frame_h = vh - 260.0;

                    var placeholder = new CanvasItemModel (CanvasItemType.SHAPE);
                    placeholder.x = content_x;
                    placeholder.y = 130.0;
                    placeholder.width = frame_w;
                    placeholder.height = frame_h;
                    placeholder.background_color = theme.surface;
                    placeholder.border_radius = 12;
                    slide.items.add (placeholder);

                    double cap_x = content_x + frame_w + vw * 0.04;
                    double cap_w = inner_w - frame_w - vw * 0.04;

                    var heading = new CanvasItemModel (CanvasItemType.TEXT);
                    heading.x = cap_x;
                    heading.y = 260.0;
                    heading.width = cap_w;
                    heading.height = 180.0;
                    heading.text = "Visual Highlight";
                    heading.font_family = theme.font_heading;
                    heading.font_size = 26;
                    heading.font_style = "Bold";
                    heading.color = theme.fg;
                    heading.justification = 0;
                    heading.vertical_align = 1;
                    slide.items.add (heading);

                    var caption = new CanvasItemModel (CanvasItemType.TEXT);
                    caption.x = cap_x;
                    caption.y = 460.0;
                    caption.width = cap_w;
                    caption.height = 420.0;
                    caption.text = "Drop an image onto the frame or replace this caption with supporting context.";
                    caption.font_family = theme.font_body;
                    caption.font_size = 16;
                    caption.color = theme.fg_muted;
                    caption.justification = 0;
                    caption.vertical_align = 0;
                    slide.items.add (caption);
                    break;
                }
            }

            return slide;
        }
    }
}
