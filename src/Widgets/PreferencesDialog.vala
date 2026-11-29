/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    public class PreferencesDialog : Adw.PreferencesDialog {
        public signal void stage_appearance_changed ();
        public signal void editor_settings_changed ();

        public PreferencesDialog () {
            Object (title: "Preferences");
        }

        construct {
            var settings = Belfalas.Services.Settings.get_default ();

            // Appearance Page
            var appearance_page = new Adw.PreferencesPage ();
            appearance_page.title = "Appearance";
            appearance_page.icon_name = "applications-graphics-symbolic";

            var theme_group = new Adw.PreferencesGroup ();
            theme_group.title = "Theme";

            var scheme_row = new Adw.ComboRow ();
            scheme_row.title = "Color Scheme";
            scheme_row.model = new Gtk.StringList ({ "Follow System", "Light", "Dark" });
            switch (settings.color_scheme) {
                case "light": scheme_row.selected = 1; break;
                case "dark": scheme_row.selected = 2; break;
                default: scheme_row.selected = 0; break;
            }
            scheme_row.notify["selected"].connect (() => {
                var style_mgr = Adw.StyleManager.get_default ();
                switch (scheme_row.selected) {
                    case 1:
                        settings.color_scheme = "light";
                        style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                        break;
                    case 2:
                        settings.color_scheme = "dark";
                        style_mgr.color_scheme = Adw.ColorScheme.FORCE_DARK;
                        break;
                    default:
                        settings.color_scheme = "system";
                        style_mgr.color_scheme = Adw.ColorScheme.DEFAULT;
                        break;
                }
            });
            theme_group.add (scheme_row);

            var dark_stage_row = new Adw.SwitchRow ();
            dark_stage_row.title = "Dark Stage Backdrop";
            dark_stage_row.subtitle = "Use a dark neutral mat around the slide canvas";
            dark_stage_row.active = settings.canvas_dark_stage;
            dark_stage_row.notify["active"].connect (() => {
                settings.canvas_dark_stage = dark_stage_row.active;
                stage_appearance_changed ();
            });
            theme_group.add (dark_stage_row);

            appearance_page.add (theme_group);
            add (appearance_page);

            // Editor & Presenter Page
            var studio_page = new Adw.PreferencesPage ();
            studio_page.title = "Editor & Presenter";
            studio_page.icon_name = "preferences-other-symbolic";

            var editor_group = new Adw.PreferencesGroup ();
            editor_group.title = "Code Editor";

            var font_row = new Adw.ActionRow ();
            font_row.title = "Editor Font";
            var font_dialog = new Gtk.FontDialog ();
            var font_btn = new Gtk.FontDialogButton (font_dialog);
            font_btn.valign = Gtk.Align.CENTER;
            font_btn.font_desc = Pango.FontDescription.from_string (settings.editor_font);
            font_btn.notify["font-desc"].connect (() => {
                if (font_btn.font_desc != null) {
                    settings.editor_font = font_btn.font_desc.to_string ();
                    editor_settings_changed ();
                }
            });
            font_row.add_suffix (font_btn);
            editor_group.add (font_row);

            var line_num_row = new Adw.SwitchRow ();
            line_num_row.title = "Show Line Numbers";
            line_num_row.active = settings.editor_show_line_numbers;
            line_num_row.notify["active"].connect (() => {
                settings.editor_show_line_numbers = line_num_row.active;
                editor_settings_changed ();
            });
            editor_group.add (line_num_row);

            var beamer_auto_row = new Adw.SwitchRow ();
            beamer_auto_row.title = "Auto-Compile Beamer Decks";
            beamer_auto_row.subtitle = "Compile trusted LaTeX sources automatically after edits";
            beamer_auto_row.active = settings.beamer_auto_compile;
            beamer_auto_row.notify["active"].connect (() => {
                settings.beamer_auto_compile = beamer_auto_row.active;
            });
            editor_group.add (beamer_auto_row);

            studio_page.add (editor_group);

            var presenter_group = new Adw.PreferencesGroup ();
            presenter_group.title = "Presenter Cockpit";

            var target_row = new Adw.SpinRow.with_range (0.0, 240.0, 1.0);
            target_row.title = "Target Talk Duration (Minutes)";
            target_row.subtitle = "Set to 0 to disable the pacing bar";
            target_row.value = settings.presenter_target_minutes;
            target_row.notify["value"].connect (() => {
                settings.presenter_target_minutes = (int) target_row.value;
            });
            presenter_group.add (target_row);

            studio_page.add (presenter_group);
            add (studio_page);
        }
    }
}
