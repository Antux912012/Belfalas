/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;
using Belfalas.Widgets;

namespace Belfalas {

    public class Application : Adw.Application {
        private bool smoke_test = false;
        private Gee.HashMap<string, Window> uri_registry = new Gee.HashMap<string, Window> ();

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
        }

        protected override int handle_local_options (GLib.VariantDict options) {
            if (options.contains ("smoke-test")) {
                smoke_test = true;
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
            }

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
        }

        private void apply_saved_color_scheme () {
            var style_mgr = Adw.StyleManager.get_default ();
            switch (Belfalas.Services.Settings.get_default ().color_scheme) {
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

        protected override void activate () {
            var win = active_window as Window;
            if (win == null) {
                win = new Window (this);
                new Belfalas.Services.StudioCoordinator (win);
            }
            win.present ();

            if (smoke_test) {
                GLib.Idle.add (() => {
                    quit ();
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
                    new Belfalas.Services.StudioCoordinator (target);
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
            var dialog = new Adw.ShortcutsDialog ();

            var file_section = new Adw.ShortcutsSection ("File & Studio");
            file_section.add (new Adw.ShortcutsItem ("New Presentation", "<Control>n"));
            file_section.add (new Adw.ShortcutsItem ("Open Presentation", "<Control>o"));
            file_section.add (new Adw.ShortcutsItem ("Save Presentation", "<Control>s"));
            file_section.add (new Adw.ShortcutsItem ("Save As", "<Control><Shift>s"));
            file_section.add (new Adw.ShortcutsItem ("Undo", "<Control>z"));
            file_section.add (new Adw.ShortcutsItem ("Redo", "<Control><Shift>z"));
            file_section.add (new Adw.ShortcutsItem ("Preferences", "<Control>comma"));
            file_section.add (new Adw.ShortcutsItem ("Quit", "<Control>q"));
            dialog.add (file_section);

            var present_section = new Adw.ShortcutsSection ("Presenter Cockpit");
            present_section.add (new Adw.ShortcutsItem ("Start Presentation", "F5"));
            present_section.add (new Adw.ShortcutsItem ("Next Slide / Step", "Right space Page_Down"));
            present_section.add (new Adw.ShortcutsItem ("Previous Slide / Step", "Left Page_Up"));
            present_section.add (new Adw.ShortcutsItem ("Blackout Screen", "B period"));
            present_section.add (new Adw.ShortcutsItem ("Whiteout Screen", "W comma"));
            present_section.add (new Adw.ShortcutsItem ("Toggle Laser Pointer", "L"));
            present_section.add (new Adw.ShortcutsItem ("Jump to Slide (Presenter)", "G"));
            present_section.add (new Adw.ShortcutsItem ("Exit Presentation", "Escape"));
            dialog.add (present_section);

            dialog.present (active_window);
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

        public static int main (string[] args) {
            Intl.setlocale (LocaleCategory.ALL, "");
            Intl.bindtextdomain (Config.GETTEXT_PACKAGE, Config.LOCALEDIR);
            Intl.bind_textdomain_codeset (Config.GETTEXT_PACKAGE, "UTF-8");
            Intl.textdomain (Config.GETTEXT_PACKAGE);

            var app = new Application ();
            return app.run (args);
        }
    }
}
