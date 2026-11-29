/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    public class WelcomeView : Gtk.Box {
        public signal void new_presentation_requested ();
        public signal void open_file_requested ();
        public signal void recent_file_activated (string uri);

        private Gtk.Box recent_section;
        private Gtk.FlowBox recent_flow;

        public WelcomeView () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {
            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.hexpand = true;
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;

            var clamp = new Adw.Clamp ();
            clamp.maximum_size = 760;
            clamp.tightening_threshold = 520;
            clamp.margin_top = 24;
            clamp.margin_bottom = 32;
            clamp.margin_start = 16;
            clamp.margin_end = 16;

            var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 24);
            content.valign = Gtk.Align.CENTER;

            var status = new Adw.StatusPage ();
            status.icon_name = Config.APP_ID;
            status.title = "Belfalas";
            status.description = "Craft clear slides, visually or in code.";

            var btn_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            btn_box.halign = Gtk.Align.CENTER;

            var new_btn = new Gtk.Button.with_label ("New Presentation");
            new_btn.add_css_class ("suggested-action");
            new_btn.add_css_class ("pill");
            new_btn.clicked.connect (() => new_presentation_requested ());

            var open_btn = new Gtk.Button.with_label ("Open File…");
            open_btn.add_css_class ("pill");
            open_btn.clicked.connect (() => open_file_requested ());

            btn_box.append (new_btn);
            btn_box.append (open_btn);
            status.child = btn_box;
            content.append (status);

            recent_section = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            recent_section.visible = false;

            var recent_header = new Gtk.Label ("Recent Presentations");
            recent_header.add_css_class ("title-4");
            recent_header.xalign = 0.0f;
            recent_section.append (recent_header);

            recent_flow = new Gtk.FlowBox ();
            recent_flow.selection_mode = Gtk.SelectionMode.NONE;
            recent_flow.min_children_per_line = 1;
            recent_flow.max_children_per_line = 3;
            recent_flow.row_spacing = 10;
            recent_flow.column_spacing = 10;
            recent_flow.homogeneous = true;
            recent_section.append (recent_flow);

            content.append (recent_section);
            clamp.child = content;
            scrolled.child = clamp;
            append (scrolled);

            refresh_recent_files ();
        }

        public void refresh_recent_files () {
            while (recent_flow.get_first_child () != null) {
                recent_flow.remove (recent_flow.get_first_child ());
            }

            if (!Belfalas.Services.Settings.history_is_enabled ()) {
                recent_section.visible = false;
                return;
            }

            string[] recents = Belfalas.Services.Settings.get_default ().recent_files;
            int shown = 0;
            foreach (string uri in recents) {
                if (uri.strip ().length == 0) continue;
                var file = GLib.File.new_for_uri (uri);
                string name = file.get_basename () ?? uri;
                string? path = file.get_path ();
                string subtitle = (path != null) ? Path.get_dirname (path) : uri;

                var card_btn = new Gtk.Button ();
                card_btn.add_css_class ("card");
                card_btn.add_css_class ("belfalas-recent-card");
                card_btn.tooltip_text = path ?? uri;

                var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
                var title_lbl = new Gtk.Label (name);
                title_lbl.add_css_class ("heading");
                title_lbl.xalign = 0.0f;
                title_lbl.ellipsize = Pango.EllipsizeMode.END;

                var sub_lbl = new Gtk.Label (subtitle);
                sub_lbl.add_css_class ("caption");
                sub_lbl.add_css_class ("dim-label");
                sub_lbl.xalign = 0.0f;
                sub_lbl.ellipsize = Pango.EllipsizeMode.START;

                inner.append (title_lbl);
                inner.append (sub_lbl);
                card_btn.child = inner;

                string target_uri = uri;
                card_btn.clicked.connect (() => recent_file_activated (target_uri));

                recent_flow.append (card_btn);
                shown++;
                if (shown >= 6) break;
            }

            recent_section.visible = shown > 0;
        }
    }
}
