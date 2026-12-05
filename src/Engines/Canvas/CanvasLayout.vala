/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Engines.Canvas {

    public class CanvasLayout : Gtk.LayoutManager {
        public double scale { get; private set; default = 1.0; }
        public double origin_x { get; private set; default = 0.0; }
        public double origin_y { get; private set; default = 0.0; }
        public AspectRatio aspect_ratio { get; set; default = AspectRatio.RATIO_16_9; }

        public void compute_metrics (int alloc_w, int alloc_h) {
            double w = Math.fmax (1.0, (double) alloc_w);
            double h = Math.fmax (1.0, (double) alloc_h);
            scale = Math.fmin (w / aspect_ratio.virtual_width (), h / 1500.0) * 0.984;
            origin_x = (((double) alloc_w - 1500.0 * scale) / 2.0) + 0.5;
            origin_y = (((double) alloc_h - 1500.0 * scale) / 2.0) + 0.5;
        }

        public void virtual_to_widget (double vx, double vy, out double wx, out double wy) {
            wx = origin_x + vx * scale;
            wy = origin_y + vy * scale;
        }

        public void widget_to_virtual (double wx, double wy, out double vx, out double vy) {
            double s = (scale > 0.0001) ? scale : 0.0001;
            vx = (wx - origin_x) / s;
            vy = (wy - origin_y) / s;
        }

        public void get_slide_rect (int alloc_w, int alloc_h, out double x, out double y, out double w, out double h) {
            compute_metrics (alloc_w, alloc_h);
            x = origin_x + aspect_ratio.min_x () * scale;
            y = origin_y;
            w = aspect_ratio.virtual_width () * scale;
            h = aspect_ratio.virtual_height () * scale;
        }

        protected override Gtk.SizeRequestMode get_request_mode (Gtk.Widget widget) {
            return Gtk.SizeRequestMode.CONSTANT_SIZE;
        }

        protected override void measure (
            Gtk.Widget widget,
            Gtk.Orientation orientation,
            int for_size,
            out int minimum,
            out int natural,
            out int minimum_baseline,
            out int natural_baseline
        ) {
            minimum = (orientation == Gtk.Orientation.HORIZONTAL) ? 320 : 180;
            natural = (orientation == Gtk.Orientation.HORIZONTAL) ? 960 : 540;
            minimum_baseline = -1;
            natural_baseline = -1;
        }

        protected override void allocate (Gtk.Widget widget, int width, int height, int baseline) {
            compute_metrics (width, height);

            unowned Gtk.Widget? child = widget.get_first_child ();
            while (child != null) {
                if (child.should_layout ()) {
                    if (child is CanvasItemWidget) {
                        var item_widget = (CanvasItemWidget) child;
                        item_widget.scale = scale;
                        var item = item_widget.item;
                        float cx = (float) Math.round (origin_x + item.x * scale);
                        float cy = (float) Math.round (origin_y + item.y * scale);
                        int cw = (int) Math.fmax (1.0, Math.round (item.width * scale));
                        int ch = (int) Math.fmax (1.0, Math.round (item.height * scale));
                        int min_w, nat_w, min_h, nat_h;
                        child.measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
                        child.measure (Gtk.Orientation.VERTICAL, cw, out min_h, out nat_h, null, null);

                        var transform = new Gsk.Transform ().translate (Graphene.Point () { x = cx, y = cy });
                        if (Math.fabs (item.rotation_deg) > 0.01) {
                            float half_w = (float) cw * 0.5f;
                            float half_h = (float) ch * 0.5f;
                            transform = transform.translate (Graphene.Point () { x = half_w, y = half_h });
                            transform = transform.rotate ((float) item.rotation_deg);
                            transform = transform.translate (Graphene.Point () { x = -half_w, y = -half_h });
                        }
                        child.allocate (cw, ch, -1, transform);
                    } else {
                        int min_w, nat_w, min_h, nat_h;
                        child.measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
                        child.measure (Gtk.Orientation.VERTICAL, width, out min_h, out nat_h, null, null);
                        child.allocate (width, height, baseline, null);
                    }
                }
                child = child.get_next_sibling ();
            }
        }
    }
}
