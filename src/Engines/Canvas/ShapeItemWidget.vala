/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Engines.Canvas {

    public class ShapeItemWidget : CanvasItemWidget {
        public ShapeItemWidget (CanvasItemModel item) {
            base (item);
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            CanvasRenderer.draw_shape_item (cr, item, 0.0, 0.0, (double) width, (double) height, scale);
        }
    }
}
