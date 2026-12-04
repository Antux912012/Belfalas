/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Widgets {

    public class TemplateChooserDialog : Adw.Dialog {
        public signal void template_chosen (
            EngineKind engine,
            ThemePreset theme,
            AspectRatio aspect_ratio,
            string template_id
        );

        private Adw.ViewStack engine_stack;
        private Adw.ComboRow aspect_row;
        private Adw.ComboRow web_template_row;
        private Adw.ComboRow beamer_template_row;

        private string selected_theme_id = "obsidian-studio";
        private Gee.ArrayList<Gtk.ToggleButton> theme_buttons = new Gee.ArrayList<Gtk.ToggleButton> ();

        private const AspectRatio[] ASPECT_OPTIONS = {
            AspectRatio.RATIO_16_9,
            AspectRatio.RATIO_4_3,
            AspectRatio.RATIO_16_10,
            AspectRatio.RATIO_3_2,
            AspectRatio.RATIO_5_4
        };

        private const string[] WEB_TEMPLATES = {
            "obsidian-studio",
            "clean-swiss",
            "warm-monograph",
            "technical-mono"
        };

        private const string[] BEAMER_TEMPLATES = {
            "clean-academic",
            "classic-madrid",
            "dark-technical"
        };

        public TemplateChooserDialog () {
            Object (
                title: "New Presentation",
                content_width: 700,
                content_height: 560
            );
        }

        construct {
            var toolbar_view = new Adw.ToolbarView ();

            var header = new Adw.HeaderBar ();
            var switcher = new Adw.ViewSwitcher ();
            switcher.policy = Adw.ViewSwitcherPolicy.WIDE;
            header.title_widget = switcher;

            var cancel_btn = new Gtk.Button.with_label ("Cancel");
            cancel_btn.clicked.connect (() => close ());
            header.pack_start (cancel_btn);

            var create_btn = new Gtk.Button.with_label ("Create");
            create_btn.add_css_class ("suggested-action");
            create_btn.clicked.connect (on_create_clicked);
            header.pack_end (create_btn);
            this.default_widget = create_btn;

            toolbar_view.add_top_bar (header);

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            root.margin_top = 16;
            root.margin_bottom = 16;
            root.margin_start = 16;
            root.margin_end = 16;

            engine_stack = new Adw.ViewStack ();
            switcher.stack = engine_stack;

            engine_stack.add_titled_with_icon (
                build_canvas_options (),
                "canvas",
                "Visual Canvas",
                "applications-graphics-symbolic"
            );
            engine_stack.add_titled_with_icon (
                build_web_options (),
                "web",
                "Markdown & CSS",
                "text-x-generic-symbolic"
            );
            engine_stack.add_titled_with_icon (
                build_beamer_options (),
                "beamer",
                "LaTeX Beamer",
                "x-office-document-symbolic"
            );

            root.append (engine_stack);

            // Aspect Ratio selector
            var options_group = new Adw.PreferencesGroup ();
            aspect_row = new Adw.ComboRow ();
            aspect_row.title = "Aspect Ratio";
            aspect_row.subtitle = "Stage proportions for slides and export";
            var ar_model = new Gtk.StringList (null);
            foreach (var ar in ASPECT_OPTIONS) {
                ar_model.append (ar.display_name ());
            }
            aspect_row.model = ar_model;
            aspect_row.selected = 0; // 16:9
            options_group.add (aspect_row);
            root.append (options_group);

            // ThemePreset cards (Canvas only)
            var theme_section = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            theme_section.vexpand = true;
            var theme_label = new Gtk.Label ("Theme Preset");
            theme_label.add_css_class ("heading");
            theme_label.xalign = 0.0f;
            theme_label.margin_top = 4;
            theme_section.append (theme_label);

            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;

            var flow = new Gtk.FlowBox ();
            flow.selection_mode = Gtk.SelectionMode.NONE;
            flow.min_children_per_line = 2;
            flow.max_children_per_line = 3;
            flow.row_spacing = 12;
            flow.column_spacing = 12;
            flow.homogeneous = true;

            Gtk.ToggleButton? group_leader = null;
            foreach (var preset in ThemePreset.get_all ()) {
                var card_btn = new Gtk.ToggleButton ();
                card_btn.add_css_class ("card");
                card_btn.add_css_class ("belfalas-template-card");
                if (group_leader == null) {
                    group_leader = card_btn;
                } else {
                    card_btn.set_group (group_leader);
                }
                if (preset.id == selected_theme_id) {
                    card_btn.active = true;
                }

                var vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
                var preview = new Gtk.DrawingArea ();
                preview.add_css_class ("belfalas-slide-thumb");
                preview.overflow = Gtk.Overflow.HIDDEN;
                preview.set_content_height (70);
                ThemePreset p_ref = preset;
                preview.set_draw_func ((area, cr, w, h) => {
                    draw_theme_preview (cr, w, h, p_ref);
                });
                vbox.append (preview);

                var meta_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
                var name_lbl = new Gtk.Label (preset.name);
                name_lbl.add_css_class ("heading");
                name_lbl.xalign = 0.0f;
                name_lbl.ellipsize = Pango.EllipsizeMode.END;
                meta_box.append (name_lbl);

                var font_lbl = new Gtk.Label (preset.font_heading);
                font_lbl.add_css_class ("caption");
                font_lbl.add_css_class ("dim-label");
                font_lbl.xalign = 0.0f;
                font_lbl.ellipsize = Pango.EllipsizeMode.END;
                meta_box.append (font_lbl);

                vbox.append (meta_box);
                card_btn.child = vbox;

                string pid = preset.id;
                card_btn.toggled.connect (() => {
                    if (card_btn.active) {
                        selected_theme_id = pid;
                    }
                });
                var dbl_click = new Gtk.GestureClick ();
                dbl_click.set_button (Gdk.BUTTON_PRIMARY);
                dbl_click.pressed.connect ((n_press, x, y) => {
                    if (n_press == 2) {
                        selected_theme_id = pid;
                        card_btn.active = true;
                        on_create_clicked ();
                    }
                });
                card_btn.add_controller (dbl_click);
                theme_buttons.add (card_btn);
                flow.append (card_btn);
            }

            scrolled.child = flow;
            theme_section.append (scrolled);
            root.append (theme_section);

            engine_stack.notify["visible-child-name"].connect (() => {
                theme_section.visible = (engine_stack.visible_child_name == "canvas");
            });

            toolbar_view.content = root;
            this.child = toolbar_view;
        }

        public void set_engine (EngineKind kind) {
            switch (kind) {
                case EngineKind.WEB_MARKDOWN:
                    engine_stack.visible_child_name = "web";
                    break;
                case EngineKind.LATEX_BEAMER:
                    engine_stack.visible_child_name = "beamer";
                    break;
                case EngineKind.CANVAS:
                default:
                    engine_stack.visible_child_name = "canvas";
                    break;
            }
        }

        private Gtk.Widget build_canvas_options () {
            var grp = new Adw.PreferencesGroup ();
            var row = new Adw.ActionRow ();
            row.title = "Freeform Visual Stage";
            row.subtitle = "Design slides directly with text, shapes, gradients, and images";
            var pill = new Gtk.Label ("Interactive");
            pill.add_css_class ("belfalas-engine-pill");
            pill.valign = Gtk.Align.CENTER;
            row.add_suffix (pill);
            grp.add (row);
            return grp;
        }

        private Gtk.Widget build_combo_options (string[] labels, string row_title, string subtitle, out Adw.ComboRow combo_row) {
            var grp = new Adw.PreferencesGroup ();
            combo_row = new Adw.ComboRow ();
            combo_row.title = row_title;
            combo_row.subtitle = subtitle;
            var model = new Gtk.StringList (null);
            foreach (string label in labels) {
                model.append (label);
            }
            combo_row.model = model;
            combo_row.selected = 0;
            grp.add (combo_row);
            return grp;
        }

        private Gtk.Widget build_web_options () {
            string[] labels = {
                "Obsidian Studio",
                "Clean Swiss",
                "Warm Monograph",
                "Technical Mono"
            };
            return build_combo_options (
                labels,
                "Layout Template",
                "Write slides in Markdown with live CSS styling",
                out web_template_row
            );
        }

        private Gtk.Widget build_beamer_options () {
            string[] labels = {
                "Clean Academic",
                "Classic Madrid",
                "Dark Technical"
            };
            return build_combo_options (
                labels,
                "Document Template",
                "Author academic and technical decks in LaTeX Beamer",
                out beamer_template_row
            );
        }

        private void draw_theme_preview (Cairo.Context cr, int w, int h, ThemePreset preset) {
            Gdk.RGBA bg, surface, accent, fg;
            if (!Utils.parse_rgba (preset.bg, out bg)) bg = { 0.1f, 0.1f, 0.1f, 1.0f };
            if (!Utils.parse_rgba (preset.surface, out surface)) surface = { 0.2f, 0.2f, 0.2f, 1.0f };
            if (!Utils.parse_rgba (preset.accent, out accent)) accent = { 0.2f, 0.5f, 0.9f, 1.0f };
            if (!Utils.parse_rgba (preset.fg, out fg)) fg = { 1.0f, 1.0f, 1.0f, 1.0f };

            Gdk.cairo_set_source_rgba (cr, bg);
            cr.rectangle (0, 0, w, h);
            cr.fill ();

            Gdk.cairo_set_source_rgba (cr, surface);
            cr.rectangle (10, 12, w - 20, h - 24);
            cr.fill ();

            Gdk.cairo_set_source_rgba (cr, accent);
            cr.rectangle (18, 20, 28, 4);
            cr.fill ();

            Gdk.cairo_set_source_rgba (cr, fg);
            cr.rectangle (18, 30, (w - 36) * 0.7, 6);
            cr.fill ();
            cr.rectangle (18, 42, (w - 36) * 0.45, 4);
            cr.fill ();
        }

        private void on_create_clicked () {
            string? page_name = engine_stack.visible_child_name;
            EngineKind engine = EngineKind.CANVAS;
            string template_id = "canvas";
            if (page_name == "web") {
                engine = EngineKind.WEB_MARKDOWN;
                uint idx = web_template_row.selected;
                template_id = (idx < WEB_TEMPLATES.length) ? WEB_TEMPLATES[idx] : WEB_TEMPLATES[0];
            } else if (page_name == "beamer") {
                engine = EngineKind.LATEX_BEAMER;
                uint idx = beamer_template_row.selected;
                template_id = (idx < BEAMER_TEMPLATES.length) ? BEAMER_TEMPLATES[idx] : BEAMER_TEMPLATES[0];
            }

            uint ar_idx = aspect_row.selected;
            AspectRatio ar = (ar_idx < ASPECT_OPTIONS.length) ? ASPECT_OPTIONS[ar_idx] : AspectRatio.RATIO_16_9;
            ThemePreset preset = ThemePreset.get_by_id (selected_theme_id);

            template_chosen (engine, preset, ar, template_id);
            close ();
        }
    }
}
