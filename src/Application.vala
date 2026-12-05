/* Copyright (c) 2026 Antonio De Gaetano
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;
using Belfalas.Widgets;

namespace Belfalas {

    public class Application : Adw.Application {
        private bool smoke_test = false;
        private bool smoke_test_canvas = false;
        private string? screenshot_dir = null;
        private Gee.HashMap<string, Window> uri_registry = new Gee.HashMap<string, Window> ();
        private Gtk.CssProvider? accent_css_provider = null;
        public string active_gsk_backend { get; private set; default = "Auto"; }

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

            add_main_option (
                "capture-screenshots",
                0,
                GLib.OptionFlags.NONE,
                GLib.OptionArg.STRING,
                "Capture 5 studio screenshots into DIR and exit",
                "DIR"
            );
        }

        protected override int handle_local_options (GLib.VariantDict options) {
            if (options.contains ("smoke-test")) {
                smoke_test = true;
            }
            if (options.contains ("smoke-test-canvas")) {
                smoke_test_canvas = true;
            }
            string? sdir = null;
            if (options.lookup ("capture-screenshots", "s", out sdir) && sdir != null && sdir.length > 0) {
                screenshot_dir = sdir;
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
            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings != null) {
                gtk_settings.notify["gtk-enable-animations"].connect (() => apply_saved_color_scheme ());
            }
            window_added.connect ((w) => {
                apply_window_theme_classes (w, Belfalas.Services.Settings.get_default ().app_theme == "sepia");
                w.map.connect (() => probe_gsk_renderer (w));
            });

            apply_saved_color_scheme ();

            var quit_action = new GLib.SimpleAction ("quit", null);
            quit_action.activate.connect (() => {
                var wins = new Gee.ArrayList<Gtk.Window> ();
                foreach (var w in get_windows ()) {
                    wins.add (w);
                }
                if (wins.size == 0) {
                    quit ();
                    return;
                }
                foreach (var w in wins) {
                    w.close ();
                }
            });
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

        private static void set_css_class (Gtk.Widget w, string cls, bool enabled) {
            if (enabled) {
                if (!w.has_css_class (cls)) {
                    w.add_css_class (cls);
                }
            } else {
                if (w.has_css_class (cls)) {
                    w.remove_css_class (cls);
                }
            }
        }

        private static void apply_window_theme_classes (Gtk.Window w, bool is_sepia) {
            set_css_class (w, "belfalas-sepia", is_sepia);

            var settings = Belfalas.Services.Settings.get_default ();
            var gtk_settings = Gtk.Settings.get_default ();
            bool system_reduced = (gtk_settings != null && !gtk_settings.gtk_enable_animations);
            int physics = settings.animation_physics;
            bool reduced = system_reduced || (physics == (int) AnimationPhysics.INSTANT);

            set_css_class (w, "reduced-motion", reduced);
            set_css_class (w, "physics-crisp", !reduced && physics == (int) AnimationPhysics.CRISP);
            set_css_class (w, "physics-smooth", !reduced && physics == (int) AnimationPhysics.SMOOTH);

            var bwin = w as Window;
            if (bwin != null) {
                bwin.apply_animation_physics ();
            }
        }

        private void probe_gsk_renderer (Gtk.Window w) {
            var renderer = w.get_renderer ();
            if (renderer == null) return;
            string tname = GLib.Type.from_instance (renderer).name ().down ();
            if (tname.contains ("vulkan")) {
                active_gsk_backend = "Vulkan";
            } else if (tname.contains ("ngl")) {
                active_gsk_backend = "NGL";
            } else if (tname.contains ("gl")) {
                active_gsk_backend = "GL";
            } else if (tname.contains ("cairo")) {
                active_gsk_backend = "Cairo";
            } else {
                active_gsk_backend = GLib.Type.from_instance (renderer).name ();
            }
            string? requested = GLib.Environment.get_variable ("GSK_RENDERER");
            if (requested != null && requested.down () == "vulkan" && active_gsk_backend != "Vulkan") {
                warning ("GSK_RENDERER=vulkan was requested, but active renderer fell back cleanly to %s", active_gsk_backend);
            }
        }

        private void apply_accent_color_css (string accent_name) {
            if (accent_css_provider == null) return;
            string hex = Belfalas.Widgets.AccentColorSelectorWidget.get_hex_color (accent_name);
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
            } else if (screenshot_dir != null) {
                string out_dir = screenshot_dir;
                DirUtils.create_with_parents (out_dir, 0755);
                win.set_default_size (1200, 760);
                GLib.Timeout.add (450, () => {
                    capture_window_png (win, Path.build_filename (out_dir, "01-welcome.png"));
                    win.create_default_presentation (Belfalas.Models.EngineKind.CANVAS);
                    GLib.Timeout.add (550, () => {
                        capture_window_png (win, Path.build_filename (out_dir, "02-canvas-studio.png"));
                        win.create_default_presentation (Belfalas.Models.EngineKind.WEB_MARKDOWN);
                        GLib.Timeout.add (900, () => {
                            capture_window_png (win, Path.build_filename (out_dir, "03-web-studio.png"));
                            win.create_default_presentation (Belfalas.Models.EngineKind.LATEX_BEAMER);
                            GLib.Timeout.add (900, () => {
                                capture_window_png (win, Path.build_filename (out_dir, "04-beamer-studio.png"));
                                win.activate_action ("elrond-ai", null);
                                GLib.Timeout.add (450, () => {
                                    capture_window_png (win, Path.build_filename (out_dir, "05-elrond-ai.png"));
                                    quit ();
                                    return GLib.Source.REMOVE;
                                });
                                return GLib.Source.REMOVE;
                            });
                            return GLib.Source.REMOVE;
                        });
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
            about.developer_name = "Antonio De Gaetano";
            about.comments = "Craft clear slides, visually or in code.\n\nThis program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.";
            about.copyright = "© 2026 Antonio De Gaetano";
            about.license_type = Gtk.License.GPL_3_0;
            about.website = "https://github.com/Antux912012/Belfalas";
            about.issue_url = "https://github.com/Antux912012/Belfalas/issues";
            about.add_link ("Imladris Scientific Workbench (Middle-Earth Suite)", "https://github.com/Antux912012/imladris");
            about.add_link ("Imladris on Web (Middle-Earth Suite)", "https://github.com/Antux912012/imladris-on-web");
            about.add_credit_section ("Middle-Earth Suite (Sister Projects)", {
                "Imladris — Scientific Notebook, Bioinformatics & Quarto IDE",
                "Imladris on Web — Collaborative Browser Workbench"
            });
            about.add_credit_section ("Inspired By", { "Spice-Up (Felipe Escoto)" });
            about.add_credit_section ("Background Patterns", { "SubtlePatterns (CC BY-SA 3.0)" });
            about.present (active_window);
        }

        public void show_shortcuts_dialog () {
            var win = (Gtk.ShortcutsWindow) GLib.Object.new (
                typeof (Gtk.ShortcutsWindow),
                transient_for: active_window,
                modal: true
            );

            var section = (Gtk.ShortcutsSection) GLib.Object.new (
                typeof (Gtk.ShortcutsSection),
                section_name: "shortcuts",
                title: "Shortcuts",
                max_height: 12
            );

            var file_group = (Gtk.ShortcutsGroup) GLib.Object.new (
                typeof (Gtk.ShortcutsGroup),
                title: "File & Navigation"
            );
            file_group.add_shortcut (make_shortcut ("Command Palette", "<Control>k <Control><Shift>p"));
            file_group.add_shortcut (make_shortcut ("New Presentation", "<Control>n"));
            file_group.add_shortcut (make_shortcut ("Open or Import", "<Control>o"));
            file_group.add_shortcut (make_shortcut ("Save Presentation", "<Control>s"));
            file_group.add_shortcut (make_shortcut ("Save As", "<Control><Shift>s"));
            file_group.add_shortcut (make_shortcut ("Find & Replace", "<Control>f"));
            file_group.add_shortcut (make_shortcut ("Toggle Slide Sorter", "<Control><Shift>o"));
            file_group.add_shortcut (make_shortcut ("Elrond AI Panel", "<Control><Shift>e"));
            file_group.add_shortcut (make_shortcut ("Preferences", "<Control>comma"));
            file_group.add_shortcut (make_shortcut ("Quit", "<Control>q"));
            section.add_group (file_group);

            var canvas_group = (Gtk.ShortcutsGroup) GLib.Object.new (
                typeof (Gtk.ShortcutsGroup),
                title: "Canvas Authoring"
            );
            canvas_group.add_shortcut (make_shortcut ("Undo", "<Control>z"));
            canvas_group.add_shortcut (make_shortcut ("Redo", "<Control><Shift>z"));
            canvas_group.add_shortcut (make_shortcut ("Group Selection", "<Control>g"));
            canvas_group.add_shortcut (make_shortcut ("Ungroup Selection", "<Control><Shift>g"));
            canvas_group.add_shortcut (make_shortcut ("Lock / Unlock Item", "<Control>l"));
            canvas_group.add_shortcut (make_shortcut ("Bring Forward", "<Control>bracketright"));
            canvas_group.add_shortcut (make_shortcut ("Send Backward", "<Control>bracketleft"));
            section.add_group (canvas_group);

            var present_group = (Gtk.ShortcutsGroup) GLib.Object.new (
                typeof (Gtk.ShortcutsGroup),
                title: "Presenter Cockpit"
            );
            present_group.add_shortcut (make_shortcut ("Start Presentation", "F5"));
            present_group.add_shortcut (make_shortcut ("Start from Beginning", "<Shift>F5"));
            present_group.add_shortcut (make_shortcut ("Next Slide / Step", "Right space Page_Down"));
            present_group.add_shortcut (make_shortcut ("Previous Slide / Step", "Left Page_Up"));
            present_group.add_shortcut (make_shortcut ("Blackout Screen", "b period"));
            present_group.add_shortcut (make_shortcut ("Whiteout Screen", "w comma"));
            present_group.add_shortcut (make_shortcut ("Toggle Laser Pointer", "l"));
            present_group.add_shortcut (make_shortcut ("Jump to Slide (Presenter)", "g"));
            present_group.add_shortcut (make_shortcut ("Exit Presentation", "Escape"));
            section.add_group (present_group);

            win.add_section (section);
            win.present ();
        }

        private static Gtk.ShortcutsShortcut make_shortcut (string title, string accel) {
            return (Gtk.ShortcutsShortcut) Object.new (
                typeof (Gtk.ShortcutsShortcut),
                title: title,
                accelerator: accel
            );
        }

        public void show_preferences_dialog () {
            var prefs = new PreferencesDialog (active_gsk_backend);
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

        private static void configure_gpu_renderer_from_ini () {
            bool hw_accel = true;
            int backend = (int) GpuBackend.AUTO;

            string ini_path = Belfalas.Services.Settings.get_hardware_ini_path ();
            if (GLib.FileUtils.test (ini_path, GLib.FileTest.EXISTS)) {
                try {
                    var kf = new GLib.KeyFile ();
                    kf.load_from_file (ini_path, GLib.KeyFileFlags.NONE);
                    if (kf.has_key ("Hardware", "hw_acceleration")) {
                        hw_accel = kf.get_boolean ("Hardware", "hw_acceleration");
                    }
                    if (kf.has_key ("Hardware", "gpu_backend")) {
                        backend = kf.get_integer ("Hardware", "gpu_backend");
                    }
                } catch (GLib.Error e) {
                    warning ("Failed to read hardware.ini: %s", e.message);
                }
            }

            if (!hw_accel || backend == (int) GpuBackend.SOFTWARE_CAIRO) {
                GLib.Environment.set_variable ("GSK_RENDERER", "cairo", false);
                GLib.Environment.set_variable ("WEBKIT_DISABLE_DMABUF_RENDERER", "1", false);
            } else if (backend == (int) GpuBackend.VULKAN) {
                GLib.Environment.set_variable ("GSK_RENDERER", "vulkan", false);
            } else if (backend == (int) GpuBackend.OPENGL) {
                GLib.Environment.set_variable ("GSK_RENDERER", "ngl", false);
            } else {
                configure_legacy_renderer ();
            }
        }

        private static void configure_legacy_renderer () {
            if (GLib.Environment.get_variable ("GSK_RENDERER") != null) {
                return;
            }
            if (has_legacy_intel_igpu_only ()) {
                GLib.Environment.set_variable ("GSK_RENDERER", "ngl", false);
            }
        }

        private static bool has_legacy_intel_igpu_only () {
            bool found_legacy_intel = false;
            try {
                var dir = GLib.Dir.open ("/sys/class/drm");
                string? name;
                while ((name = dir.read_name ()) != null) {
                    if (!name.has_prefix ("card") || name.contains ("-")) {
                        continue;
                    }
                    string dev_dir = Path.build_filename ("/sys/class/drm", name, "device");
                    string vendor_str = "";
                    string device_str = "";
                    if (!GLib.FileUtils.get_contents (Path.build_filename (dev_dir, "vendor"), out vendor_str)) {
                        continue;
                    }
                    string vendor = vendor_str.strip ().down ();
                    // Do not penalize hybrid/discrete AMD (0x1002) or NVIDIA (0x10de) GPUs
                    if (vendor == "0x1002" || vendor == "0x10de") {
                        return false;
                    }
                    if (vendor == "0x8086" &&
                        GLib.FileUtils.get_contents (Path.build_filename (dev_dir, "device"), out device_str)) {
                        uint64 dev_id = 0;
                        if (uint64.try_parse (device_str.strip (), out dev_id, null, 16) &&
                            is_legacy_intel_device_id ((uint) dev_id)) {
                            found_legacy_intel = true;
                        }
                    }
                }
            } catch (GLib.Error e) {
                return false;
            }
            return found_legacy_intel;
        }

        private static bool is_legacy_intel_device_id (uint dev_id) {
            return (dev_id >= 0x0100 && dev_id <= 0x012f)  // Sandy Bridge
                || (dev_id >= 0x0150 && dev_id <= 0x016f)  // Ivy Bridge
                || (dev_id >= 0x0400 && dev_id <= 0x042f)  // Haswell Desktop/Mobile
                || (dev_id >= 0x0a00 && dev_id <= 0x0a2f)  // Haswell ULT
                || (dev_id >= 0x0d00 && dev_id <= 0x0d3f)  // Haswell CRW
                || (dev_id >= 0x0f30 && dev_id <= 0x0f3f)  // Bay Trail
                || (dev_id >= 0x1600 && dev_id <= 0x163f); // Broadwell
        }

        private static void capture_window_png (Window win, string out_path) {
            var paintable = new Gtk.WidgetPaintable (win);
            int w = int.max (1, win.get_width ());
            int h = int.max (1, win.get_height ());
            var snapshot = new Gtk.Snapshot ();
            paintable.snapshot (snapshot, (double) w, (double) h);
            var node = snapshot.to_node ();
            if (node == null) return;
            var renderer = win.get_renderer ();
            if (renderer == null) return;
            var rect = Graphene.Rect () {
                origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                size = Graphene.Size () { width = (float) w, height = (float) h }
            };
            var tex = renderer.render_texture (node, rect);
            tex.save_to_png (out_path);
        }

        public static int main (string[] args) {
            Intl.setlocale (LocaleCategory.ALL, "");
            Intl.bindtextdomain (Config.GETTEXT_PACKAGE, Config.LOCALEDIR);
            Intl.bind_textdomain_codeset (Config.GETTEXT_PACKAGE, "UTF-8");
            Intl.textdomain (Config.GETTEXT_PACKAGE);

            if (!GLib.FileUtils.test ("/.flatpak-info", GLib.FileTest.EXISTS)) {
                GLib.Environment.set_variable ("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1", false);
            }
            bool is_headless_test = false;
            foreach (string arg in args) {
                if (arg == "--smoke-test" || arg == "--smoke-test-canvas" || arg.has_prefix ("--capture-screenshots")) {
                    GLib.Environment.set_variable ("GSK_RENDERER", "cairo", false);
                    is_headless_test = true;
                    break;
                }
            }
            if (!is_headless_test && GLib.Environment.get_variable ("GSK_RENDERER") == null) {
                configure_gpu_renderer_from_ini ();
            }
            GtkSource.init ();

            var app = new Application ();
            return app.run (args);
        }
    }
}
