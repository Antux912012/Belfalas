/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Widgets {

    public class PresenterNotesBar : Gtk.Box {
        public signal void notes_changed (string text);

        private Gtk.Revealer revealer;
        private Gtk.TextView text_view;
        private bool updating = false;

        public bool expanded {
            get { return revealer.reveal_child; }
            set { revealer.reveal_child = value; }
        }

        public PresenterNotesBar () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {
            revealer = new Gtk.Revealer ();
            revealer.transition_type = Gtk.RevealerTransitionType.SLIDE_UP;
            revealer.reveal_child = false;

            var container = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            container.height_request = 150;
            container.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            header.margin_top = 4;
            header.margin_bottom = 4;
            header.margin_start = 12;
            header.margin_end = 12;

            var lbl = new Gtk.Label ("Speaker Notes");
            lbl.add_css_class ("caption-heading");
            lbl.add_css_class ("dim-label");
            lbl.xalign = 0.0f;
            header.append (lbl);
            container.append (header);

            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;

            text_view = new Gtk.TextView ();
            text_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            text_view.top_margin = 6;
            text_view.bottom_margin = 8;
            text_view.left_margin = 12;
            text_view.right_margin = 12;
            text_view.add_css_class ("belfalas-presenter-notes");

            text_view.buffer.changed.connect (() => {
                if (updating) return;
                notes_changed (text_view.buffer.text);
            });

            scrolled.child = text_view;
            container.append (scrolled);

            revealer.child = container;
            append (revealer);
        }

        public void set_notes (string text) {
            updating = true;
            text_view.buffer.text = text;
            updating = false;
        }

        public string get_notes () {
            return text_view.buffer.text;
        }
    }
}
