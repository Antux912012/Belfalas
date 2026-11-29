/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Services {

    public class Settings : GLib.Object {
        private static Settings? _instance = null;
        public GLib.Settings schema { get; private set; }

        public static Settings get_default () {
            if (_instance == null) {
                _instance = new Settings ();
            }
            return _instance;
        }

        private Settings () {
            schema = new GLib.Settings (Belfalas.Config.APP_ID);
        }

        public int window_width {
            get { return schema.get_int ("window-width"); }
            set { schema.set_int ("window-width", value); }
        }

        public int window_height {
            get { return schema.get_int ("window-height"); }
            set { schema.set_int ("window-height", value); }
        }

        public bool window_maximized {
            get { return schema.get_boolean ("window-maximized"); }
            set { schema.set_boolean ("window-maximized", value); }
        }

        public string color_scheme {
            owned get { return schema.get_string ("color-scheme"); }
            set { schema.set_string ("color-scheme", value); }
        }

        public bool canvas_dark_stage {
            get { return schema.get_boolean ("canvas-dark-stage"); }
            set { schema.set_boolean ("canvas-dark-stage", value); }
        }

        public bool inspector_visible {
            get { return schema.get_boolean ("inspector-visible"); }
            set { schema.set_boolean ("inspector-visible", value); }
        }

        public string default_engine {
            owned get { return schema.get_string ("default-engine"); }
            set { schema.set_string ("default-engine", value); }
        }

        public string editor_font {
            owned get { return schema.get_string ("editor-font"); }
            set { schema.set_string ("editor-font", value); }
        }

        public bool editor_show_line_numbers {
            get { return schema.get_boolean ("editor-show-line-numbers"); }
            set { schema.set_boolean ("editor-show-line-numbers", value); }
        }

        public bool allow_remote_assets {
            get { return schema.get_boolean ("allow-remote-assets"); }
            set { schema.set_boolean ("allow-remote-assets", value); }
        }

        public bool beamer_auto_compile {
            get { return schema.get_boolean ("beamer-auto-compile"); }
            set { schema.set_boolean ("beamer-auto-compile", value); }
        }

        public int presenter_target_minutes {
            get { return schema.get_int ("presenter-target-minutes"); }
            set { schema.set_int ("presenter-target-minutes", value); }
        }

        public string[] recent_files {
            owned get { return schema.get_strv ("recent-files"); }
            set { schema.set_strv ("recent-files", value); }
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
