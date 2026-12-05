/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Widgets {

    /**
     * BibTeX & DOI citation manager dialog supporting Canvas, Web Markdown, and Beamer insertion.
     */
    public class CitationPickerDialog : Adw.Dialog {
        public signal void insert_citation_requested (BibEntry entry);
        public signal void generate_references_slide_requested (Gee.ArrayList<BibEntry> entries);

        private Presentation presentation;
        private Gtk.SearchEntry search_entry;
        private Gtk.ListBox list_box;
        private Gtk.Entry key_entry;
        private Gtk.Entry author_entry;
        private Gtk.Entry title_entry;
        private Gtk.Entry year_entry;
        private Gtk.Entry venue_entry;
        private Gtk.Entry doi_entry;

        public CitationPickerDialog (Presentation pres) {
            this.presentation = pres;
            title = "Bibliography & Citations";
            content_width = 680;
            content_height = 560;
            populate_list ();
        }

        construct {
            var toolbar = new Adw.ToolbarView ();
            var header = new Adw.HeaderBar ();

            var import_btn = new Gtk.Button.with_label ("Import .bib…");
            import_btn.clicked.connect (prompt_import_bib);
            header.pack_start (import_btn);

            var ref_slide_btn = new Gtk.Button.with_label ("Create References Slide");
            ref_slide_btn.add_css_class ("suggested-action");
            ref_slide_btn.clicked.connect (() => {
                if (presentation != null && presentation.bibliography.size > 0) {
                    generate_references_slide_requested (presentation.bibliography);
                    close ();
                }
            });
            header.pack_end (ref_slide_btn);
            toolbar.add_top_bar (header);

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            root.margin_start = 16;
            root.margin_end = 16;
            root.margin_top = 12;
            root.margin_bottom = 16;

            search_entry = new Gtk.SearchEntry ();
            search_entry.placeholder_text = "Filter by citekey, author, title, year, or DOI…";
            search_entry.search_changed.connect (populate_list);
            root.append (search_entry);

            var scroller = new Gtk.ScrolledWindow ();
            scroller.vexpand = true;
            scroller.min_content_height = 220;
            list_box = new Gtk.ListBox ();
            list_box.selection_mode = Gtk.SelectionMode.NONE;
            list_box.add_css_class ("boxed-list");
            scroller.child = list_box;
            root.append (scroller);

            // Add entry expander
            var add_expander = new Gtk.Expander ("Add BibTeX Entry");
            var form = new Gtk.Grid ();
            form.row_spacing = 8;
            form.column_spacing = 8;
            form.margin_top = 8;

            key_entry = new Gtk.Entry ();
            key_entry.placeholder_text = "e.g. einstein1905";
            key_entry.hexpand = true;

            author_entry = new Gtk.Entry ();
            author_entry.placeholder_text = "Author(s)";
            author_entry.hexpand = true;

            title_entry = new Gtk.Entry ();
            title_entry.placeholder_text = "Paper / Book Title";
            title_entry.hexpand = true;

            year_entry = new Gtk.Entry ();
            year_entry.placeholder_text = "Year (e.g. 2026)";

            venue_entry = new Gtk.Entry ();
            venue_entry.placeholder_text = "Journal / Conference";
            venue_entry.hexpand = true;

            doi_entry = new Gtk.Entry ();
            doi_entry.placeholder_text = "DOI (optional)";
            doi_entry.hexpand = true;

            form.attach (key_entry, 0, 0, 1, 1);
            form.attach (year_entry, 1, 0, 1, 1);
            form.attach (author_entry, 0, 1, 2, 1);
            form.attach (title_entry, 0, 2, 2, 1);
            form.attach (venue_entry, 0, 3, 1, 1);
            form.attach (doi_entry, 1, 3, 1, 1);

            var add_btn = new Gtk.Button.with_label ("Add to Deck Bibliography");
            add_btn.clicked.connect (on_add_entry);
            form.attach (add_btn, 0, 4, 2, 1);

            add_expander.child = form;
            root.append (add_expander);

            toolbar.content = root;
            this.child = toolbar;
        }

        private void on_add_entry () {
            string k = key_entry.text.strip ();
            if (k == "" && author_entry.text.strip () != "") {
                k = author_entry.text.strip ().split (" ")[0].down () + year_entry.text.strip ();
            }
            if (k == "") return;

            var entry = new BibEntry ();
            entry.key = k;
            entry.author = author_entry.text.strip ();
            entry.title = title_entry.text.strip ();
            entry.year = year_entry.text.strip ();
            entry.venue = venue_entry.text.strip ();
            entry.doi = doi_entry.text.strip ();
            presentation.bibliography.add (entry);
            append_bib_to_beamer (entry);
            presentation.dirty = true;

            key_entry.text = "";
            author_entry.text = "";
            title_entry.text = "";
            year_entry.text = "";
            venue_entry.text = "";
            doi_entry.text = "";
            populate_list ();
        }

        private void append_bib_to_beamer (BibEntry entry) {
            if (presentation.beamer_deck == null) return;
            var sb = new StringBuilder (presentation.beamer_deck.bib_source);
            if (sb.len > 0 && !sb.str.has_suffix ("\n")) sb.append ("\n");
            sb.append ("@%s{%s,\n".printf (entry.entry_type, entry.key));
            if (entry.author != "") sb.append ("  author = {%s},\n".printf (entry.author));
            if (entry.title != "") sb.append ("  title = {%s},\n".printf (entry.title));
            if (entry.venue != "") sb.append ("  journal = {%s},\n".printf (entry.venue));
            if (entry.year != "") sb.append ("  year = {%s},\n".printf (entry.year));
            if (entry.doi != "") sb.append ("  doi = {%s}\n".printf (entry.doi));
            sb.append ("}\n");
            presentation.beamer_deck.bib_source = sb.str;
        }

        private void prompt_import_bib () {
            var dialog = new Gtk.FileDialog ();
            dialog.title = "Import BibTeX (.bib)";
            var filter = new Gtk.FileFilter ();
            filter.name = "BibTeX Files (*.bib)";
            filter.add_pattern ("*.bib");
            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            filters.append (filter);
            dialog.filters = filters;

            var win = get_root () as Gtk.Window;
            dialog.open.begin (win, null, (obj, res) => {
                try {
                    var file = dialog.open.end (res);
                    if (file == null) return;
                    uint8[] raw;
                    file.load_contents (null, out raw, null);
                    string content = ((string) raw).make_valid ((ssize_t) raw.length);
                    parse_bibtex_string (content);
                    if (presentation.beamer_deck != null) {
                        presentation.beamer_deck.bib_source += "\n" + content;
                    }
                    presentation.dirty = true;
                    populate_list ();
                } catch (GLib.Error ignore) {}
            });
        }

        private void parse_bibtex_string (string text) {
            try {
                var re = new GLib.Regex ("@([a-zA-Z]+)\\s*\\{\\s*([^,\\s]+)\\s*,([^@]*)", GLib.RegexCompileFlags.MULTILINE);
                GLib.MatchInfo mi;
                if (re.match (text, 0, out mi)) {
                    do {
                        var entry = new BibEntry ();
                        entry.entry_type = mi.fetch (1).down ();
                        entry.key = mi.fetch (2).strip ();
                        string body = mi.fetch (3);
                        entry.author = extract_bib_field (body, "author");
                        entry.title = extract_bib_field (body, "title");
                        entry.year = extract_bib_field (body, "year");
                        entry.venue = extract_bib_field (body, "journal");
                        if (entry.venue == "") entry.venue = extract_bib_field (body, "booktitle");
                        entry.doi = extract_bib_field (body, "doi");
                        presentation.bibliography.add (entry);
                    } while (mi.next ());
                }
            } catch (GLib.RegexError ignore) {}
        }

        private static string extract_bib_field (string body, string field) {
            try {
                var re = new GLib.Regex (
                    field + "\\s*=\\s*[{\"]([^}\"]*)[}\"]",
                    GLib.RegexCompileFlags.CASELESS | GLib.RegexCompileFlags.DOTALL
                );
                GLib.MatchInfo mi;
                if (re.match (body, 0, out mi)) {
                    return mi.fetch (1).replace ("\n", " ").strip ();
                }
            } catch (GLib.RegexError ignore) {}
            return "";
        }

        private void populate_list () {
            if (list_box == null) return;
            Gtk.Widget? ch;
            while ((ch = list_box.get_first_child ()) != null) {
                list_box.remove (ch);
            }
            if (presentation == null) return;
            string q = (search_entry != null) ? search_entry.text.strip ().down () : "";

            int count = 0;
            foreach (var entry in presentation.bibliography) {
                string hay = "%s %s %s %s %s".printf (entry.key, entry.author, entry.title, entry.year, entry.doi).down ();
                if (q != "" && !hay.contains (q)) continue;
                count++;

                var row = new Adw.ActionRow ();
                row.title = GLib.Markup.escape_text (entry.title != "" ? entry.title : entry.key);
                row.subtitle = GLib.Markup.escape_text ("[%s] %s (%s)".printf (entry.key, entry.author, entry.year));

                var insert_btn = new Gtk.Button.with_label ("Insert Citation");
                insert_btn.valign = Gtk.Align.CENTER;
                var cap = entry;
                insert_btn.clicked.connect (() => {
                    insert_citation_requested (cap);
                    close ();
                });
                row.add_suffix (insert_btn);
                list_box.append (row);
            }

            if (count == 0) {
                var empty = new Adw.ActionRow ();
                empty.title = "No bibliography entries yet";
                empty.subtitle = "Import a .bib file or add an entry below.";
                list_box.append (empty);
            }
        }
    }
}
