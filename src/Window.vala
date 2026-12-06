/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;
using Belfalas.Widgets;

namespace Belfalas {

    public class Window : Adw.ApplicationWindow {
        public signal void presentation_loaded (Presentation pres);
        public signal void slide_selection_changed (int index);
        public signal void export_requested (Presentation pres);
        public signal void present_requested (Presentation pres);
        public signal void present_from_beginning_requested (Presentation pres);
        public signal void web_theme_update_requested ();
        public signal void beamer_compile_requested ();
        public signal void editor_settings_changed ();
        public signal void stage_appearance_changed ();
        public signal void replace_image_requested (CanvasItemModel item);

        public Presentation? presentation { get; private set; default = null; }
        public HistoryManager history { get; private set; }
        public GLib.Object? coordinator { get; set; default = null; }

        private Adw.ToastOverlay toast_overlay;
        private Adw.OverlaySplitView left_split;
        private Adw.OverlaySplitView right_split;
        private Gtk.Stack main_stack;
        private Gtk.Stack engine_stack;

        private WelcomeView welcome_view;
        private SlideSidebar slide_sidebar;
        private SlideSorterView slide_sorter;
        private InspectorPanel inspector_panel;
        private ElrondChatPanel elrond_panel;
        private Adw.ViewStack right_stack;
        private PresenterNotesBar notes_bar;

        private Gtk.SearchBar search_bar;
        private Gtk.SearchEntry find_entry;
        private Gtk.Entry replace_entry;
        private Gtk.Label search_status_label;
        private string current_engine_page = "canvas";

        private Gtk.ToggleButton slides_toggle_btn;
        private Gtk.ToggleButton collapse_ribbon_btn;
        private Gtk.Button elrond_btn;
        private Gtk.Button present_btn;
        private Adw.ButtonContent present_btn_content;
        private Gtk.Stack title_stack;
        private Gtk.Box ribbon_tabs_box;
        private Gtk.ToggleButton? tab_btn_home = null;
        private Gtk.ToggleButton? tab_btn_arrange = null;
        private Gtk.Revealer ribbon_revealer;
        private Gtk.ScrolledWindow ribbon_scroller;
        private Gtk.Stack ribbon_stack;
        private Gtk.DropDown? aspect_dropdown = null;
        private bool syncing_aspect_dropdown = false;
        private bool sorter_active = false;
        private bool has_canvas_selection = false;
        private bool _compact = false;
        public bool compact {
            get { return _compact; }
            set {
                if (_compact == value) return;
                _compact = value;
                if (present_btn_content != null) {
                    present_btn_content.label = _compact ? "" : "Present";
                }
                if (ribbon_tabs_box != null) {
                    if (_compact) ribbon_tabs_box.add_css_class ("compact-ribbon");
                    else ribbon_tabs_box.remove_css_class ("compact-ribbon");
                }
            }
        }
        private Gtk.Box undo_box;
        private Gtk.Button undo_btn;
        private Gtk.Button redo_btn;
        private Adw.WindowTitle window_title;

        private string? registered_uri = null;
        private bool force_close = false;

        public Window (Adw.Application app) {
            var settings = Belfalas.Services.Settings.get_default ();
            Object (
                application: app,
                title: "Belfalas",
                default_width: settings.window_width,
                default_height: settings.window_height,
                maximized: settings.window_maximized
            );
        }

        construct {
            history = new HistoryManager ();
            history.changed.connect (() => {
                update_undo_redo_ui ();
                mark_dirty ();
                slide_sidebar.refresh ();
                if (presentation != null && presentation.current_slide_index >= 0 &&
                    presentation.current_slide_index < presentation.slides.size) {
                    inspector_panel.set_context (
                        presentation,
                        presentation.slides[presentation.current_slide_index],
                        null
                    );
                }
            });

            setup_actions ();
            setup_ui ();
            setup_breakpoints ();
            update_action_sensitivity ();

            close_request.connect (on_close_request);
        }

        private void setup_actions () {
            var new_act = new GLib.SimpleAction ("new", null);
            new_act.activate.connect (() => show_template_chooser ());
            add_action (new_act);

            var open_act = new GLib.SimpleAction ("open", null);
            open_act.activate.connect (() => prompt_open_file ());
            add_action (open_act);

            var save_act = new GLib.SimpleAction ("save", null);
            save_act.activate.connect (() => save_presentation (false));
            add_action (save_act);

            var save_as_act = new GLib.SimpleAction ("save-as", null);
            save_as_act.activate.connect (() => save_presentation (true));
            add_action (save_as_act);

            var export_act = new GLib.SimpleAction ("export", null);
            export_act.activate.connect (() => {
                if (presentation != null) export_requested (presentation);
            });
            add_action (export_act);

            var undo_act = new GLib.SimpleAction ("undo", null);
            undo_act.activate.connect (() => history.undo ());
            add_action (undo_act);

            var redo_act = new GLib.SimpleAction ("redo", null);
            redo_act.activate.connect (() => history.redo ());
            add_action (redo_act);

            var present_act = new GLib.SimpleAction ("present", null);
            present_act.activate.connect (() => {
                if (presentation != null) present_requested (presentation);
            });
            add_action (present_act);

            var present_start_act = new GLib.SimpleAction ("present-from-beginning", null);
            present_start_act.activate.connect (() => {
                if (presentation != null) present_from_beginning_requested (presentation);
            });
            add_action (present_start_act);

            var import_figs_act = new GLib.SimpleAction ("import-figures", null);
            import_figs_act.activate.connect (() => prompt_import_figures ());
            add_action (import_figs_act);

            var elrond_act = new GLib.SimpleAction ("elrond-ai", null);
            elrond_act.activate.connect (() => show_elrond_assistant ());
            add_action (elrond_act);

            var palette_act = new GLib.SimpleAction ("command-palette", null);
            palette_act.activate.connect (() => show_command_palette ());
            add_action (palette_act);

            var sorter_act = new GLib.SimpleAction.stateful ("slide-sorter", null, new GLib.Variant.boolean (false));
            sorter_act.change_state.connect ((val) => {
                set_sorter_active (val.get_boolean ());
            });
            add_action (sorter_act);

            var slides_act = new GLib.SimpleAction.stateful ("toggle-slides", null, new GLib.Variant.boolean (true));
            slides_act.change_state.connect ((val) => {
                bool active = val.get_boolean ();
                slides_act.set_state (val);
                if (left_split != null && left_split.show_sidebar != active) {
                    left_split.show_sidebar = active;
                }
            });
            add_action (slides_act);

            var insp_act = new GLib.SimpleAction.stateful (
                "toggle-inspector",
                null,
                new GLib.Variant.boolean (Belfalas.Services.Settings.get_default ().inspector_visible)
            );
            insp_act.change_state.connect ((val) => {
                bool active = val.get_boolean ();
                insp_act.set_state (val);
                Belfalas.Services.Settings.get_default ().inspector_visible = active;
                if (right_split != null && right_split.show_sidebar != active) {
                    right_split.show_sidebar = active;
                }
            });
            add_action (insp_act);

            var notes_act = new GLib.SimpleAction.stateful ("toggle-notes", null, new GLib.Variant.boolean (false));
            notes_act.change_state.connect ((val) => {
                bool active = val.get_boolean ();
                notes_act.set_state (val);
                if (notes_bar != null && notes_bar.expanded != active) {
                    notes_bar.expanded = active;
                }
            });
            add_action (notes_act);

            var ribbon_act = new GLib.SimpleAction.stateful (
                "toggle-ribbon",
                null,
                new GLib.Variant.boolean (Belfalas.Services.Settings.get_default ().show_ribbon_toolbar)
            );
            ribbon_act.change_state.connect ((val) => {
                bool show = val.get_boolean ();
                ribbon_act.set_state (val);
                Belfalas.Services.Settings.get_default ().show_ribbon_toolbar = show;
                if (ribbon_revealer != null && presentation != null) {
                    ribbon_revealer.reveal_child = show;
                }
            });
            add_action (ribbon_act);

            var dark_stage_act = new GLib.SimpleAction.stateful (
                "toggle-dark-stage",
                null,
                new GLib.Variant.boolean (Belfalas.Services.Settings.get_default ().canvas_dark_stage)
            );
            dark_stage_act.change_state.connect ((val) => {
                bool dark = val.get_boolean ();
                dark_stage_act.set_state (val);
                Belfalas.Services.Settings.get_default ().canvas_dark_stage = dark;
                apply_stage_appearance ();
            });
            add_action (dark_stage_act);

            var slide_new_act = new GLib.SimpleAction ("slide-new", null);
            slide_new_act.activate.connect (() => add_slide (SlideLayoutKind.TITLE_BULLETS));
            add_action (slide_new_act);

            var slide_dup_act = new GLib.SimpleAction ("slide-duplicate", null);
            slide_dup_act.activate.connect (() => {
                if (presentation != null) duplicate_slide (presentation.current_slide_index);
            });
            add_action (slide_dup_act);

            var slide_del_act = new GLib.SimpleAction ("slide-delete", null);
            slide_del_act.activate.connect (() => {
                if (presentation != null) delete_slide (presentation.current_slide_index);
            });
            add_action (slide_del_act);

            var beamer_compile_act = new GLib.SimpleAction ("beamer-recompile", null);
            beamer_compile_act.activate.connect (() => {
                if (presentation != null && presentation.engine == EngineKind.LATEX_BEAMER) {
                    beamer_compile_requested ();
                }
            });
            add_action (beamer_compile_act);

            var find_act = new GLib.SimpleAction ("find-replace", null);
            find_act.activate.connect (() => open_find_replace ());
            add_action (find_act);

            var math_act = new GLib.SimpleAction ("math-studio", null);
            math_act.activate.connect (() => open_math_studio ());
            add_action (math_act);

            var mermaid_act = new GLib.SimpleAction ("mermaid-studio", null);
            mermaid_act.activate.connect (() => open_mermaid_studio ());
            add_action (mermaid_act);

            var cite_act = new GLib.SimpleAction ("citation-picker", null);
            cite_act.activate.connect (() => open_citation_picker ());
            add_action (cite_act);

            var app = application as Gtk.Application;
            if (app != null) {
                app.set_accels_for_action ("win.new", { "<Control>n" });
                app.set_accels_for_action ("win.open", { "<Control>o" });
                app.set_accels_for_action ("win.save", { "<Control>s" });
                app.set_accels_for_action ("win.save-as", { "<Control><Shift>s" });
                app.set_accels_for_action ("win.undo", { "<Control>z" });
                app.set_accels_for_action ("win.redo", { "<Control><Shift>z", "<Control>y" });
                app.set_accels_for_action ("win.present", { "F5" });
                app.set_accels_for_action ("win.present-from-beginning", { "<Shift>F5" });
                app.set_accels_for_action ("win.elrond-ai", { "<Control><Shift>e" });
                app.set_accels_for_action ("win.command-palette", { "<Control>k", "<Control><Shift>p" });
                app.set_accels_for_action ("win.slide-sorter", { "<Control><Shift>o" });
                app.set_accels_for_action ("win.find-replace", { "<Control>f", "<Control>h" });
                app.set_accels_for_action ("win.toggle-ribbon", { "<Control>F1" });
            }
        }

        private void setup_ui () {
            var toolbar_view = new Adw.ToolbarView ();
            toolbar_view.top_bar_style = Adw.ToolbarStyle.FLAT;

            var top_master_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);

            var header = new Adw.HeaderBar ();
            window_title = new Adw.WindowTitle ("Belfalas", "");

            ribbon_stack = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.CROSSFADE
            };

            ribbon_tabs_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2) {
                valign = Gtk.Align.CENTER
            };
            ribbon_tabs_box.add_css_class ("belfalas-ribbon-tabs");

            string[] categories = { "Home", "Insert", "Design", "Arrange", "View" };
            Gtk.ToggleButton? first_tab = null;
            foreach (string cat in categories) {
                var tab_btn = new Gtk.ToggleButton.with_label (cat);
                tab_btn.add_css_class ("ribbon-tab-btn");
                if (cat == "Home") tab_btn_home = tab_btn;
                if (cat == "Arrange") tab_btn_arrange = tab_btn;

                if (first_tab == null) {
                    first_tab = tab_btn;
                    tab_btn.active = true;
                } else {
                    tab_btn.group = first_tab;
                }

                string target_cat = cat;
                tab_btn.toggled.connect (() => {
                    if (tab_btn.active) {
                        ribbon_stack.visible_child_name = target_cat;
                        if (presentation != null && ribbon_revealer != null && !ribbon_revealer.reveal_child) {
                            activate_action ("toggle-ribbon", null);
                        }
                    }
                });
                ribbon_tabs_box.append (tab_btn);
            }

            title_stack = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.CROSSFADE
            };
            title_stack.add_named (window_title, "welcome");
            title_stack.add_named (ribbon_tabs_box, "studio");
            title_stack.visible_child_name = "welcome";
            header.title_widget = title_stack;

            slides_toggle_btn = new Gtk.ToggleButton ();
            slides_toggle_btn.icon_name = "sidebar-show-symbolic";
            slides_toggle_btn.tooltip_text = "Toggle Slides Sidebar";
            slides_toggle_btn.action_name = "win.toggle-slides";
            slides_toggle_btn.visible = false;
            header.pack_start (slides_toggle_btn);

            undo_btn = new Gtk.Button.from_icon_name ("edit-undo-symbolic");
            undo_btn.tooltip_text = "Undo (Ctrl+Z)";
            undo_btn.action_name = "win.undo";

            redo_btn = new Gtk.Button.from_icon_name ("edit-redo-symbolic");
            redo_btn.tooltip_text = "Redo (Ctrl+Shift+Z)";
            redo_btn.action_name = "win.redo";

            undo_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            undo_box.add_css_class ("linked");
            undo_box.visible = false;
            undo_box.append (undo_btn);
            undo_box.append (redo_btn);
            header.pack_start (undo_box);

            // Primary Menu
            var menu = new GLib.Menu ();
            var file_sec = new GLib.Menu ();
            file_sec.append ("New Presentation…", "win.new");
            file_sec.append ("Open…", "win.open");
            file_sec.append ("Import Figures as Slides…", "win.import-figures");
            file_sec.append ("Save", "win.save");
            file_sec.append ("Save As…", "win.save-as");
            file_sec.append ("Export…", "win.export");
            menu.append_section (null, file_sec);

            var tools_sec = new GLib.Menu ();
            tools_sec.append ("Command Palette…", "win.command-palette");
            tools_sec.append ("Find & Replace…", "win.find-replace");
            tools_sec.append ("Slide Sorter", "win.slide-sorter");
            tools_sec.append ("Math & Chemistry Studio…", "win.math-studio");
            tools_sec.append ("Mermaid Diagram Studio…", "win.mermaid-studio");
            tools_sec.append ("Bibliography & Citations…", "win.citation-picker");
            menu.append_section (null, tools_sec);

            var app_sec = new GLib.Menu ();
            app_sec.append ("App Tour & Setup", "app.tour");
            app_sec.append ("Preferences", "app.preferences");
            app_sec.append ("Keyboard Shortcuts", "app.shortcuts");
            app_sec.append ("About Belfalas", "app.about");
            menu.append_section (null, app_sec);

            var menu_btn = new Gtk.MenuButton ();
            menu_btn.icon_name = "open-menu-symbolic";
            menu_btn.tooltip_text = "Main Menu";
            menu_btn.menu_model = menu;
            menu_btn.primary = true;
            header.pack_end (menu_btn);

            collapse_ribbon_btn = new Gtk.ToggleButton ();
            collapse_ribbon_btn.icon_name = "view-more-symbolic";
            collapse_ribbon_btn.add_css_class ("flat");
            collapse_ribbon_btn.tooltip_text = "Show / Hide Ribbon Toolbar (Ctrl+F1)";
            collapse_ribbon_btn.action_name = "win.toggle-ribbon";
            collapse_ribbon_btn.visible = false;
            header.pack_end (collapse_ribbon_btn);

            var elrond_icon = new Gtk.Image.from_resource ("/io/github/Antux912012/Belfalas/icons/ai-elrond.png");
            elrond_icon.pixel_size = 18;
            elrond_btn = new Gtk.Button ();
            elrond_btn.child = elrond_icon;
            elrond_btn.add_css_class ("flat");
            elrond_btn.tooltip_text = "Elrond AI Assistant (Ctrl+Shift+E)";
            elrond_btn.action_name = "win.elrond-ai";
            elrond_btn.visible = false;
            header.pack_end (elrond_btn);

            present_btn_content = new Adw.ButtonContent ();
            present_btn_content.icon_name = "media-playback-start-symbolic";
            present_btn_content.label = "Present";

            present_btn = new Gtk.Button ();
            present_btn.child = present_btn_content;
            present_btn.add_css_class ("suggested-action");
            present_btn.tooltip_text = "Present Slideshow (F5)";
            present_btn.action_name = "win.present";
            present_btn.visible = false;
            header.pack_end (present_btn);

            top_master_box.append (header);

            // Tier 2: Collapsible Ribbon Deck
            ribbon_stack.add_named (build_home_ribbon (), "Home");
            ribbon_stack.add_named (build_insert_ribbon (), "Insert");
            ribbon_stack.add_named (build_design_ribbon (), "Design");
            ribbon_stack.add_named (build_arrange_ribbon (), "Arrange");
            ribbon_stack.add_named (build_view_ribbon (), "View");

            ribbon_scroller = new Gtk.ScrolledWindow () {
                vscrollbar_policy = Gtk.PolicyType.NEVER,
                hscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                propagate_natural_height = true
            };
            ribbon_scroller.add_css_class ("ribbon-deck");
            ribbon_scroller.child = ribbon_stack;

            ribbon_revealer = new Gtk.Revealer () {
                transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN,
                reveal_child = false
            };
            ribbon_revealer.child = ribbon_scroller;
            top_master_box.append (ribbon_revealer);

            toolbar_view.add_top_bar (top_master_box);

            // Main Stack: "welcome" vs "studio"
            main_stack = new Gtk.Stack ();
            main_stack.hexpand = true;
            main_stack.vexpand = true;
            main_stack.transition_type = Gtk.StackTransitionType.CROSSFADE;

            welcome_view = new WelcomeView ();
            welcome_view.new_presentation_requested.connect ((kind) => show_template_chooser (kind));
            welcome_view.open_file_requested.connect (() => prompt_open_file ());
            welcome_view.open_or_import_requested.connect (() => prompt_open_file ());
            welcome_view.recent_file_activated.connect ((uri) => {
                open_file (GLib.File.new_for_uri (uri));
            });
            main_stack.add_named (welcome_view, "welcome");

            // Studio workspace: Nested Adw.OverlaySplitViews
            left_split = new Adw.OverlaySplitView ();
            left_split.sidebar_position = Gtk.PackType.START;
            left_split.enable_show_gesture = false;
            left_split.min_sidebar_width = 190;
            left_split.max_sidebar_width = 260;

            slide_sidebar = new SlideSidebar ();
            slide_sidebar.slide_selected.connect ((idx) => select_slide (idx));
            slide_sidebar.add_slide_requested.connect ((layout) => add_slide (layout));
            slide_sidebar.layout_preset_requested.connect ((layout) => add_slide (layout));
            slide_sidebar.move_slide_requested.connect ((from_i, to_i) => move_slide (from_i, to_i));
            slide_sidebar.duplicate_slide_requested.connect ((idx) => duplicate_slide (idx));
            slide_sidebar.delete_slide_requested.connect ((idx) => delete_slide (idx));
            left_split.sidebar = slide_sidebar;

            right_split = new Adw.OverlaySplitView ();
            right_split.sidebar_position = Gtk.PackType.END;
            right_split.enable_show_gesture = false;
            right_split.min_sidebar_width = 280;
            right_split.max_sidebar_width = 380;
            right_split.show_sidebar = Belfalas.Services.Settings.get_default ().inspector_visible;

            inspector_panel = new InspectorPanel ();
            inspector_panel.set_history_manager (history);
            inspector_panel.slide_changed.connect (() => {
                mark_dirty ();
                slide_sidebar.refresh ();
                if (presentation != null) slide_selection_changed (presentation.current_slide_index);
            });
            inspector_panel.item_changed.connect (() => {
                mark_dirty ();
                slide_sidebar.refresh ();
                if (presentation != null) slide_selection_changed (presentation.current_slide_index);
            });
            inspector_panel.theme_applied.connect ((preset) => {
                mark_dirty ();
                slide_sidebar.refresh ();
                if (presentation != null) slide_selection_changed (presentation.current_slide_index);
                show_toast ("Applied theme: " + preset.name);
            });
            inspector_panel.layout_applied.connect ((layout) => {
                if (presentation == null || presentation.engine != EngineKind.CANVAS) return;
                if (presentation.current_slide_index < 0 || presentation.current_slide_index >= presentation.slides.size) return;
                var theme = ThemePreset.get_by_id (presentation.theme_id);
                var templated = SlideLayoutPreset.create_canvas_slide (layout, presentation.aspect_ratio, theme);
                var cur = presentation.slides[presentation.current_slide_index];
                cur.items.clear ();
                foreach (var it in templated.items) {
                    cur.items.add (it.clone_item ());
                }
                mark_dirty ();
                slide_sidebar.refresh ();
                slide_selection_changed (presentation.current_slide_index);
                show_toast ("Applied slide layout");
            });
            inspector_panel.edit_equation_requested.connect ((item) => {
                open_math_studio (item.latex_source, item);
            });
            inspector_panel.replace_image_requested.connect ((item) => replace_image_requested (item));
            inspector_panel.web_theme_changed.connect (() => {
                mark_dirty ();
                web_theme_update_requested ();
            });
            inspector_panel.beamer_theme_changed.connect ((preset, tex) => {
                mark_dirty ();
                beamer_compile_requested ();
            });
            inspector_panel.beamer_settings_changed.connect (() => mark_dirty ());
            inspector_panel.beamer_recompile_requested.connect (() => beamer_compile_requested ());

            elrond_panel = new ElrondChatPanel ();
            elrond_panel.close_requested.connect (() => {
                if (right_stack != null) right_stack.visible_child_name = "inspector";
                right_split.show_sidebar = false;
            });
            elrond_panel.open_settings_requested.connect (() => {
                var app = application as Application;
                if (app != null) app.show_preferences_dialog ();
            });
            elrond_panel.apply_notes_requested.connect ((notes_txt) => {
                apply_elrond_notes (notes_txt);
            });
            elrond_panel.insert_text_requested.connect ((txt) => {
                insert_elrond_text (txt);
            });

            right_stack = new Adw.ViewStack ();
            right_stack.vexpand = true;
            var insp_page = right_stack.add_titled (inspector_panel, "inspector", "Inspector");
            insp_page.icon_name = "document-properties-symbolic";
            var elrond_page = right_stack.add_titled (elrond_panel, "elrond", "Elrond AI");
            elrond_page.icon_name = "system-run-symbolic";

            var right_toolbar = new Adw.ToolbarView ();
            var right_header = new Adw.HeaderBar ();
            right_header.show_start_title_buttons = false;
            right_header.show_end_title_buttons = false;
            right_header.add_css_class ("flat");
            var switcher = new Adw.ViewSwitcher ();
            switcher.stack = right_stack;
            switcher.policy = Adw.ViewSwitcherPolicy.NARROW;
            right_header.title_widget = switcher;
            right_toolbar.add_top_bar (right_header);
            right_toolbar.content = right_stack;

            right_split.sidebar = right_toolbar;

            var center_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);

            // Deck-wide Find & Replace Bar (Ctrl+F / Ctrl+H)
            search_bar = build_find_replace_bar ();
            center_box.append (search_bar);

            engine_stack = new Gtk.Stack ();
            engine_stack.hexpand = true;
            engine_stack.vexpand = true;
            engine_stack.transition_type = Gtk.StackTransitionType.CROSSFADE;

            slide_sorter = new SlideSorterView ();
            slide_sorter.slide_activated.connect ((idx) => {
                set_sorter_active (false);
                select_slide (idx);
            });
            slide_sorter.move_slide_requested.connect ((from_i, to_i) => {
                move_slide (from_i, to_i);
                slide_sorter.refresh ();
            });
            slide_sorter.duplicate_slides_requested.connect ((indices) => {
                if (presentation == null) return;
                for (int i = indices.size - 1; i >= 0; i--) {
                    duplicate_slide (indices[i]);
                }
                slide_sorter.refresh ();
            });
            slide_sorter.delete_slides_requested.connect ((indices) => {
                if (presentation == null) return;
                for (int i = indices.size - 1; i >= 0; i--) {
                    delete_slide (indices[i]);
                }
                slide_sorter.refresh ();
            });
            slide_sorter.assign_transition_requested.connect ((indices, trans) => {
                if (presentation == null) return;
                foreach (int idx in indices) {
                    if (idx >= 0 && idx < presentation.slides.size) {
                        presentation.slides[idx].transition = trans;
                    }
                }
                mark_dirty ();
                slide_sorter.refresh ();
                show_toast ("Assigned %s transition".printf (trans.label ()));
            });
            slide_sorter.close_requested.connect (() => set_sorter_active (false));
            engine_stack.add_named (slide_sorter, "sorter");

            center_box.append (engine_stack);

            notes_bar = new PresenterNotesBar ();
            notes_bar.notes_changed.connect ((txt) => {
                if (presentation == null) return;
                if (presentation.engine == EngineKind.CANVAS &&
                    presentation.current_slide_index >= 0 &&
                    presentation.current_slide_index < presentation.slides.size) {
                    presentation.slides[presentation.current_slide_index].notes = txt;
                    mark_dirty ();
                } else if (presentation.engine == EngineKind.WEB_MARKDOWN && presentation.web_deck != null) {
                    update_web_slide_notes (presentation.web_deck, presentation.current_slide_index, txt);
                    mark_dirty ();
                } else if (presentation.engine == EngineKind.LATEX_BEAMER && presentation.beamer_deck != null) {
                    presentation.beamer_deck.per_page_notes[presentation.preview_slide_index] = txt;
                    mark_dirty ();
                }
            });
            center_box.append (notes_bar);

            right_split.content = center_box;
            left_split.content = right_split;
            main_stack.add_named (left_split, "studio");

            left_split.notify["show-sidebar"].connect (() => {
                var act = lookup_action ("toggle-slides") as GLib.SimpleAction;
                if (act != null && act.state.get_boolean () != left_split.show_sidebar) {
                    act.set_state (new GLib.Variant.boolean (left_split.show_sidebar));
                }
            });
            right_split.notify["show-sidebar"].connect (() => {
                bool vis = right_split.show_sidebar;
                Belfalas.Services.Settings.get_default ().inspector_visible = vis;
                var act = lookup_action ("toggle-inspector") as GLib.SimpleAction;
                if (act != null && act.state.get_boolean () != vis) {
                    act.set_state (new GLib.Variant.boolean (vis));
                }
            });
            notes_bar.notify["expanded"].connect (() => {
                var act = lookup_action ("toggle-notes") as GLib.SimpleAction;
                if (act != null && act.state.get_boolean () != notes_bar.expanded) {
                    act.set_state (new GLib.Variant.boolean (notes_bar.expanded));
                }
            });

            toast_overlay = new Adw.ToastOverlay ();
            toast_overlay.child = main_stack;
            toolbar_view.content = toast_overlay;

            this.content = toolbar_view;
            apply_animation_physics ();
            update_undo_redo_ui ();
        }

        public void apply_animation_physics () {
            var settings = Belfalas.Services.Settings.get_default ();
            var gtk_settings = Gtk.Settings.get_default ();
            bool system_reduced = (gtk_settings != null && !gtk_settings.gtk_enable_animations);
            int physics = settings.animation_physics;

            uint duration = 160;
            if (system_reduced || physics == (int) AnimationPhysics.INSTANT) {
                duration = 0;
            } else if (physics == (int) AnimationPhysics.SMOOTH) {
                duration = 280;
            }

            if (main_stack != null) {
                main_stack.transition_duration = duration;
            }
            if (engine_stack != null) {
                engine_stack.transition_duration = duration;
            }
            if (ribbon_stack != null) {
                ribbon_stack.transition_duration = duration;
            }
            if (ribbon_revealer != null) {
                ribbon_revealer.transition_duration = duration;
            }
            if (title_stack != null) {
                title_stack.transition_duration = duration;
            }
        }

        private void setup_breakpoints () {
            var bp_medium = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-width: 960sp"));
            bp_medium.add_setter (right_split, "collapsed", true);
            add_breakpoint (bp_medium);

            var bp_narrow = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-width: 720sp"));
            bp_narrow.add_setter (left_split, "collapsed", true);
            bp_narrow.add_setter (right_split, "collapsed", true);
            bp_narrow.add_setter (this, "compact", true);
            add_breakpoint (bp_narrow);
        }

        public bool is_empty_welcome () {
            return presentation == null;
        }

        public void set_engine_view (EngineKind kind, Gtk.Widget view) {
            string name = "canvas";
            if (kind == EngineKind.WEB_MARKDOWN) name = "web";
            else if (kind == EngineKind.LATEX_BEAMER) name = "beamer";

            var existing = engine_stack.get_child_by_name (name);
            if (existing != null) {
                engine_stack.remove (existing);
            }
            engine_stack.add_named (view, name);
            if (presentation != null && presentation.engine == kind) {
                engine_stack.visible_child_name = name;
            }
        }

        public void set_selected_item (CanvasItemModel? item) {
            has_canvas_selection = (item != null);
            update_action_sensitivity ();
            if (presentation == null) return;
            SlideModel? slide = (presentation.current_slide_index >= 0 &&
                                 presentation.current_slide_index < presentation.slides.size)
                ? presentation.slides[presentation.current_slide_index]
                : null;
            inspector_panel.set_context (presentation, slide, item);
        }

        public void show_toast (string message) {
            toast_overlay.add_toast (new Adw.Toast (message));
        }

        public void mark_dirty () {
            if (presentation == null) return;
            presentation.dirty = true;
            update_title ();
        }

        public void apply_stage_appearance () {
            var act = lookup_action ("toggle-dark-stage") as GLib.SimpleAction;
            if (act != null) {
                bool dark = Belfalas.Services.Settings.get_default ().canvas_dark_stage;
                if (act.state.get_boolean () != dark) {
                    act.set_state (new GLib.Variant.boolean (dark));
                }
            }
            stage_appearance_changed ();
        }

        public void notify_editor_settings_changed () {
            editor_settings_changed ();
        }

        public void show_elrond_assistant () {
            SlideModel? cur_slide = get_current_slide ();
            if (presentation == null) return;
            elrond_panel.set_context (presentation, cur_slide, history);
            right_stack.visible_child_name = "elrond";
            right_split.show_sidebar = true;
            elrond_panel.focus_input ();
        }

        private SlideModel? get_current_slide () {
            if (presentation == null || presentation.current_slide_index < 0 ||
                presentation.current_slide_index >= presentation.slides.size) {
                return null;
            }
            return presentation.slides[presentation.current_slide_index];
        }

        private void apply_elrond_notes (string notes_txt) {
            if (presentation == null) return;
            var cur_slide = get_current_slide ();
            mark_dirty ();
            if (presentation.engine == EngineKind.CANVAS && cur_slide != null) {
                cur_slide.notes = notes_txt;
                notes_bar.set_notes (notes_txt);
            } else if (presentation.engine == EngineKind.WEB_MARKDOWN && presentation.web_deck != null) {
                update_web_slide_notes (presentation.web_deck, presentation.current_slide_index, notes_txt);
                notes_bar.set_notes (notes_txt);
            } else if (presentation.engine == EngineKind.LATEX_BEAMER && presentation.beamer_deck != null) {
                presentation.beamer_deck.per_page_notes[presentation.preview_slide_index] = notes_txt;
                notes_bar.set_notes (notes_txt);
            }
            show_toast ("Applied AI speaker notes");
        }

        private void insert_elrond_text (string txt) {
            if (presentation == null) return;
            var coord = coordinator as StudioCoordinator;
            if (presentation.engine == EngineKind.CANVAS && coord != null) {
                var item = new CanvasItemModel (CanvasItemType.TEXT);
                item.x = 320.0;
                item.y = 320.0;
                item.width = 960.0;
                item.height = 420.0;
                item.text = txt;
                item.font_size = 24;
                item.color = ThemePreset.get_by_id (presentation.theme_id).fg;
                coord.insert_custom_canvas_item (item);
            } else if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                coord.get_web_view ().insert_text_at_cursor ("\n" + txt + "\n");
            } else if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                coord.get_beamer_view ().insert_text_at_cursor ("\n" + txt + "\n");
            }
            mark_dirty ();
            show_toast ("Inserted content into deck");
        }

        public void show_command_palette () {
            var palette = new CommandPaletteDialog (this);
            palette.add_default_belfalas_commands ();
            palette.command_triggered.connect (dispatch_command_action);
            palette.present (this);
        }

        private void dispatch_command_action (string action_id) {
            switch (action_id) {
                case "file.new":
                case "win.new":
                    activate_action ("new", null);
                    break;
                case "file.open":
                case "win.open":
                    activate_action ("open", null);
                    break;
                case "file.save":
                case "win.save":
                    activate_action ("save", null);
                    break;
                case "file.save-as":
                case "win.save-as":
                    activate_action ("save-as", null);
                    break;
                case "file.export":
                case "win.export":
                    activate_action ("export", null);
                    break;
                case "slide.new":
                    add_slide (SlideLayoutKind.TITLE_BULLETS);
                    break;
                case "slide.duplicate":
                    if (presentation != null) duplicate_slide (presentation.current_slide_index);
                    break;
                case "slide.delete":
                    if (presentation != null) delete_slide (presentation.current_slide_index);
                    break;
                case "slide.sorter":
                case "win.slide-sorter":
                    toggle_slide_sorter ();
                    break;
                case "slide.grid":
                case "win.toggle-grid":
                    activate_action ("toggle-grid", null);
                    break;
                case "slide.snap":
                case "win.toggle-snap":
                    activate_action ("toggle-snap", null);
                    break;
                case "slide.find":
                case "win.find-replace":
                    open_find_replace ();
                    break;
                case "insert.equation":
                case "studio.math":
                case "win.math-studio":
                    open_math_studio ();
                    break;
                case "insert.mermaid":
                case "studio.mermaid":
                case "win.mermaid-studio":
                    open_mermaid_studio ();
                    break;
                case "insert.table":
                case "win.insert-table":
                    activate_action ("insert-table", null);
                    break;
                case "insert.chart":
                case "win.insert-chart":
                    activate_action ("insert-chart", null);
                    break;
                case "studio.citations":
                case "win.citation-picker":
                    open_citation_picker ();
                    break;
                case "studio.present":
                case "win.present":
                    activate_action ("present", null);
                    break;
                case "studio.present-start":
                case "win.present-from-beginning":
                    activate_action ("present-from-beginning", null);
                    break;
                case "elrond.toggle":
                case "win.elrond-ai":
                    show_elrond_assistant ();
                    break;
                case "app.preferences":
                    var app = application as Application;
                    if (app != null) app.show_preferences_dialog ();
                    break;
                case "app.shortcuts":
                    var app = application as Application;
                    if (app != null) app.show_shortcuts_dialog ();
                    break;
                default:
                    if (has_action (action_id)) activate_action (action_id, null);
                    break;
            }
        }

        private void toggle_slide_sorter () {
            if (presentation == null) return;
            set_sorter_active (!sorter_active);
        }

        private void set_sorter_active (bool active) {
            sorter_active = active;
            var act = lookup_action ("slide-sorter") as GLib.SimpleAction;
            if (act != null && act.state.get_boolean () != active) {
                act.set_state (new GLib.Variant.boolean (active));
            }
            if (active && presentation != null) {
                var coord = coordinator as StudioCoordinator;
                slide_sorter.set_presentation (presentation, coord != null ? coord.texture_cache : null);
                engine_stack.visible_child_name = "sorter";
            } else if (engine_stack.get_child_by_name (current_engine_page) != null) {
                engine_stack.visible_child_name = current_engine_page;
            }
        }

        public void open_find_replace () {
            if (presentation == null) return;
            search_bar.search_mode_enabled = true;
            find_entry.grab_focus ();
        }

        private Gtk.SearchBar build_find_replace_bar () {
            var bar = new Gtk.SearchBar ();
            bar.show_close_button = true;

            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            find_entry = new Gtk.SearchEntry ();
            find_entry.placeholder_text = "Find…";
            find_entry.width_chars = 14;
            find_entry.search_changed.connect (() => run_deck_find (true, false));
            find_entry.activate.connect (() => run_deck_find (true, true));

            replace_entry = new Gtk.Entry ();
            replace_entry.placeholder_text = "Replace…";
            replace_entry.width_chars = 12;

            var prev_btn = new Gtk.Button.from_icon_name ("go-up-symbolic");
            prev_btn.tooltip_text = "Previous match";
            prev_btn.clicked.connect (() => run_deck_find (false, true));

            var next_btn = new Gtk.Button.from_icon_name ("go-down-symbolic");
            next_btn.tooltip_text = "Next match";
            next_btn.clicked.connect (() => run_deck_find (true, true));

            var rep_btn = new Gtk.Button.with_label ("Replace");
            rep_btn.clicked.connect (run_deck_replace_one);

            var rep_all_btn = new Gtk.Button.with_label ("All");
            rep_all_btn.tooltip_text = "Replace All";
            rep_all_btn.clicked.connect (run_deck_replace_all);

            search_status_label = new Gtk.Label ("");
            search_status_label.add_css_class ("dim-label");
            search_status_label.add_css_class ("caption");
            search_status_label.add_css_class ("numeric");

            row.append (find_entry);
            row.append (prev_btn);
            row.append (next_btn);
            row.append (replace_entry);
            row.append (rep_btn);
            row.append (rep_all_btn);
            row.append (search_status_label);

            var bar_scroll = new Gtk.ScrolledWindow ();
            bar_scroll.set_policy (Gtk.PolicyType.AUTOMATIC, Gtk.PolicyType.NEVER);
            bar_scroll.propagate_natural_width = true;
            bar_scroll.child = row;

            bar.child = bar_scroll;
            bar.connect_entry (find_entry);
            bar.notify["search-mode-enabled"].connect (() => {
                if (!bar.search_mode_enabled && coordinator != null) {
                    var coord = coordinator as StudioCoordinator;
                    if (coord != null && coord.get_web_view () != null) coord.get_web_view ().clear_search ();
                    if (coord != null && coord.get_beamer_view () != null) coord.get_beamer_view ().clear_search ();
                }
            });
            return bar;
        }

        private void run_deck_find (bool forward, bool step_slide) {
            if (presentation == null) return;
            string q = find_entry.text;
            if (q == "") {
                search_status_label.label = "";
                return;
            }
            var coord = coordinator as StudioCoordinator;
            if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                int count = coord.get_web_view ().find_text (q, forward);
                search_status_label.label = "%d match(es)".printf (count);
                return;
            }
            if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                int count = coord.get_beamer_view ().find_text (q, forward);
                search_status_label.label = "%d match(es)".printf (count);
                return;
            }

            string ql = q.down ();
            var matched_slides = new Gee.ArrayList<int> ();
            int total_hits = 0;
            for (int i = 0; i < presentation.slides.size; i++) {
                var s = presentation.slides[i];
                bool slide_hit = false;
                if (s.notes.down ().contains (ql)) {
                    total_hits++;
                    slide_hit = true;
                }
                foreach (var it in s.items) {
                    if (it.text.down ().contains (ql) || it.latex_source.down ().contains (ql)) {
                        total_hits++;
                        slide_hit = true;
                    }
                }
                if (slide_hit) matched_slides.add (i);
            }
            search_status_label.label = "%d hit(s) on %d slide(s)".printf (total_hits, matched_slides.size);
            if (matched_slides.size > 0 && step_slide) {
                int cur = presentation.current_slide_index;
                int target = matched_slides[0];
                if (forward) {
                    foreach (int idx in matched_slides) {
                        if (idx > cur) { target = idx; break; }
                    }
                } else {
                    target = matched_slides[matched_slides.size - 1];
                    for (int j = matched_slides.size - 1; j >= 0; j--) {
                        if (matched_slides[j] < cur) { target = matched_slides[j]; break; }
                    }
                }
                select_slide (target);
            }
        }

        private void run_deck_replace_one () {
            if (presentation == null) return;
            string q = find_entry.text;
            string rep = replace_entry.text;
            if (q == "") return;
            var coord = coordinator as StudioCoordinator;
            if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                if (coord.get_web_view ().replace_current (q, rep)) mark_dirty ();
                return;
            }
            if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                if (coord.get_beamer_view ().replace_current (q, rep)) mark_dirty ();
                return;
            }
            var slide = get_current_slide ();
            if (slide == null) return;
            foreach (var it in slide.items) {
                if (it.text.contains (q)) {
                    it.text = replace_first (it.text, q, rep);
                    mark_dirty ();
                    if (coord != null) coord.refresh_canvas ();
                    run_deck_find (true, false);
                    return;
                }
            }
            if (slide.notes.contains (q)) {
                slide.notes = replace_first (slide.notes, q, rep);
                notes_bar.set_notes (slide.notes);
                mark_dirty ();
                run_deck_find (true, false);
            }
        }

        private void run_deck_replace_all () {
            if (presentation == null) return;
            string q = find_entry.text;
            string rep = replace_entry.text;
            if (q == "") return;
            var coord = coordinator as StudioCoordinator;
            if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                int n = coord.get_web_view ().replace_all (q, rep);
                if (n > 0) mark_dirty ();
                search_status_label.label = "Replaced %d".printf (n);
                return;
            }
            if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                int n = coord.get_beamer_view ().replace_all (q, rep);
                if (n > 0) mark_dirty ();
                search_status_label.label = "Replaced %d".printf (n);
                return;
            }
            int count = 0;
            foreach (var s in presentation.slides) {
                if (s.notes.contains (q)) {
                    s.notes = s.notes.replace (q, rep);
                    count++;
                }
                foreach (var it in s.items) {
                    if (it.text.contains (q)) {
                        it.text = it.text.replace (q, rep);
                        count++;
                    }
                    if (it.latex_source.contains (q)) {
                        it.latex_source = it.latex_source.replace (q, rep);
                        count++;
                    }
                }
            }
            if (count > 0) {
                mark_dirty ();
                if (coord != null) coord.refresh_canvas ();
                slide_sidebar.refresh ();
                var cur = get_current_slide ();
                if (cur != null) notes_bar.set_notes (cur.notes);
            }
            search_status_label.label = "Updated %d field(s)".printf (count);
        }

        private static string replace_first (string source, string target, string rep) {
            int idx = source.index_of (target);
            if (idx < 0) return source;
            return source.substring (0, idx) + rep + source.substring (idx + target.length);
        }

        public void open_math_studio (string? initial_tex = null, CanvasItemModel? target_item = null) {
            var dlg = new MathChemEditorDialog (initial_tex, false);
            dlg.insert_equation.connect ((tex) => {
                if (presentation == null) return;
                var coord = coordinator as StudioCoordinator;
                if (target_item != null) {
                    target_item.latex_source = tex;
                    target_item.text = tex;
                    mark_dirty ();
                    if (coord != null) coord.refresh_canvas ();
                    return;
                }
                if (presentation.engine == EngineKind.CANVAS && coord != null) {
                    var item = new CanvasItemModel (CanvasItemType.EQUATION);
                    item.x = 460.0;
                    item.y = 440.0;
                    item.width = 620.0;
                    item.height = 180.0;
                    item.latex_source = tex;
                    item.text = tex;
                    item.font_size = 34;
                    var theme = ThemePreset.get_by_id (presentation.theme_id);
                    item.color = theme.fg;
                    item.background_color = theme.surface;
                    item.border_radius = 12;
                    coord.insert_custom_canvas_item (item);
                } else if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                    coord.get_web_view ().insert_text_at_cursor ("\n$$\n%s\n$$\n".printf (tex));
                } else if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                    coord.get_beamer_view ().insert_text_at_cursor ("\n\\[\n%s\n\\]\n".printf (tex));
                }
                mark_dirty ();
            });
            dlg.insert_markdown.connect ((blk) => insert_elrond_text (blk));
            dlg.present (this);
        }

        public void open_mermaid_studio () {
            var dlg = new MermaidFlowStudioDialog ();
            dlg.insert_mermaid.connect ((src) => {
                if (presentation == null) return;
                var coord = coordinator as StudioCoordinator;
                if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                    coord.get_web_view ().insert_text_at_cursor ("\n```mermaid\n%s\n```\n".printf (src));
                } else if (presentation.engine == EngineKind.CANVAS && coord != null) {
                    var item = new CanvasItemModel (CanvasItemType.TEXT);
                    item.x = 340.0;
                    item.y = 320.0;
                    item.width = 920.0;
                    item.height = 460.0;
                    item.text = "Diagram:\n" + src;
                    item.font_family = "Monospace";
                    item.font_size = 18;
                    item.color = ThemePreset.get_by_id (presentation.theme_id).fg;
                    coord.insert_custom_canvas_item (item);
                } else if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                    coord.get_beamer_view ().insert_text_at_cursor ("\n%% Mermaid Diagram:\n%% " + src.replace ("\n", "\n%% ") + "\n");
                }
                mark_dirty ();
                show_toast ("Inserted diagram");
            });
            dlg.present (this);
        }

        public void open_citation_picker () {
            if (presentation == null) return;
            var dlg = new CitationPickerDialog (presentation);
            dlg.insert_citation_requested.connect ((entry) => {
                var coord = coordinator as StudioCoordinator;
                if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                    coord.get_beamer_view ().insert_text_at_cursor ("\\cite{%s}".printf (entry.key));
                } else if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                    coord.get_web_view ().insert_text_at_cursor ("[@%s]".printf (entry.key));
                } else if (presentation.engine == EngineKind.CANVAS && coord != null) {
                    string cite_text = "(%s, %s)".printf (entry.author != "" ? entry.author : entry.key, entry.year);
                    var item = new CanvasItemModel (CanvasItemType.TEXT);
                    item.x = 120.0;
                    item.y = 920.0;
                    item.width = 720.0;
                    item.height = 90.0;
                    item.text = "%s — %s".printf (cite_text, entry.title);
                    item.font_size = 18;
                    item.color = ThemePreset.get_by_id (presentation.theme_id).fg_muted;
                    coord.insert_custom_canvas_item (item);
                }
                mark_dirty ();
            });
            dlg.generate_references_slide_requested.connect ((entries) => {
                if (presentation == null) return;
                var sb = new StringBuilder ();
                for (int i = 0; i < entries.size; i++) {
                    var e = entries[i];
                    sb.append ("[%d] %s (%s). %s. %s %s\n".printf (
                        i + 1, e.author, e.year, e.title, e.venue,
                        e.doi != "" ? ("DOI: " + e.doi) : ""
                    ));
                }
                var coord = coordinator as StudioCoordinator;
                if (presentation.engine == EngineKind.CANVAS) {
                    var theme = ThemePreset.get_by_id (presentation.theme_id);
                    var ref_slide = SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TITLE_BULLETS, presentation.aspect_ratio, theme);
                    if (ref_slide.items.size >= 1) ref_slide.items[0].text = "References";
                    if (ref_slide.items.size >= 2) {
                        ref_slide.items[1].text = sb.str.strip ();
                        ref_slide.items[1].font_size = 20;
                    }
                    history.push_and_execute (new AddSlideCommand (presentation, ref_slide, presentation.slides.size));
                    slide_sidebar.refresh ();
                    select_slide (presentation.slides.size - 1);
                } else if (presentation.engine == EngineKind.WEB_MARKDOWN && coord != null && coord.get_web_view () != null) {
                    coord.get_web_view ().insert_text_at_cursor ("\n---\n\n## References\n\n" + sb.str);
                } else if (presentation.engine == EngineKind.LATEX_BEAMER && coord != null && coord.get_beamer_view () != null) {
                    coord.get_beamer_view ().insert_text_at_cursor ("\n\\begin{frame}{References}\n\\bibliographystyle{plain}\n\\bibliography{references}\n\\end{frame}\n");
                }
                mark_dirty ();
                show_toast ("Added References slide");
            });
            dlg.present (this);
        }

        private void update_undo_redo_ui () {
            undo_btn.sensitive = history.can_undo;
            redo_btn.sensitive = history.can_redo;
            undo_btn.tooltip_text = (history.undo_label != null) ? ("Undo: " + history.undo_label) : "Undo";
            redo_btn.tooltip_text = (history.redo_label != null) ? ("Redo: " + history.redo_label) : "Redo";
        }

        private void update_title () {
            if (presentation == null) {
                window_title.title = "Belfalas";
                window_title.subtitle = "";
                return;
            }
            string dirty_dot = presentation.dirty ? "• " : "";
            window_title.title = dirty_dot + presentation.title;
            window_title.subtitle = presentation.engine.display_name ();
        }

        public void load_presentation (Presentation pres) {
            if (this.presentation != null && this.presentation != pres) {
                Belfalas.Engines.Canvas.CanvasRenderer.clear_image_cache ();
            }
            this.presentation = pres;
            history.clear ();

            var app = application as Application;
            string? new_uri = (pres.save_file != null) ? pres.save_file.get_uri () : null;
            if (app != null) {
                app.register_window_uri (this, registered_uri, new_uri);
            }
            registered_uri = new_uri;

            main_stack.visible_child_name = "studio";
            if (title_stack != null) title_stack.visible_child_name = "studio";
            present_btn.visible = true;
            elrond_btn.visible = true;
            collapse_ribbon_btn.visible = true;

            bool is_canvas = (pres.engine == EngineKind.CANVAS);
            slides_toggle_btn.visible = is_canvas;
            left_split.show_sidebar = is_canvas;
            undo_box.visible = is_canvas;
            if (!is_canvas && tab_btn_home != null && tab_btn_arrange != null && tab_btn_arrange.active) {
                tab_btn_home.active = true;
            }
            if (ribbon_revealer != null) {
                ribbon_revealer.reveal_child = Belfalas.Services.Settings.get_default ().show_ribbon_toolbar;
            }
            sync_aspect_dropdown ();
            has_canvas_selection = false;
            update_action_sensitivity ();

            slide_sidebar.set_presentation (pres);
            select_slide (pres.current_slide_index);
            update_title ();
            presentation_loaded (pres);

            current_engine_page = (pres.engine == EngineKind.CANVAS) ? "canvas"
                : (pres.engine == EngineKind.WEB_MARKDOWN ? "web" : "beamer");
            set_sorter_active (false);
            if (engine_stack.get_child_by_name (current_engine_page) != null) {
                engine_stack.visible_child_name = current_engine_page;
            }
        }

        public void select_slide (int index) {
            if (presentation == null) {
                inspector_panel.set_context (null, null, null);
                notes_bar.set_notes ("");
                return;
            }
            if (presentation.engine == EngineKind.WEB_MARKDOWN && presentation.web_deck != null) {
                var web_slides = MarkdownRenderer.split_slides (presentation.web_deck.markdown_source);
                int clamped_w = (web_slides.size > 0) ? index.clamp (0, web_slides.size - 1) : 0;
                presentation.current_slide_index = clamped_w;
                string note = (clamped_w < web_slides.size)
                    ? MarkdownRenderer.render_slide (web_slides[clamped_w], presentation.assets).notes
                    : "";
                inspector_panel.set_context (presentation, null, null);
                notes_bar.set_notes (note);
                slide_selection_changed (clamped_w);
                return;
            }
            if (presentation.engine == EngineKind.LATEX_BEAMER && presentation.beamer_deck != null) {
                int clamped_b = int.max (0, index);
                presentation.current_slide_index = clamped_b;
                presentation.preview_slide_index = clamped_b;
                string note = presentation.beamer_deck.per_page_notes.has_key (clamped_b)
                    ? presentation.beamer_deck.per_page_notes[clamped_b]
                    : "";
                inspector_panel.set_context (presentation, null, null);
                notes_bar.set_notes (note);
                slide_selection_changed (clamped_b);
                return;
            }
            if (presentation.slides.size == 0) {
                inspector_panel.set_context (presentation, null, null);
                notes_bar.set_notes ("");
                return;
            }
            int clamped = index.clamp (0, presentation.slides.size - 1);
            presentation.current_slide_index = clamped;
            slide_sidebar.select_slide (clamped);

            var slide = presentation.slides[clamped];
            inspector_panel.set_context (presentation, slide, null);
            elrond_panel.set_context (presentation, slide, history);
            notes_bar.set_notes (slide.notes);
            slide_selection_changed (clamped);
        }

        private void add_slide (SlideLayoutKind layout) {
            if (presentation == null || presentation.engine != EngineKind.CANVAS) return;
            var theme = ThemePreset.get_by_id (presentation.theme_id);
            var slide = SlideLayoutPreset.create_canvas_slide (layout, presentation.aspect_ratio, theme);
            int insert_idx = (presentation.current_slide_index + 1).clamp (0, presentation.slides.size);
            history.push_and_execute (new AddSlideCommand (presentation, slide, insert_idx));
            slide_sidebar.refresh ();
            select_slide (insert_idx);
        }

        private void move_slide (int from_idx, int to_idx) {
            if (presentation == null) return;
            if (from_idx < 0 || from_idx >= presentation.slides.size) return;
            if (to_idx < 0 || to_idx >= presentation.slides.size) return;
            var slide = presentation.slides.remove_at (from_idx);
            presentation.slides.insert (to_idx, slide);
            mark_dirty ();
            slide_sidebar.refresh ();
            select_slide (to_idx);
        }

        private void duplicate_slide (int idx) {
            if (presentation == null || idx < 0 || idx >= presentation.slides.size) return;
            var copy = presentation.slides[idx].clone_slide (true);
            int target = idx + 1;
            history.push_and_execute (new AddSlideCommand (presentation, copy, target));
            slide_sidebar.refresh ();
            select_slide (target);
        }

        private void delete_slide (int idx) {
            if (presentation == null || presentation.slides.size <= 1) return;
            if (idx < 0 || idx >= presentation.slides.size) return;
            history.push_and_execute (new RemoveSlideCommand (presentation, idx));
            int next_idx = idx.clamp (0, presentation.slides.size - 1);
            slide_sidebar.refresh ();
            select_slide (next_idx);
        }

        public void show_template_chooser (EngineKind? initial_engine = null) {
            var dialog = new TemplateChooserDialog ();
            if (initial_engine != null) {
                dialog.set_engine (initial_engine);
            }
            dialog.template_chosen.connect ((engine, theme, ar, template_id) => {
                create_new_presentation (engine, theme, ar, template_id);
            });
            dialog.present (this);
        }

        public void create_default_presentation (EngineKind engine) {
            var theme = ThemePreset.get_by_id ("obsidian-studio");
            string template_id = "";
            if (engine == EngineKind.WEB_MARKDOWN) {
                template_id = "obsidian-studio";
            } else if (engine == EngineKind.LATEX_BEAMER) {
                template_id = "clean-academic";
            }
            create_new_presentation (engine, theme, AspectRatio.RATIO_16_9, template_id);
        }

        private void create_new_presentation (
            EngineKind engine,
            ThemePreset theme,
            AspectRatio ar,
            string template_id
        ) {
            var pres = new Presentation (engine);
            pres.aspect_ratio = ar;
            pres.theme_id = theme.id;
            pres.title = "Untitled Presentation";

            if (engine == EngineKind.CANVAS) {
                pres.slides.add (SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TITLE_COVER, ar, theme));
                pres.slides.add (SlideLayoutPreset.create_canvas_slide (SlideLayoutKind.TITLE_BULLETS, ar, theme));
            } else if (engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                pres.web_deck.theme_id = theme.id;
                pres.web_deck.html_template = load_resource_text (
                    "%s/templates/web/%s/template.html".printf (Config.RESOURCE_PATH, template_id)
                );
                pres.web_deck.css_stylesheet = load_resource_text (
                    "%s/templates/web/%s/theme.css".printf (Config.RESOURCE_PATH, template_id)
                );
                pres.web_deck.markdown_source =
                    "# Presentation Title\n\nSubtitle or presenter name\n\n---\n\n## Key Points\n\n- First point\n- Second point\n- Third point\n";
            } else if (engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                pres.beamer_deck.theme_id = theme.id;
                pres.beamer_deck.tex_source = load_resource_text (
                    "%s/templates/beamer/%s.tex".printf (Config.RESOURCE_PATH, template_id)
                );
            }

            load_presentation (pres);
        }

        private static string load_resource_text (string res_path) {
            try {
                var bytes = GLib.resources_lookup_data (res_path, GLib.ResourceLookupFlags.NONE);
                unowned uint8[] data = bytes.get_data ();
                return ((string) data).make_valid ((ssize_t) data.length);
            } catch (GLib.Error e) {
                warning ("Failed to load resource %s: %s", res_path, e.message);
                return "";
            }
        }

        public void prompt_open_file () {
            var dialog = new Gtk.FileDialog ();
            dialog.title = "Open Presentation";
            string wf = Belfalas.Services.Settings.get_default ().working_folder;
            if (wf != "") {
                dialog.initial_folder = GLib.File.new_for_uri (wf);
            }

            var filter = new Gtk.FileFilter ();
            filter.name = "All Supported Presentations (*.belfalas, *.spice, *.odp, *.pptx, *.ppt, *.key, *.qmd, *.md, *.tex)";
            filter.add_pattern ("*.belfalas");
            filter.add_pattern ("*.spice");
            filter.add_pattern ("*.odp");
            filter.add_pattern ("*.pptx");
            filter.add_pattern ("*.ppt");
            filter.add_pattern ("*.key");
            filter.add_pattern ("*.qmd");
            filter.add_pattern ("*.rmd");
            filter.add_pattern ("*.md");
            filter.add_pattern ("*.tex");

            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            filters.append (filter);
            dialog.filters = filters;

            dialog.open.begin (this, null, (obj, res) => {
                try {
                    var file = dialog.open.end (res);
                    if (file != null) {
                        open_file (file);
                    }
                } catch (GLib.Error e) {
                    // Cancelled by user
                }
            });
        }

        public void prompt_import_figures () {
            var dialog = new Gtk.FileDialog ();
            dialog.title = "Import Figures as Slides (PNG, SVG, JPEG, WebP)";
            string wf = Belfalas.Services.Settings.get_default ().working_folder;
            if (wf != "") {
                dialog.initial_folder = GLib.File.new_for_uri (wf);
            }

            var filter = new Gtk.FileFilter ();
            filter.name = "Images (PNG, SVG, JPEG, WebP)";
            filter.add_mime_type ("image/png");
            filter.add_mime_type ("image/svg+xml");
            filter.add_mime_type ("image/jpeg");
            filter.add_mime_type ("image/webp");
            filter.add_pattern ("*.png");
            filter.add_pattern ("*.svg");
            filter.add_pattern ("*.jpg");
            filter.add_pattern ("*.jpeg");
            filter.add_pattern ("*.webp");

            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            filters.append (filter);
            dialog.filters = filters;

            dialog.open_multiple.begin (this, null, (obj, res) => {
                try {
                    var list = dialog.open_multiple.end (res);
                    if (list == null || list.get_n_items () == 0) return;

                    bool creating_new = (presentation == null || presentation.engine != EngineKind.CANVAS);
                    Presentation target_pres;
                    if (creating_new) {
                        target_pres = new Presentation (EngineKind.CANVAS);
                        target_pres.theme_id = "obsidian-studio";
                        target_pres.aspect_ratio = AspectRatio.RATIO_16_9;
                        target_pres.title = "Imported Figures";
                        target_pres.slides.clear ();
                    } else {
                        target_pres = presentation;
                    }

                    var theme = ThemePreset.get_by_id (target_pres.theme_id);
                    double margin = 80.0;
                    double fx = target_pres.aspect_ratio.min_x () + margin;
                    double fy = margin;
                    double fw = target_pres.aspect_ratio.virtual_width () - margin * 2.0;
                    double fh = target_pres.aspect_ratio.virtual_height () - margin * 2.0;

                    int first_new_idx = target_pres.slides.size;
                    int imported_count = 0;
                    uint n = list.get_n_items ();
                    for (uint i = 0; i < n; i++) {
                        var file = list.get_item (i) as GLib.File;
                        if (file == null) continue;
                        try {
                            uint8[] data;
                            file.load_contents (null, out data, null);
                            string bname = (file.get_basename () ?? "").down ();
                            string ext = "png";
                            if (bname.has_suffix (".jpg") || bname.has_suffix (".jpeg")) ext = "jpg";
                            else if (bname.has_suffix (".svg")) ext = "svg";
                            else if (bname.has_suffix (".webp")) ext = "webp";

                            var asset = target_pres.assets.add_bytes (new GLib.Bytes (data), ext);
                            if (asset == null) continue;

                            var slide = new SlideModel ();
                            slide.background_color = theme.bg;
                            var item = new CanvasItemModel (CanvasItemType.IMAGE);
                            item.x = fx;
                            item.y = fy;
                            item.width = fw;
                            item.height = fh;
                            item.fit_mode = ImageFitMode.CONTAIN;
                            item.asset_id = asset.id;
                            slide.items.add (item);

                            if (creating_new) {
                                target_pres.slides.add (slide);
                            } else {
                                int insert_idx = target_pres.slides.size;
                                history.push_and_execute (new AddSlideCommand (target_pres, slide, insert_idx));
                            }
                            imported_count++;
                        } catch (GLib.Error e) {
                            // Skip unreadable file
                        }
                    }

                    if (imported_count == 0) {
                        show_toast ("No valid figure images were imported");
                        return;
                    }

                    if (creating_new) {
                        load_presentation (target_pres);
                        mark_dirty ();
                    } else {
                        slide_sidebar.refresh ();
                        select_slide (first_new_idx);
                    }
                    show_toast ("Imported %d figure(s) as slides".printf (imported_count));
                } catch (GLib.Error e) {
                    // Cancelled by user
                }
            });
        }

        public void open_file (GLib.File file) {
            string uri = file.get_uri ();
            var app = application as Application;
            if (app != null) {
                var existing = app.find_window_for_uri (uri);
                if (existing != null && existing != this) {
                    existing.present ();
                    return;
                }
            }

            try {
                string base_name = file.get_basename () ?? "Presentation";
                string name = base_name.down ();
                Presentation pres;
                if (name.has_suffix (".spice")) {
                    pres = SpiceImporter.import_file (file);
                    show_toast ("Imported Spice-Up presentation");
                } else if (name.has_suffix (".odp")) {
                    pres = OfficeInteropService.import_odp (file);
                    show_toast ("Imported OpenDocument (.odp) presentation");
                } else if (name.has_suffix (".pptx")) {
                    pres = OfficeInteropService.import_pptx (file);
                    show_toast ("Imported PowerPoint (.pptx) presentation");
                } else if (name.has_suffix (".ppt")) {
                    pres = OfficeInteropService.import_ppt (file);
                    show_toast ("Imported PowerPoint (.ppt) presentation");
                } else if (name.has_suffix (".key")) {
                    pres = OfficeInteropService.import_keynote (file);
                    show_toast ("Imported Keynote (.key) presentation");
                } else if (name.has_suffix (".qmd") || name.has_suffix (".rmd") || name.has_suffix (".md")) {
                    pres = import_markdown_handoff (file, base_name);
                    show_toast ("Imported Markdown/Quarto deck");
                } else if (name.has_suffix (".tex")) {
                    pres = import_tex_handoff (file, base_name);
                    show_toast ("Imported LaTeX Beamer (.tex) source");
                } else {
                    var storage = new ArchiveStorage ();
                    pres = storage.load (file);
                }
                Belfalas.Services.Settings.get_default ().add_recent_file (uri);
                load_presentation (pres);
            } catch (GLib.Error e) {
                show_toast ("Could not open file: " + e.message);
            }
        }

        private static Presentation import_markdown_handoff (GLib.File file, string base_name) throws GLib.Error {
            uint8[] raw;
            file.load_contents (null, out raw, null);
            string text = ((string) raw).make_valid ((ssize_t) raw.length).replace ("\r\n", "\n");

            string stem = base_name;
            int dot = stem.last_index_of_char ('.');
            if (dot > 0) stem = stem.substring (0, dot);

            string title = stem;
            string author = "";
            string body = text;

            if (text.has_prefix ("---\n")) {
                int end_fm = text.index_of ("\n---", 4);
                if (end_fm > 0) {
                    string fm = text.substring (4, end_fm - 4);
                    foreach (string line in fm.split ("\n")) {
                        string trimmed = line.strip ();
                        if (trimmed.has_prefix ("title:")) {
                            string val = trimmed.substring (6).strip ();
                            if ((val.has_prefix ("\"") && val.has_suffix ("\"")) ||
                                (val.has_prefix ("'") && val.has_suffix ("'"))) {
                                val = val.substring (1, val.length - 2);
                            }
                            if (val.length > 0) title = val;
                        } else if (trimmed.has_prefix ("author:")) {
                            string val = trimmed.substring (7).strip ();
                            if ((val.has_prefix ("\"") && val.has_suffix ("\"")) ||
                                (val.has_prefix ("'") && val.has_suffix ("'"))) {
                                val = val.substring (1, val.length - 2);
                            }
                            if (val.length > 0) author = val;
                        }
                    }
                    int after = text.index_of_char ('\n', end_fm + 4);
                    body = (after >= 0) ? text.substring (after + 1).strip () : "";
                }
            }

            var pres = new Presentation (EngineKind.WEB_MARKDOWN);
            pres.theme_id = "obsidian-studio";
            pres.title = title;
            pres.author = author;
            pres.suggested_filename = stem + ".belfalas";
            pres.save_file = null;
            if (pres.web_deck != null) {
                pres.web_deck.theme_id = "obsidian-studio";
                pres.web_deck.html_template = load_resource_text (
                    "%s/templates/web/obsidian-studio/template.html".printf (Config.RESOURCE_PATH)
                );
                pres.web_deck.css_stylesheet = load_resource_text (
                    "%s/templates/web/obsidian-studio/theme.css".printf (Config.RESOURCE_PATH)
                );
                pres.web_deck.markdown_source = body;
            }
            return pres;
        }

        private static Presentation import_tex_handoff (GLib.File file, string base_name) throws GLib.Error {
            uint8[] raw;
            file.load_contents (null, out raw, null);
            string tex_text = ((string) raw).make_valid ((ssize_t) raw.length);

            string stem = base_name;
            int dot = stem.last_index_of_char ('.');
            if (dot > 0) stem = stem.substring (0, dot);

            var pres = new Presentation (EngineKind.LATEX_BEAMER);
            pres.theme_id = "clean-academic";
            pres.title = stem;
            pres.suggested_filename = stem + ".belfalas";
            pres.save_file = null;
            if (pres.beamer_deck != null) {
                pres.beamer_deck.theme_id = "clean-academic";
                pres.beamer_deck.tex_source = tex_text;
                pres.beamer_deck.trusted_for_autocompile = false;
            }
            return pres;
        }

        private static void update_web_slide_notes (WebDeckModel web_deck, int slide_idx, string new_notes) {
            string md = web_deck.markdown_source ?? "";
            var slides = MarkdownRenderer.split_slides (md);
            if (slide_idx < 0 || slide_idx >= slides.size) return;

            string cur = slides[slide_idx];
            try {
                var re = new GLib.Regex ("<!--\\s*notes:\\s*[\\s\\S]*?-->", GLib.RegexCompileFlags.CASELESS);
                cur = re.replace (cur, -1, 0, "").strip ();
            } catch (GLib.RegexError e) {}

            string clean_notes = new_notes.strip ();
            if (clean_notes.length > 0) {
                if (cur.length > 0) cur += "\n\n";
                cur += "<!-- notes: " + clean_notes + " -->";
            }
            slides[slide_idx] = cur;

            var sb = new StringBuilder ();
            for (int i = 0; i < slides.size; i++) {
                if (i > 0) sb.append ("\n\n---\n\n");
                sb.append (slides[i]);
            }
            web_deck.markdown_source = sb.str;
        }

        public void save_presentation (bool save_as, bool close_after_save = false) {
            if (presentation == null) return;
            if (!save_as && presentation.save_file != null) {
                write_presentation_to_file (presentation.save_file, close_after_save);
                return;
            }

            var dialog = new Gtk.FileDialog ();
            dialog.title = "Save Presentation";
            dialog.initial_name = presentation.suggested_filename;
            string wf = Belfalas.Services.Settings.get_default ().working_folder;
            if (wf != "") {
                dialog.initial_folder = GLib.File.new_for_uri (wf);
            }

            var filter = new Gtk.FileFilter ();
            filter.name = "Belfalas Presentation (*.belfalas)";
            filter.add_pattern ("*.belfalas");
            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            filters.append (filter);
            dialog.filters = filters;

            dialog.save.begin (this, null, (obj, res) => {
                try {
                    var file = dialog.save.end (res);
                    if (file != null) {
                        write_presentation_to_file (file, close_after_save);
                    }
                } catch (GLib.Error e) {
                    // Cancelled
                }
            });
        }

        private void write_presentation_to_file (GLib.File file, bool close_after_save = false) {
            if (presentation == null) return;
            try {
                var storage = new ArchiveStorage ();
                storage.save (presentation, file);
                presentation.save_file = file;
                presentation.dirty = false;

                string uri = file.get_uri ();
                var app = application as Application;
                if (app != null) {
                    app.register_window_uri (this, registered_uri, uri);
                }
                registered_uri = uri;
                Belfalas.Services.Settings.get_default ().add_recent_file (uri);
                update_title ();
                show_toast ("Saved presentation");
                if (close_after_save) {
                    force_close = true;
                    close ();
                }
            } catch (GLib.Error e) {
                show_toast ("Save failed: " + e.message);
            }
        }

        private bool on_close_request () {
            var settings = Belfalas.Services.Settings.get_default ();
            settings.window_maximized = this.maximized;
            if (!this.maximized) {
                settings.window_width = get_width ();
                settings.window_height = get_height ();
            }

            if (force_close || presentation == null || !presentation.dirty) {
                var app = application as Application;
                if (app != null) app.unregister_window (this);
                return false;
            }

            var alert = new Adw.AlertDialog (
                "Save Changes?",
                "“%s” has unsaved changes that will be lost if you close it.".printf (presentation.title)
            );
            alert.add_response ("cancel", "Cancel");
            alert.add_response ("discard", "Discard");
            alert.add_response ("save", "Save");
            alert.set_response_appearance ("discard", Adw.ResponseAppearance.DESTRUCTIVE);
            alert.set_response_appearance ("save", Adw.ResponseAppearance.SUGGESTED);
            alert.default_response = "save";
            alert.close_response = "cancel";

            alert.response.connect ((resp) => {
                if (resp == "discard") {
                    force_close = true;
                    close ();
                } else if (resp == "save") {
                    save_presentation (false, true);
                }
            });
            alert.present (this);
            return true;
        }

        private Gtk.Box build_ribbon_row () {
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
                valign = Gtk.Align.CENTER,
                margin_top = 2,
                margin_bottom = 2
            };
            return box;
        }

        private Gtk.Widget build_home_ribbon () {
            var box = build_ribbon_row ();

            var btn_new = RibbonFactory.create_tool_button ("document-new-symbolic", "New", "New Presentation (Ctrl+N)", false, false, "win.new");
            var btn_open = RibbonFactory.create_tool_button ("document-open-symbolic", "Open", "Open or Import (Ctrl+O)", false, false, "win.open");
            var btn_save = RibbonFactory.create_tool_button ("document-save-symbolic", "Save", "Save Presentation (Ctrl+S)", false, false, "win.save");
            var btn_export = RibbonFactory.create_tool_button ("document-send-symbolic", "Export", "Export Presentation", false, false, "win.export");
            box.append (RibbonFactory.create_linked_group ({ btn_new, btn_open, btn_save, btn_export }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_slide_new = RibbonFactory.create_tool_button ("list-add-symbolic", "New Slide", "Add New Slide", false, false, "win.slide-new");
            var btn_slide_dup = RibbonFactory.create_tool_button ("edit-copy-symbolic", "Duplicate", "Duplicate Current Slide", false, false, "win.slide-duplicate");
            var btn_slide_del = RibbonFactory.create_tool_button ("edit-delete-symbolic", "Delete", "Delete Current Slide", false, false, "win.slide-delete");
            box.append (RibbonFactory.create_linked_group ({ btn_slide_new, btn_slide_dup, btn_slide_del }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_find = RibbonFactory.create_tool_button ("edit-find-symbolic", "Find", "Find & Replace (Ctrl+F)", false, false, "win.find-replace");
            var btn_sorter = RibbonFactory.create_tool_button ("view-grid-symbolic", "Sorter", "Slide Sorter (Ctrl+Shift+O)", true, false, "win.slide-sorter");
            var btn_palette = RibbonFactory.create_tool_button ("system-search-symbolic", "Palette", "Command Palette (Ctrl+K)", false, false, "win.command-palette");
            box.append (RibbonFactory.create_linked_group ({ btn_find, btn_sorter, btn_palette }));

            return box;
        }

        private Gtk.Widget build_insert_ribbon () {
            var box = build_ribbon_row ();

            var btn_text = RibbonFactory.create_tool_button ("insert-text-symbolic", "Text", "Insert Text / Slide Block", false, false, "win.insert-text");
            var btn_shape = RibbonFactory.create_tool_button ("draw-rectangle-symbolic", "Shape", "Insert Shape (Canvas)", false, false, "win.insert-shape");
            var btn_image = RibbonFactory.create_tool_button ("insert-image-symbolic", "Image", "Insert Image", false, false, "win.insert-image");
            box.append (RibbonFactory.create_linked_group ({ btn_text, btn_shape, btn_image }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_eq = RibbonFactory.create_tool_button ("accessories-calculator-symbolic", "Equation", "Math & Chemistry Studio", false, false, "win.math-studio");
            var btn_tbl = RibbonFactory.create_tool_button ("view-grid-symbolic", "Table", "Insert Table (Canvas)", false, false, "win.insert-table");
            var btn_chart = RibbonFactory.create_tool_button ("view-statistics-symbolic", "Chart", "Insert Chart (Canvas)", false, false, "win.insert-chart");
            var btn_diag = RibbonFactory.create_tool_button ("network-workgroup-symbolic", "Diagram", "Mermaid Diagram Studio", false, false, "win.mermaid-studio");
            box.append (RibbonFactory.create_linked_group ({ btn_eq, btn_tbl, btn_chart, btn_diag }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_cite = RibbonFactory.create_tool_button ("accessories-dictionary-symbolic", "Citation", "Bibliography & Citations", false, false, "win.citation-picker");
            box.append (btn_cite);

            return box;
        }

        private Gtk.Widget build_design_ribbon () {
            var box = build_ribbon_row ();

            var theme_popover = build_theme_popover ();
            var btn_theme = RibbonFactory.create_tool_button ("applications-graphics-symbolic", "Theme", "Apply Presentation Theme", false, false, null, theme_popover);
            var layout_popover = build_layout_popover ();
            var btn_layout = RibbonFactory.create_tool_button ("view-paged-symbolic", "Layout", "Apply Canvas Slide Layout", false, false, null, layout_popover);
            box.append (RibbonFactory.create_linked_group ({ btn_theme, btn_layout }));
            box.append (RibbonFactory.create_vseparator ());

            var ar_list = new Gtk.StringList ({ "16:9", "16:10", "4:3" });
            aspect_dropdown = new Gtk.DropDown (ar_list, null) {
                valign = Gtk.Align.CENTER,
                tooltip_text = "Slide Aspect Ratio"
            };
            aspect_dropdown.add_css_class ("ribbon-dropdown");
            aspect_dropdown.notify["selected"].connect (() => {
                if (syncing_aspect_dropdown || presentation == null) return;
                AspectRatio next_ar = AspectRatio.RATIO_16_9;
                if (aspect_dropdown.selected == 1) next_ar = AspectRatio.RATIO_16_10;
                else if (aspect_dropdown.selected == 2) next_ar = AspectRatio.RATIO_4_3;
                if (presentation.aspect_ratio == next_ar) return;
                presentation.aspect_ratio = next_ar;
                mark_dirty ();
                slide_sidebar.refresh ();
                if (presentation.engine == EngineKind.CANVAS) {
                    slide_selection_changed (presentation.current_slide_index);
                } else if (presentation.engine == EngineKind.WEB_MARKDOWN) {
                    web_theme_update_requested ();
                } else if (presentation.engine == EngineKind.LATEX_BEAMER) {
                    beamer_compile_requested ();
                }
                show_toast ("Aspect ratio: " + next_ar.display_name ());
            });
            box.append (aspect_dropdown);
            box.append (RibbonFactory.create_vseparator ());

            var btn_dark_stage = RibbonFactory.create_tool_button ("weather-clear-night-symbolic", "Dark Stage", "Toggle Dark Stage Backdrop", true, Belfalas.Services.Settings.get_default ().canvas_dark_stage, "win.toggle-dark-stage");
            var btn_grid = RibbonFactory.create_tool_button ("view-grid-symbolic", "Grid", "Toggle Alignment Grid", true, Belfalas.Services.Settings.get_default ().grid_enabled, "win.toggle-grid");
            var btn_snap = RibbonFactory.create_tool_button ("snap-to-grid-symbolic", "Snap", "Toggle Snap to Grid", true, Belfalas.Services.Settings.get_default ().snap_to_grid, "win.toggle-snap");
            box.append (RibbonFactory.create_linked_group ({ btn_dark_stage, btn_grid, btn_snap }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_compile = RibbonFactory.create_tool_button ("view-refresh-symbolic", "Compile PDF", "Recompile LaTeX Beamer Deck", false, false, "win.beamer-recompile");
            box.append (btn_compile);

            return box;
        }

        private Gtk.Widget build_arrange_ribbon () {
            var box = build_ribbon_row ();

            var btn_group = RibbonFactory.create_tool_button ("object-group-symbolic", "Group", "Group Selection (Ctrl+G)", false, false, "win.group-items");
            var btn_ungroup = RibbonFactory.create_tool_button ("object-ungroup-symbolic", "Ungroup", "Ungroup Selection (Ctrl+Shift+G)", false, false, "win.ungroup-items");
            var btn_lock = RibbonFactory.create_tool_button ("changes-prevent-symbolic", "Lock", "Lock / Unlock Item (Ctrl+L)", false, false, "win.lock-item");
            box.append (RibbonFactory.create_linked_group ({ btn_group, btn_ungroup, btn_lock }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_fwd = RibbonFactory.create_tool_button ("go-up-symbolic", "Forward", "Bring Forward (Ctrl+])", false, false, "win.bring-forward");
            var btn_back = RibbonFactory.create_tool_button ("go-down-symbolic", "Backward", "Send Backward (Ctrl+[)", false, false, "win.send-backward");
            box.append (RibbonFactory.create_linked_group ({ btn_fwd, btn_back }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_copy = RibbonFactory.create_tool_button ("edit-copy-symbolic", "Copy", "Copy Item (Ctrl+C)", false, false, "win.copy-item");
            var btn_paste = RibbonFactory.create_tool_button ("edit-paste-symbolic", "Paste", "Paste Item (Ctrl+V)", false, false, "win.paste-item");
            var btn_del = RibbonFactory.create_tool_button ("edit-delete-symbolic", "Delete", "Delete Item (Del)", false, false, "win.delete-item");
            box.append (RibbonFactory.create_linked_group ({ btn_copy, btn_paste, btn_del }));

            return box;
        }

        private Gtk.Widget build_view_ribbon () {
            var box = build_ribbon_row ();

            var btn_slides = RibbonFactory.create_tool_button ("sidebar-show-symbolic", "Slides", "Toggle Slides Sidebar", true, true, "win.toggle-slides");
            var btn_insp = RibbonFactory.create_tool_button ("sidebar-show-right-symbolic", "Inspector", "Toggle Inspector Sidebar", true, Belfalas.Services.Settings.get_default ().inspector_visible, "win.toggle-inspector");
            var btn_notes = RibbonFactory.create_tool_button ("view-list-symbolic", "Notes", "Toggle Speaker Notes", true, false, "win.toggle-notes");
            var btn_sorter = RibbonFactory.create_tool_button ("view-grid-symbolic", "Sorter", "Toggle Slide Sorter (Ctrl+Shift+O)", true, false, "win.slide-sorter");
            box.append (RibbonFactory.create_linked_group ({ btn_slides, btn_insp, btn_notes, btn_sorter }));
            box.append (RibbonFactory.create_vseparator ());

            var btn_elrond = RibbonFactory.create_tool_button ("system-run-symbolic", "Elrond AI", "Open Elrond AI Assistant (Ctrl+Shift+E)", false, false, "win.elrond-ai");
            var btn_start = RibbonFactory.create_tool_button ("media-playback-start-symbolic", "From Beginning", "Present from First Slide (Shift+F5)", false, false, "win.present-from-beginning");
            box.append (RibbonFactory.create_linked_group ({ btn_elrond, btn_start }));

            return box;
        }

        private Gtk.Popover build_theme_popover () {
            var popover = new Gtk.Popover ();
            var list_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
                margin_top = 6,
                margin_bottom = 6,
                margin_start = 6,
                margin_end = 6
            };
            foreach (var preset in ThemePreset.get_all ()) {
                var btn = new Gtk.Button.with_label (preset.name);
                btn.add_css_class ("flat");
                var lbl = btn.child as Gtk.Label;
                if (lbl != null) lbl.xalign = 0.0f;
                ThemePreset p = preset;
                btn.clicked.connect (() => {
                    popover.popdown ();
                    apply_theme_from_ribbon (p);
                });
                list_box.append (btn);
            }
            popover.child = list_box;
            return popover;
        }

        private Gtk.Popover build_layout_popover () {
            var popover = new Gtk.Popover ();
            var list_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
                margin_top = 6,
                margin_bottom = 6,
                margin_start = 6,
                margin_end = 6
            };
            foreach (var kind in SlideLayoutKind.all ()) {
                var btn = new Gtk.Button.with_label (kind.display_name ());
                btn.add_css_class ("flat");
                var lbl = btn.child as Gtk.Label;
                if (lbl != null) lbl.xalign = 0.0f;
                SlideLayoutKind k = kind;
                btn.clicked.connect (() => {
                    popover.popdown ();
                    apply_layout_from_ribbon (k);
                });
                list_box.append (btn);
            }
            popover.child = list_box;
            return popover;
        }

        private void apply_theme_from_ribbon (ThemePreset preset) {
            if (presentation == null) return;
            if (presentation.engine == EngineKind.CANVAS) {
                var cmd = ThemeProjector.build_canvas_theme_command (presentation, preset);
                history.push_and_execute (cmd);
                slide_sidebar.refresh ();
                slide_selection_changed (presentation.current_slide_index);
            } else if (presentation.engine == EngineKind.WEB_MARKDOWN && presentation.web_deck != null) {
                presentation.theme_id = preset.id;
                presentation.web_deck.theme_id = preset.id;
                presentation.web_deck.theme_overrides.clear ();
                mark_dirty ();
                web_theme_update_requested ();
            } else if (presentation.engine == EngineKind.LATEX_BEAMER && presentation.beamer_deck != null) {
                presentation.theme_id = preset.id;
                presentation.beamer_deck.theme_id = preset.id;
                mark_dirty ();
                beamer_compile_requested ();
            }
            show_toast ("Applied theme: " + preset.name);
        }

        private void apply_layout_from_ribbon (SlideLayoutKind layout) {
            if (presentation == null || presentation.engine != EngineKind.CANVAS) return;
            if (presentation.current_slide_index < 0 || presentation.current_slide_index >= presentation.slides.size) return;
            var theme = ThemePreset.get_by_id (presentation.theme_id);
            var templated = SlideLayoutPreset.create_canvas_slide (layout, presentation.aspect_ratio, theme);
            var cur = presentation.slides[presentation.current_slide_index];
            cur.items.clear ();
            foreach (var it in templated.items) {
                cur.items.add (it.clone_item ());
            }
            mark_dirty ();
            slide_sidebar.refresh ();
            slide_selection_changed (presentation.current_slide_index);
            show_toast ("Applied layout: " + layout.display_name ());
        }

        private void sync_aspect_dropdown () {
            if (aspect_dropdown == null || presentation == null) return;
            syncing_aspect_dropdown = true;
            if (presentation.aspect_ratio == AspectRatio.RATIO_16_10) aspect_dropdown.selected = 1;
            else if (presentation.aspect_ratio == AspectRatio.RATIO_4_3) aspect_dropdown.selected = 2;
            else aspect_dropdown.selected = 0;
            syncing_aspect_dropdown = false;
        }

        public void update_action_sensitivity () {
            bool has_pres = (presentation != null);
            bool is_canvas = (has_pres && presentation.engine == EngineKind.CANVAS);
            bool is_beamer = (has_pres && presentation.engine == EngineKind.LATEX_BEAMER);

            string[] studio_actions = {
                "save", "save-as", "export", "present", "present-from-beginning",
                "find-replace", "slide-sorter", "elrond-ai", "toggle-ribbon",
                "toggle-inspector", "toggle-notes", "insert-text", "insert-image",
                "math-studio", "mermaid-studio", "citation-picker"
            };
            foreach (string name in studio_actions) {
                var act = lookup_action (name) as GLib.SimpleAction;
                if (act != null) act.set_enabled (has_pres);
            }

            string[] canvas_actions = {
                "slide-new", "slide-duplicate", "slide-delete", "toggle-slides",
                "insert-shape", "insert-table", "insert-chart",
                "toggle-grid", "toggle-snap", "paste-item"
            };
            foreach (string name in canvas_actions) {
                var act = lookup_action (name) as GLib.SimpleAction;
                if (act != null) act.set_enabled (is_canvas);
            }

            string[] sel_actions = {
                "group-items", "ungroup-items", "lock-item",
                "bring-forward", "send-backward", "copy-item", "delete-item"
            };
            foreach (string name in sel_actions) {
                var act = lookup_action (name) as GLib.SimpleAction;
                if (act != null) act.set_enabled (is_canvas && has_canvas_selection);
            }

            var beamer_act = lookup_action ("beamer-recompile") as GLib.SimpleAction;
            if (beamer_act != null) beamer_act.set_enabled (is_beamer);
        }

        public override void dispose () {
            Belfalas.Engines.Canvas.CanvasRenderer.clear_image_cache ();
            coordinator = null;
            base.dispose ();
        }
    }
}
