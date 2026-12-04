/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    public class PreferencesDialog : Adw.PreferencesDialog {
        public signal void stage_appearance_changed ();
        public signal void editor_settings_changed ();

        private struct AccentSwatch {
            public string id;
            public string label;
        }

        private const AccentSwatch[] ACCENT_SWATCHES = {
            { "blue", "Blue" },
            { "teal", "Teal" },
            { "green", "Green" },
            { "amber", "Amber" },
            { "coral", "Coral" },
            { "violet", "Violet" },
            { "slate", "Slate" }
        };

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
            scheme_row.subtitle = "Choose the interface appearance";
            scheme_row.model = new Gtk.StringList ({
                "Follow System",
                "Light",
                "Eye-Friendly Sepia",
                "Dark"
            });

            string active_theme = settings.app_theme;
            if (active_theme == "system" && settings.color_scheme != "system") {
                active_theme = settings.color_scheme;
            }
            switch (active_theme) {
                case "light":
                    scheme_row.selected = 1;
                    break;
                case "sepia":
                    scheme_row.selected = 2;
                    break;
                case "dark":
                    scheme_row.selected = 3;
                    break;
                default:
                    scheme_row.selected = 0;
                    break;
            }

            scheme_row.notify["selected"].connect (() => {
                var style_mgr = Adw.StyleManager.get_default ();
                switch (scheme_row.selected) {
                    case 1:
                        settings.app_theme = "light";
                        settings.color_scheme = "light";
                        style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                        break;
                    case 2:
                        settings.app_theme = "sepia";
                        settings.color_scheme = "light";
                        style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                        break;
                    case 3:
                        settings.app_theme = "dark";
                        settings.color_scheme = "dark";
                        style_mgr.color_scheme = Adw.ColorScheme.FORCE_DARK;
                        break;
                    default:
                        settings.app_theme = "system";
                        settings.color_scheme = "system";
                        style_mgr.color_scheme = Adw.ColorScheme.DEFAULT;
                        break;
                }
                stage_appearance_changed ();
            });
            theme_group.add (scheme_row);

            var accent_row = new Adw.ActionRow ();
            accent_row.title = "Accent Color";
            accent_row.subtitle = "Highlight color for active controls and selections";

            var dot_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            dot_box.valign = Gtk.Align.CENTER;

            string current_accent = settings.accent_color;
            Gtk.ToggleButton? leader = null;
            bool matched_accent = false;

            foreach (var swatch in ACCENT_SWATCHES) {
                var dot = new Gtk.ToggleButton ();
                dot.add_css_class ("belfalas-accent-dot");
                dot.add_css_class ("accent-" + swatch.id);
                dot.tooltip_text = swatch.label;
                dot.valign = Gtk.Align.CENTER;
                dot.halign = Gtk.Align.CENTER;

                if (leader == null) {
                    leader = dot;
                } else {
                    dot.set_group (leader);
                }

                if (current_accent == swatch.id) {
                    dot.active = true;
                    matched_accent = true;
                }

                string swatch_id = swatch.id;
                dot.toggled.connect (() => {
                    if (dot.active && settings.accent_color != swatch_id) {
                        settings.accent_color = swatch_id;
                        stage_appearance_changed ();
                    }
                });
                dot_box.append (dot);
            }
            if (!matched_accent && leader != null) {
                leader.active = true;
            }

            accent_row.add_suffix (dot_box);
            theme_group.add (accent_row);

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
            string font_str = (settings.editor_font.strip ().length > 0) ? settings.editor_font : "Monospace 11";
            font_btn.font_desc = Pango.FontDescription.from_string (font_str);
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

            // Elrond AI Page
            var ai_page = new Adw.PreferencesPage ();
            ai_page.title = "Elrond AI";
            ai_page.icon_name = "applications-science-symbolic";

            var ai_group = new Adw.PreferencesGroup ();
            ai_group.title = "Elrond AI Provider";
            ai_group.description = "Configure a local or cloud AI model for slide drafting and speaker notes. API keys are stored locally with 0600 permissions.";

            var ai = ElrondAiService.get_default ();
            var all_providers = ElrondProvider.all ();
            var provider_names = new Gtk.StringList (null);
            uint active_idx = 0;
            for (uint i = 0; i < all_providers.length; i++) {
                provider_names.append (all_providers[i].get_display_name ());
                if (all_providers[i] == ai.active_provider) {
                    active_idx = i;
                }
            }

            var provider_row = new Adw.ComboRow ();
            provider_row.title = "Provider";
            provider_row.model = provider_names;
            provider_row.selected = active_idx;
            ai_group.add (provider_row);

            var model_row = new Adw.EntryRow ();
            model_row.title = "Model";
            ai_group.add (model_row);

            var endpoint_row = new Adw.EntryRow ();
            endpoint_row.title = "Endpoint URL";
            ai_group.add (endpoint_row);

            var api_key_row = new Adw.PasswordEntryRow ();
            api_key_row.title = "API Key";
            ai_group.add (api_key_row);

            bool syncing_ai = false;
            void load_provider_fields (ElrondProvider prov) {
                syncing_ai = true;
                var cfg = ai.get_config_for (prov);
                model_row.text = cfg.model.strip ().length > 0 ? cfg.model : prov.get_default_model ();
                endpoint_row.text = cfg.endpoint.strip ().length > 0 ? cfg.endpoint : prov.get_default_endpoint ();
                api_key_row.text = cfg.api_key;
                api_key_row.sensitive = prov.requires_api_key ();
                syncing_ai = false;
            }

            void save_provider_fields () {
                if (syncing_ai) return;
                uint idx = provider_row.selected;
                if (idx >= all_providers.length) return;
                var prov = all_providers[idx];
                ai.set_provider_config (prov, endpoint_row.text, model_row.text, api_key_row.text);
            }

            load_provider_fields (ai.active_provider);

            provider_row.notify["selected"].connect (() => {
                uint idx = provider_row.selected;
                if (idx >= all_providers.length) return;
                var prov = all_providers[idx];
                ai.active_provider = prov;
                load_provider_fields (prov);
            });

            model_row.changed.connect (() => save_provider_fields ());
            endpoint_row.changed.connect (() => save_provider_fields ());
            api_key_row.changed.connect (() => save_provider_fields ());

            ai_page.add (ai_group);
            add (ai_page);
        }
    }
}
