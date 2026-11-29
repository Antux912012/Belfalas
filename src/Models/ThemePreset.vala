/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public class ThemePreset : GLib.Object {
        public string id { get; construct; }
        public string name { get; construct; }
        public string bg { get; construct; }
        public string surface { get; construct; }
        public string fg { get; construct; }
        public string fg_muted { get; construct; }
        public string accent { get; construct; }
        public string accent_fg { get; construct; }
        public string code_bg { get; construct; }
        public string font_heading { get; construct; }
        public string font_body { get; construct; }
        public string beamer_font_pkg { get; construct; }

        public ThemePreset (
            string id,
            string name,
            string bg,
            string surface,
            string fg,
            string fg_muted,
            string accent,
            string accent_fg,
            string code_bg,
            string font_heading,
            string font_body,
            string beamer_font_pkg
        ) {
            Object (
                id: id,
                name: name,
                bg: bg,
                surface: surface,
                fg: fg,
                fg_muted: fg_muted,
                accent: accent,
                accent_fg: accent_fg,
                code_bg: code_bg,
                font_heading: font_heading,
                font_body: font_body,
                beamer_font_pkg: beamer_font_pkg
            );
        }

        private static Gee.ArrayList<ThemePreset>? _presets = null;

        public static Gee.ArrayList<ThemePreset> get_all () {
            if (_presets != null) return _presets;

            _presets = new Gee.ArrayList<ThemePreset> ();

            _presets.add (new ThemePreset (
                "nordic-light",
                "Nordic Light",
                "#F7F8FA",
                "#FFFFFF",
                "#1A202C",
                "#4A5568",
                "#1C71D8",
                "#FFFFFF",
                "#EDF2F7",
                "Adwaita Sans",
                "Adwaita Sans",
                "helvet"
            ));

            _presets.add (new ThemePreset (
                "obsidian-studio",
                "Obsidian Studio",
                "#18191E",
                "#24262E",
                "#F5F6FA",
                "#B0B6C4",
                "#3584E4",
                "#FFFFFF",
                "#121317",
                "Adwaita Sans",
                "Adwaita Sans",
                "helvet"
            ));

            _presets.add (new ThemePreset (
                "alpine-slate",
                "Alpine Slate",
                "#1E293B",
                "#293548",
                "#F8FAFC",
                "#CBD5E1",
                "#38BDF8",
                "#0F172A",
                "#0F172A",
                "Adwaita Sans",
                "Adwaita Sans",
                "lmodern"
            ));

            _presets.add (new ThemePreset (
                "editorial-paper",
                "Editorial Paper",
                "#FAF6EE",
                "#FFFDF8",
                "#221E1A",
                "#5C534A",
                "#A51D2D",
                "#FFFFFF",
                "#EFE8DA",
                "Liberation Serif",
                "Liberation Sans",
                "palatino"
            ));

            _presets.add (new ThemePreset (
                "forest-ink",
                "Forest Ink",
                "#12211B",
                "#1B3027",
                "#F2F7F4",
                "#B5C9BE",
                "#33D17A",
                "#0B1812",
                "#0D1914",
                "Liberation Serif",
                "Adwaita Sans",
                "palatino"
            ));

            _presets.add (new ThemePreset (
                "high-contrast-academic",
                "High-Contrast Academic",
                "#FFFFFF",
                "#F3F4F6",
                "#111111",
                "#374151",
                "#1A5FB4",
                "#FFFFFF",
                "#E5E7EB",
                "Liberation Serif",
                "Liberation Sans",
                "lmodern"
            ));

            return _presets;
        }

        public static ThemePreset get_by_id (string? id) {
            var all = get_all ();
            if (id != null) {
                string clean = id.strip ();
                foreach (var preset in all) {
                    if (preset.id == clean) {
                        return preset;
                    }
                }
            }
            return all[1]; // obsidian-studio default
        }
    }
}
