/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;
using Belfalas.Engines.Canvas;

namespace Belfalas.Widgets {

    public class SlideSidebar : Gtk.Box {
        public signal void slide_selected (int index);
        public signal void add_slide_requested (SlideLayoutKind layout);
        public signal void layout_preset_requested (SlideLayoutKind layout);
        public signal void master_view_toggled (bool active);
        public signal void move_slide_requested (int from_index, int to_index);
        public signal void duplicate_slide_requested (int index);
        public signal void delete_slide_requested (int index);

        public Gtk.ToggleButton master_toggle_btn { get; private set; }

        private Gtk.ListBox list_box;
        private Gtk.Label count_lbl;
        private Gtk.MenuButton add_btn;
        private Gtk.PopoverMenu context_menu;
        private GLib.SimpleActionGroup action_group;

        private Presentation? presentation = null;
        private int context_index = -1;
        private bool suppress_selection = false;

        public SlideSidebar () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {
            add_css_class ("belfalas-slide-sidebar");

            var toolbar_view = new Adw.ToolbarView ();
            toolbar_view.vexpand = true;
            toolbar_view.hexpand = true;

            var header = new Adw.HeaderBar () {
                show_start_title_buttons = false,
                show_end_title_buttons = false
            };
            header.add_css_class ("flat");

            var title_lbl = new Gtk.Label ("Slides");
            title_lbl.add_css_class ("heading");
            title_lbl.xalign = 0.0f;
            header.pack_start (title_lbl);

            master_toggle_btn = new Gtk.ToggleButton ();
            master_toggle_btn.icon_name = "view-paged-symbolic";
            master_toggle_btn.tooltip_text = "Toggle Slide Master View";
            master_toggle_btn.add_css_class ("flat");
            master_toggle_btn.toggled.connect (() => {
                master_view_toggled (master_toggle_btn.active);
            });
            header.pack_end (master_toggle_btn);

            count_lbl = new Gtk.Label ("0");
            count_lbl.add_css_class ("caption");
            count_lbl.add_css_class ("numeric");
            count_lbl.add_css_class ("dim-label");
            count_lbl.valign = Gtk.Align.CENTER;
            header.pack_end (count_lbl);

            toolbar_view.add_top_bar (header);

            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;

            list_box = new Gtk.ListBox ();
            list_box.selection_mode = Gtk.SelectionMode.SINGLE;
            list_box.add_css_class ("navigation-sidebar");
            list_box.row_selected.connect ((row) => {
                if (suppress_selection || row == null) return;
                slide_selected (row.get_index ());
            });

            scrolled.child = list_box;
            toolbar_view.set_content (scrolled);

            // Bottom + Add Slide layout popover
            var footer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            footer.margin_top = 6;
            footer.margin_bottom = 8;
            footer.margin_start = 10;
            footer.margin_end = 10;

            add_btn = new Gtk.MenuButton ();
            add_btn.add_css_class ("belfalas-sidebar-add-btn");
            add_btn.hexpand = true;
            var btn_content = new Adw.ButtonContent ();
            btn_content.icon_name = "list-add-symbolic";
            btn_content.label = "Add Slide";
            add_btn.child = btn_content;
            add_btn.direction = Gtk.ArrowType.UP;

            var layout_popover = new Gtk.Popover ();
            var layout_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            layout_box.margin_top = 8;
            layout_box.margin_bottom = 8;
            layout_box.margin_start = 8;
            layout_box.margin_end = 8;

            foreach (var kind in SlideLayoutKind.all ()) {
                var item_btn = new Gtk.Button.with_label (kind.display_name ());
                item_btn.add_css_class ("flat");
                item_btn.add_css_class ("belfalas-layout-choice");
                var lbl = item_btn.child as Gtk.Label;
                if (lbl != null) lbl.xalign = 0.0f;
                SlideLayoutKind k = kind;
                item_btn.clicked.connect (() => {
                    layout_popover.popdown ();
                    add_slide_requested (k);
                    layout_preset_requested (k);
                });
                layout_box.append (item_btn);
            }
            layout_popover.child = layout_box;
            add_btn.popover = layout_popover;

            footer.append (add_btn);
            toolbar_view.add_bottom_bar (footer);
            append (toolbar_view);

            // Context menu actions
            action_group = new GLib.SimpleActionGroup ();

            var act_up = new GLib.SimpleAction ("move-up", null);
            act_up.activate.connect (() => {
                if (context_index > 0) {
                    move_slide_requested (context_index, context_index - 1);
                }
            });
            action_group.add_action (act_up);

            var act_down = new GLib.SimpleAction ("move-down", null);
            act_down.activate.connect (() => {
                if (presentation != null && context_index >= 0 && context_index < presentation.slides.size - 1) {
                    move_slide_requested (context_index, context_index + 1);
                }
            });
            action_group.add_action (act_down);

            var act_dup = new GLib.SimpleAction ("duplicate", null);
            act_dup.activate.connect (() => {
                if (context_index >= 0) {
                    duplicate_slide_requested (context_index);
                }
            });
            action_group.add_action (act_dup);

            var act_del = new GLib.SimpleAction ("delete", null);
            act_del.activate.connect (() => {
                if (presentation != null && presentation.slides.size > 1 && context_index >= 0) {
                    delete_slide_requested (context_index);
                }
            });
            action_group.add_action (act_del);

            insert_action_group ("slide", action_group);

            var menu_model = new GLib.Menu ();
            menu_model.append ("Move Up", "slide.move-up");
            menu_model.append ("Move Down", "slide.move-down");
            menu_model.append ("Duplicate", "slide.duplicate");
            menu_model.append ("Delete", "slide.delete");

            context_menu = new Gtk.PopoverMenu.from_model (menu_model);
            context_menu.set_parent (this);
            context_menu.has_arrow = true;
        }

        public override void dispose () {
            if (context_menu != null) {
                context_menu.unparent ();
                context_menu = null;
            }
            base.dispose ();
        }

        public void set_presentation (Presentation? pres) {
            this.presentation = pres;
            refresh ();
        }

        public void refresh () {
            suppress_selection = true;
            list_box.remove_all ();

            if (presentation == null) {
                count_lbl.label = "0";
                suppress_selection = false;
                return;
            }

            count_lbl.label = "%d".printf (presentation.slides.size);

            for (int i = 0; i < presentation.slides.size; i++) {
                var slide = presentation.slides[i];
                var row = build_slide_row (i, slide);
                list_box.append (row);
            }

            int idx = presentation.current_slide_index;
            if (idx >= 0 && idx < presentation.slides.size) {
                var row = list_box.get_row_at_index (idx);
                if (row != null) list_box.select_row (row);
            }
            suppress_selection = false;
        }

        public void select_slide (int index) {
            suppress_selection = true;
            var row = list_box.get_row_at_index (index);
            if (row != null) {
                list_box.select_row (row);
            }
            suppress_selection = false;
        }

        private Gtk.ListBoxRow build_slide_row (int idx, SlideModel slide) {
            var row = new Gtk.ListBoxRow ();
            row.add_css_class ("belfalas-slide-row");

            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            box.margin_top = 8;
            box.margin_bottom = 8;
            box.margin_start = 8;
            box.margin_end = 8;

            var num_lbl = new Gtk.Label ("%d".printf (idx + 1));
            num_lbl.add_css_class ("caption");
            num_lbl.add_css_class ("numeric");
            num_lbl.add_css_class ("dim-label");
            num_lbl.width_chars = 2;
            num_lbl.xalign = 1.0f;
            num_lbl.valign = Gtk.Align.START;
            num_lbl.margin_top = 2;
            box.append (num_lbl);

            AspectRatio ar = (presentation != null) ? presentation.aspect_ratio : AspectRatio.RATIO_16_9;
            var aspect_frame = new Gtk.AspectFrame (0.5f, 0.5f, (float) ar.to_double (), false);
            aspect_frame.hexpand = true;

            var thumb = new Gtk.DrawingArea ();
            thumb.add_css_class ("belfalas-slide-thumb");
            thumb.overflow = Gtk.Overflow.HIDDEN;
            thumb.hexpand = true;
            thumb.vexpand = true;
            SlideModel s_ref = slide;
            thumb.set_draw_func ((area, cr, w, h) => {
                draw_slide_thumbnail (cr, w, h, s_ref, ar);
            });
            aspect_frame.child = thumb;
            box.append (aspect_frame);

            row.child = box;

            var gesture = new Gtk.GestureClick ();
            gesture.button = Gdk.BUTTON_SECONDARY;
            gesture.pressed.connect ((n_press, x, y) => {
                context_index = row.get_index ();
                update_context_actions (context_index);
                Graphene.Point pt = Graphene.Point () { x = (float) x, y = (float) y };
                Graphene.Point out_pt;
                row.compute_point (this, pt, out out_pt);
                Gdk.Rectangle rect = { (int) out_pt.x, (int) out_pt.y, 1, 1 };
                context_menu.set_pointing_to (rect);
                context_menu.popup ();
            });
            row.add_controller (gesture);

            return row;
        }

        private void update_context_actions (int idx) {
            int count = (presentation != null) ? presentation.slides.size : 0;
            ((GLib.SimpleAction) action_group.lookup_action ("move-up")).set_enabled (idx > 0);
            ((GLib.SimpleAction) action_group.lookup_action ("move-down")).set_enabled (idx >= 0 && idx < count - 1);
            ((GLib.SimpleAction) action_group.lookup_action ("duplicate")).set_enabled (idx >= 0 && idx < count);
            ((GLib.SimpleAction) action_group.lookup_action ("delete")).set_enabled (count > 1 && idx >= 0);
        }

        private void draw_slide_thumbnail (Cairo.Context cr, int w, int h, SlideModel slide, AspectRatio ar) {
            CanvasRenderer.draw_background (cr, slide, 0.0, 0.0, (double) w, (double) h);

            double vw = ar.virtual_width ();
            double vh = ar.virtual_height ();
            double min_x = ar.min_x ();
            double scale = Math.fmin ((double) w / vw, (double) h / vh);
            AssetStore? assets = (presentation != null) ? presentation.assets : null;

            foreach (var item in slide.items) {
                double ix = ((item.x - min_x) / vw) * w;
                double iy = (item.y / vh) * h;
                double iw = Math.fmax (2.0, (item.width / vw) * w);
                double ih = Math.fmax (2.0, (item.height / vh) * h);

                if (item.item_type == CanvasItemType.SHAPE) {
                    CanvasRenderer.draw_shape_item (cr, item, ix, iy, iw, ih, scale);
                } else if (item.item_type == CanvasItemType.TEXT) {
                    Gdk.RGBA tc;
                    if (!Utils.parse_rgba (item.color, out tc)) tc = { 1.0f, 1.0f, 1.0f, 0.7f };
                    tc.alpha = 0.65f;
                    Gdk.cairo_set_source_rgba (cr, tc);
                    cr.rectangle (ix, iy, iw, Math.fmax (2.0, ih * 0.25));
                    cr.fill ();
                } else if (item.item_type == CanvasItemType.IMAGE) {
                    AssetEntry? entry = (assets != null && item.asset_id.length > 0)
                        ? (assets.get_by_id (item.asset_id) ?? assets.get_by_filename (item.asset_id))
                        : null;
                    if (entry != null) {
                        CanvasRenderer.draw_image_item (cr, item, assets, ix, iy, iw, ih, scale);
                    } else {
                        cr.set_source_rgba (0.5, 0.55, 0.6, 0.5);
                        cr.rectangle (ix, iy, iw, ih);
                        cr.fill ();
                    }
                }
            }
        }
    }
}
