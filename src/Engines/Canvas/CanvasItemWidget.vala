/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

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
        private double drag_start_x = 0.0;
        private double drag_start_y = 0.0;
        private double drag_start_w = 0.0;
        private double drag_start_h = 0.0;
        private bool is_moving = false;
        private bool is_resizing = false;

        public signal void item_selected (CanvasItemWidget widget);
        public signal void move_started (CanvasItemWidget widget);
        public signal void move_updated (CanvasItemWidget widget, double dx_px, double dy_px);
        public signal void move_finished (CanvasItemWidget widget, double old_x, double old_y, double old_w, double old_h);
        public signal void resize_started (CanvasItemWidget widget, int handle_id);
        public signal void resize_updated (CanvasItemWidget widget, int handle_id, double dx_px, double dy_px, bool shift_pressed);
        public signal void resize_finished (CanvasItemWidget widget, int handle_id, double old_x, double old_y, double old_w, double old_h);

        protected CanvasItemWidget (CanvasItemModel item) {
            Object (item: item);
        }

        construct {
            overflow = Gtk.Overflow.VISIBLE;
            focusable = true;

            handles = new GrabberHandle[8];
            for (int i = 0; i < 8; i++) {
                int hid = i + 1;
                var h = new GrabberHandle (hid);
                h.set_parent (this);
                h.visible = false;
                h.drag_started.connect ((id) => {
                    is_resizing = true;
                    drag_start_x = item.x;
                    drag_start_y = item.y;
                    drag_start_w = item.width;
                    drag_start_h = item.height;
                    resize_started (this, id);
                });
                h.drag_moved.connect ((id, dx, dy, shift) => {
                    resize_updated (this, id, dx, dy, shift);
                });
                h.drag_finished.connect ((id, dx, dy, shift) => {
                    is_resizing = false;
                    resize_finished (this, id, drag_start_x, drag_start_y, drag_start_w, drag_start_h);
                });
                handles[i] = h;
            }

            move_gesture = new Gtk.GestureDrag ();
            move_gesture.set_button (Gdk.BUTTON_PRIMARY);
            move_gesture.set_propagation_phase (Gtk.PropagationPhase.BUBBLE);
            move_gesture.drag_begin.connect ((x, y) => {
                if (is_resizing || is_editing ()) return;
                item_selected (this);
                is_moving = true;
                drag_start_x = item.x;
                drag_start_y = item.y;
                drag_start_w = item.width;
                drag_start_h = item.height;
                move_started (this);
            });
            move_gesture.drag_update.connect ((offset_x, offset_y) => {
                if (!is_moving || is_resizing || is_editing ()) return;
                move_updated (this, offset_x, offset_y);
            });
            move_gesture.drag_end.connect ((offset_x, offset_y) => {
                if (!is_moving) return;
                is_moving = false;
                move_finished (this, drag_start_x, drag_start_y, drag_start_w, drag_start_h);
            });
            add_controller (move_gesture);
        }

        private void update_handles_visibility () {
            for (int i = 0; i < handles.length; i++) {
                if (handles[i] != null) {
                    handles[i].visible = _selected;
                }
            }
        }

        public virtual void invalidate_cache () {
            queue_draw ();
        }

        protected override void size_allocate (int width, int height, int baseline) {
            int hs = GrabberHandle.HANDLE_SIZE;
            float half = (float) hs / 2.0f;
            float fw = (float) width;
            float fh = (float) height;

            float[] hx = {
                -half, fw / 2.0f - half, fw - half, fw - half,
                fw - half, fw / 2.0f - half, -half, -half
            };
            float[] hy = {
                -half, -half, -half, fh / 2.0f - half,
                fh - half, fh - half, fh - half, fh / 2.0f - half
            };

            for (int i = 0; i < handles.length; i++) {
                if (handles[i] != null && handles[i].visible) {
                    int min_w, nat_w, min_h, nat_h;
                    handles[i].measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
                    handles[i].measure (Gtk.Orientation.VERTICAL, hs, out min_h, out nat_h, null, null);
                    var tr = new Gsk.Transform ().translate (Graphene.Point () { x = hx[i], y = hy[i] });
                    handles[i].allocate (hs, hs, -1, tr);
                }
            }

            allocate_extra_children (width, height, baseline);
        }

        protected virtual bool is_editing () {
            return false;
        }

        protected virtual void allocate_extra_children (int width, int height, int baseline) {
        }

        protected abstract void draw_content (Cairo.Context cr, int width, int height);

        protected void snapshot_children (Gtk.Snapshot snapshot) {
            base.snapshot (snapshot);
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w > 0 && h > 0) {
                var rect = Graphene.Rect () {
                    origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                    size = Graphene.Size () { width = (float) w, height = (float) h }
                };
                var cr = snapshot.append_cairo (rect);
                draw_content (cr, w, h);

                if (_selected) {
                    cr.save ();
                    cr.rectangle (0.75, 0.75, (double) w - 1.5, (double) h - 1.5);
                    cr.set_source_rgba (0.208, 0.518, 0.894, 0.9);
                    cr.set_line_width (1.5);
                    cr.stroke ();
                    cr.restore ();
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
}
