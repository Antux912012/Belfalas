/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Engines.Canvas {

    public class GrabberHandle : Gtk.Widget {
        public const int HANDLE_SIZE = 10;

        public int handle_id { get; construct; }

        private Gtk.GestureDrag drag_gesture;

        public signal void drag_started (int handle_id);
        public signal void drag_moved (int handle_id, double dx, double dy, bool shift_pressed);
        public signal void drag_finished (int handle_id, double dx, double dy, bool shift_pressed);

        public GrabberHandle (int handle_id) {
            Object (handle_id: handle_id.clamp (1, 8));
        }

        construct {
            set_size_request (HANDLE_SIZE, HANDLE_SIZE);
            set_cursor_from_name (cursor_for_handle (handle_id));

            drag_gesture = new Gtk.GestureDrag ();
            drag_gesture.set_button (Gdk.BUTTON_PRIMARY);
            drag_gesture.drag_begin.connect ((x, y) => {
                drag_gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                drag_started (handle_id);
            });
            drag_gesture.drag_update.connect ((offset_x, offset_y) => {
                bool shift = (drag_gesture.get_current_event_state () & Gdk.ModifierType.SHIFT_MASK) != 0;
                drag_moved (handle_id, offset_x, offset_y, shift);
            });
            drag_gesture.drag_end.connect ((offset_x, offset_y) => {
                bool shift = (drag_gesture.get_current_event_state () & Gdk.ModifierType.SHIFT_MASK) != 0;
                drag_finished (handle_id, offset_x, offset_y, shift);
            });
            add_controller (drag_gesture);
        }

        private static string cursor_for_handle (int id) {
            switch (id) {
                case 1: return "nw-resize";
                case 2: return "n-resize";
                case 3: return "ne-resize";
                case 4: return "e-resize";
                case 5: return "se-resize";
                case 6: return "s-resize";
                case 7: return "sw-resize";
                case 8: return "w-resize";
                default: return "default";
            }
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            var rect = Graphene.Rect () {
                origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                size = Graphene.Size () { width = (float) w, height = (float) h }
            };
            var cr = snapshot.append_cairo (rect);
            double cx = w / 2.0;
            double cy = h / 2.0;
            double r = Math.fmin (w, h) / 2.0 - 1.0;

            cr.arc (cx, cy, r, 0.0, 2.0 * Math.PI);
            cr.set_source_rgba (1.0, 1.0, 1.0, 1.0);
            cr.fill_preserve ();
            cr.set_source_rgba (0.208, 0.518, 0.894, 1.0); // #3584E4
            cr.set_line_width (1.5);
            cr.stroke ();
        }
    }
}
