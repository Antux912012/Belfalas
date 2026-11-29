/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/wcag/black-on-white", () => {
        Gdk.RGBA black, white;
        assert (Utils.parse_rgba ("#000000", out black));
        assert (Utils.parse_rgba ("#FFFFFF", out white));
        double ratio = Utils.wcag_contrast_ratio (black, white);
        assert (Math.fabs (ratio - 21.0) < 0.05);
        assert (Utils.wcag_contrast_label (ratio) == "AAA");
    });

    Test.add_func ("/wcag/alpha-compositing", () => {
        Gdk.RGBA fg, bg;
        assert (Utils.parse_rgba ("rgba(0, 0, 0, 0.5)", out fg));
        assert (Utils.parse_rgba ("#FFFFFF", out bg));
        double ratio = Utils.wcag_contrast_ratio (fg, bg);
        assert (ratio > 3.5 && ratio < 4.5);
        assert (Utils.wcag_contrast_label (ratio) == "AA-Large");
    });

    Test.add_func ("/wcag/gradient-minimum", () => {
        Gdk.RGBA white;
        assert (Utils.parse_rgba ("#FFFFFF", out white));
        var grad = Gradient.parse ("linear-gradient(180deg, #000000 0%, #EEEEEE 100%)");
        assert (grad != null);
        double min_r = Utils.min_gradient_contrast (white, grad);
        assert (min_r < 2.0);
        assert (Utils.wcag_contrast_label (min_r) == "Low Contrast");
    });

    return Test.run ();
}
