/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

    public class ItemTextCommand : UndoableCommand {
        private CanvasItemModel item;
        private string old_text;
        private string new_text;

        public ItemTextCommand (CanvasItemModel item, string old_text, string new_text) {
            base ("Edit Text");
            this.item = item;
            this.old_text = old_text;
            this.new_text = new_text;
        }

        public override void execute () {
            item.text = new_text;
        }

        public override void undo () {
            item.text = old_text;
        }
    }

    public class TextItemWidget : CanvasItemWidget {
        private Gtk.ScrolledWindow? edit_scroller = null;
        private Gtk.TextView? edit_view = null;
        private Gtk.CssProvider? edit_css = null;
        private bool editing = false;
        private string original_text = "";

        public signal void text_committed (CanvasItemModel item, string old_text, string new_text);

        public TextItemWidget (CanvasItemModel item) {
            base (item);

            var click = new Gtk.GestureClick ();
            click.set_button (Gdk.BUTTON_PRIMARY);
            click.pressed.connect ((n_press, x, y) => {
                if (n_press == 2 && !editing) {
                    begin_edit ();
                }
            });
            add_controller (click);
        }

        public void begin_edit () {
            if (editing) return;
            editing = true;
            original_text = item.text;

            edit_view = new Gtk.TextView ();
            edit_view.set_wrap_mode (Gtk.WrapMode.WORD_CHAR);
            edit_view.add_css_class ("belfalas-text-edit");
            edit_view.buffer.text = item.text;
            apply_edit_style ();

            switch (item.justification) {
                case 1: edit_view.set_justification (Gtk.Justification.CENTER); break;
                case 2: edit_view.set_justification (Gtk.Justification.RIGHT); break;
                case 3: edit_view.set_justification (Gtk.Justification.FILL); break;
                default: edit_view.set_justification (Gtk.Justification.LEFT); break;
            }

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                if (keyval == Gdk.Key.Escape) {
                    commit_edit (true);
                    return true;
                }
                if ((keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter)
                    && (state & Gdk.ModifierType.CONTROL_MASK) != 0) {
                    commit_edit (true);
                    return true;
                }
                return false;
            });
            edit_view.add_controller (key_ctrl);

            var focus_ctrl = new Gtk.EventControllerFocus ();
            focus_ctrl.leave.connect (() => {
                if (editing) {
                    commit_edit (true);
                }
            });
            edit_view.add_controller (focus_ctrl);

            edit_scroller = new Gtk.ScrolledWindow ();
            edit_scroller.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            edit_scroller.set_child (edit_view);
            edit_scroller.set_parent (this);

            queue_resize ();
            queue_draw ();
            edit_view.grab_focus ();
        }

        public void commit_edit (bool save) {
            if (!editing) return;
            editing = false;

            string new_text = (edit_view != null) ? edit_view.buffer.text : original_text;
            cleanup_edit_css ();
            if (edit_scroller != null) {
                edit_scroller.unparent ();
                edit_scroller = null;
            }
            edit_view = null;

            if (save && new_text != original_text) {
                item.text = new_text;
                text_committed (item, original_text, new_text);
            }
            queue_draw ();
        }

        private void apply_edit_style () {
            cleanup_edit_css ();

            double font_px = Math.fmax (1.0, 5.3 * scale * (double) item.font_size);
            string fam = (item.font_family.length > 0) ? item.font_family.replace ("\"", "\\\"") : "Adwaita Sans";

            string low = item.font_style.down ();
            int weight = 400;
            if (low.contains ("black") || low.contains ("heavy")) {
                weight = 900;
            } else if (low.contains ("extrabold") || low.contains ("ultrabold")) {
                weight = 800;
            } else if (low.contains ("semibold") || low.contains ("demibold")) {
                weight = 600;
            } else if (low.contains ("bold")) {
                weight = 700;
            } else if (low.contains ("medium")) {
                weight = 500;
            } else if (low.contains ("extralight") || low.contains ("ultralight")) {
                weight = 200;
            } else if (low.contains ("light")) {
                weight = 300;
            } else if (low.contains ("thin")) {
                weight = 100;
            }

            string css_style = "normal";
            if (low.contains ("italic")) {
                css_style = "italic";
            } else if (low.contains ("oblique")) {
                css_style = "oblique";
            }

            Gdk.RGBA rgba;
            if (!Utils.parse_rgba (item.color, out rgba)) {
                Utils.parse_rgba ("#FFFFFF", out rgba);
            }
            string color_css = rgba.to_string ();

            char[] px_buf = new char[double.DTOSTR_BUF_SIZE];
            unowned string px_str = font_px.format (px_buf, "%.1f");

            string css = "textview.belfalas-text-edit { font-family: \"%s\"; font-size: %spx; font-weight: %d; font-style: %s; color: %s; background-color: transparent; } textview.belfalas-text-edit text { color: %s; background-color: transparent; }".printf (
                fam, px_str, weight, css_style, color_css, color_css
            );

            edit_css = new Gtk.CssProvider ();
            edit_css.load_from_string (css);
            var display = Gdk.Display.get_default ();
            if (display != null) {
                Gtk.StyleContext.add_provider_for_display (
                    display,
                    edit_css,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
                );
            }
        }

        private void cleanup_edit_css () {
            if (edit_css != null) {
                var display = Gdk.Display.get_default ();
                if (display != null) {
                    Gtk.StyleContext.remove_provider_for_display (display, edit_css);
                }
                edit_css = null;
            }
        }

        protected override bool is_editing () {
            return editing;
        }

        protected override void allocate_extra_children (int width, int height, int baseline) {
            if (edit_scroller != null && edit_scroller.visible) {
                int min_w, nat_w, min_h, nat_h;
                edit_scroller.measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
                edit_scroller.measure (Gtk.Orientation.VERTICAL, width, out min_h, out nat_h, null, null);
                edit_scroller.allocate (width, height, baseline, null);
            }
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            if (editing) return;
            CanvasRenderer.draw_text_item (cr, item, 0.0, 0.0, (double) width, (double) height, scale);
        }

        public override void dispose () {
            if (editing && edit_view != null) {
                item.text = edit_view.buffer.text;
                editing = false;
            }
            cleanup_edit_css ();
            if (edit_scroller != null) {
                edit_scroller.unparent ();
                edit_scroller = null;
            }
            edit_view = null;
            base.dispose ();
        }
    }
}
