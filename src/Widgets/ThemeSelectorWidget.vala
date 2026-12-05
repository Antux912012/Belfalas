/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    /**
     * Renders circular theme swatches matching GNOME/Libadwaita style switchers:
     * System Theme (diagonal split), Light, Eye Friendly (Sepia), and Dark.
     */
    public class ThemeSelectorWidget : Gtk.Box {

        private Belfalas.Services.Settings settings;
        private ulong appearance_changed_hid = 0;

        private Gtk.Button btn_system;
        private Gtk.Button btn_light;
        private Gtk.Button btn_sepia;
        private Gtk.Button btn_dark;

        private Gtk.Image check_system;
        private Gtk.Image check_light;
        private Gtk.Image check_sepia;
        private Gtk.Image check_dark;

        public string active_theme { get; private set; default = "system"; }

        public signal void theme_selected (string theme_id);

        public ThemeSelectorWidget () {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 12);
        }

        construct {
            this.valign = Gtk.Align.CENTER;
            this.settings = Belfalas.Services.Settings.get_default ();

            btn_system = create_theme_button ("system", "theme-circle-system", "System Theme", out check_system);
            btn_light = create_theme_button ("light", "theme-circle-light", "Light", out check_light);
            btn_sepia = create_theme_button ("sepia", "theme-circle-sepia", "Eye Friendly (Sepia)", out check_sepia);
            btn_dark = create_theme_button ("dark", "theme-circle-dark", "Dark", out check_dark);

            append (btn_system);
            append (btn_light);
            append (btn_sepia);
            append (btn_dark);

            sync_from_settings ();
            appearance_changed_hid = settings.appearance_changed.connect (() => {
                sync_from_settings ();
            });
        }

        public override void dispose () {
            if (appearance_changed_hid != 0 && settings != null) {
                settings.disconnect (appearance_changed_hid);
                appearance_changed_hid = 0;
            }
            base.dispose ();
        }

        public void select_theme (string theme_id) {
            string norm = normalize_theme_id (theme_id);
            var style_mgr = Adw.StyleManager.get_default ();

            switch (norm) {
                case "light":
                    settings.app_theme = "light";
                    settings.color_scheme = "light";
                    style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                    break;
                case "sepia":
                    settings.app_theme = "sepia";
                    settings.color_scheme = "light";
                    style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                    break;
                case "dark":
                    settings.app_theme = "dark";
                    settings.color_scheme = "dark";
                    style_mgr.color_scheme = Adw.ColorScheme.FORCE_DARK;
                    break;
                default:
                    norm = "system";
                    settings.app_theme = "system";
                    settings.color_scheme = "system";
                    style_mgr.color_scheme = Adw.ColorScheme.DEFAULT;
                    break;
            }

            update_selection (norm);
            theme_selected (norm);
        }

        public static string normalize_theme_id (string? raw) {
            if (raw == null) return "system";
            switch (raw.strip ().down ()) {
                case "light":
                case "force-light":
                    return "light";
                case "sepia":
                case "eye-friendly":
                case "high-contrast":
                    return "sepia";
                case "dark":
                case "force-dark":
                    return "dark";
                case "system":
                case "default":
                default:
                    return "system";
            }
        }

        private void sync_from_settings () {
            string effective = settings.app_theme;
            if (effective == "system" && settings.color_scheme != "system") {
                effective = settings.color_scheme;
            }
            update_selection (normalize_theme_id (effective));
        }

        private Gtk.Button create_theme_button (
            string theme_id,
            string circle_css_class,
            string tooltip,
            out Gtk.Image check_icon
        ) {
            var btn = new Gtk.Button ();
            btn.add_css_class ("flat");
            btn.add_css_class ("theme-swatch-button");
            btn.tooltip_text = tooltip;
            btn.valign = Gtk.Align.CENTER;

            var overlay = new Gtk.Overlay ();

            var circle = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            circle.add_css_class ("theme-circle");
            circle.add_css_class (circle_css_class);
            overlay.set_child (circle);

            check_icon = new Gtk.Image.from_icon_name ("emblem-ok-symbolic") {
                pixel_size = 10,
                halign = Gtk.Align.END,
                valign = Gtk.Align.END,
                visible = false
            };
            check_icon.add_css_class ("theme-badge-check");
            overlay.add_overlay (check_icon);

            btn.set_child (overlay);

            string chosen = theme_id;
            btn.clicked.connect (() => {
                select_theme (chosen);
            });

            return btn;
        }

        private void update_selection (string theme_id) {
            active_theme = theme_id;

            btn_system.remove_css_class ("is-selected");
            btn_light.remove_css_class ("is-selected");
            btn_sepia.remove_css_class ("is-selected");
            btn_dark.remove_css_class ("is-selected");

            check_system.visible = (theme_id == "system");
            check_light.visible = (theme_id == "light");
            check_sepia.visible = (theme_id == "sepia");
            check_dark.visible = (theme_id == "dark");

            switch (theme_id) {
                case "light":
                    btn_light.add_css_class ("is-selected");
                    break;
                case "sepia":
                    btn_sepia.add_css_class ("is-selected");
                    break;
                case "dark":
                    btn_dark.add_css_class ("is-selected");
                    break;
                default:
                    btn_system.add_css_class ("is-selected");
                    break;
            }
        }
    }
}
