/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Services {

    public enum GpuBackend {
        AUTO = 0,
        OPENGL = 1,
        VULKAN = 2,
        SOFTWARE_CAIRO = 3
    }

    public enum AnimationPhysics {
        CRISP = 0,
        INSTANT = 1,
        SMOOTH = 2
    }

    public class Settings : GLib.Object {
        private static Settings? _instance = null;
        public GLib.Settings? schema { get; private set; default = null; }
        private GLib.SettingsSchema? resolved_schema = null;

        // In-memory fallback fields used when GSettings schema is not installed
        private int _window_width = 1280;
        private int _window_height = 800;
        private bool _window_maximized = false;
        private string _color_scheme = "system";
        private bool _canvas_dark_stage = true;
        private bool _inspector_visible = true;
        private string _default_engine = "canvas";
        private string _editor_font = "Monospace 11";
        private bool _editor_show_line_numbers = true;
        private bool _allow_remote_assets = false;
        private bool _beamer_auto_compile = true;
        private int _presenter_target_minutes = 0;
        private bool _first_run_completed = false;
        private string _working_folder = "";
        private string _app_theme = "system";
        private string _accent_color = "blue";
        private string _color_palette = "adwaita";
        private bool _hw_acceleration = true;
        private int _gpu_backend = 0;
        private int _animation_physics = 0;
        private bool _grid_enabled = false;
        private int _grid_size = 32;
        private bool _snap_to_grid = false;
        private int _export_png_dpi = 150;
        private int _handout_slides_per_page = 4;
        private bool _show_ribbon_toolbar = true;
        private string[] _recent_files = {};

        public static Settings get_default () {
            if (_instance == null) {
                _instance = new Settings ();
            }
            return _instance;
        }

        private Settings () {
            var src = GLib.SettingsSchemaSource.get_default ();
            if (src != null) {
                resolved_schema = src.lookup (Belfalas.Config.APP_ID, true);
            }
            if (resolved_schema != null) {
                schema = new GLib.Settings (Belfalas.Config.APP_ID);
            } else {
                warning ("GSettings schema '%s' not found; using in-memory defaults.", Belfalas.Config.APP_ID);
            }
        }

        private bool has_key (string key) {
            return schema != null && resolved_schema != null && resolved_schema.has_key (key);
        }

        public int window_width {
            get { return (schema != null) ? schema.get_int ("window-width") : _window_width; }
            set {
                if (schema != null) schema.set_int ("window-width", value);
                else _window_width = value;
            }
        }

        public int window_height {
            get { return (schema != null) ? schema.get_int ("window-height") : _window_height; }
            set {
                if (schema != null) schema.set_int ("window-height", value);
                else _window_height = value;
            }
        }

        public bool window_maximized {
            get { return (schema != null) ? schema.get_boolean ("window-maximized") : _window_maximized; }
            set {
                if (schema != null) schema.set_boolean ("window-maximized", value);
                else _window_maximized = value;
            }
        }

        public string color_scheme {
            owned get { return (schema != null) ? schema.get_string ("color-scheme") : _color_scheme; }
            set {
                if (schema != null) schema.set_string ("color-scheme", value);
                else _color_scheme = value;
                appearance_changed ();
            }
        }

        public bool canvas_dark_stage {
            get { return (schema != null) ? schema.get_boolean ("canvas-dark-stage") : _canvas_dark_stage; }
            set {
                if (schema != null) schema.set_boolean ("canvas-dark-stage", value);
                else _canvas_dark_stage = value;
            }
        }

        public bool inspector_visible {
            get { return (schema != null) ? schema.get_boolean ("inspector-visible") : _inspector_visible; }
            set {
                if (schema != null) schema.set_boolean ("inspector-visible", value);
                else _inspector_visible = value;
            }
        }

        public string default_engine {
            owned get { return (schema != null) ? schema.get_string ("default-engine") : _default_engine; }
            set {
                if (schema != null) schema.set_string ("default-engine", value);
                else _default_engine = value;
            }
        }

        public string editor_font {
            owned get { return (schema != null) ? schema.get_string ("editor-font") : _editor_font; }
            set {
                if (schema != null) schema.set_string ("editor-font", value);
                else _editor_font = value;
            }
        }

        public bool editor_show_line_numbers {
            get { return (schema != null) ? schema.get_boolean ("editor-show-line-numbers") : _editor_show_line_numbers; }
            set {
                if (schema != null) schema.set_boolean ("editor-show-line-numbers", value);
                else _editor_show_line_numbers = value;
            }
        }

        public bool allow_remote_assets {
            get { return (schema != null) ? schema.get_boolean ("allow-remote-assets") : _allow_remote_assets; }
            set {
                if (schema != null) schema.set_boolean ("allow-remote-assets", value);
                else _allow_remote_assets = value;
            }
        }

        public bool beamer_auto_compile {
            get { return (schema != null) ? schema.get_boolean ("beamer-auto-compile") : _beamer_auto_compile; }
            set {
                if (schema != null) schema.set_boolean ("beamer-auto-compile", value);
                else _beamer_auto_compile = value;
            }
        }

        public int presenter_target_minutes {
            get { return (schema != null) ? schema.get_int ("presenter-target-minutes") : _presenter_target_minutes; }
            set {
                if (schema != null) schema.set_int ("presenter-target-minutes", value);
                else _presenter_target_minutes = value;
            }
        }

        public bool first_run_completed {
            get { return (schema != null) ? schema.get_boolean ("first-run-completed") : _first_run_completed; }
            set {
                if (schema != null) schema.set_boolean ("first-run-completed", value);
                else _first_run_completed = value;
            }
        }

        public string working_folder {
            owned get { return (schema != null) ? schema.get_string ("working-folder") : _working_folder; }
            set {
                if (schema != null) schema.set_string ("working-folder", value);
                else _working_folder = value;
            }
        }

        public signal void appearance_changed ();

        public string app_theme {
            owned get { return has_key ("app-theme") ? schema.get_string ("app-theme") : _app_theme; }
            set {
                if (has_key ("app-theme")) schema.set_string ("app-theme", value);
                _app_theme = value;
                appearance_changed ();
            }
        }

        public string accent_color {
            owned get { return has_key ("accent-color") ? schema.get_string ("accent-color") : _accent_color; }
            set {
                if (has_key ("accent-color")) schema.set_string ("accent-color", value);
                _accent_color = value;
                appearance_changed ();
            }
        }

        public string color_palette {
            owned get { return has_key ("color-palette") ? schema.get_string ("color-palette") : _color_palette; }
            set {
                if (has_key ("color-palette")) schema.set_string ("color-palette", value);
                _color_palette = value;
                appearance_changed ();
            }
        }

        public bool hw_acceleration {
            get { return has_key ("hw-acceleration") ? schema.get_boolean ("hw-acceleration") : _hw_acceleration; }
            set {
                if (has_key ("hw-acceleration")) schema.set_boolean ("hw-acceleration", value);
                _hw_acceleration = value;
                persist_hardware_ini ();
            }
        }

        public int gpu_backend {
            get { return has_key ("gpu-backend") ? schema.get_int ("gpu-backend") : _gpu_backend; }
            set {
                int clamped = value.clamp (0, 3);
                if (has_key ("gpu-backend")) schema.set_int ("gpu-backend", clamped);
                _gpu_backend = clamped;
                persist_hardware_ini ();
            }
        }

        public int animation_physics {
            get { return has_key ("animation-physics") ? schema.get_int ("animation-physics") : _animation_physics; }
            set {
                int clamped = value.clamp (0, 2);
                if (has_key ("animation-physics")) schema.set_int ("animation-physics", clamped);
                _animation_physics = clamped;
                persist_hardware_ini ();
                appearance_changed ();
            }
        }

        public bool grid_enabled {
            get { return has_key ("grid-enabled") ? schema.get_boolean ("grid-enabled") : _grid_enabled; }
            set {
                if (has_key ("grid-enabled")) schema.set_boolean ("grid-enabled", value);
                _grid_enabled = value;
                appearance_changed ();
            }
        }

        public int grid_size {
            get { return has_key ("grid-size") ? schema.get_int ("grid-size") : _grid_size; }
            set {
                int clamped = value.clamp (8, 128);
                if (has_key ("grid-size")) schema.set_int ("grid-size", clamped);
                _grid_size = clamped;
                appearance_changed ();
            }
        }

        public bool snap_to_grid {
            get { return has_key ("snap-to-grid") ? schema.get_boolean ("snap-to-grid") : _snap_to_grid; }
            set {
                if (has_key ("snap-to-grid")) schema.set_boolean ("snap-to-grid", value);
                _snap_to_grid = value;
                appearance_changed ();
            }
        }

        public int export_png_dpi {
            get { return has_key ("export-png-dpi") ? schema.get_int ("export-png-dpi") : _export_png_dpi; }
            set {
                int clamped = value.clamp (72, 600);
                if (has_key ("export-png-dpi")) schema.set_int ("export-png-dpi", clamped);
                _export_png_dpi = clamped;
            }
        }

        public int handout_slides_per_page {
            get { return has_key ("handout-slides-per-page") ? schema.get_int ("handout-slides-per-page") : _handout_slides_per_page; }
            set {
                int normalized = (value == 2 || value == 4 || value == 6) ? value : 4;
                if (has_key ("handout-slides-per-page")) schema.set_int ("handout-slides-per-page", normalized);
                _handout_slides_per_page = normalized;
            }
        }

        public bool show_ribbon_toolbar {
            get { return has_key ("show-ribbon-toolbar") ? schema.get_boolean ("show-ribbon-toolbar") : _show_ribbon_toolbar; }
            set {
                if (has_key ("show-ribbon-toolbar")) schema.set_boolean ("show-ribbon-toolbar", value);
                _show_ribbon_toolbar = value;
            }
        }

        public static string get_hardware_ini_path () {
            return Path.build_filename (GLib.Environment.get_user_config_dir (), "belfalas", "hardware.ini");
        }

        public void persist_hardware_ini () {
            try {
                string path = get_hardware_ini_path ();
                DirUtils.create_with_parents (Path.get_dirname (path), 0755);

                var kf = new GLib.KeyFile ();
                if (GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                    try {
                        kf.load_from_file (path, GLib.KeyFileFlags.KEEP_COMMENTS);
                    } catch (GLib.Error e) {
                        // Overwrite malformed existing ini cleanly
                    }
                }
                kf.set_boolean ("Hardware", "hw_acceleration", hw_acceleration);
                kf.set_integer ("Hardware", "gpu_backend", gpu_backend);
                kf.set_integer ("Hardware", "animation_physics", animation_physics);
                GLib.FileUtils.set_contents (path, kf.to_data ());
            } catch (GLib.Error e) {
                warning ("Failed to persist hardware.ini: %s", e.message);
            }
        }

        public string[] recent_files {
            owned get { return (schema != null) ? schema.get_strv ("recent-files") : _recent_files; }
            set {
                if (schema != null) schema.set_strv ("recent-files", value);
                else _recent_files = value;
            }
        }

        public static bool history_is_enabled () {
            var source = GLib.SettingsSchemaSource.get_default ();
            if (source == null) return true;
            var privacy_schema = source.lookup ("org.gnome.desktop.privacy", true);
            if (privacy_schema == null) return true;
            if (!privacy_schema.has_key ("remember-recent-files")) return true;
            var privacy = new GLib.Settings.full (privacy_schema, null, null);
            return privacy.get_boolean ("remember-recent-files");
        }

        public void add_recent_file (string uri) {
            if (!history_is_enabled ()) return;
            var list = new Gee.ArrayList<string> ();
            list.add (uri);
            foreach (string existing in recent_files) {
                if (existing != uri && list.size < 20) {
                    list.add (existing);
                }
            }
            recent_files = list.to_array ();
        }
    }
}
