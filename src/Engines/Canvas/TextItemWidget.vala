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
            edit_view.buffer.text = item.text;

            switch (item.justification) {
                case 1: edit_view.set_justification (Gtk.Justification.CENTER); break;
                case 2: edit_view.set_justification (Gtk.Justification.RIGHT); break;
                case 3: edit_view.set_justification (Gtk.Justification.FILL); break;
                default: edit_view.set_justification (Gtk.Justification.LEFT); break;
            }

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                if (keyval == Gdk.Key.Escape) {
                    commit_edit (false);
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
            if (editing) {
                editing = false;
                if (edit_view != null) {
                    string new_text = edit_view.buffer.text;
                    if (new_text != original_text) {
                        item.text = new_text;
                    }
                }
            }
            if (edit_scroller != null) {
                edit_scroller.unparent ();
                edit_scroller = null;
            }
            edit_view = null;
            base.dispose ();
        }
    }
}
