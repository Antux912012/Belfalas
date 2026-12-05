/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    /**
     * Renders circular GNOME accent color swatches for all 9 GNOME Settings
     * Appearance colors (Blue, Teal, Green, Yellow, Orange, Red, Pink, Purple, Slate)
     * with a centered checkmark and outline ring on the active selection.
     */
    public class AccentColorSelectorWidget : Gtk.Box {

        private struct AccentInfo {
            public string id;
            public string label;
            public string hex;
        }

        private const AccentInfo[] ACCENTS = {
            { "blue", "Blue", "#3584e4" },
            { "teal", "Teal", "#2190a4" },
            { "green", "Green", "#3a944a" },
            { "yellow", "Yellow", "#c88800" },
            { "orange", "Orange", "#ed5b00" },
            { "red", "Red", "#e62d42" },
            { "pink", "Pink", "#d56199" },
            { "purple", "Purple", "#9141ac" },
            { "slate", "Slate", "#6f8396" }
        };

        private Belfalas.Services.Settings settings;
        private ulong appearance_changed_hid = 0;
        private Gee.HashMap<string, Gtk.Button> buttons;
        private Gee.HashMap<string, Gtk.Image> check_icons;

        public string active_accent { get; private set; default = "blue"; }

        public signal void accent_selected (string accent_id, string display_name);

        public AccentColorSelectorWidget () {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 6);
        }

        construct {
            this.valign = Gtk.Align.CENTER;
            this.settings = Belfalas.Services.Settings.get_default ();

            buttons = new Gee.HashMap<string, Gtk.Button> ();
            check_icons = new Gee.HashMap<string, Gtk.Image> ();

            foreach (var info in ACCENTS) {
                Gtk.Image check_icon;
                var btn = create_accent_button (info.id, info.label, out check_icon);
                buttons.set (info.id, btn);
                check_icons.set (info.id, check_icon);
                append (btn);
            }

            update_selection (normalize_accent_id (settings.accent_color));

            appearance_changed_hid = settings.appearance_changed.connect (() => {
                update_selection (normalize_accent_id (settings.accent_color));
            });
        }

        public override void dispose () {
            if (appearance_changed_hid != 0 && settings != null) {
                settings.disconnect (appearance_changed_hid);
                appearance_changed_hid = 0;
            }
            base.dispose ();
        }

        public static string normalize_accent_id (string? raw) {
            if (raw == null) return "blue";
            string clean = raw.strip ().down ();
            switch (clean) {
                case "amber":
                    return "yellow";
                case "coral":
                    return "red";
                case "violet":
                    return "purple";
                case "blue":
                case "teal":
                case "green":
                case "yellow":
                case "orange":
                case "red":
                case "pink":
                case "purple":
                case "slate":
                    return clean;
                default:
                    return "blue";
            }
        }

        public static string get_display_name (string? accent_id) {
            string norm = normalize_accent_id (accent_id);
            foreach (var info in ACCENTS) {
                if (info.id == norm) {
                    return info.label;
                }
            }
            return "Blue";
        }

        public static string get_hex_color (string? accent_id) {
            string norm = normalize_accent_id (accent_id);
            foreach (var info in ACCENTS) {
                if (info.id == norm) {
                    return info.hex;
                }
            }
            return "#3584e4";
        }

        private Gtk.Button create_accent_button (
            string accent_id,
            string label,
            out Gtk.Image check_icon
        ) {
            var btn = new Gtk.Button ();
            btn.add_css_class ("flat");
            btn.add_css_class ("accent-swatch-button");
            btn.tooltip_text = label;
            btn.valign = Gtk.Align.CENTER;

            var overlay = new Gtk.Overlay ();

            var circle = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            circle.add_css_class ("accent-circle");
            circle.add_css_class ("accent-circle-" + accent_id);
            overlay.set_child (circle);

            check_icon = new Gtk.Image.from_icon_name ("object-select-symbolic") {
                pixel_size = 14,
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER,
                visible = false
            };
            check_icon.add_css_class ("accent-check-icon");
            overlay.add_overlay (check_icon);

            btn.set_child (overlay);

            string chosen_id = accent_id;
            string chosen_label = label;
            btn.clicked.connect (() => {
                settings.accent_color = chosen_id;
                update_selection (chosen_id);
                accent_selected (chosen_id, chosen_label);
            });

            return btn;
        }

        private void update_selection (string active_id) {
            active_accent = active_id;
            foreach (var entry in buttons.entries) {
                string id = entry.key;
                var btn = entry.value;
                var check = check_icons.get (id);

                bool is_active = (id == active_id);
                if (is_active) {
                    btn.add_css_class ("is-selected");
                } else {
                    btn.remove_css_class ("is-selected");
                }

                if (check != null) {
                    check.visible = is_active;
                }
            }
        }
    }
}
