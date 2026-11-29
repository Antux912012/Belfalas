/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Services {

    public class Utils : GLib.Object {

        public const string[] KNOWN_PATTERNS = {
            "3px-tile.png",
            "45-degree-fabric-dark.png",
            "45-degree-fabric-light.png",
            "batthern.png",
            "beige-paper.png",
            "black-linen.png",
            "bright-squares.png",
            "dark-geometric.png",
            "diamond-upholstery.png",
            "flowers.png",
            "gplay.png",
            "hexellence.png",
            "inspiration-geometry.png",
            "light-wool.png",
            "ps-neutral.png",
            "shattered.png",
            "silver-scales.png",
            "subtle-freckles.png",
            "subtle-grey.png",
            "xv.png"
        };

        public static bool is_valid_pattern_name (string? basename) {
            if (basename == null) return false;
            foreach (string p in KNOWN_PATTERNS) {
                if (p == basename) return true;
            }
            return false;
        }

        public static string? find_pattern_file (string? basename) {
            if (!is_valid_pattern_name (basename)) return null;

            string? dev_dir = GLib.Environment.get_variable ("BELFALAS_DATADIR");
            if (dev_dir != null && dev_dir.length > 0) {
                string direct = Path.build_filename (dev_dir, "patterns", basename);
                if (FileUtils.test (direct, FileTest.IS_REGULAR)) return direct;
                string nested = Path.build_filename (dev_dir, "belfalas", "patterns", basename);
                if (FileUtils.test (nested, FileTest.IS_REGULAR)) return nested;
            }

            foreach (string dir in GLib.Environment.get_system_data_dirs ()) {
                string candidate = Path.build_filename (dir, "belfalas", "patterns", basename);
                if (FileUtils.test (candidate, FileTest.IS_REGULAR)) return candidate;
            }

            string compiled = Path.build_filename (Belfalas.Config.DATADIR, "belfalas", "patterns", basename);
            if (FileUtils.test (compiled, FileTest.IS_REGULAR)) return compiled;

            return null;
        }

        public static bool is_valid_hex6 (string? color) {
            if (color == null || color.length != 7 || color[0] != '#') return false;
            for (int i = 1; i < 7; i++) {
                char c = color[i];
                bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
                if (!ok) return false;
            }
            return true;
        }

        public static bool parse_rgba (string? css, out Gdk.RGBA rgba) {
            rgba = Gdk.RGBA ();
            if (css == null) return false;
            string clean = css.strip ();
            if (clean.has_suffix (";")) {
                clean = clean.substring (0, clean.length - 1).strip ();
            }
            return rgba.parse (clean);
        }

        public static string rgba_to_hex (Gdk.RGBA c) {
            int r = ((int) Math.round (c.red.clamp (0.0f, 1.0f) * 255.0)).clamp (0, 255);
            int g = ((int) Math.round (c.green.clamp (0.0f, 1.0f) * 255.0)).clamp (0, 255);
            int b = ((int) Math.round (c.blue.clamp (0.0f, 1.0f) * 255.0)).clamp (0, 255);
            return "#%02X%02X%02X".printf (r, g, b);
        }

        private static double linearize_channel (double c) {
            if (c <= 0.04045) {
                return c / 12.92;
            }
            return Math.pow ((c + 0.055) / 1.055, 2.4);
        }

        public static double relative_luminance (Gdk.RGBA c) {
            double r = linearize_channel (c.red.clamp (0.0f, 1.0f));
            double g = linearize_channel (c.green.clamp (0.0f, 1.0f));
            double b = linearize_channel (c.blue.clamp (0.0f, 1.0f));
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        }

        public static Gdk.RGBA composite_over (Gdk.RGBA fg, Gdk.RGBA bg) {
            float a = fg.alpha.clamp (0.0f, 1.0f);
            float inv = 1.0f - a;
            Gdk.RGBA out_c = Gdk.RGBA ();
            out_c.red = fg.red * a + bg.red * inv;
            out_c.green = fg.green * a + bg.green * inv;
            out_c.blue = fg.blue * a + bg.blue * inv;
            out_c.alpha = 1.0f;
            return out_c;
        }

        public static double wcag_contrast_ratio (Gdk.RGBA fg, Gdk.RGBA bg) {
            Gdk.RGBA opaque_bg = bg;
            opaque_bg.alpha = 1.0f;
            Gdk.RGBA effective_fg = (fg.alpha < 0.999f) ? composite_over (fg, opaque_bg) : fg;

            double l1 = relative_luminance (effective_fg);
            double l2 = relative_luminance (opaque_bg);
            double lighter = Math.fmax (l1, l2);
            double darker = Math.fmin (l1, l2);
            return (lighter + 0.05) / (darker + 0.05);
        }

        public static double min_gradient_contrast (Gdk.RGBA fg, Belfalas.Models.Gradient grad) {
            double min_ratio = 21.0;
            bool any = false;
            foreach (var stop in grad.stops) {
                Gdk.RGBA bg;
                if (parse_rgba (stop.color, out bg)) {
                    double r = wcag_contrast_ratio (fg, bg);
                    if (!any || r < min_ratio) {
                        min_ratio = r;
                        any = true;
                    }
                }
            }
            return any ? min_ratio : 1.0;
        }

        public static string wcag_contrast_label (double ratio) {
            if (ratio >= 7.0) return "AAA";
            if (ratio >= 4.5) return "AA";
            if (ratio >= 3.0) return "AA-Large";
            return "Low Contrast";
        }

        public static string format_elapsed_seconds (int total_sec) {
            int s = (total_sec < 0) ? 0 : total_sec;
            int hours = s / 3600;
            int mins = (s % 3600) / 60;
            int secs = s % 60;
            return "%02d:%02d:%02d".printf (hours, mins, secs);
        }
    }
}
