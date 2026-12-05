/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;
using Belfalas.Engines.Canvas;

namespace Belfalas.Widgets {

    /**
     * Multi-slide Grid / Slide Sorter View (Keynote Light Table / PowerPoint Slide Sorter).
     */
    public class SlideSorterView : Gtk.Box {
        public signal void slide_activated (int index);
        public signal void move_slide_requested (int from_idx, int to_idx);
        public signal void duplicate_slides_requested (Gee.ArrayList<int> indices);
        public signal void delete_slides_requested (Gee.ArrayList<int> indices);
        public signal void assign_transition_requested (Gee.ArrayList<int> indices, SlideTransition transition);
        public signal void close_requested ();

        private Gtk.FlowBox flow_box;
        private Gtk.DropDown transition_dropdown;
        private Gtk.Button dup_btn;
        private Gtk.Button del_btn;
        private Gtk.Button apply_trans_btn;
        private Gtk.Label selection_label;

        private Presentation? presentation = null;
        private SlideTextureCache? texture_cache = null;
        private SlideTransition[] transition_values = {
            SlideTransition.NONE,
            SlideTransition.CROSSFADE,
            SlideTransition.MAGIC_MOVE,
            SlideTransition.CUBE_ROTATE,
            SlideTransition.SLIDE_LEFT,
            SlideTransition.SLIDE_RIGHT,
            SlideTransition.SLIDE_UP,
            SlideTransition.SLIDE_DOWN,
            SlideTransition.ZOOM_IN
        };

        public SlideSorterView () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {
            hexpand = true;
            vexpand = true;

            var toolbar_view = new Adw.ToolbarView ();
            toolbar_view.hexpand = true;
            toolbar_view.vexpand = true;

            var top_bar = new Adw.HeaderBar ();
            top_bar.show_start_title_buttons = false;
            top_bar.show_end_title_buttons = false;
            top_bar.add_css_class ("flat");

            var title_lbl = new Gtk.Label ("Slide Sorter");
            title_lbl.add_css_class ("title-4");
            top_bar.pack_start (title_lbl);

            selection_label = new Gtk.Label ("0 selected");
            selection_label.add_css_class ("dim-label");
            selection_label.add_css_class ("caption");
            selection_label.margin_start = 8;
            top_bar.pack_start (selection_label);

            dup_btn = new Gtk.Button.with_label ("Duplicate");
            dup_btn.icon_name = "edit-copy-symbolic";
            dup_btn.tooltip_text = "Duplicate selected slides";
            dup_btn.sensitive = false;
            dup_btn.clicked.connect (() => {
                var sel = get_selected_indices ();
                if (sel.size > 0) duplicate_slides_requested (sel);
            });
            top_bar.pack_end (dup_btn);

            del_btn = new Gtk.Button.with_label ("Delete");
            del_btn.icon_name = "user-trash-symbolic";
            del_btn.add_css_class ("destructive-action");
            del_btn.tooltip_text = "Delete selected slides";
            del_btn.sensitive = false;
            del_btn.clicked.connect (() => {
                var sel = get_selected_indices ();
                if (sel.size > 0) delete_slides_requested (sel);
            });
            top_bar.pack_end (del_btn);

            var trans_names = new string[transition_values.length];
            for (int i = 0; i < transition_values.length; i++) {
                trans_names[i] = transition_values[i].label ();
            }
            transition_dropdown = new Gtk.DropDown (new Gtk.StringList (trans_names), null);
            transition_dropdown.tooltip_text = "Transition to assign to selected slides";

            apply_trans_btn = new Gtk.Button.with_label ("Apply Transition");
            apply_trans_btn.sensitive = false;
            apply_trans_btn.clicked.connect (() => {
                var sel = get_selected_indices ();
                uint idx = transition_dropdown.selected;
                if (sel.size > 0 && idx < transition_values.length) {
                    assign_transition_requested (sel, transition_values[idx]);
                }
            });

            var trans_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            trans_box.append (transition_dropdown);
            trans_box.append (apply_trans_btn);
            top_bar.set_title_widget (trans_box);

            var close_btn = new Gtk.Button.from_icon_name ("view-restore-symbolic");
            close_btn.tooltip_text = "Return to Slide Editor";
            close_btn.clicked.connect (() => close_requested ());
            top_bar.pack_end (close_btn);

            toolbar_view.add_top_bar (top_bar);

            var scroller = new Gtk.ScrolledWindow ();
            scroller.hexpand = true;
            scroller.vexpand = true;
            scroller.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);

            flow_box = new Gtk.FlowBox ();
            flow_box.selection_mode = Gtk.SelectionMode.MULTIPLE;
            flow_box.homogeneous = true;
            flow_box.column_spacing = 16;
            flow_box.row_spacing = 16;
            flow_box.min_children_per_line = 2;
            flow_box.max_children_per_line = 6;
            flow_box.margin_start = 20;
            flow_box.margin_end = 20;
            flow_box.margin_top = 16;
            flow_box.margin_bottom = 24;
            flow_box.valign = Gtk.Align.START;
            flow_box.selected_children_changed.connect (update_selection_state);
            flow_box.child_activated.connect ((child) => {
                int idx = child.get_index ();
                if (idx >= 0) slide_activated (idx);
            });

            scroller.child = flow_box;
            toolbar_view.content = scroller;
            append (toolbar_view);
        }

        public void set_presentation (Presentation? pres, SlideTextureCache? cache = null) {
            this.presentation = pres;
            this.texture_cache = cache;
            refresh ();
        }

        public void refresh () {
            Gtk.Widget? ch;
            while ((ch = flow_box.get_first_child ()) != null) {
                flow_box.remove (ch);
            }
            update_selection_state ();
            if (presentation == null) return;

            if (presentation.engine == EngineKind.CANVAS) {
                for (int i = 0; i < presentation.slides.size; i++) {
                    flow_box.append (build_canvas_card (i, presentation.slides[i]));
                }
            } else if (presentation.engine == EngineKind.WEB_MARKDOWN && presentation.web_deck != null) {
                var web_slides = MarkdownRenderer.split_slides (presentation.web_deck.markdown_source);
                for (int i = 0; i < web_slides.size; i++) {
                    flow_box.append (build_source_card (i, "Markdown Slide %d".printf (i + 1), web_slides[i]));
                }
            } else if (presentation.engine == EngineKind.LATEX_BEAMER && presentation.beamer_deck != null) {
                int count = estimate_beamer_pages (presentation.beamer_deck);
                for (int i = 0; i < count; i++) {
                    flow_box.append (build_beamer_card (i, presentation.beamer_deck));
                }
            }
        }

        private Gtk.Widget build_canvas_card (int idx, SlideModel slide) {
            var card = create_card_shell (idx, slide.transition.label ());

            const int THUMB_W = 240;
            int thumb_h = (int) Math.round (THUMB_W / presentation.aspect_ratio.to_double ());
            Gdk.Texture? tex = (texture_cache != null)
                ? texture_cache.get_or_render (presentation, slide, THUMB_W, thumb_h, int.MAX, this)
                : CanvasRenderer.render_to_texture (slide, presentation.assets, presentation.aspect_ratio, THUMB_W, thumb_h, int.MAX, presentation, idx);

            var pic = new Gtk.Picture.for_paintable (tex);
            pic.can_shrink = true;
            pic.content_fit = Gtk.ContentFit.CONTAIN;
            pic.set_size_request (THUMB_W, thumb_h);
            card.prepend (pic);

            attach_dnd (card, idx);
            return card;
        }

        private Gtk.Widget build_source_card (int idx, string heading, string markdown_snippet) {
            var card = create_card_shell (idx, "Web");
            string preview = markdown_snippet.strip ();
            if (preview.length > 140) preview = preview.substring (0, 140) + "…";
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            box.set_size_request (240, 135);
            box.margin_start = 10;
            box.margin_end = 10;
            box.margin_top = 10;
            box.margin_bottom = 10;
            var h = new Gtk.Label (heading);
            h.add_css_class ("heading");
            h.halign = Gtk.Align.START;
            var body = new Gtk.Label (preview);
            body.wrap = true;
            body.xalign = 0;
            body.yalign = 0;
            body.add_css_class ("caption");
            body.add_css_class ("dim-label");
            box.append (h);
            box.append (body);
            card.prepend (box);
            return card;
        }

        private Gtk.Widget build_beamer_card (int idx, BeamerDeckModel deck) {
            var card = create_card_shell (idx, "Beamer");
            var frame_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            frame_box.set_size_request (240, 135);

            bool rendered = false;
            if (deck.cached_pdf_bytes != null) {
                try {
                    var doc = new Poppler.Document.from_bytes (deck.cached_pdf_bytes, null);
                    if (idx < doc.get_n_pages ()) {
                        var page = doc.get_page (idx);
                        double pw, ph;
                        page.get_size (out pw, out ph);
                        double scale = 240.0 / Math.fmax (1.0, pw);
                        int w = (int) Math.ceil (pw * scale);
                        int h = (int) Math.ceil (ph * scale);
                        var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
                        var cr = new Cairo.Context (surf);
                        cr.set_source_rgb (1, 1, 1);
                        cr.paint ();
                        cr.scale (scale, scale);
                        page.render (cr);
                        var bytes = new GLib.Bytes.take (surf.get_data ());
                        var tex = new Gdk.MemoryTexture (w, h, Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED, bytes, (size_t) surf.get_stride ());
                        var pic = new Gtk.Picture.for_paintable (tex);
                        pic.can_shrink = true;
                        pic.content_fit = Gtk.ContentFit.CONTAIN;
                        pic.set_size_request (240, 135);
                        frame_box.append (pic);
                        rendered = true;
                    }
                } catch (GLib.Error ignore) {}
            }
            if (!rendered) {
                var lbl = new Gtk.Label ("Frame %d".printf (idx + 1));
                lbl.vexpand = true;
                lbl.add_css_class ("title-4");
                frame_box.append (lbl);
            }
            card.prepend (frame_box);
            return card;
        }

        private Gtk.Box create_card_shell (int idx, string badge_text) {
            var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            card.add_css_class ("slide-sorter-card");
            card.add_css_class ("card");
            card.margin_top = 4;
            card.margin_bottom = 4;

            var footer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            footer.margin_start = 8;
            footer.margin_end = 8;
            footer.margin_bottom = 6;

            var num_lbl = new Gtk.Label ("%d".printf (idx + 1));
            num_lbl.add_css_class ("numeric");
            num_lbl.add_css_class ("heading");
            footer.append (num_lbl);

            var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            spacer.hexpand = true;
            footer.append (spacer);

            if (badge_text != "None" && badge_text != "") {
                var badge = new Gtk.Label (badge_text);
                badge.add_css_class ("caption");
                badge.add_css_class ("dim-label");
                footer.append (badge);
            }

            card.append (footer);
            return card;
        }

        private void attach_dnd (Gtk.Widget card, int idx) {
            var drag = new Gtk.DragSource ();
            drag.actions = Gdk.DragAction.MOVE;
            drag.prepare.connect ((x, y) => {
                var val = GLib.Value (typeof (int));
                val.set_int (idx);
                return new Gdk.ContentProvider.for_value (val);
            });
            card.add_controller (drag);

            var drop = new Gtk.DropTarget (typeof (int), Gdk.DragAction.MOVE);
            drop.drop.connect ((val, x, y) => {
                int from_idx = val.get_int ();
                if (from_idx != idx) {
                    move_slide_requested (from_idx, idx);
                    return true;
                }
                return false;
            });
            card.add_controller (drop);
        }

        private static int estimate_beamer_pages (BeamerDeckModel deck) {
            if (deck.cached_pdf_bytes != null) {
                try {
                    var doc = new Poppler.Document.from_bytes (deck.cached_pdf_bytes, null);
                    return doc.get_n_pages ();
                } catch (GLib.Error ignore) {}
            }
            string[] parts = deck.tex_source.split ("\\begin{frame}");
            return int.max (1, parts.length - 1);
        }

        public Gee.ArrayList<int> get_selected_indices () {
            var list = new Gee.ArrayList<int> ();
            foreach (var child in flow_box.get_selected_children ()) {
                int idx = child.get_index ();
                if (idx >= 0) list.add (idx);
            }
            list.sort ((a, b) => a - b);
            return list;
        }

        private void update_selection_state () {
            int count = (int) flow_box.get_selected_children ().length ();
            selection_label.label = "%d selected".printf (count);
            bool has_sel = count > 0;
            dup_btn.sensitive = has_sel && presentation != null && presentation.engine == EngineKind.CANVAS;
            del_btn.sensitive = has_sel && presentation != null && presentation.engine == EngineKind.CANVAS && presentation.slides.size > count;
            apply_trans_btn.sensitive = has_sel && presentation != null && presentation.engine == EngineKind.CANVAS;
        }
    }
}
