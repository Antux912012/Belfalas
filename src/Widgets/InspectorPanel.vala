/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;
using Belfalas.Widgets.ColorPicker;

namespace Belfalas.Widgets {

    private class LambdaCommand : UndoableCommand {
        public delegate void ActionFn ();
        private ActionFn do_fn;
        private ActionFn undo_fn;

        public LambdaCommand (string label, owned ActionFn do_fn, owned ActionFn undo_fn) {
            base (label);
            this.do_fn = (owned) do_fn;
            this.undo_fn = (owned) undo_fn;
        }

        public override void execute () {
            do_fn ();
        }

        public override void undo () {
            undo_fn ();
        }
    }

    public class InspectorPanel : Gtk.Box {
        public signal void slide_changed ();
        public signal void item_changed ();
        public signal void theme_applied (ThemePreset preset);
        public signal void replace_image_requested (CanvasItemModel item);
        public signal void web_theme_changed ();
        public signal void beamer_theme_changed (ThemePreset preset, string theme_tex);
        public signal void beamer_settings_changed ();
        public signal void beamer_recompile_requested ();

        private Presentation? presentation = null;
        private SlideModel? current_slide = null;
        private CanvasItemModel? current_item = null;
        private CanvasItemModel? last_selected_item = null;
        private HistoryManager? history = null;
        private bool updating = false;

        private Gtk.Box nav_box;
        private Gtk.ToggleButton slide_tab_btn;
        private Gtk.ToggleButton item_tab_btn;

        private Adw.PreferencesPage page;

        // Canvas Slide group
        private Adw.PreferencesGroup slide_group;
        private ColorButton slide_bg_btn;
        private Adw.ComboRow pattern_row;
        private Adw.ComboRow transition_row;
        private Adw.SpinRow transition_duration_row;
        private Adw.ComboRow canvas_theme_row;

        // Canvas Text group
        private Adw.PreferencesGroup text_group;
        private Adw.ComboRow font_row;
        private Adw.SpinRow font_size_row;
        private Adw.ComboRow font_style_row;
        private ColorButton text_color_btn;
        private Gtk.Label wcag_badge;
        private Adw.ComboRow align_row;
        private Adw.ComboRow valign_row;
        private Adw.SpinRow text_step_row;
        private Adw.ComboRow text_build_anim_row;

        // Canvas Arrange group
        private Adw.PreferencesGroup arrange_group;
        private Adw.SpinRow x_row;
        private Adw.SpinRow y_row;
        private Adw.SpinRow w_row;
        private Adw.SpinRow h_row;

        // Canvas Shape group
        private Adw.PreferencesGroup shape_group;
        private ColorButton shape_fill_btn;
        private Adw.SpinRow shape_radius_row;
        private Adw.SpinRow shape_step_row;
        private Adw.ComboRow shape_build_anim_row;

        // Canvas Image group
        private Adw.PreferencesGroup image_group;
        private Adw.ComboRow image_fit_row;
        private Adw.SpinRow image_radius_row;
        private Adw.SpinRow image_step_row;
        private Adw.ComboRow image_build_anim_row;

        // Web Deck group
        private Adw.PreferencesGroup web_group;
        private Adw.ComboRow web_theme_row;
        private ColorButton web_bg_btn;
        private ColorButton web_fg_btn;
        private ColorButton web_accent_btn;
        private ColorButton web_code_bg_btn;

        // Beamer Deck group
        private Adw.PreferencesGroup beamer_group;
        private Adw.ComboRow beamer_theme_row;
        private Adw.ComboRow beamer_aspect_row;
        private Adw.ComboRow beamer_font_size_row;

        private const string[] FONT_FAMILIES = {
            "Adwaita Sans",
            "Inter",
            "Roboto",
            "Open Sans",
            "Lato",
            "Montserrat",
            "Poppins",
            "Source Sans 3",
            "IBM Plex Sans",
            "Noto Sans",
            "Ubuntu",
            "Fira Sans",
            "Liberation Sans",
            "DejaVu Sans",
            "Merriweather",
            "Playfair Display",
            "Lora",
            "PT Serif",
            "Source Serif 4",
            "IBM Plex Serif",
            "Noto Serif",
            "Liberation Serif",
            "Adwaita Mono",
            "JetBrains Mono",
            "Fira Code",
            "IBM Plex Mono",
            "Source Code Pro",
            "Liberation Mono"
        };

        private const string[] FONT_STYLES = {
            "Light",
            "Regular",
            "Medium",
            "SemiBold",
            "Bold",
            "Italic",
            "Bold Italic"
        };

        private const SlideTransition[] TRANSITIONS = {
            SlideTransition.NONE,
            SlideTransition.CROSSFADE,
            SlideTransition.SLIDE_LEFT,
            SlideTransition.SLIDE_RIGHT,
            SlideTransition.SLIDE_UP,
            SlideTransition.SLIDE_DOWN,
            SlideTransition.MOVE_IN_LEFT,
            SlideTransition.REVEAL_LEFT,
            SlideTransition.ZOOM_IN,
            SlideTransition.CUBE_ROTATE,
            SlideTransition.MAGIC_FADE
        };

        private const string[] TRANSITION_LABELS = {
            "None",
            "Dissolve",
            "Push Left",
            "Push Right",
            "Push Up",
            "Push Down",
            "Move In",
            "Reveal",
            "Zoom In",
            "Cube Rotate",
            "Magic Fade"
        };

        private const BuildAnimation[] BUILD_ANIMATIONS = {
            BuildAnimation.NONE,
            BuildAnimation.APPEAR,
            BuildAnimation.DISSOLVE,
            BuildAnimation.MOVE_IN,
            BuildAnimation.POP,
            BuildAnimation.WIPE
        };

        private const string[] BUILD_ANIMATION_LABELS = {
            "None",
            "Appear",
            "Dissolve",
            "Move In",
            "Pop",
            "Wipe"
        };

        private const AspectRatio[] ASPECT_OPTIONS = {
            AspectRatio.RATIO_16_9,
            AspectRatio.RATIO_4_3,
            AspectRatio.RATIO_16_10,
            AspectRatio.RATIO_3_2,
            AspectRatio.RATIO_5_4
        };

        private const int[] BEAMER_FONT_SIZES = { 10, 11, 12 };

        public InspectorPanel () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {

            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            header.margin_top = 8;
            header.margin_bottom = 8;
            header.margin_start = 12;
            header.margin_end = 12;

            var title_lbl = new Gtk.Label ("Inspector");
            title_lbl.add_css_class ("heading");
            title_lbl.hexpand = true;
            title_lbl.xalign = 0.0f;
            header.append (title_lbl);

            nav_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            nav_box.add_css_class ("linked");
            nav_box.valign = Gtk.Align.CENTER;

            slide_tab_btn = new Gtk.ToggleButton.with_label ("Slide");
            slide_tab_btn.active = true;
            slide_tab_btn.toggled.connect (() => {
                if (!updating) update_visibility ();
            });

            item_tab_btn = new Gtk.ToggleButton.with_label ("Item");
            item_tab_btn.set_group (slide_tab_btn);
            item_tab_btn.toggled.connect (() => {
                if (!updating) update_visibility ();
            });

            nav_box.append (slide_tab_btn);
            nav_box.append (item_tab_btn);
            header.append (nav_box);

            append (header);
            append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;

            page = new Adw.PreferencesPage ();
            build_canvas_slide_group ();
            build_text_group ();
            build_shape_group ();
            build_image_group ();
            build_arrange_group ();
            build_web_group ();
            build_beamer_group ();

            page.add (slide_group);
            page.add (text_group);
            page.add (shape_group);
            page.add (image_group);
            page.add (arrange_group);
            page.add (web_group);
            page.add (beamer_group);

            scrolled.child = page;
            append (scrolled);

            update_visibility ();
        }

        public void set_history_manager (HistoryManager? manager) {
            this.history = manager;
        }

        public void set_context (Presentation? pres, SlideModel? slide, CanvasItemModel? item) {
            this.presentation = pres;
            this.current_slide = slide;
            this.current_item = item;
            if (item != last_selected_item) {
                last_selected_item = item;
                updating = true;
                if (item != null) {
                    item_tab_btn.active = true;
                } else {
                    slide_tab_btn.active = true;
                }
                updating = false;
            }
            sync_from_model ();
        }

        private Gtk.StringList build_theme_model () {
            var model = new Gtk.StringList (null);
            foreach (var p in ThemePreset.get_all ()) {
                model.append (p.name);
            }
            return model;
        }

        private uint theme_index_for_id (string? id) {
            var all = ThemePreset.get_all ();
            for (int i = 0; i < all.size; i++) {
                if (all[i].id == id) return (uint) i;
            }
            return 1;
        }

        private void build_canvas_slide_group () {
            slide_group = new Adw.PreferencesGroup ();
            slide_group.title = "Slide";

            var bg_row = new Adw.ActionRow ();
            bg_row.title = "Background";
            slide_bg_btn = new ColorButton (true);
            slide_bg_btn.color_changed.connect ((val) => {
                if (updating || current_slide == null) return;
                if (history != null) {
                    history.push_and_execute (new SlideBgCommand (current_slide, val));
                } else {
                    current_slide.background_color = val;
                }
                slide_changed ();
            });
            bg_row.add_suffix (slide_bg_btn);
            slide_group.add (bg_row);

            pattern_row = new Adw.ComboRow ();
            pattern_row.title = "Texture Pattern";
            var pat_model = new Gtk.StringList (null);
            pat_model.append ("None");
            foreach (string pat in Utils.KNOWN_PATTERNS) {
                pat_model.append (pat.replace (".png", ""));
            }
            pattern_row.model = pat_model;
            pattern_row.notify["selected"].connect (() => {
                if (updating || current_slide == null) return;
                uint sel = pattern_row.selected;
                string? old_val = current_slide.background_pattern;
                string? new_val = (sel == 0) ? null : Utils.KNOWN_PATTERNS[sel - 1];
                if (old_val == new_val) return;
                var target = current_slide;
                push_or_run (new LambdaCommand ("Change Slide Pattern",
                    () => { target.background_pattern = new_val; },
                    () => { target.background_pattern = old_val; }
                ));
                slide_changed ();
            });
            slide_group.add (pattern_row);

            transition_row = new Adw.ComboRow ();
            transition_row.title = "Transition";
            transition_row.model = new Gtk.StringList (TRANSITION_LABELS);
            transition_row.notify["selected"].connect (() => {
                if (updating || current_slide == null) return;
                uint sel = transition_row.selected;
                if (sel < TRANSITIONS.length) {
                    SlideTransition old_val = current_slide.transition;
                    SlideTransition new_val = TRANSITIONS[sel];
                    if (old_val == new_val) return;
                    var target = current_slide;
                    push_or_run (new LambdaCommand ("Change Slide Transition",
                        () => { target.transition = new_val; },
                        () => { target.transition = old_val; }
                    ));
                    slide_changed ();
                }
            });
            slide_group.add (transition_row);

            transition_duration_row = new Adw.SpinRow.with_range (150.0, 2000.0, 50.0);
            transition_duration_row.title = "Transition Duration (ms)";
            transition_duration_row.notify["value"].connect (() => {
                if (updating || current_slide == null) return;
                int old_val = current_slide.transition_duration_ms;
                int new_val = (int) transition_duration_row.value;
                if (old_val == new_val) return;
                var target = current_slide;
                push_or_run (new LambdaCommand ("Change Transition Duration",
                    () => { target.transition_duration_ms = new_val; },
                    () => { target.transition_duration_ms = old_val; }
                ));
                slide_changed ();
            });
            slide_group.add (transition_duration_row);

            canvas_theme_row = new Adw.ComboRow ();
            canvas_theme_row.title = "Deck Theme";
            canvas_theme_row.model = build_theme_model ();

            var apply_btn = new Gtk.Button.with_label ("Apply Theme");
            apply_btn.valign = Gtk.Align.CENTER;
            apply_btn.clicked.connect (() => {
                if (presentation == null) return;
                var all = ThemePreset.get_all ();
                uint sel = canvas_theme_row.selected;
                if (sel < all.size) {
                    var preset = all[(int) sel];
                    var cmd = ThemeProjector.build_canvas_theme_command (presentation, preset);
                    if (history != null) {
                        history.push_and_execute (cmd);
                    } else {
                        cmd.execute ();
                    }
                    theme_applied (preset);
                    sync_from_model ();
                }
            });

            var theme_action_row = new Adw.ActionRow ();
            theme_action_row.title = "Apply to All Slides";
            theme_action_row.add_suffix (apply_btn);
            slide_group.add (canvas_theme_row);
            slide_group.add (theme_action_row);
        }

        private void build_text_group () {
            text_group = new Adw.PreferencesGroup ();
            text_group.title = "Text";

            font_row = new Adw.ComboRow ();
            font_row.title = "Font";
            font_row.model = new Gtk.StringList (FONT_FAMILIES);
            font_row.notify["selected"].connect (() => {
                if (updating || current_item == null) return;
                uint sel = font_row.selected;
                if (sel < FONT_FAMILIES.length) {
                    string fam = FONT_FAMILIES[sel];
                    if (fam != current_item.font_family) {
                        push_or_run (new ItemFontCommand (current_item, fam));
                        font_row.subtitle = null;
                        item_changed ();
                    }
                }
            });
            var sys_font_btn = new Gtk.Button.with_label ("System Font…");
            sys_font_btn.valign = Gtk.Align.CENTER;
            sys_font_btn.tooltip_text = "Choose any font installed on your system";
            sys_font_btn.clicked.connect (() => {
                if (current_item == null) return;
                var target = current_item;
                var dialog = new Gtk.FontDialog ();
                dialog.title = "System Font";
                var init_desc = new Pango.FontDescription ();
                init_desc.set_family (target.font_family);
                dialog.choose_font.begin (this.get_root () as Gtk.Window, init_desc, null, (obj, res) => {
                    try {
                        var desc = dialog.choose_font.end (res);
                        if (desc != null) {
                            string? fam = desc.get_family ();
                            if (fam != null && fam.length > 0 && fam != target.font_family) {
                                push_or_run (new ItemFontCommand (target, fam));
                                sync_from_model ();
                                item_changed ();
                            }
                        }
                    } catch (Error e) {
                        // Cancelled by user
                    }
                });
            });
            font_row.add_suffix (sys_font_btn);
            text_group.add (font_row);

            font_size_row = new Adw.SpinRow.with_range (8.0, 120.0, 1.0);
            font_size_row.title = "Size";
            font_size_row.notify["value"].connect (() => {
                if (updating || current_item == null) return;
                int old_val = current_item.font_size;
                int new_val = (int) font_size_row.value;
                if (old_val == new_val) return;
                var target = current_item;
                push_or_run (new LambdaCommand ("Change Font Size",
                    () => { target.font_size = new_val; },
                    () => { target.font_size = old_val; }
                ));
                item_changed ();
            });
            text_group.add (font_size_row);

            font_style_row = new Adw.ComboRow ();
            font_style_row.title = "Style";
            font_style_row.model = new Gtk.StringList (FONT_STYLES);
            font_style_row.notify["selected"].connect (() => {
                if (updating || current_item == null) return;
                uint sel = font_style_row.selected;
                if (sel < FONT_STYLES.length) {
                    string old_val = current_item.font_style;
                    string new_val = FONT_STYLES[sel];
                    if (old_val == new_val) return;
                    var target = current_item;
                    push_or_run (new LambdaCommand ("Change Font Style",
                        () => { target.font_style = new_val; },
                        () => { target.font_style = old_val; }
                    ));
                    item_changed ();
                }
            });
            text_group.add (font_style_row);

            var color_row = new Adw.ActionRow ();
            color_row.title = "Text Color";
            wcag_badge = new Gtk.Label ("AA");
            wcag_badge.valign = Gtk.Align.CENTER;
            wcag_badge.add_css_class ("wcag-badge");
            text_color_btn = new ColorButton (false);
            text_color_btn.color_changed.connect ((val) => {
                if (updating || current_item == null) return;
                if (history != null) {
                    history.push_and_execute (new ItemColorCommand (current_item, val, false));
                } else {
                    current_item.color = val;
                }
                update_wcag_badge ();
                item_changed ();
            });
            color_row.add_suffix (wcag_badge);
            color_row.add_suffix (text_color_btn);
            text_group.add (color_row);

            align_row = new Adw.ComboRow ();
            align_row.title = "Alignment";
            align_row.model = new Gtk.StringList ({ "Left", "Center", "Right", "Justify" });
            align_row.notify["selected"].connect (() => {
                if (updating || current_item == null) return;
                int old_val = current_item.justification;
                int new_val = (int) align_row.selected;
                if (old_val == new_val) return;
                var target = current_item;
                push_or_run (new LambdaCommand ("Change Text Alignment",
                    () => { target.justification = new_val; },
                    () => { target.justification = old_val; }
                ));
                item_changed ();
            });
            text_group.add (align_row);

            valign_row = new Adw.ComboRow ();
            valign_row.title = "Vertical Align";
            valign_row.model = new Gtk.StringList ({ "Top", "Middle", "Bottom" });
            valign_row.notify["selected"].connect (() => {
                if (updating || current_item == null) return;
                int old_val = current_item.vertical_align;
                int new_val = (int) valign_row.selected;
                if (old_val == new_val) return;
                var target = current_item;
                push_or_run (new LambdaCommand ("Change Vertical Alignment",
                    () => { target.vertical_align = new_val; },
                    () => { target.vertical_align = old_val; }
                ));
                item_changed ();
            });
            text_group.add (valign_row);

            text_step_row = new Adw.SpinRow.with_range (0.0, 20.0, 1.0);
            text_step_row.title = "Build Step";
            connect_build_step_row (text_step_row);
            text_group.add (text_step_row);

            text_build_anim_row = create_build_animation_row ();
            text_group.add (text_build_anim_row);
        }

        private void build_shape_group () {
            shape_group = new Adw.PreferencesGroup ();
            shape_group.title = "Shape";

            var fill_row = new Adw.ActionRow ();
            fill_row.title = "Fill";
            shape_fill_btn = new ColorButton (true);
            shape_fill_btn.color_changed.connect ((val) => {
                if (updating || current_item == null) return;
                if (history != null) {
                    history.push_and_execute (new ItemColorCommand (current_item, val, true));
                } else {
                    current_item.background_color = val;
                }
                item_changed ();
            });
            fill_row.add_suffix (shape_fill_btn);
            shape_group.add (fill_row);

            shape_radius_row = new Adw.SpinRow.with_range (0.0, 50.0, 1.0);
            shape_radius_row.title = "Corner Radius";
            shape_radius_row.notify["value"].connect (() => {
                if (updating || current_item == null) return;
                int old_val = current_item.border_radius;
                int new_val = (int) shape_radius_row.value;
                if (old_val == new_val) return;
                var target = current_item;
                push_or_run (new LambdaCommand ("Change Shape Radius",
                    () => { target.border_radius = new_val; },
                    () => { target.border_radius = old_val; }
                ));
                item_changed ();
            });
            shape_group.add (shape_radius_row);

            shape_step_row = new Adw.SpinRow.with_range (0.0, 20.0, 1.0);
            shape_step_row.title = "Build Step";
            connect_build_step_row (shape_step_row);
            shape_group.add (shape_step_row);

            shape_build_anim_row = create_build_animation_row ();
            shape_group.add (shape_build_anim_row);
        }

        private void build_image_group () {
            image_group = new Adw.PreferencesGroup ();
            image_group.title = "Image";

            image_fit_row = new Adw.ComboRow ();
            image_fit_row.title = "Fit Mode";
            image_fit_row.model = new Gtk.StringList ({ "Contain", "Cover" });
            image_fit_row.notify["selected"].connect (() => {
                if (updating || current_item == null) return;
                ImageFitMode old_val = current_item.fit_mode;
                ImageFitMode new_val = (image_fit_row.selected == 1) ? ImageFitMode.COVER : ImageFitMode.CONTAIN;
                if (old_val == new_val) return;
                var target = current_item;
                push_or_run (new LambdaCommand ("Change Image Fit Mode",
                    () => { target.fit_mode = new_val; },
                    () => { target.fit_mode = old_val; }
                ));
                item_changed ();
            });
            image_group.add (image_fit_row);

            image_radius_row = new Adw.SpinRow.with_range (0.0, 50.0, 1.0);
            image_radius_row.title = "Corner Radius";
            image_radius_row.notify["value"].connect (() => {
                if (updating || current_item == null) return;
                int old_val = current_item.border_radius;
                int new_val = (int) image_radius_row.value;
                if (old_val == new_val) return;
                var target = current_item;
                push_or_run (new LambdaCommand ("Change Image Radius",
                    () => { target.border_radius = new_val; },
                    () => { target.border_radius = old_val; }
                ));
                item_changed ();
            });
            image_group.add (image_radius_row);

            var replace_row = new Adw.ActionRow ();
            replace_row.title = "Image File";
            var replace_btn = new Gtk.Button.with_label ("Replace…");
            replace_btn.valign = Gtk.Align.CENTER;
            replace_btn.clicked.connect (() => {
                if (current_item != null) {
                    replace_image_requested (current_item);
                }
            });
            replace_row.add_suffix (replace_btn);
            image_group.add (replace_row);

            image_step_row = new Adw.SpinRow.with_range (0.0, 20.0, 1.0);
            image_step_row.title = "Build Step";
            connect_build_step_row (image_step_row);
            image_group.add (image_step_row);

            image_build_anim_row = create_build_animation_row ();
            image_group.add (image_build_anim_row);
        }

        private Adw.ComboRow create_build_animation_row () {
            var row = new Adw.ComboRow ();
            row.title = "Build Animation";
            row.model = new Gtk.StringList (BUILD_ANIMATION_LABELS);
            row.notify["selected"].connect (() => {
                if (updating || current_item == null) return;
                uint sel = row.selected;
                if (sel < BUILD_ANIMATIONS.length) {
                    BuildAnimation old_val = current_item.build_animation;
                    BuildAnimation new_val = BUILD_ANIMATIONS[sel];
                    if (old_val == new_val) return;
                    var target = current_item;
                    push_or_run (new LambdaCommand ("Change Build Animation",
                        () => { target.build_animation = new_val; },
                        () => { target.build_animation = old_val; }
                    ));
                    item_changed ();
                }
            });
            return row;
        }

        private void sync_build_animation_row (Adw.ComboRow row, BuildAnimation anim) {
            uint idx = 0;
            for (uint i = 0; i < BUILD_ANIMATIONS.length; i++) {
                if (BUILD_ANIMATIONS[i] == anim) {
                    idx = i;
                    break;
                }
            }
            row.selected = idx;
        }

        private void connect_build_step_row (Adw.SpinRow row) {
            row.notify["value"].connect (() => {
                if (updating || current_item == null) return;
                int old_val = current_item.build_step;
                int new_val = (int) row.value;
                if (old_val == new_val) return;
                var target = current_item;
                push_or_run (new LambdaCommand ("Change Build Step",
                    () => { target.build_step = new_val; },
                    () => { target.build_step = old_val; }
                ));
                item_changed ();
            });
        }

        private void push_or_run (UndoableCommand cmd) {
            if (history != null) {
                history.push_and_execute (cmd);
            } else {
                cmd.execute ();
            }
        }

        private void build_arrange_group () {
            arrange_group = new Adw.PreferencesGroup ();
            arrange_group.title = "Arrange";

            x_row = new Adw.SpinRow.with_range (-2000.0, 4000.0, 1.0);
            x_row.title = "X";
            y_row = new Adw.SpinRow.with_range (-2000.0, 4000.0, 1.0);
            y_row.title = "Y";
            w_row = new Adw.SpinRow.with_range (40.0, 4000.0, 1.0);
            w_row.title = "Width";
            h_row = new Adw.SpinRow.with_range (40.0, 4000.0, 1.0);
            h_row.title = "Height";

            connect_geometry_row (x_row);
            connect_geometry_row (y_row);
            connect_geometry_row (w_row);
            connect_geometry_row (h_row);

            arrange_group.add (x_row);
            arrange_group.add (y_row);
            arrange_group.add (w_row);
            arrange_group.add (h_row);

            var order_row = new Adw.ActionRow ();
            order_row.title = "Z-Order";

            var btn_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            btn_box.add_css_class ("linked");
            btn_box.valign = Gtk.Align.CENTER;

            var to_back_btn = new Gtk.Button.from_icon_name ("go-bottom-symbolic");
            to_back_btn.tooltip_text = "Send to Back";
            to_back_btn.clicked.connect (() => move_z_order_target (0, "Send to Back"));

            var back_btn = new Gtk.Button.from_icon_name ("go-down-symbolic");
            back_btn.tooltip_text = "Send Backward";
            back_btn.clicked.connect (() => {
                if (current_slide != null && current_item != null) {
                    int idx = current_slide.items.index_of (current_item);
                    if (idx > 0) move_z_order_target (idx - 1, "Send Backward");
                }
            });

            var fwd_btn = new Gtk.Button.from_icon_name ("go-up-symbolic");
            fwd_btn.tooltip_text = "Bring Forward";
            fwd_btn.clicked.connect (() => {
                if (current_slide != null && current_item != null) {
                    int idx = current_slide.items.index_of (current_item);
                    if (idx >= 0 && idx < current_slide.items.size - 1) {
                        move_z_order_target (idx + 1, "Bring Forward");
                    }
                }
            });

            var to_front_btn = new Gtk.Button.from_icon_name ("go-top-symbolic");
            to_front_btn.tooltip_text = "Bring to Front";
            to_front_btn.clicked.connect (() => {
                if (current_slide != null && current_slide.items.size > 0) {
                    move_z_order_target (current_slide.items.size - 1, "Bring to Front");
                }
            });

            btn_box.append (to_back_btn);
            btn_box.append (back_btn);
            btn_box.append (fwd_btn);
            btn_box.append (to_front_btn);
            order_row.add_suffix (btn_box);
            arrange_group.add (order_row);
        }

        private void connect_geometry_row (Adw.SpinRow row) {
            row.notify["value"].connect (() => {
                if (updating || current_item == null) return;
                double ox = current_item.x;
                double oy = current_item.y;
                double ow = current_item.width;
                double oh = current_item.height;
                double nx = x_row.value;
                double ny = y_row.value;
                double nw = w_row.value;
                double nh = h_row.value;
                if (Math.fabs (ox - nx) < 0.01 && Math.fabs (oy - ny) < 0.01
                    && Math.fabs (ow - nw) < 0.01 && Math.fabs (oh - nh) < 0.01) {
                    return;
                }
                push_or_run (new MoveResizeCommand (current_item, ox, oy, ow, oh, nx, ny, nw, nh));
                if (current_item.item_type == CanvasItemType.TEXT) {
                    update_wcag_badge ();
                }
                item_changed ();
            });
        }

        private void move_z_order_target (int target_idx, string label) {
            if (current_slide == null || current_item == null) return;
            int idx = current_slide.items.index_of (current_item);
            if (idx < 0) return;
            int clamped = target_idx.clamp (0, current_slide.items.size - 1);
            if (idx == clamped) return;

            var slide = current_slide;
            var item = current_item;
            int orig_idx = idx;
            push_or_run (new LambdaCommand (label,
                () => {
                    int cur = slide.items.index_of (item);
                    if (cur >= 0) {
                        int dst = clamped.clamp (0, slide.items.size - 1);
                        slide.items.remove_at (cur);
                        slide.items.insert (dst, item);
                    }
                },
                () => {
                    int cur = slide.items.index_of (item);
                    if (cur >= 0) {
                        int dst = orig_idx.clamp (0, slide.items.size - 1);
                        slide.items.remove_at (cur);
                        slide.items.insert (dst, item);
                    }
                }
            ));
            if (current_item.item_type == CanvasItemType.TEXT) {
                update_wcag_badge ();
            }
            item_changed ();
        }

        private void build_web_group () {
            web_group = new Adw.PreferencesGroup ();
            web_group.title = "Web Theme";

            web_theme_row = new Adw.ComboRow ();
            web_theme_row.title = "Theme Preset";
            web_theme_row.model = build_theme_model ();
            web_theme_row.notify["selected"].connect (() => {
                if (updating || presentation == null || presentation.web_deck == null) return;
                var all = ThemePreset.get_all ();
                uint sel = web_theme_row.selected;
                if (sel < all.size) {
                    var preset = all[(int) sel];
                    presentation.theme_id = preset.id;
                    presentation.web_deck.theme_id = preset.id;
                    presentation.web_deck.theme_overrides.clear ();
                    updating = true;
                    web_bg_btn.color_value = preset.bg;
                    web_fg_btn.color_value = preset.fg;
                    web_accent_btn.color_value = preset.accent;
                    web_code_bg_btn.color_value = preset.code_bg;
                    updating = false;
                    web_theme_changed ();
                }
            });
            web_group.add (web_theme_row);

            web_bg_btn = add_web_color_row ("Background", "--slide-bg");
            web_fg_btn = add_web_color_row ("Foreground", "--slide-fg");
            web_accent_btn = add_web_color_row ("Accent", "--slide-accent");
            web_code_bg_btn = add_web_color_row ("Code Background", "--code-bg");
        }

        private ColorButton add_web_color_row (string title, string css_var) {
            var row = new Adw.ActionRow ();
            row.title = title;
            var btn = new ColorButton (false);
            btn.color_changed.connect ((val) => {
                if (updating || presentation == null || presentation.web_deck == null) return;
                presentation.web_deck.theme_overrides[css_var] = val;
                web_theme_changed ();
            });
            row.add_suffix (btn);
            web_group.add (row);
            return btn;
        }

        private void build_beamer_group () {
            beamer_group = new Adw.PreferencesGroup ();
            beamer_group.title = "Beamer Deck";

            beamer_theme_row = new Adw.ComboRow ();
            beamer_theme_row.title = "Theme Preset";
            beamer_theme_row.model = build_theme_model ();
            beamer_theme_row.notify["selected"].connect (() => {
                if (updating || presentation == null || presentation.beamer_deck == null) return;
                var all = ThemePreset.get_all ();
                uint sel = beamer_theme_row.selected;
                if (sel < all.size) {
                    var preset = all[(int) sel];
                    presentation.theme_id = preset.id;
                    presentation.beamer_deck.theme_id = preset.id;
                    string tex = ThemeProjector.build_beamer_theme_tex (preset);
                    beamer_theme_changed (preset, tex);
                }
            });
            beamer_group.add (beamer_theme_row);

            beamer_aspect_row = new Adw.ComboRow ();
            beamer_aspect_row.title = "Aspect Ratio";
            var ar_model = new Gtk.StringList (null);
            foreach (var ar in ASPECT_OPTIONS) ar_model.append (ar.display_name ());
            beamer_aspect_row.model = ar_model;
            beamer_aspect_row.notify["selected"].connect (() => {
                if (updating || presentation == null) return;
                uint sel = beamer_aspect_row.selected;
                if (sel < ASPECT_OPTIONS.length) {
                    presentation.aspect_ratio = ASPECT_OPTIONS[sel];
                    beamer_settings_changed ();
                }
            });
            beamer_group.add (beamer_aspect_row);

            beamer_font_size_row = new Adw.ComboRow ();
            beamer_font_size_row.title = "Base Font Size";
            beamer_font_size_row.model = new Gtk.StringList ({ "10pt", "11pt", "12pt" });
            beamer_font_size_row.notify["selected"].connect (() => {
                if (updating || presentation == null || presentation.beamer_deck == null) return;
                uint sel = beamer_font_size_row.selected;
                if (sel < BEAMER_FONT_SIZES.length) {
                    presentation.beamer_deck.font_size_pt = BEAMER_FONT_SIZES[sel];
                    beamer_settings_changed ();
                }
            });
            beamer_group.add (beamer_font_size_row);

            var compile_row = new Adw.ActionRow ();
            compile_row.title = "PDF Output";
            var compile_btn = new Gtk.Button.with_label ("Recompile");
            compile_btn.add_css_class ("suggested-action");
            compile_btn.valign = Gtk.Align.CENTER;
            compile_btn.clicked.connect (() => beamer_recompile_requested ());
            compile_row.add_suffix (compile_btn);
            beamer_group.add (compile_row);
        }

        private void update_visibility () {
            if (presentation == null) {
                nav_box.visible = false;
                slide_group.visible = false;
                text_group.visible = false;
                shape_group.visible = false;
                image_group.visible = false;
                arrange_group.visible = false;
                web_group.visible = false;
                beamer_group.visible = false;
                return;
            }

            if (presentation.engine == EngineKind.CANVAS) {
                web_group.visible = false;
                beamer_group.visible = false;
                nav_box.visible = (current_slide != null);
                item_tab_btn.sensitive = (current_item != null);

                bool show_slide = (current_slide != null) && (current_item == null || slide_tab_btn.active);
                bool show_item = (current_item != null) && item_tab_btn.active;

                slide_group.visible = show_slide;
                text_group.visible = (show_item && current_item.item_type == CanvasItemType.TEXT);
                shape_group.visible = (show_item && current_item.item_type == CanvasItemType.SHAPE);
                image_group.visible = (show_item && current_item.item_type == CanvasItemType.IMAGE);
                arrange_group.visible = show_item;
            } else if (presentation.engine == EngineKind.WEB_MARKDOWN) {
                nav_box.visible = false;
                slide_group.visible = false;
                text_group.visible = false;
                shape_group.visible = false;
                image_group.visible = false;
                arrange_group.visible = false;
                web_group.visible = true;
                beamer_group.visible = false;
            } else {
                nav_box.visible = false;
                slide_group.visible = false;
                text_group.visible = false;
                shape_group.visible = false;
                image_group.visible = false;
                arrange_group.visible = false;
                web_group.visible = false;
                beamer_group.visible = true;
            }
        }

        private void sync_from_model () {
            updating = true;
            update_visibility ();

            if (presentation == null) {
                updating = false;
                return;
            }

            if (presentation.engine == EngineKind.CANVAS) {
                if (current_slide != null) {
                    slide_bg_btn.color_value = current_slide.background_color;
                    uint pat_idx = 0;
                    if (current_slide.background_pattern != null) {
                        for (int i = 0; i < Utils.KNOWN_PATTERNS.length; i++) {
                            if (Utils.KNOWN_PATTERNS[i] == current_slide.background_pattern) {
                                pat_idx = (uint) (i + 1);
                                break;
                            }
                        }
                    }
                    pattern_row.selected = pat_idx;

                    for (uint i = 0; i < TRANSITIONS.length; i++) {
                        if (TRANSITIONS[i] == current_slide.transition) {
                            transition_row.selected = i;
                            break;
                        }
                    }
                    transition_duration_row.value = current_slide.transition_duration_ms;
                    canvas_theme_row.selected = theme_index_for_id (presentation.theme_id);
                }

                if (current_item != null) {
                    x_row.value = current_item.x;
                    y_row.value = current_item.y;
                    w_row.value = current_item.width;
                    h_row.value = current_item.height;

                    if (current_item.item_type == CanvasItemType.TEXT) {
                        uint f_idx = Gtk.INVALID_LIST_POSITION;
                        for (uint i = 0; i < FONT_FAMILIES.length; i++) {
                            if (FONT_FAMILIES[i] == current_item.font_family) {
                                f_idx = i;
                                break;
                            }
                        }
                        font_row.selected = f_idx;
                        font_row.subtitle = (f_idx == Gtk.INVALID_LIST_POSITION) ? current_item.font_family : null;
                        font_size_row.value = current_item.font_size;

                        uint s_idx = 0;
                        for (uint i = 0; i < FONT_STYLES.length; i++) {
                            if (FONT_STYLES[i] == current_item.font_style) {
                                s_idx = i;
                                break;
                            }
                        }
                        font_style_row.selected = s_idx;
                        text_color_btn.color_value = current_item.color;
                        align_row.selected = (uint) current_item.justification.clamp (0, 3);
                        valign_row.selected = (uint) current_item.vertical_align.clamp (0, 2);
                        text_step_row.value = current_item.build_step;
                        sync_build_animation_row (text_build_anim_row, current_item.build_animation);
                        update_wcag_badge ();
                    } else if (current_item.item_type == CanvasItemType.SHAPE) {
                        shape_fill_btn.color_value = current_item.background_color;
                        shape_radius_row.value = current_item.border_radius;
                        shape_step_row.value = current_item.build_step;
                        sync_build_animation_row (shape_build_anim_row, current_item.build_animation);
                    } else if (current_item.item_type == CanvasItemType.IMAGE) {
                        image_fit_row.selected = (current_item.fit_mode == ImageFitMode.COVER) ? 1 : 0;
                        image_radius_row.value = current_item.border_radius;
                        image_step_row.value = current_item.build_step;
                        sync_build_animation_row (image_build_anim_row, current_item.build_animation);
                    }
                }
            } else if (presentation.engine == EngineKind.WEB_MARKDOWN && presentation.web_deck != null) {
                var wd = presentation.web_deck;
                var preset = ThemePreset.get_by_id (wd.theme_id);
                web_theme_row.selected = theme_index_for_id (preset.id);
                web_bg_btn.color_value = wd.theme_overrides.has_key ("--slide-bg") ? wd.theme_overrides["--slide-bg"] : preset.bg;
                web_fg_btn.color_value = wd.theme_overrides.has_key ("--slide-fg") ? wd.theme_overrides["--slide-fg"] : preset.fg;
                web_accent_btn.color_value = wd.theme_overrides.has_key ("--slide-accent") ? wd.theme_overrides["--slide-accent"] : preset.accent;
                web_code_bg_btn.color_value = wd.theme_overrides.has_key ("--code-bg") ? wd.theme_overrides["--code-bg"] : preset.code_bg;
            } else if (presentation.engine == EngineKind.LATEX_BEAMER && presentation.beamer_deck != null) {
                var bd = presentation.beamer_deck;
                beamer_theme_row.selected = theme_index_for_id (bd.theme_id);
                for (uint i = 0; i < ASPECT_OPTIONS.length; i++) {
                    if (ASPECT_OPTIONS[i] == presentation.aspect_ratio) {
                        beamer_aspect_row.selected = i;
                        break;
                    }
                }
                for (uint i = 0; i < BEAMER_FONT_SIZES.length; i++) {
                    if (BEAMER_FONT_SIZES[i] == bd.font_size_pt) {
                        beamer_font_size_row.selected = i;
                        break;
                    }
                }
            }

            updating = false;
        }

        private string resolve_text_backdrop_css () {
            int text_idx = current_slide.items.index_of (current_item);
            if (text_idx > 0) {
                double cx = current_item.x + current_item.width / 2.0;
                double cy = current_item.y + current_item.height / 2.0;
                for (int i = text_idx - 1; i >= 0; i--) {
                    var other = current_slide.items[i];
                    if (other.item_type == CanvasItemType.SHAPE
                        && cx >= other.x && cx <= other.x + other.width
                        && cy >= other.y && cy <= other.y + other.height) {
                        return other.background_color;
                    }
                }
            }
            return current_slide.background_color;
        }

        private void update_wcag_badge () {
            if (current_item == null || current_slide == null) return;
            Gdk.RGBA fg;
            if (!Utils.parse_rgba (current_item.color, out fg)) {
                fg = { 1.0f, 1.0f, 1.0f, 1.0f };
            }

            string backdrop_css = resolve_text_backdrop_css ();
            double ratio = 1.0;
            var grad = Gradient.parse (backdrop_css);
            if (grad != null) {
                ratio = Utils.min_gradient_contrast (fg, grad);
            } else {
                Gdk.RGBA bg;
                if (!Utils.parse_rgba (backdrop_css, out bg)) {
                    bg = { 0.2f, 0.2f, 0.2f, 1.0f };
                }
                if (bg.alpha < 0.999f) {
                    Gdk.RGBA slide_bg;
                    if (!Utils.parse_rgba (current_slide.background_color, out slide_bg)) {
                        slide_bg = { 0.2f, 0.2f, 0.2f, 1.0f };
                    }
                    bg = Utils.composite_over (bg, slide_bg);
                }
                ratio = Utils.wcag_contrast_ratio (fg, bg);
            }

            string label = Utils.wcag_contrast_label (ratio);
            wcag_badge.label = "%s (%.1f:1)".printf (label, ratio);
            wcag_badge.remove_css_class ("wcag-aaa");
            wcag_badge.remove_css_class ("wcag-aa");
            wcag_badge.remove_css_class ("wcag-large");
            wcag_badge.remove_css_class ("wcag-low");

            if (ratio >= 7.0) wcag_badge.add_css_class ("wcag-aaa");
            else if (ratio >= 4.5) wcag_badge.add_css_class ("wcag-aa");
            else if (ratio >= 3.0) wcag_badge.add_css_class ("wcag-large");
            else wcag_badge.add_css_class ("wcag-low");
        }
    }
}
