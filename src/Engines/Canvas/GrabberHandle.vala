/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Engines.Canvas {

    public class GrabberHandle : Gtk.Widget {
        public const int HANDLE_SIZE = 10;
        public const int ROTATE_HANDLE_ID = 9;

        public int handle_id { get; construct; }
        public double drag_start_local_x { get; private set; default = 0.0; }
        public double drag_start_local_y { get; private set; default = 0.0; }

        private Gtk.GestureDrag drag_gesture;

        public signal void drag_started (int handle_id);
        public signal void drag_moved (int handle_id, double dx, double dy, bool shift_pressed);
        public signal void drag_finished (int handle_id, double dx, double dy, bool shift_pressed);

        public GrabberHandle (int handle_id) {
            Object (handle_id: handle_id.clamp (1, ROTATE_HANDLE_ID));
        }

        construct {
            int size = (handle_id == ROTATE_HANDLE_ID) ? (HANDLE_SIZE + 2) : HANDLE_SIZE;
            set_size_request (size, size);
            set_cursor_from_name (cursor_for_handle (handle_id));

            drag_gesture = new Gtk.GestureDrag ();
            drag_gesture.set_button (Gdk.BUTTON_PRIMARY);
            drag_gesture.drag_begin.connect ((x, y) => {
                drag_gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                drag_start_local_x = x;
                drag_start_local_y = y;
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
                case ROTATE_HANDLE_ID: return "grab";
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

            var white = Gdk.RGBA () { red = 1.0f, green = 1.0f, blue = 1.0f, alpha = 1.0f };
            var accent = Gdk.RGBA () { red = 0.208f, green = 0.518f, blue = 0.894f, alpha = 1.0f };

            if (handle_id == ROTATE_HANDLE_ID) {
                float radius = (float) Math.fmin (w, h) / 2.0f;
                var rrect = Gsk.RoundedRect ().init_from_rect (rect, radius);
                snapshot.push_rounded_clip (rrect);
                snapshot.append_color (white, rect);
                snapshot.pop ();
                snapshot.append_border (
                    rrect,
                    { 1.5f, 1.5f, 1.5f, 1.5f },
                    { accent, accent, accent, accent }
                );

                float dot_r = 2.0f;
                var dot_rect = Graphene.Rect () {
                    origin = Graphene.Point () { x = (float) w * 0.5f - dot_r, y = (float) h * 0.5f - dot_r },
                    size = Graphene.Size () { width = dot_r * 2.0f, height = dot_r * 2.0f }
                };
                var dot_rrect = Gsk.RoundedRect ().init_from_rect (dot_rect, dot_r);
                snapshot.push_rounded_clip (dot_rrect);
                snapshot.append_color (accent, dot_rect);
                snapshot.pop ();
            } else {
                var rrect = Gsk.RoundedRect ().init_from_rect (rect, 2.0f);
                snapshot.push_rounded_clip (rrect);
                snapshot.append_color (white, rect);
                snapshot.pop ();
                snapshot.append_border (
                    rrect,
                    { 1.5f, 1.5f, 1.5f, 1.5f },
                    { accent, accent, accent, accent }
                );
            }
        }
    }
}
