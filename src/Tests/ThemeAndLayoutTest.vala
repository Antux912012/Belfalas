/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/themes/all-six-valid-hex", () => {
        var themes = ThemePreset.get_all ();
        assert (themes.size == 6);
        foreach (var t in themes) {
            assert (Utils.is_valid_hex6 (t.bg));
            assert (Utils.is_valid_hex6 (t.surface));
            assert (Utils.is_valid_hex6 (t.fg));
            assert (Utils.is_valid_hex6 (t.fg_muted));
            assert (Utils.is_valid_hex6 (t.accent));
            assert (Utils.is_valid_hex6 (t.accent_fg));
            assert (Utils.is_valid_hex6 (t.code_bg));

            string tex = ThemeProjector.build_beamer_theme_tex (t);
            assert (tex.contains ("\\definecolor{belfalasBg}{HTML}{"));
            assert (tex.contains ("\\setbeamertemplate{navigation symbols}{}"));
        }
    });

    Test.add_func ("/layouts/aspect-bounds-4-3-and-16-9", () => {
        var theme = ThemePreset.get_by_id ("nordic-light");
        AspectRatio[] ratios = { AspectRatio.RATIO_4_3, AspectRatio.RATIO_16_9 };

        foreach (var ar in ratios) {
            double min_x = ar.min_x ();
            double max_x = ar.max_x ();
            foreach (var kind in SlideLayoutKind.all ()) {
                var slide = SlideLayoutPreset.create_canvas_slide (kind, ar, theme);
                foreach (var item in slide.items) {
                    assert (item.width >= 40.0);
                    assert (item.height >= 40.0);
                    assert (item.x >= min_x - 0.1);
                    assert (item.x + item.width <= max_x + 0.1);
                    assert (item.y >= 0.0);
                    assert (item.y + item.height <= 1500.0);
                }
            }
        }
    });

    Test.add_func ("/themes/apply-theme-batch-undo", () => {
        var pres = new Presentation (EngineKind.CANVAS);
        var nordic = ThemePreset.get_by_id ("nordic-light");
        var obsidian = ThemePreset.get_by_id ("obsidian-studio");
        pres.theme_id = nordic.id;
        pres.slides.add (SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TITLE_COVER, AspectRatio.RATIO_16_9, nordic));

        var history = new HistoryManager ();
        var cmd = ThemeProjector.build_canvas_theme_command (pres, obsidian);
        history.push_and_execute (cmd);

        assert (pres.theme_id == obsidian.id);
        assert (pres.slides[0].background_color == obsidian.bg);

        history.undo ();
        assert (pres.theme_id == nordic.id);
        assert (pres.slides[0].background_color == nordic.bg);
    });

    return Test.run ();
}
