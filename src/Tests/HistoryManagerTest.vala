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

    Test.add_func ("/history/slide-command-bounds-safety", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        var s0 = new SlideModel ();
        pres.slides.add (s0);

        // Out-of-bounds RemoveSlideCommand must not crash
        var bad_neg = new RemoveSlideCommand (pres, -1);
        bad_neg.execute ();
        bad_neg.undo ();
        assert (pres.slides.size == 1);

        var bad_high = new RemoveSlideCommand (pres, 99);
        bad_high.execute ();
        bad_high.undo ();
        assert (pres.slides.size == 1);

        // Out-of-bounds AddSlideCommand clamps safely
        var s1 = new SlideModel ();
        var add_cmd = new AddSlideCommand (pres, s1, 999);
        add_cmd.execute ();
        assert (pres.slides.size == 2);
        assert (pres.slides[1] == s1);
        add_cmd.undo ();
        assert (pres.slides.size == 1);
        assert (pres.slides[0] == s0);

        // RemoveSlideCommand tracks slide reference even if indices shift
        pres.slides.add (s1);
        var rem_s1 = new RemoveSlideCommand (pres, 1);
        pres.slides.insert (0, new SlideModel ()); // s1 is now at index 2
        rem_s1.execute ();
        assert (pres.slides.size == 2);
        assert (!pres.slides.contains (s1));
        rem_s1.undo ();
        assert (pres.slides.size == 3);
        assert (pres.slides.contains (s1));
    });

    return Test.run ();
}
