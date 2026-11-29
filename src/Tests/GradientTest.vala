/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/gradient/parse-direction-and-stops", () => {
        var g = Gradient.parse ("linear-gradient(to bottom, #3689e6 0%, #4d158a 100%);");
        assert (g != null);
        assert (Math.fabs (g.angle_deg - 180.0) < 0.01);
        assert (g.stops.size == 2);
        assert (g.stops[0].color == "#3689e6");
        assert (Math.fabs (g.stops[0].offset - 0.0) < 0.001);
        assert (g.stops[1].color == "#4d158a");
        assert (Math.fabs (g.stops[1].offset - 1.0) < 0.001);

        string css = g.to_css ();
        assert (css == "linear-gradient(180deg, #3689e6 0%, #4d158a 100%)");
    });

    Test.add_func ("/gradient/parse-rgba-and-angle", () => {
        var g = Gradient.parse ("linear-gradient(45deg, rgba(255, 0, 0, 0.5), #00ff00)");
        assert (g != null);
        assert (Math.fabs (g.angle_deg - 45.0) < 0.01);
        assert (g.stops.size == 2);
        assert (g.stops[0].color == "rgba(255, 0, 0, 0.5)");
        assert (Math.fabs (g.stops[0].offset - 0.0) < 0.001);
        assert (g.stops[1].color == "#00ff00");
        assert (Math.fabs (g.stops[1].offset - 1.0) < 0.001);
    });

    Test.add_func ("/gradient/reject-invalid", () => {
        assert (Gradient.parse ("#ffffff") == null);
        assert (Gradient.parse ("linear-gradient(to bottom, #ffffff)") == null);
        assert (!Gradient.is_gradient ("radial-gradient(#000, #fff)"));
    });

    return Test.run ();
}
