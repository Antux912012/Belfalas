/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Widgets {

    public class WelcomeView : Gtk.Box {
        public signal void new_presentation_requested (EngineKind kind);
        public signal void new_canvas_requested ();
        public signal void new_web_requested ();
        public signal void new_beamer_requested ();
        public signal void open_file_requested ();
        public signal void open_requested ();
        public signal void open_or_import_requested ();
        public signal void recent_file_activated (string uri);

        private Gtk.Box recent_section;
        private Gtk.FlowBox recent_flow;

        public WelcomeView () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        public static Gtk.FileFilter build_open_or_import_filter () {
            var filter = new Gtk.FileFilter ();
            filter.name = "Presentations & Decks (.belfalas, .spice, .pptx, .odp, .tex, .md)";
            string[] patterns = { "*.belfalas", "*.spice", "*.pptx", "*.odp", "*.tex", "*.md", "*.qmd" };
            foreach (string pat in patterns) {
                filter.add_pattern (pat);
            }
            return filter;
        }

        private void trigger_new_presentation (EngineKind kind) {
            new_presentation_requested (kind);
            switch (kind) {
                case EngineKind.WEB_MARKDOWN:
                    new_web_requested ();
                    break;
                case EngineKind.LATEX_BEAMER:
                    new_beamer_requested ();
                    break;
                default:
                    new_canvas_requested ();
                    break;
            }
        }

        private void trigger_open_or_import () {
            open_file_requested ();
            open_requested ();
            open_or_import_requested ();
        }

        construct {
            add_css_class ("belfalas-welcome-view");
            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.hexpand = true;
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;

            var clamp = new Adw.Clamp ();
            clamp.maximum_size = 860;
            clamp.tightening_threshold = 540;
            clamp.margin_top = 14;
            clamp.margin_bottom = 18;
            clamp.margin_start = 24;
            clamp.margin_end = 24;

            var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 16);
            content.valign = Gtk.Align.START;

            // Compact 720p-friendly hero header
            var hero = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            hero.halign = Gtk.Align.CENTER;
            hero.margin_top = 4;
            hero.margin_bottom = 4;

            var title_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            title_row.halign = Gtk.Align.CENTER;
            var app_icon = new Gtk.Image ();
            try {
                GLib.resources_get_info ("/io/github/Antux912012/Belfalas/icons/io.github.Antux912012.Belfalas.svg", GLib.ResourceLookupFlags.NONE, null, null);
                app_icon.set_from_paintable (
                    Gdk.Texture.from_resource ("/io/github/Antux912012/Belfalas/icons/io.github.Antux912012.Belfalas.svg")
                );
            } catch (GLib.Error e) {
                app_icon.set_from_icon_name ("io.github.Antux912012.Belfalas");
            }
            app_icon.pixel_size = 48;
            title_row.append (app_icon);

            var title_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            title_col.valign = Gtk.Align.CENTER;
            var hero_title = new Gtk.Label ("Belfalas");
            hero_title.add_css_class ("title-1");
            hero_title.xalign = 0.0f;
            var hero_sub = new Gtk.Label ("Craft clear slides, visually or in code.");
            hero_sub.add_css_class ("dim-label");
            hero_sub.xalign = 0.0f;
            title_col.append (hero_title);
            title_col.append (hero_sub);
            title_row.append (title_col);
            hero.append (title_row);

            var btn_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            btn_box.halign = Gtk.Align.CENTER;

            var new_btn = new Gtk.Button.with_label ("New Presentation");
            new_btn.add_css_class ("suggested-action");
            new_btn.add_css_class ("pill");
            new_btn.add_css_class ("belfalas-hero-btn");
            new_btn.clicked.connect (() => trigger_new_presentation (EngineKind.CANVAS));

            var open_btn = new Gtk.Button.with_label ("Open or Import…");
            open_btn.add_css_class ("pill");
            open_btn.add_css_class ("belfalas-hero-btn");
            open_btn.tooltip_text = "Open .belfalas or import .spice, .pptx, .odp, .tex, and .md decks";
            open_btn.clicked.connect (trigger_open_or_import);

            btn_box.append (new_btn);
            btn_box.append (open_btn);
            hero.append (btn_box);
            content.append (hero);

            // Subtle 3-card studio capability strip
            var capabilities_flow = new Gtk.FlowBox ();
            capabilities_flow.selection_mode = Gtk.SelectionMode.NONE;
            capabilities_flow.min_children_per_line = 1;
            capabilities_flow.max_children_per_line = 3;
            capabilities_flow.row_spacing = 12;
            capabilities_flow.column_spacing = 12;
            capabilities_flow.homogeneous = true;

            capabilities_flow.append (build_capability_card (
                "applications-graphics-symbolic",
                "Visual Canvas",
                "Arrange text, shapes, and media directly on stage.",
                EngineKind.CANVAS
            ));
            capabilities_flow.append (build_capability_card (
                "text-x-generic-symbolic",
                "Markdown & CSS",
                "Author responsive web decks with live style previews.",
                EngineKind.WEB_MARKDOWN
            ));
            capabilities_flow.append (build_capability_card (
                "x-office-document-symbolic",
                "LaTeX Beamer",
                "Typeset academic and technical slides with PDF output.",
                EngineKind.LATEX_BEAMER
            ));
            content.append (capabilities_flow);

            recent_section = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            recent_section.visible = false;

            var recent_header = new Gtk.Label ("Recent Presentations");
            recent_header.add_css_class ("title-4");
            recent_header.xalign = 0.0f;
            recent_section.append (recent_header);

            recent_flow = new Gtk.FlowBox ();
            recent_flow.selection_mode = Gtk.SelectionMode.NONE;
            recent_flow.min_children_per_line = 1;
            recent_flow.max_children_per_line = 3;
            recent_flow.row_spacing = 12;
            recent_flow.column_spacing = 12;
            recent_flow.homogeneous = true;
            recent_section.append (recent_flow);

            content.append (recent_section);
            clamp.child = content;
            scrolled.child = clamp;
            append (scrolled);

            refresh_recent_files ();
        }

        private Gtk.Widget build_capability_card (string icon_name, string title, string caption, EngineKind kind) {
            var card_btn = new Gtk.Button ();
            card_btn.add_css_class ("card");
            card_btn.add_css_class ("belfalas-capability-card");
            card_btn.clicked.connect (() => trigger_new_presentation (kind));

            var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);

            var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var icon = new Gtk.Image.from_icon_name (icon_name);
            icon.add_css_class ("accent");
            top.append (icon);

            var title_lbl = new Gtk.Label (title);
            title_lbl.add_css_class ("heading");
            title_lbl.xalign = 0.0f;
            title_lbl.ellipsize = Pango.EllipsizeMode.END;
            top.append (title_lbl);

            var cap_lbl = new Gtk.Label (caption);
            cap_lbl.add_css_class ("caption");
            cap_lbl.add_css_class ("dim-label");
            cap_lbl.xalign = 0.0f;
            cap_lbl.wrap = true;
            cap_lbl.lines = 2;

            inner.append (top);
            inner.append (cap_lbl);
            card_btn.child = inner;
            return card_btn;
        }

        public void refresh_recent_files () {
            recent_flow.remove_all ();

            if (!Belfalas.Services.Settings.history_is_enabled ()) {
                recent_section.visible = false;
                return;
            }

            string[] recents = Belfalas.Services.Settings.get_default ().recent_files;
            int shown = 0;
            foreach (string uri in recents) {
                string clean_uri = uri.strip ();
                if (clean_uri.length == 0) continue;

                var file = GLib.File.new_for_uri (clean_uri);
                string name = file.get_basename () ?? clean_uri;
                string? path = file.get_path ();
                string subtitle = (path != null) ? Path.get_dirname (path) : clean_uri;

                var card_btn = new Gtk.Button ();
                card_btn.add_css_class ("card");
                card_btn.add_css_class ("belfalas-recent-card");
                card_btn.tooltip_text = path ?? clean_uri;

                var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);

                var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var title_lbl = new Gtk.Label (name);
                title_lbl.add_css_class ("heading");
                title_lbl.hexpand = true;
                title_lbl.xalign = 0.0f;
                title_lbl.ellipsize = Pango.EllipsizeMode.END;
                top.append (title_lbl);

                string ext = extract_extension_badge (name);
                if (ext.length > 0) {
                    var pill = new Gtk.Label (ext);
                    pill.add_css_class ("belfalas-engine-pill");
                    pill.valign = Gtk.Align.CENTER;
                    top.append (pill);
                }

                var sub_lbl = new Gtk.Label (subtitle);
                sub_lbl.add_css_class ("caption");
                sub_lbl.add_css_class ("dim-label");
                sub_lbl.xalign = 0.0f;
                sub_lbl.ellipsize = Pango.EllipsizeMode.START;

                inner.append (top);
                inner.append (sub_lbl);
                card_btn.child = inner;

                string target_uri = clean_uri;
                card_btn.clicked.connect (() => recent_file_activated (target_uri));

                recent_flow.append (card_btn);
                shown++;
                if (shown >= 6) break;
            }

            recent_section.visible = shown > 0;
        }

        private string extract_extension_badge (string filename) {
            int dot = filename.last_index_of_char ('.');
            if (dot <= 0 || dot >= filename.length - 1) return "";
            return filename.substring (dot + 1).up ();
        }
    }
}
