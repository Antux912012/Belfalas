/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Engines.Canvas {

    public class ShapeItemWidget : CanvasItemWidget {
        public ShapeItemWidget (CanvasItemModel item) {
            base (item);
        }

        protected override void snapshot_content (Gtk.Snapshot snapshot, int width, int height) {
            GskSlidePainter.draw_shape (snapshot, item, 0.0, 0.0, (double) width, (double) height, scale);
        }
    }
}
