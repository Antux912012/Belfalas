/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/history/undo-redo-and-batch", () => {
        var history = new HistoryManager ();
        var slide = new SlideModel ();
        var item = new CanvasItemModel (CanvasItemType.TEXT);
        item.x = 100.0;
        item.y = 200.0;
        item.width = 300.0;
        item.height = 120.0;
        slide.items.add (item);

        history.push_and_execute (new MoveResizeCommand (item, 100, 200, 300, 120, 250, 350, 400, 150));
        assert (history.can_undo);
        assert (!history.can_redo);
        assert (Math.fabs (item.x - 250.0) < 0.01);

        history.undo ();
        assert (!history.can_undo);
        assert (history.can_redo);
        assert (Math.fabs (item.x - 100.0) < 0.01);

        history.redo ();
        assert (Math.fabs (item.x - 250.0) < 0.01);
    });

    Test.add_func ("/history/max-depth-100", () => {
        var history = new HistoryManager ();
        var slide = new SlideModel ();
        for (int i = 0; i < 120; i++) {
            history.push_and_execute (new SlideBgCommand (slide, "#%06X".printf (i)));
        }

        int undo_count = 0;
        while (history.can_undo) {
            history.undo ();
            undo_count++;
        }
        assert (undo_count == HistoryManager.MAX_DEPTH);
    });

    return Test.run ();
}
