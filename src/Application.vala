/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;
using Belfalas.Widgets;

namespace Belfalas {

    public class Application : Adw.Application {
        private bool smoke_test = false;
        private bool smoke_test_canvas = false;
        private Gee.HashMap<string, Window> uri_registry = new Gee.HashMap<string, Window> ();
        private Gtk.CssProvider? accent_css_provider = null;

        public Application () {
            Object (
                application_id: Config.APP_ID,
                flags: GLib.ApplicationFlags.HANDLES_OPEN
            );

            add_main_option (
                "smoke-test",
                0,
                GLib.OptionFlags.NONE,
                GLib.OptionArg.NONE,
                "Verify application startup and exit",
                null
            );

            add_main_option (
                "smoke-test-canvas",
                0,
                GLib.OptionFlags.NONE,
                GLib.OptionArg.NONE,
                "Create a Canvas presentation, render, and exit",
                null
            );
        }

        protected override int handle_local_options (GLib.VariantDict options) {
            if (options.contains ("smoke-test")) {
                smoke_test = true;
            }
            if (options.contains ("smoke-test-canvas")) {
                smoke_test_canvas = true;
            }
            return -1;
        }

        protected override void startup () {
            base.startup ();

            var css_provider = new Gtk.CssProvider ();
            css_provider.load_from_resource (Config.RESOURCE_PATH + "/style.css");
            var display = Gdk.Display.get_default ();
            if (display != null) {
                Gtk.StyleContext.add_provider_for_display (
                    display,
                    css_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
                );

                accent_css_provider = new Gtk.CssProvider ();
                Gtk.StyleContext.add_provider_for_display (
                    display,
                    accent_css_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1
                );
            }

            var settings = Belfalas.Services.Settings.get_default ();
            settings.appearance_changed.connect (() => apply_saved_color_scheme ());
            window_added.connect ((w) => {
                apply_window_theme_classes (w, Belfalas.Services.Settings.get_default ().app_theme == "sepia");
            });

            apply_saved_color_scheme ();

            var quit_action = new GLib.SimpleAction ("quit", null);
            quit_action.activate.connect (() => quit ());
            add_action (quit_action);
            set_accels_for_action ("app.quit", { "<Control>q" });

            var about_action = new GLib.SimpleAction ("about", null);
            about_action.activate.connect (() => show_about_dialog ());
            add_action (about_action);

            var shortcuts_action = new GLib.SimpleAction ("shortcuts", null);
            shortcuts_action.activate.connect (() => show_shortcuts_dialog ());
            add_action (shortcuts_action);
            set_accels_for_action ("app.shortcuts", { "<Control>question" });

            var prefs_action = new GLib.SimpleAction ("preferences", null);
            prefs_action.activate.connect (() => show_preferences_dialog ());
            add_action (prefs_action);
            set_accels_for_action ("app.preferences", { "<Control>comma" });

            var tour_action = new GLib.SimpleAction ("tour", null);
            tour_action.activate.connect (() => show_tour_dialog ());
            add_action (tour_action);
        }

        public void show_tour_dialog () {
            var win = active_window as Gtk.Window;
            var tour = new Belfalas.Widgets.TourDialog ();
            tour.present (win);
        }

        private void apply_saved_color_scheme () {
            var settings = Belfalas.Services.Settings.get_default ();
            var style_mgr = Adw.StyleManager.get_default ();

            bool is_sepia = (settings.app_theme == "sepia");
            string effective_theme = (settings.app_theme != "system") ? settings.app_theme : settings.color_scheme;

            if (is_sepia) {
                style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
            } else {
                switch (effective_theme) {
                    case "light":
                        style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                        break;
                    case "dark":
                        style_mgr.color_scheme = Adw.ColorScheme.FORCE_DARK;
                        break;
                    default:
                        style_mgr.color_scheme = Adw.ColorScheme.DEFAULT;
                        break;
                }
            }

            foreach (var w in get_windows ()) {
                apply_window_theme_classes (w, is_sepia);
            }

            apply_accent_color_css (settings.accent_color);
        }

        private static void apply_window_theme_classes (Gtk.Window w, bool is_sepia) {
            if (is_sepia) {
                if (!w.has_css_class ("belfalas-sepia")) {
                    w.add_css_class ("belfalas-sepia");
                }
            } else {
                if (w.has_css_class ("belfalas-sepia")) {
                    w.remove_css_class ("belfalas-sepia");
                }
            }
        }

        private void apply_accent_color_css (string accent_name) {
            if (accent_css_provider == null) return;
            string hex;
            switch (accent_name) {
                case "teal":
                    hex = "#2190a4";
                    break;
                case "green":
                    hex = "#3a944a";
                    break;
                case "amber":
                    hex = "#c88800";
                    break;
                case "coral":
                    hex = "#e66100";
                    break;
                case "violet":
                    hex = "#9141ac";
                    break;
                case "slate":
                    hex = "#6f8396";
                    break;
                default:
                    hex = "#3584e4";
                    break;
            }
            string css = "@define-color accent_color %s;\n@define-color accent_bg_color %s;\n".printf (hex, hex);
            accent_css_provider.load_from_string (css);
        }

        protected override void activate () {
            var win = active_window as Window;
            if (win == null) {
                win = new Window (this);
                win.coordinator = new Belfalas.Services.StudioCoordinator (win);
            }
            win.present ();

            if (smoke_test) {
                GLib.Idle.add (() => {
                    quit ();
                    return GLib.Source.REMOVE;
                });
            } else if (smoke_test_canvas) {
                GLib.Idle.add (() => {
                    win.create_default_presentation (Belfalas.Models.EngineKind.CANVAS);
                    GLib.Timeout.add (250, () => {
                        quit ();
                        return GLib.Source.REMOVE;
                    });
                    return GLib.Source.REMOVE;
                });
            } else if (!Belfalas.Services.Settings.get_default ().first_run_completed) {
                GLib.Idle.add (() => {
                    show_tour_dialog ();
                    return GLib.Source.REMOVE;
                });
            }
        }

        protected override void open (GLib.File[] files, string hint) {
            foreach (var file in files) {
                string uri = file.get_uri ();
                if (uri_registry.has_key (uri)) {
                    uri_registry[uri].present ();
                    continue;
                }

                Window? target = null;
                var cur = active_window as Window;
                if (cur != null && cur.is_empty_welcome ()) {
                    target = cur;
                } else {
                    target = new Window (this);
                    target.coordinator = new Belfalas.Services.StudioCoordinator (target);
                }

                target.open_file (file);
                target.present ();
            }
        }

        public void register_window_uri (Window win, string? old_uri, string? new_uri) {
            if (old_uri != null && uri_registry.has_key (old_uri) && uri_registry[old_uri] == win) {
                uri_registry.unset (old_uri);
            }
            if (new_uri != null && new_uri.length > 0) {
                uri_registry[new_uri] = win;
            }
        }

        public void unregister_window (Window win) {
            var to_remove = new Gee.ArrayList<string> ();
            foreach (var entry in uri_registry.entries) {
                if (entry.value == win) {
                    to_remove.add (entry.key);
                }
            }
            foreach (string key in to_remove) {
                uri_registry.unset (key);
            }
        }

        public Window? find_window_for_uri (string uri) {
            return uri_registry.has_key (uri) ? uri_registry[uri] : null;
        }

        public void show_about_dialog () {
            var about = new Adw.AboutDialog ();
            about.application_name = "Belfalas";
            about.application_icon = Config.APP_ID;
            about.version = Config.VERSION;
            about.developer_name = "Belfalas Contributors";
            about.comments = "Craft clear slides, visually or in code.\n\nThis program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.";
            about.copyright = "© 2026 Belfalas Contributors";
            about.license_type = Gtk.License.GPL_3_0;
            about.add_credit_section ("Inspired By", { "Spice-Up (Felipe Escoto)" });
            about.add_credit_section ("Background Patterns", { "SubtlePatterns (CC BY-SA 3.0)" });
            about.present (active_window);
        }

        public void show_shortcuts_dialog () {
            var dialog = new Adw.Dialog ();
            dialog.title = "Keyboard Shortcuts";
            dialog.content_width = 520;
            dialog.content_height = 560;

            var toolbar = new Adw.ToolbarView ();
            toolbar.add_top_bar (new Adw.HeaderBar ());

            var page = new Adw.PreferencesPage ();

            var file_group = new Adw.PreferencesGroup ();
            file_group.title = "File & Studio";
            add_shortcut_row (file_group, "New Presentation", "Ctrl+N");
            add_shortcut_row (file_group, "Open Presentation", "Ctrl+O");
            add_shortcut_row (file_group, "Save Presentation", "Ctrl+S");
            add_shortcut_row (file_group, "Save As", "Ctrl+Shift+S");
            add_shortcut_row (file_group, "Undo", "Ctrl+Z");
            add_shortcut_row (file_group, "Redo", "Ctrl+Shift+Z");
            add_shortcut_row (file_group, "Preferences", "Ctrl+,");
            add_shortcut_row (file_group, "Quit", "Ctrl+Q");
            page.add (file_group);

            var present_group = new Adw.PreferencesGroup ();
            present_group.title = "Presenter Cockpit";
            add_shortcut_row (present_group, "Start Presentation", "F5");
            add_shortcut_row (present_group, "Next Slide / Step", "Right / Space / PgDn");
            add_shortcut_row (present_group, "Previous Slide / Step", "Left / PgUp");
            add_shortcut_row (present_group, "Blackout Screen", "B / .");
            add_shortcut_row (present_group, "Whiteout Screen", "W / ,");
            add_shortcut_row (present_group, "Toggle Laser Pointer", "L");
            add_shortcut_row (present_group, "Jump to Slide (Presenter)", "G");
            add_shortcut_row (present_group, "Exit Presentation", "Esc");
            page.add (present_group);

            toolbar.content = page;
            dialog.child = toolbar;
            dialog.present (active_window);
        }

        private static void add_shortcut_row (Adw.PreferencesGroup group, string title, string accel) {
            var row = new Adw.ActionRow ();
            row.title = title;

            var pill = new Gtk.Label (accel);
            pill.valign = Gtk.Align.CENTER;
            pill.add_css_class ("caption");
            pill.add_css_class ("monospace");
            pill.add_css_class ("dim-label");
            row.add_suffix (pill);

            group.add (row);
        }

        public void show_preferences_dialog () {
            var prefs = new PreferencesDialog ();
            prefs.stage_appearance_changed.connect (() => {
                foreach (var w in get_windows ()) {
                    var bwin = w as Window;
                    if (bwin != null) bwin.apply_stage_appearance ();
                }
            });
            prefs.editor_settings_changed.connect (() => {
                foreach (var w in get_windows ()) {
                    var bwin = w as Window;
                    if (bwin != null) bwin.notify_editor_settings_changed ();
                }
            });
            prefs.present (active_window);
        }

        private static void configure_legacy_renderer () {
            if (GLib.Environment.get_variable ("GSK_RENDERER") != null) {
                return;
            }
            string cpuinfo;
            try {
                if (!GLib.FileUtils.get_contents ("/proc/cpuinfo", out cpuinfo)) {
                    return;
                }
            } catch (GLib.FileError e) {
                return;
            }
            if (is_legacy_intel_cpu (cpuinfo)) {
                string renderer = (Gtk.get_minor_version () >= 14) ? "ngl" : "gl";
                GLib.Environment.set_variable ("GSK_RENDERER", renderer, false);
            }
        }

        private static bool is_legacy_intel_cpu (string cpuinfo) {
            if (!cpuinfo.contains ("GenuineIntel")) {
                return false;
            }
            int family = -1;
            int model = -1;
            foreach (string line in cpuinfo.split ("\n")) {
                int colon = line.index_of_char (':');
                if (colon < 0) continue;
                string key = line.substring (0, colon).strip ();
                string val = line.substring (colon + 1).strip ();
                if (key == "cpu family") {
                    family = int.parse (val);
                } else if (key == "model") {
                    model = int.parse (val);
                } else if (key == "model name") {
                    string lower = val.down ();
                    if (lower.contains ("sandy bridge") || lower.contains ("ivy bridge") || lower.contains ("haswell")) {
                        return true;
                    }
                }
                if (family == 6 && (model == 42 || model == 45 || model == 58 || model == 60 ||
                                    model == 62 || model == 63 || model == 69 || model == 70)) {
                    return true;
                }
            }
            return false;
        }

        public static int main (string[] args) {
            Intl.setlocale (LocaleCategory.ALL, "");
            Intl.bindtextdomain (Config.GETTEXT_PACKAGE, Config.LOCALEDIR);
            Intl.bind_textdomain_codeset (Config.GETTEXT_PACKAGE, "UTF-8");
            Intl.textdomain (Config.GETTEXT_PACKAGE);

            if (!GLib.FileUtils.test ("/.flatpak-info", GLib.FileTest.EXISTS)) {
                GLib.Environment.set_variable ("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1", false);
            }
            configure_legacy_renderer ();
            GtkSource.init ();

            var app = new Application ();
            return app.run (args);
        }
    }
}
