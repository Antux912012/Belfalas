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
        private InspectorPanel inspector_panel;
        private PresenterNotesBar notes_bar;

        private Gtk.ToggleButton slides_toggle_btn;
        private Gtk.ToggleButton inspector_toggle_btn;
        private Gtk.ToggleButton notes_toggle_btn;
        private Gtk.Button present_btn;
        private bool _compact = false;
        public bool compact {
            get { return _compact; }
            set {
                if (_compact == value) return;
                _compact = value;
                if (present_btn != null) {
                    if (_compact) {
                        present_btn.icon_name = "media-playback-start-symbolic";
                    } else {
                        present_btn.label = "Present";
                    }
                }
            }
        }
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
                app.set_accels_for_action ("win.elrond-ai", { "<Control>i" });
            }
        }

        private void setup_ui () {
            var toolbar_view = new Adw.ToolbarView ();

            var header = new Adw.HeaderBar ();
            window_title = new Adw.WindowTitle ("Belfalas", "");
            header.title_widget = window_title;

            slides_toggle_btn = new Gtk.ToggleButton ();
            slides_toggle_btn.icon_name = "sidebar-show-symbolic";
            slides_toggle_btn.tooltip_text = "Toggle Slides Sidebar";
            slides_toggle_btn.active = true;
            slides_toggle_btn.visible = false;
            header.pack_start (slides_toggle_btn);

            undo_btn = new Gtk.Button.from_icon_name ("edit-undo-symbolic");
            undo_btn.tooltip_text = "Undo";
            undo_btn.action_name = "win.undo";
            undo_btn.visible = false;

            redo_btn = new Gtk.Button.from_icon_name ("edit-redo-symbolic");
            redo_btn.tooltip_text = "Redo";
            redo_btn.action_name = "win.redo";
            redo_btn.visible = false;

            var undo_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            undo_box.add_css_class ("linked");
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

            inspector_toggle_btn = new Gtk.ToggleButton ();
            inspector_toggle_btn.icon_name = "sidebar-show-right-symbolic";
            inspector_toggle_btn.tooltip_text = "Toggle Inspector";
            inspector_toggle_btn.active = Belfalas.Services.Settings.get_default ().inspector_visible;
            inspector_toggle_btn.visible = false;
            header.pack_end (inspector_toggle_btn);

            notes_toggle_btn = new Gtk.ToggleButton ();
            notes_toggle_btn.icon_name = "view-list-symbolic";
            notes_toggle_btn.tooltip_text = "Toggle Speaker Notes";
            notes_toggle_btn.visible = false;
            header.pack_end (notes_toggle_btn);

            var elrond_icon = new Gtk.Image.from_resource ("/io/github/Antux912012/Belfalas/icons/ai-elrond.png");
            elrond_icon.pixel_size = 18;
            var elrond_btn = new Gtk.Button ();
            elrond_btn.child = elrond_icon;
            elrond_btn.add_css_class ("flat");
            elrond_btn.tooltip_text = "Elrond AI Assistant (Ctrl+I)";
            elrond_btn.action_name = "win.elrond-ai";
            header.pack_end (elrond_btn);

            present_btn = new Gtk.Button.with_label ("Present");
            present_btn.add_css_class ("suggested-action");
            present_btn.tooltip_text = "Present Slideshow (F5)";
            present_btn.action_name = "win.present";
            present_btn.visible = false;
            header.pack_end (present_btn);

            toolbar_view.add_top_bar (header);

            // Main Stack: "welcome" vs "studio"
            main_stack = new Gtk.Stack ();
            main_stack.hexpand = true;
            main_stack.vexpand = true;
            main_stack.transition_type = Gtk.StackTransitionType.CROSSFADE;

            welcome_view = new WelcomeView ();
            welcome_view.new_presentation_requested.connect ((kind) => show_template_chooser (kind));
            welcome_view.open_file_requested.connect (() => prompt_open_file ());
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
            slide_sidebar.move_slide_requested.connect ((from_i, to_i) => move_slide (from_i, to_i));
            slide_sidebar.duplicate_slide_requested.connect ((idx) => duplicate_slide (idx));
            slide_sidebar.delete_slide_requested.connect ((idx) => delete_slide (idx));
            left_split.sidebar = slide_sidebar;

            right_split = new Adw.OverlaySplitView ();
            right_split.sidebar_position = Gtk.PackType.END;
            right_split.enable_show_gesture = false;
            right_split.min_sidebar_width = 270;
            right_split.max_sidebar_width = 340;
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
            right_split.sidebar = inspector_panel;

            var center_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            engine_stack = new Gtk.Stack ();
            engine_stack.hexpand = true;
            engine_stack.vexpand = true;
            engine_stack.transition_type = Gtk.StackTransitionType.CROSSFADE;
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

            slides_toggle_btn.bind_property ("active", left_split, "show-sidebar", GLib.BindingFlags.BIDIRECTIONAL | GLib.BindingFlags.SYNC_CREATE);
            inspector_toggle_btn.bind_property ("active", right_split, "show-sidebar", GLib.BindingFlags.BIDIRECTIONAL | GLib.BindingFlags.SYNC_CREATE);
            inspector_toggle_btn.toggled.connect (() => {
                Belfalas.Services.Settings.get_default ().inspector_visible = inspector_toggle_btn.active;
            });
            notes_toggle_btn.bind_property ("active", notes_bar, "expanded", GLib.BindingFlags.BIDIRECTIONAL | GLib.BindingFlags.SYNC_CREATE);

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
            stage_appearance_changed ();
        }

        public void notify_editor_settings_changed () {
            editor_settings_changed ();
        }

        public void show_elrond_assistant () {
            SlideModel? cur_slide = null;
            if (presentation != null &&
                presentation.current_slide_index >= 0 &&
                presentation.current_slide_index < presentation.slides.size) {
                cur_slide = presentation.slides[presentation.current_slide_index];
            }

            var dialog = new ElrondAssistantDialog (presentation, cur_slide, history);
            dialog.applied_to_slide.connect ((is_notes) => {
                if (presentation == null) return;
                mark_dirty ();
                if (is_notes) {
                    if (presentation.engine == EngineKind.CANVAS && cur_slide != null) {
                        notes_bar.set_notes (cur_slide.notes);
                    } else if (presentation.engine == EngineKind.LATEX_BEAMER && presentation.beamer_deck != null) {
                        string note = presentation.beamer_deck.per_page_notes.has_key (presentation.preview_slide_index)
                            ? presentation.beamer_deck.per_page_notes[presentation.preview_slide_index]
                            : "";
                        notes_bar.set_notes (note);
                    }
                    show_toast ("Applied AI speaker notes");
                } else {
                    slide_sidebar.refresh ();
                    if (presentation.engine == EngineKind.CANVAS) {
                        slide_selection_changed (presentation.current_slide_index);
                    } else {
                        presentation_loaded (presentation);
                    }
                    show_toast ("Inserted AI content into slide");
                }
            });
            dialog.open_preferences_requested.connect (() => {
                var app = application as Application;
                if (app != null) {
                    app.show_preferences_dialog ();
                }
            });
            dialog.present (this);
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
            present_btn.visible = true;
            inspector_toggle_btn.visible = true;
            notes_toggle_btn.visible = true;

            bool is_canvas = (pres.engine == EngineKind.CANVAS);
            slides_toggle_btn.visible = is_canvas;
            left_split.show_sidebar = is_canvas;
            undo_btn.visible = is_canvas;
            redo_btn.visible = is_canvas;

            slide_sidebar.set_presentation (pres);
            select_slide (pres.current_slide_index);
            update_title ();
            presentation_loaded (pres);

            string target_name = (pres.engine == EngineKind.CANVAS) ? "canvas"
                : (pres.engine == EngineKind.WEB_MARKDOWN ? "web" : "beamer");
            if (engine_stack.get_child_by_name (target_name) != null) {
                engine_stack.visible_child_name = target_name;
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

        public override void dispose () {
            Belfalas.Engines.Canvas.CanvasRenderer.clear_image_cache ();
            coordinator = null;
            base.dispose ();
        }
    }
}
