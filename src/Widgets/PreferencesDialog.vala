/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    public class PreferencesDialog : Adw.PreferencesDialog {
        public signal void stage_appearance_changed ();
        public signal void editor_settings_changed ();

        private Adw.ActionRow? active_renderer_row = null;
        private Adw.ActionRow? accent_row = null;
        private string? explicit_gsk_backend = null;
        private ulong appearance_changed_hid = 0;

        public PreferencesDialog (string? active_gsk_backend = null) {
            Object (title: "Preferences");
            if (active_gsk_backend != null && active_gsk_backend.strip ().length > 0) {
                set_active_gsk_backend (active_gsk_backend);
            }
        }

        public void set_active_gsk_backend (string backend_name) {
            explicit_gsk_backend = normalize_gsk_backend_name (backend_name);
            if (active_renderer_row != null) {
                active_renderer_row.subtitle = explicit_gsk_backend;
            }
        }

        private static string normalize_gsk_backend_name (string raw) {
            string lower = raw.strip ().down ();
            if (lower.contains ("vulkan")) return "Vulkan";
            if (lower.contains ("ngl")) return "NGL";
            if (lower.contains ("cairo")) return "Cairo";
            if (lower.contains ("gl")) return "GL";
            return raw.strip ().length > 0 ? raw.strip () : "Auto";
        }

        private string detect_active_gsk_backend () {
            if (explicit_gsk_backend != null && explicit_gsk_backend.length > 0) {
                return explicit_gsk_backend;
            }
            var native = this.get_native ();
            if (native != null) {
                var renderer = native.get_renderer ();
                if (renderer != null) {
                    return normalize_gsk_backend_name (renderer.get_type ().name ());
                }
            }
            string? env_renderer = GLib.Environment.get_variable ("GSK_RENDERER");
            if (env_renderer != null && env_renderer.strip ().length > 0) {
                return normalize_gsk_backend_name (env_renderer);
            }
            return "Auto";
        }

        construct {
            var settings = Belfalas.Services.Settings.get_default ();

            // Appearance Page
            var appearance_page = new Adw.PreferencesPage ();
            appearance_page.title = "Appearance";
            appearance_page.icon_name = "applications-graphics-symbolic";

            var theme_group = new Adw.PreferencesGroup ();
            theme_group.title = "Theme";
            theme_group.description = "Choose the interface color scheme and GNOME accent color";

            var theme_row = new Adw.ActionRow ();
            theme_row.title = "Color Scheme";
            theme_row.subtitle = "Follow System, Light, Eye Friendly, or Dark";
            var theme_selector = new ThemeSelectorWidget ();
            theme_selector.theme_selected.connect ((theme_id) => {
                stage_appearance_changed ();
            });
            theme_row.add_suffix (theme_selector);
            theme_group.add (theme_row);

            accent_row = new Adw.ActionRow ();
            accent_row.title = "Accent Color";
            accent_row.subtitle = AccentColorSelectorWidget.get_display_name (settings.accent_color);

            var accent_selector = new AccentColorSelectorWidget ();
            accent_selector.accent_selected.connect ((accent_id, display_name) => {
                if (accent_row != null) {
                    accent_row.subtitle = display_name;
                }
                stage_appearance_changed ();
            });
            appearance_changed_hid = settings.appearance_changed.connect (() => {
                if (accent_row != null) {
                    accent_row.subtitle = AccentColorSelectorWidget.get_display_name (settings.accent_color);
                }
            });
            accent_row.add_suffix (accent_selector);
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

            var hardware_group = new Adw.PreferencesGroup ();
            hardware_group.title = "Hardware & Rendering";
            hardware_group.description = "Configure GPU acceleration, graphics backend, and UI animation physics.";

            active_renderer_row = new Adw.ActionRow ();
            active_renderer_row.title = "Active GSK Renderer";
            active_renderer_row.subtitle = detect_active_gsk_backend ();
            hardware_group.add (active_renderer_row);

            this.realize.connect (() => {
                if (active_renderer_row != null && explicit_gsk_backend == null) {
                    active_renderer_row.subtitle = detect_active_gsk_backend ();
                }
            });

            var hw_row = new Adw.SwitchRow ();
            hw_row.title = "Hardware Acceleration";
            hw_row.subtitle = "Use GPU acceleration for canvas rendering and web previews";
            hw_row.active = settings.hw_acceleration;
            hardware_group.add (hw_row);

            var backend_row = new Adw.ComboRow ();
            backend_row.title = "Graphics Backend";
            backend_row.subtitle = "Requires application restart to take effect";
            backend_row.model = new Gtk.StringList ({
                "Auto",
                "OpenGL",
                "Vulkan",
                "Software (CPU)"
            });
            backend_row.selected = (uint) settings.gpu_backend.clamp (0, 3);
            backend_row.sensitive = hw_row.active;
            backend_row.notify["selected"].connect (() => {
                settings.gpu_backend = (int) backend_row.selected;
            });
            hw_row.notify["active"].connect (() => {
                settings.hw_acceleration = hw_row.active;
                backend_row.sensitive = hw_row.active;
            });
            hardware_group.add (backend_row);

            var physics_row = new Adw.ComboRow ();
            physics_row.title = "Animation Physics";
            physics_row.subtitle = "Control UI transition speed and motion feel";
            physics_row.model = new Gtk.StringList ({
                "Crisp",
                "Instant",
                "Smooth"
            });
            physics_row.selected = (uint) settings.animation_physics.clamp (0, 2);
            physics_row.notify["selected"].connect (() => {
                settings.animation_physics = (int) physics_row.selected;
                stage_appearance_changed ();
            });
            hardware_group.add (physics_row);

            appearance_page.add (hardware_group);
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

            var grid_group = new Adw.PreferencesGroup ();
            grid_group.title = "Authoring & Grid";
            grid_group.description = "Configure canvas alignment guides and coordinate snapping";

            var grid_enabled_row = new Adw.SwitchRow ();
            grid_enabled_row.title = "Show Alignment Grid";
            grid_enabled_row.subtitle = "Display subtle alignment dots over the slide canvas";
            grid_enabled_row.active = settings.grid_enabled;
            grid_enabled_row.notify["active"].connect (() => {
                settings.grid_enabled = grid_enabled_row.active;
                stage_appearance_changed ();
            });
            grid_group.add (grid_enabled_row);

            var snap_row = new Adw.SwitchRow ();
            snap_row.title = "Snap to Grid";
            snap_row.subtitle = "Snap canvas items to grid points during move and resize";
            snap_row.active = settings.snap_to_grid;
            snap_row.notify["active"].connect (() => {
                settings.snap_to_grid = snap_row.active;
                stage_appearance_changed ();
            });
            grid_group.add (snap_row);

            var grid_size_row = new Adw.SpinRow.with_range (8.0, 128.0, 4.0);
            grid_size_row.title = "Grid Spacing (px)";
            grid_size_row.subtitle = "Distance between alignment dots in slide coordinates";
            grid_size_row.value = settings.grid_size;
            grid_size_row.notify["value"].connect (() => {
                settings.grid_size = (int) grid_size_row.value;
                stage_appearance_changed ();
            });
            grid_group.add (grid_size_row);

            studio_page.add (grid_group);

            var export_group = new Adw.PreferencesGroup ();
            export_group.title = "Export & Interop";
            export_group.description = "Default quality and pagination settings for PDF handouts and raster image exports";

            var png_dpi_row = new Adw.SpinRow.with_range (72.0, 600.0, 25.0);
            png_dpi_row.title = "PNG Export Resolution (DPI)";
            png_dpi_row.subtitle = "Higher DPI produces sharper slide images for print and high-resolution displays";
            png_dpi_row.value = settings.export_png_dpi;
            png_dpi_row.notify["value"].connect (() => {
                settings.export_png_dpi = (int) png_dpi_row.value;
            });
            export_group.add (png_dpi_row);

            var handout_row = new Adw.ComboRow ();
            handout_row.title = "Handout Slides per Page";
            handout_row.subtitle = "Number of slides arranged on each printed PDF handout page";
            handout_row.model = new Gtk.StringList ({
                "2 slides per page",
                "4 slides per page",
                "6 slides per page"
            });
            int cur_handout = settings.handout_slides_per_page;
            handout_row.selected = (cur_handout == 2) ? 0u : ((cur_handout == 6) ? 2u : 1u);
            handout_row.notify["selected"].connect (() => {
                switch (handout_row.selected) {
                    case 0:
                        settings.handout_slides_per_page = 2;
                        break;
                    case 2:
                        settings.handout_slides_per_page = 6;
                        break;
                    default:
                        settings.handout_slides_per_page = 4;
                        break;
                }
            });
            export_group.add (handout_row);

            studio_page.add (export_group);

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
                api_key_row.sensitive = prov.requires_api_key () || prov == ElrondProvider.AMAZON_ERGO;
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

            var failover_row = new Adw.SwitchRow ();
            failover_row.title = "Auto Quota Failover";
            failover_row.subtitle = "Automatically fail over across configured free-tier providers (Groq, Gemini, OpenRouter, GitHub Models) on HTTP 429";
            failover_row.active = ai.auto_quota_failover;
            failover_row.notify["active"].connect (() => {
                ai.auto_quota_failover = failover_row.active;
            });
            ai_group.add (failover_row);

            ai_page.add (ai_group);

            // Elrond AI Management Group
            var engine_ctrl = ElrondEngineController.get_default ();
            var model_mgr = new LocalModelManager ();

            var local_group = new Adw.PreferencesGroup ();
            local_group.title = "Elrond AI Management";
            local_group.description = "Inspect local hardware compute tiers, auto-detect local inference servers, and manage offline GGUF models.";

            var hw_tier_row = new Adw.ActionRow ();
            hw_tier_row.title = "Hardware Tier";
            hw_tier_row.subtitle = "Probing system hardware...";
            local_group.add (hw_tier_row);

            engine_ctrl.ensure_hardware_probe_async.begin (false, (obj, res) => {
                var probe = engine_ctrl.ensure_hardware_probe_async.end (res);
                double ram_gib = (double) probe.total_ram_mib / 1024.0;
                hw_tier_row.subtitle = "%s • %.1f GiB RAM • %d physical cores".printf (
                    probe.format_profile_badge (),
                    ram_gib,
                    probe.physical_cores
                );
            });

            var detect_row = new Adw.ActionRow ();
            detect_row.title = "Local Server Auto-Detect";
            detect_row.subtitle = "Scan Ollama (:11434), LM Studio (:1234), llama.cpp (:8081), and vLLM (:8000)";
            var detect_btn = new Gtk.Button.with_label ("Detect");
            detect_btn.valign = Gtk.Align.CENTER;
            detect_btn.clicked.connect (() => {
                detect_btn.sensitive = false;
                detect_row.subtitle = "Probing local servers...";
                engine_ctrl.probe_servers_async.begin ((obj, res) => {
                    bool found = engine_ctrl.probe_servers_async.end (res);
                    detect_btn.sensitive = true;
                    if (found) {
                        detect_row.subtitle = "Detected %s (%s) at %s".printf (
                            engine_ctrl.active_display_name,
                            engine_ctrl.active_model_name,
                            engine_ctrl.active_endpoint
                        );
                        ElrondProvider target_prov = ElrondProvider.LLAMA_CPP;
                        switch (engine_ctrl.active_engine) {
                            case ElrondEngineKind.OLLAMA:
                                target_prov = ElrondProvider.OLLAMA;
                                break;
                            case ElrondEngineKind.LM_STUDIO:
                                target_prov = ElrondProvider.LM_STUDIO;
                                break;
                            case ElrondEngineKind.VLLM:
                                target_prov = ElrondProvider.AMAZON_ERGO;
                                break;
                            default:
                                target_prov = ElrondProvider.LLAMA_CPP;
                                break;
                        }
                        ai.set_provider_config (
                            target_prov,
                            engine_ctrl.active_endpoint,
                            engine_ctrl.active_model_name,
                            ai.get_api_key_for (target_prov)
                        );
                        ai.active_provider = target_prov;
                        for (uint i = 0; i < all_providers.length; i++) {
                            if (all_providers[i] == target_prov) {
                                provider_row.selected = i;
                                break;
                            }
                        }
                        load_provider_fields (target_prov);
                    } else {
                        detect_row.subtitle = "No local AI server found on ports 11434, 1234, 8081, or 8000.";
                    }
                });
            });
            detect_row.add_suffix (detect_btn);
            local_group.add (detect_row);

            var managed_expander = new Adw.ExpanderRow ();
            managed_expander.title = "Managed Local Engine & Models";
            managed_expander.subtitle = "Select a GGUF preset, download/verify weights, and control llama-server";

            var catalog = LocalModelManager.get_catalog ();
            var preset_names = new Gtk.StringList (null);
            foreach (var preset in catalog) {
                preset_names.append ("%s (%s)".printf (preset.name, preset.footprint));
            }

            var preset_row = new Adw.ComboRow ();
            preset_row.title = "Model Preset";
            preset_row.model = preset_names;
            managed_expander.add_row (preset_row);

            var download_row = new Adw.ActionRow ();
            download_row.title = "Local Model Weights";
            var download_btn = new Gtk.Button.with_label ("Download / Verify");
            download_btn.valign = Gtk.Align.CENTER;
            download_row.add_suffix (download_btn);
            managed_expander.add_row (download_row);

            var server_row = new Adw.ActionRow ();
            server_row.title = "Managed llama-server";
            var server_btn = new Gtk.Button.with_label (
                engine_ctrl.is_managed_running ? "Stop Server" : "Start Server"
            );
            server_btn.valign = Gtk.Align.CENTER;
            server_row.add_suffix (server_btn);
            managed_expander.add_row (server_row);

            LocalModelPreset? get_selected_preset () {
                uint idx = preset_row.selected;
                if (idx >= catalog.size) return null;
                return catalog[(int) idx];
            }

            void refresh_preset_status () {
                var preset = get_selected_preset ();
                if (preset == null) return;
                string? local_path = LocalModelManager.find_downloaded_model_path (preset);
                if (local_path != null) {
                    download_row.subtitle = "Downloaded • %s".printf (preset.strengths);
                    download_btn.label = "Verify";
                    server_btn.sensitive = true;
                } else {
                    download_row.subtitle = "Not downloaded • %s".printf (preset.strengths);
                    download_btn.label = "Download";
                    server_btn.sensitive = engine_ctrl.is_managed_running;
                }
                server_btn.label = engine_ctrl.is_managed_running ? "Stop Server" : "Start Server";
                if (engine_ctrl.is_managed_running) {
                    server_row.subtitle = "Running at %s (%s)".printf (
                        engine_ctrl.active_endpoint,
                        engine_ctrl.active_model_name
                    );
                } else {
                    server_row.subtitle = "Stopped (port 8081)";
                }
            }

            refresh_preset_status ();

            preset_row.notify["selected"].connect (() => {
                refresh_preset_status ();
            });

            model_mgr.download_progress.connect ((model_id, fraction, status) => {
                var sel = get_selected_preset ();
                if (sel != null && sel.id == model_id) {
                    download_row.subtitle = "Downloading: %d%% (%s)".printf (
                        (int) (fraction * 100.0), status
                    );
                }
            });

            download_btn.clicked.connect (() => {
                var preset = get_selected_preset ();
                if (preset == null) return;
                download_btn.sensitive = false;
                download_row.subtitle = "Fetching model metadata from Hugging Face...";
                model_mgr.download_model_async.begin (preset, null, (obj, res) => {
                    try {
                        string path = model_mgr.download_model_async.end (res);
                        download_row.subtitle = "Ready: %s".printf (GLib.Path.get_basename (path));
                    } catch (GLib.Error e) {
                        download_row.subtitle = "Error: %s".printf (e.message);
                    }
                    download_btn.sensitive = true;
                    refresh_preset_status ();
                });
            });

            engine_ctrl.status_updated.connect ((status_text, is_busy, progress_fraction) => {
                server_row.subtitle = status_text;
                if (!is_busy) {
                    server_btn.label = engine_ctrl.is_managed_running ? "Stop Server" : "Start Server";
                }
            });

            server_btn.clicked.connect (() => {
                if (engine_ctrl.is_managed_running) {
                    engine_ctrl.stop_daemon ();
                    refresh_preset_status ();
                    return;
                }
                var preset = get_selected_preset ();
                if (preset == null) return;
                string? model_path = LocalModelManager.find_downloaded_model_path (preset);
                if (model_path == null) {
                    server_row.subtitle = "Download the selected GGUF model first.";
                    return;
                }
                server_btn.sensitive = false;
                server_row.subtitle = "Starting managed llama-server...";
                engine_ctrl.start_managed_server_async.begin (model_path, true, ElrondComputeMode.AUTO, (obj, res) => {
                    bool ok = engine_ctrl.start_managed_server_async.end (res);
                    server_btn.sensitive = true;
                    if (ok) {
                        ai.set_provider_config (
                            ElrondProvider.LLAMA_CPP,
                            engine_ctrl.active_endpoint,
                            engine_ctrl.active_model_name,
                            ""
                        );
                        ai.active_provider = ElrondProvider.LLAMA_CPP;
                        for (uint i = 0; i < all_providers.length; i++) {
                            if (all_providers[i] == ElrondProvider.LLAMA_CPP) {
                                provider_row.selected = i;
                                break;
                            }
                        }
                        load_provider_fields (ElrondProvider.LLAMA_CPP);
                    }
                    refresh_preset_status ();
                });
            });

            local_group.add (managed_expander);
            ai_page.add (local_group);
            add (ai_page);
        }

        public override void dispose () {
            if (appearance_changed_hid != 0) {
                Belfalas.Services.Settings.get_default ().disconnect (appearance_changed_hid);
                appearance_changed_hid = 0;
            }
            base.dispose ();
        }
    }
}
