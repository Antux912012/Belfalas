/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public class GradientStop : GLib.Object {
        public string color { get; set; }
        public double offset { get; set; }

        public GradientStop (string color, double offset) {
            this.color = color;
            this.offset = offset.clamp (0.0, 1.0);
        }
    }

    public class Gradient : GLib.Object {
        public double angle_deg { get; set; default = 180.0; }
        public Gee.ArrayList<GradientStop> stops { get; owned set; }

        public Gradient (double angle_deg = 180.0) {
            this.angle_deg = normalize_angle (angle_deg);
            this.stops = new Gee.ArrayList<GradientStop> ();
        }

        private static double normalize_angle (double deg) {
            double r = Math.fmod (deg, 360.0);
            if (r < 0.0) r += 360.0;
            return r;
        }

        public static bool is_gradient (string? css) {
            if (css == null) return false;
            return css.strip ().down ().has_prefix ("linear-gradient(");
        }

        public static Gradient? parse (string? css) {
            if (css == null) return null;
            string s = css.strip ();
            if (s.has_suffix (";")) {
                s = s.substring (0, s.length - 1).strip ();
            }
            string lower = s.down ();
            if (!lower.has_prefix ("linear-gradient(") || !s.has_suffix (")")) {
                return null;
            }

            string inner = s.substring ("linear-gradient(".length, s.length - "linear-gradient(".length - 1).strip ();
            if (inner.length == 0) return null;

            var parts = split_top_level_commas (inner);
            if (parts.size < 2) return null;

            double angle = 180.0;
            int stop_start_idx = 0;

            string first = parts[0].strip ();
            double parsed_angle;
            if (parse_direction (first, out parsed_angle)) {
                angle = parsed_angle;
                stop_start_idx = 1;
            }

            int stop_count = parts.size - stop_start_idx;
            if (stop_count < 2) return null;

            var grad = new Gradient (angle);
            for (int i = stop_start_idx; i < parts.size; i++) {
                int idx = i - stop_start_idx;
                double default_offset = (stop_count > 1) ? ((double) idx / (double) (stop_count - 1)) : 0.0;
                var stop = parse_stop (parts[i], default_offset);
                if (stop == null) return null;
                grad.stops.add (stop);
            }

            return grad;
        }

        private static Gee.ArrayList<string> split_top_level_commas (string input) {
            var result = new Gee.ArrayList<string> ();
            int depth = 0;
            int start = 0;
            for (int i = 0; i < input.length; i++) {
                char c = input[i];
                if (c == '(') {
                    depth++;
                } else if (c == ')') {
                    if (depth > 0) depth--;
                } else if (c == ',' && depth == 0) {
                    result.add (input.substring (start, i - start).strip ());
                    start = i + 1;
                }
            }
            if (start <= input.length) {
                result.add (input.substring (start).strip ());
            }
            return result;
        }

        private static bool parse_direction (string token, out double angle_deg) {
            angle_deg = 180.0;
            string low = token.strip ().down ();
            if (low.has_suffix ("deg")) {
                string num = low.substring (0, low.length - 3).strip ();
                double val;
                if (double.try_parse (num, out val)) {
                    angle_deg = val;
                    return true;
                }
                return false;
            }

            switch (low) {
                case "to top": angle_deg = 0.0; return true;
                case "to top right":
                case "to right top": angle_deg = 45.0; return true;
                case "to right": angle_deg = 90.0; return true;
                case "to bottom right":
                case "to right bottom": angle_deg = 135.0; return true;
                case "to bottom": angle_deg = 180.0; return true;
                case "to bottom left":
                case "to left bottom": angle_deg = 225.0; return true;
                case "to left": angle_deg = 270.0; return true;
                case "to top left":
                case "to left top": angle_deg = 315.0; return true;
                default: return false;
            }
        }

        private static GradientStop? parse_stop (string raw, double default_offset) {
            string s = raw.strip ();
            if (s.length == 0) return null;

            // Find trailing percentage if present (outside parentheses)
            int last_paren = s.last_index_of_char (')');
            int last_space = s.last_index_of_char (' ');
            string color_part = s;
            double offset = default_offset;

            if (last_space > last_paren && last_space > 0) {
                string tail = s.substring (last_space + 1).strip ();
                if (tail.has_suffix ("%")) {
                    string pct_str = tail.substring (0, tail.length - 1).strip ();
                    double pct;
                    if (double.try_parse (pct_str, out pct)) {
                        offset = (pct / 100.0).clamp (0.0, 1.0);
                        color_part = s.substring (0, last_space).strip ();
                    }
                }
            }

            if (color_part.length == 0) return null;
            return new GradientStop (color_part, offset);
        }

        public string to_css () {
            var sb = new StringBuilder ("linear-gradient(");
            sb.append_printf ("%.0fdeg", Math.round (angle_deg));
            foreach (var stop in stops) {
                int pct = (int) Math.round (stop.offset * 100.0);
                sb.append_printf (", %s %d%%", stop.color, pct);
            }
            sb.append (")");
            return sb.str;
        }
    }
}
