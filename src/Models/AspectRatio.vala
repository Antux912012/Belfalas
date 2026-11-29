/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public enum AspectRatio {
        RATIO_4_3,
        RATIO_16_9,
        RATIO_16_10,
        RATIO_3_2,
        RATIO_5_4;

        public double to_double () {
            switch (this) {
                case RATIO_4_3: return 4.0 / 3.0;
                case RATIO_16_9: return 16.0 / 9.0;
                case RATIO_16_10: return 16.0 / 10.0;
                case RATIO_3_2: return 3.0 / 2.0;
                case RATIO_5_4: return 5.0 / 4.0;
                default: return 16.0 / 9.0;
            }
        }

        public string to_string_id () {
            switch (this) {
                case RATIO_4_3: return "4:3";
                case RATIO_16_9: return "16:9";
                case RATIO_16_10: return "16:10";
                case RATIO_3_2: return "3:2";
                case RATIO_5_4: return "5:4";
                default: return "16:9";
            }
        }

        public string display_name () {
            return to_string_id ();
        }

        public static AspectRatio from_string_id (string? id) {
            if (id == null) return RATIO_16_9;
            switch (id.strip ()) {
                case "4:3": return RATIO_4_3;
                case "16:9": return RATIO_16_9;
                case "16:10": return RATIO_16_10;
                case "3:2": return RATIO_3_2;
                case "5:4": return RATIO_5_4;
                default: return RATIO_16_9;
            }
        }

        public static AspectRatio from_spice_int (int val) {
            switch (val) {
                case 1: return RATIO_4_3;
                case 2: return RATIO_16_9;
                case 3: return RATIO_16_10;
                case 4: return RATIO_3_2;
                case 5: return RATIO_5_4;
                default: return RATIO_16_9;
            }
        }

        public double virtual_height () {
            return 1500.0;
        }

        public double virtual_width () {
            return 1500.0 * to_double ();
        }

        public double min_x () {
            return 750.0 - (virtual_width () / 2.0);
        }

        public double max_x () {
            return 750.0 + (virtual_width () / 2.0);
        }
    }

    public enum EngineKind {
        CANVAS,
        WEB_MARKDOWN,
        LATEX_BEAMER;

        public string to_string_id () {
            switch (this) {
                case CANVAS: return "canvas";
                case WEB_MARKDOWN: return "web-markdown";
                case LATEX_BEAMER: return "latex-beamer";
                default: return "canvas";
            }
        }

        public string display_name () {
            switch (this) {
                case CANVAS: return "Visual Canvas";
                case WEB_MARKDOWN: return "Markdown + CSS";
                case LATEX_BEAMER: return "LaTeX Beamer";
                default: return "Visual Canvas";
            }
        }

        public static EngineKind from_string_id (string? id) {
            if (id == null) return CANVAS;
            switch (id.strip ()) {
                case "canvas": return CANVAS;
                case "web-markdown": return WEB_MARKDOWN;
                case "latex-beamer": return LATEX_BEAMER;
                default: return CANVAS;
            }
        }
    }

    public enum SlideTransition {
        NONE,
        CROSSFADE,
        SLIDE_LEFT,
        SLIDE_RIGHT,
        SLIDE_UP,
        SLIDE_DOWN;

        public string to_string_id () {
            switch (this) {
                case NONE: return "none";
                case CROSSFADE: return "crossfade";
                case SLIDE_LEFT: return "slide-left";
                case SLIDE_RIGHT: return "slide-right";
                case SLIDE_UP: return "slide-up";
                case SLIDE_DOWN: return "slide-down";
                default: return "none";
            }
        }

        public static SlideTransition from_string_id (string? id) {
            if (id == null) return NONE;
            switch (id.strip ()) {
                case "crossfade": return CROSSFADE;
                case "slide-left": return SLIDE_LEFT;
                case "slide-right": return SLIDE_RIGHT;
                case "slide-up": return SLIDE_UP;
                case "slide-down": return SLIDE_DOWN;
                default: return NONE;
            }
        }

        public static SlideTransition from_spice_int (int val) {
            switch (val) {
                case 1: return CROSSFADE;
                case 2: return SLIDE_LEFT;
                case 3: return SLIDE_RIGHT;
                case 4: return SLIDE_UP;
                case 5: return SLIDE_DOWN;
                default: return NONE;
            }
        }
    }

    public enum ImageFitMode {
        CONTAIN,
        COVER;

        public string to_string_id () {
            switch (this) {
                case COVER: return "cover";
                case CONTAIN:
                default: return "contain";
            }
        }

        public static ImageFitMode from_string_id (string? id) {
            if (id != null && id.strip ().down () == "cover") {
                return COVER;
            }
            return CONTAIN;
        }
    }
}
