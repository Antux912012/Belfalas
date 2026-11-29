/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/clock/zero", () => {
        assert (Utils.format_elapsed_seconds (0) == "00:00:00");
    });

    Test.add_func ("/clock/sixty-five", () => {
        assert (Utils.format_elapsed_seconds (65) == "00:01:05");
    });

    Test.add_func ("/clock/one-hour-one-min-one-sec", () => {
        assert (Utils.format_elapsed_seconds (3661) == "01:01:01");
    });

    Test.add_func ("/clock/negative-clamped", () => {
        assert (Utils.format_elapsed_seconds (-10) == "00:00:00");
    });

    return Test.run ();
}
