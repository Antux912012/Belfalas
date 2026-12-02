/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;
using Belfalas.Engines.Beamer;

namespace Belfalas.Widgets {

    public class TourDialog : Adw.Dialog {
        private Adw.Carousel carousel;
        private Gtk.Button prev_btn;
        private Gtk.Button next_btn;
        private Gtk.Button skip_btn;
        private Adw.ActionRow tex_row;
        private Adw.ActionRow office_row;

        public signal void working_folder_changed (string uri);

        public TourDialog () {
            Object (
                title: "Welcome to Belfalas",
                content_width: 580,
                content_height: 480
            );
        }

        construct {
            var toolbar = new Adw.ToolbarView ();
            var header = new Adw.HeaderBar ();
            header.show_end_title_buttons = true;

            skip_btn = new Gtk.Button.with_label ("Skip");
            skip_btn.add_css_class ("flat");
            skip_btn.clicked.connect (() => {
                Belfalas.Services.Settings.get_default ().first_run_completed = true;
                close ();
            });
            header.pack_start (skip_btn);

            toolbar.add_top_bar (header);

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);

            carousel = new Adw.Carousel ();
            carousel.hexpand = true;
            carousel.vexpand = true;
            carousel.allow_scroll_wheel = true;

            carousel.append (build_welcome_page ());
            carousel.append (build_requirements_page ());
            carousel.append (build_folder_page ());
            carousel.append (build_ready_page ());

            root.append (carousel);

            var nav_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            nav_bar.margin_start = 24;
            nav_bar.margin_end = 24;
            nav_bar.margin_top = 12;
            nav_bar.margin_bottom = 16;

            prev_btn = new Gtk.Button.with_label ("Back");
            prev_btn.add_css_class ("pill");
            prev_btn.sensitive = false;
            prev_btn.clicked.connect (() => {
                uint pos = (uint) Math.round (carousel.position);
                if (pos > 0) {
                    carousel.scroll_to (carousel.get_nth_page (pos - 1), true);
                }
            });

            var dots = new Adw.CarouselIndicatorDots ();
            dots.carousel = carousel;
            dots.hexpand = true;

            next_btn = new Gtk.Button.with_label ("Next");
            next_btn.add_css_class ("suggested-action");
            next_btn.add_css_class ("pill");
            next_btn.clicked.connect (() => {
                uint pos = (uint) Math.round (carousel.position);
                if (pos + 1 < carousel.n_pages) {
                    carousel.scroll_to (carousel.get_nth_page (pos + 1), true);
                } else {
                    Belfalas.Services.Settings.get_default ().first_run_completed = true;
                    close ();
                }
            });

            carousel.page_changed.connect ((idx) => {
                bool is_last = (idx + 1 >= carousel.n_pages);
                prev_btn.sensitive = (idx > 0);
                next_btn.label = is_last ? "Start Creating" : "Next";
                skip_btn.visible = !is_last;
            });

            nav_bar.append (prev_btn);
            nav_bar.append (dots);
            nav_bar.append (next_btn);
            root.append (nav_bar);

            toolbar.content = root;
            this.child = toolbar;
        }

        private Gtk.Widget build_welcome_page () {
            var status = new Adw.StatusPage ();
            status.icon_name = Config.APP_ID;
            status.title = "Welcome to Belfalas";
            status.description = "Create visual slide decks, Markdown & CSS web presentations, or LaTeX Beamer slides — and open or export .belfalas, .spice, .odp, .pptx, and Keynote (.key) files.";
            return status;
        }

        private Gtk.Widget build_requirements_page () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 16);
            box.margin_start = 24;
            box.margin_end = 24;
            box.margin_top = 16;
            box.margin_bottom = 16;
            box.valign = Gtk.Align.CENTER;

            var title = new Gtk.Label ("System & Requirements Check");
            title.add_css_class ("title-2");
            box.append (title);

            var group = new Adw.PreferencesGroup ();

            var core_row = new Adw.ActionRow ();
            core_row.title = "Core Engines (Canvas, Markdown/CSS, ODP, PPTX, Keynote)";
            core_row.subtitle = "Built-in and ready out of the box";
            core_row.add_suffix (make_status_pill (true, "Ready", "Optional"));
            group.add (core_row);

            tex_row = new Adw.ActionRow ();
            tex_row.title = "LaTeX Beamer Compiler (pdflatex)";
            string? pdflatex_bin = BeamerCompiler.find_pdflatex ();
            bool has_tex = (pdflatex_bin != null && pdflatex_bin.length > 0);
            if (has_tex) {
                tex_row.subtitle = "Detected and ready for live Beamer compilation";
            } else if (BeamerCompiler.is_flatpak ()) {
                tex_row.subtitle = "Optional: install io.github.belfalas.Belfalas.Extension.TeXLive (offline Beamer PDFs still work)";
            } else {
                tex_row.subtitle = "Optional: install texlive-latex-recommended & texlive-pictures";
            }
            tex_row.add_suffix (make_status_pill (has_tex, "Detected", "Optional"));
            group.add (tex_row);

            office_row = new Adw.ActionRow ();
            office_row.title = "Legacy .ppt Binary Converter (LibreOffice)";
            string? soffice_bin = Environment.find_program_in_path ("soffice");
            bool has_office = (soffice_bin != null && soffice_bin.length > 0);
            office_row.subtitle = has_office
                ? "Detected: legacy .ppt import/export enabled"
                : "Optional: .odp, .pptx, and .key work natively without LibreOffice";
            office_row.add_suffix (make_status_pill (has_office, "Detected", "Optional"));
            group.add (office_row);

            box.append (group);
            return box;
        }

        private Gtk.Widget build_folder_page () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 16);
            box.margin_start = 24;
            box.margin_end = 24;
            box.margin_top = 16;
            box.margin_bottom = 16;
            box.valign = Gtk.Align.CENTER;

            var title = new Gtk.Label ("Choose Your Working Folder");
            title.add_css_class ("title-2");
            box.append (title);

            var desc = new Gtk.Label ("Open and Save dialogs start here. Inside Flatpak, selecting a folder grants sandbox access cleanly via the Desktop Portal.");
            desc.wrap = true;
            desc.justify = Gtk.Justification.CENTER;
            desc.add_css_class ("dim-label");
            box.append (desc);

            var group = new Adw.PreferencesGroup ();
            var row = new Adw.ActionRow ();
            row.title = "Presentations Folder";

            string current = Belfalas.Services.Settings.get_default ().working_folder.strip ();
            string display = Environment.get_user_special_dir (UserDirectory.DOCUMENTS) ?? Environment.get_home_dir ();
            if (current.length > 0) {
                var current_file = GLib.File.new_for_uri (current);
                display = current_file.get_path () ?? current;
            }
            row.subtitle = display;

            var pick_btn = new Gtk.Button.with_label ("Choose…");
            pick_btn.valign = Gtk.Align.CENTER;
            pick_btn.clicked.connect (() => {
                var dialog = new Gtk.FileDialog ();
                dialog.title = "Select Working Folder";
                var parent = this.get_root () as Gtk.Window;
                dialog.select_folder.begin (parent, null, (obj, res) => {
                    try {
                        var folder = dialog.select_folder.end (res);
                        if (folder != null) {
                            string uri = folder.get_uri ();
                            Belfalas.Services.Settings.get_default ().working_folder = uri;
                            row.subtitle = folder.get_path () ?? uri;
                            working_folder_changed (uri);
                        }
                    } catch (GLib.Error e) {
                        // Cancelled
                    }
                });
            });
            row.add_suffix (pick_btn);
            group.add (row);
            box.append (group);
            return box;
        }

        private Gtk.Widget build_ready_page () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 16);
            box.margin_start = 24;
            box.margin_end = 24;
            box.margin_top = 16;
            box.margin_bottom = 16;
            box.valign = Gtk.Align.CENTER;

            var title = new Gtk.Label ("Quick Shortcuts");
            title.add_css_class ("title-2");
            box.append (title);

            var group = new Adw.PreferencesGroup ();
            add_shortcut_row (group, "New / Open Presentation", "Ctrl+N / Ctrl+O");
            add_shortcut_row (group, "Start Presentation", "F5");
            add_shortcut_row (group, "Blackout / Whiteout Screen", "B / W");
            add_shortcut_row (group, "Laser Pointer / Jump to Slide", "L / G");
            box.append (group);
            return box;
        }

        private void add_shortcut_row (Adw.PreferencesGroup group, string label, string accel) {
            var row = new Adw.ActionRow ();
            row.title = label;
            var kbd = new Gtk.Label (accel);
            kbd.add_css_class ("caption");
            kbd.add_css_class ("dim-label");
            kbd.valign = Gtk.Align.CENTER;
            row.add_suffix (kbd);
            group.add (row);
        }

        private Gtk.Widget make_status_pill (bool ok, string ok_text, string fallback_text) {
            var pill = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            pill.valign = Gtk.Align.CENTER;
            pill.add_css_class ("belfalas-status-pill");
            pill.add_css_class (ok ? "success" : "dim-label");

            var img = new Gtk.Image.from_icon_name (ok ? "emblem-ok-symbolic" : "dialog-information-symbolic");
            var lbl = new Gtk.Label (ok ? ok_text : fallback_text);

            pill.append (img);
            pill.append (lbl);
            return pill;
        }
    }
}
