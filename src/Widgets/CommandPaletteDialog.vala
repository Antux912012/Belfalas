/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Widgets {

    public delegate void CommandCallback ();

    /**
     * Command descriptor displayed in CommandPaletteDialog.
     */
    public class PaletteCommand : GLib.Object {
        public string id { get; construct set; }
        public string title { get; construct set; }
        public string subtitle { get; construct set; }
        public string category { get; construct set; }
        public string icon_name { get; construct set; }
        public string shortcut { get; construct set; }
        private CommandCallback? callback = null;

        public PaletteCommand (
            string id,
            string title,
            string subtitle,
            string category,
            string icon_name,
            string shortcut = "",
            owned CommandCallback? callback = null
        ) {
            Object (
                id: id,
                title: title,
                subtitle: subtitle,
                category: category,
                icon_name: icon_name,
                shortcut: shortcut
            );
            this.callback = (owned) callback;
        }

        public bool has_callback () {
            return callback != null;
        }

        public void invoke () {
            if (callback != null) {
                callback ();
            }
        }
    }

    /**
     * Omni-search command palette modal overlay triggered via Ctrl+K or Ctrl+Shift+P.
     */
    public class CommandPaletteDialog : Adw.Dialog {

        public signal void command_triggered (string action_id);

        private Gtk.SearchEntry search_entry;
        private Gtk.ListBox list_box;
        private Gtk.Stack results_stack;
        private Gee.ArrayList<PaletteCommand> all_commands;
        private Gee.ArrayList<PaletteCommand> visible_commands;
        private unowned Gtk.Window? parent_window;

        public CommandPaletteDialog (Gtk.Window? win = null) {
            Object (
                title: "Command Palette",
                content_width: 600,
                content_height: 440
            );
            this.parent_window = win;
            add_default_belfalas_commands ();
        }

        construct {
            all_commands = new Gee.ArrayList<PaletteCommand> ();
            visible_commands = new Gee.ArrayList<PaletteCommand> ();
            add_css_class ("command-palette");
            setup_ui ();
        }

        public void clear_commands () {
            all_commands.clear ();
            filter_commands ();
        }

        public void add_command (PaletteCommand cmd) {
            foreach (var existing in all_commands) {
                if (existing.id == cmd.id) {
                    return;
                }
            }
            all_commands.add (cmd);
            filter_commands ();
        }

        public void add_default_belfalas_commands () {
            // File
            add_command (new PaletteCommand ("win.new", "New Presentation…", "Create a new Canvas, Web Markdown, or Beamer deck", "File", "document-new-symbolic", "Ctrl+N"));
            add_command (new PaletteCommand ("win.open", "Open or Import…", "Open .belfalas or import .spice, .pptx, .odp, .tex, .md", "File", "document-open-symbolic", "Ctrl+O"));
            add_command (new PaletteCommand ("win.save", "Save Presentation", "Save changes to the active presentation", "File", "document-save-symbolic", "Ctrl+S"));
            add_command (new PaletteCommand ("win.save-as", "Save As…", "Save presentation to a new file", "File", "document-save-as-symbolic", "Ctrl+Shift+S"));
            add_command (new PaletteCommand ("win.export-pdf", "Export PDF", "Export presentation slides as PDF document", "File", "document-send-symbolic"));
            add_command (new PaletteCommand ("win.export-handout", "Export PDF Handout", "Export multi-slide handout PDF for printing", "File", "x-office-document-symbolic"));
            add_command (new PaletteCommand ("win.export-png", "Export PNG Images", "Render slides to raster PNG images", "File", "image-x-generic-symbolic"));
            add_command (new PaletteCommand ("win.export-svg", "Export SVG Vector", "Export current slide as scalable vector SVG", "File", "applications-graphics-symbolic"));
            add_command (new PaletteCommand ("win.export-html", "Export Standalone HTML", "Export self-contained HTML5 presentation", "File", "text-html-symbolic"));
            add_command (new PaletteCommand ("win.export-pptx", "Export PowerPoint (.pptx)", "Export presentation to OOXML PowerPoint format", "File", "x-office-presentation-symbolic"));
            add_command (new PaletteCommand ("win.export-odp", "Export OpenDocument (.odp)", "Export presentation for LibreOffice Impress", "File", "x-office-presentation-symbolic"));
            add_command (new PaletteCommand ("win.print", "Print…", "Print slides or handouts", "File", "printer-symbolic", "Ctrl+P"));

            // Slide
            add_command (new PaletteCommand ("win.new-slide", "New Slide", "Append a new slide to the presentation", "Slide", "list-add-symbolic", "Ctrl+Shift+N"));
            add_command (new PaletteCommand ("win.duplicate-slide", "Duplicate Slide", "Duplicate the active slide", "Slide", "edit-copy-symbolic", "Ctrl+D"));
            add_command (new PaletteCommand ("win.delete-slide", "Delete Slide", "Remove the active slide", "Slide", "user-trash-symbolic"));
            add_command (new PaletteCommand ("win.toggle-grid", "Toggle Alignment Grid", "Show or hide canvas dot grid guides", "Slide", "view-grid-symbolic"));
            add_command (new PaletteCommand ("win.snap-to-grid", "Toggle Snap to Grid", "Snap items to grid coordinates while moving", "Slide", "snap-to-grid-symbolic"));
            add_command (new PaletteCommand ("win.slide-sorter", "Slide Sorter View", "View and reorder all slides in a grid", "Slide", "view-grid-symbolic"));
            add_command (new PaletteCommand ("win.master-view", "Slide Master View", "Edit shared slide masters and layouts", "Slide", "view-paged-symbolic"));
            add_command (new PaletteCommand ("win.insert-equation", "Insert Equation", "Insert a mathematical equation onto the slide", "Slide", "accessories-calculator-symbolic"));
            add_command (new PaletteCommand ("win.insert-table", "Insert Table", "Insert a data table onto the slide", "Slide", "view-grid-symbolic"));
            add_command (new PaletteCommand ("win.insert-chart", "Insert Chart", "Insert a vector chart onto the slide", "Slide", "view-statistics-symbolic"));
            add_command (new PaletteCommand ("win.find-replace", "Find & Replace…", "Search and replace text across slides", "Slide", "edit-find-replace-symbolic", "Ctrl+F"));

            // Studio
            add_command (new PaletteCommand ("win.present", "Present Slideshow", "Start presentation from current slide", "Studio", "media-playback-start-symbolic", "F5"));
            add_command (new PaletteCommand ("win.present-from-beginning", "Present from Beginning", "Start presentation from slide 1", "Studio", "media-skip-backward-symbolic", "Shift+F5"));
            add_command (new PaletteCommand ("win.audience-window", "Open Audience Window", "Show fullscreen audience display window", "Studio", "video-display-symbolic"));
            add_command (new PaletteCommand ("win.presenter-console", "Open Presenter Console", "Show speaker notes, timer, and next slide preview", "Studio", "preferences-desktop-display-symbolic"));
            add_command (new PaletteCommand ("win.math-studio", "Math & Chemical Reaction Studio", "Author natural formulas and reactions to LaTeX/Markdown", "Studio", "accessories-text-editor-symbolic", "Ctrl+M"));
            add_command (new PaletteCommand ("win.mermaid-studio", "Visual Flow & Mermaid Studio", "Design flowcharts, sequence, state, and timeline diagrams", "Studio", "network-workgroup-symbolic"));
            add_command (new PaletteCommand ("win.citation-picker", "Citation & Bibliography Picker", "Insert citations and manage .bib entries", "Studio", "accessories-dictionary-symbolic"));

            // Appearance & Elrond
            add_command (new PaletteCommand ("win.toggle-elrond", "Toggle Elrond AI Panel", "Show or hide the docked Elrond AI assistant panel", "Appearance & Elrond", "applications-science-symbolic", "Ctrl+I"));
            add_command (new PaletteCommand ("win.command-palette", "Command Palette", "Open omni-search command palette", "Appearance & Elrond", "system-search-symbolic", "Ctrl+K"));
            add_command (new PaletteCommand ("app.preferences", "Preferences", "Configure theme, accent color, GSK backend, grid, and AI", "Appearance & Elrond", "preferences-system-symbolic", "Ctrl+,"));
            add_command (new PaletteCommand ("app.shortcuts", "Keyboard Shortcuts", "View all Belfalas keyboard shortcuts", "Appearance & Elrond", "preferences-desktop-keyboard-shortcuts-symbolic", "Ctrl+?"));

            filter_commands ();
        }

        public void dispatch_action (string action_id) {
            if (action_id.has_prefix ("win.") && parent_window != null) {
                parent_window.activate_action (action_id.substring (4), null);
            } else if (action_id.has_prefix ("app.")) {
                var app = GLib.Application.get_default ();
                if (app != null) {
                    app.activate_action (action_id.substring (4), null);
                }
            }
        }

        private void setup_ui () {
            var toolbar_view = new Adw.ToolbarView ();
            var header_bar = new Adw.HeaderBar () {
                show_start_title_buttons = false,
                show_end_title_buttons = false
            };

            search_entry = new Gtk.SearchEntry () {
                placeholder_text = "Type a command, action, or shortcut…",
                hexpand = true
            };
            search_entry.search_changed.connect (filter_commands);
            search_entry.activate.connect (activate_selected_or_top);

            header_bar.title_widget = search_entry;

            var close_btn = new Gtk.Button.from_icon_name ("window-close-symbolic") {
                tooltip_text = "Close (Esc)"
            };
            close_btn.clicked.connect (() => close ());
            header_bar.pack_end (close_btn);

            toolbar_view.add_top_bar (header_bar);

            list_box = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.SINGLE,
                activate_on_single_click = true,
                hexpand = true,
                vexpand = true
            };
            list_box.add_css_class ("boxed-list");
            list_box.row_activated.connect (on_row_activated);

            var scroller = new Gtk.ScrolledWindow () {
                child = list_box,
                hexpand = true,
                vexpand = true,
                min_content_height = 330,
                margin_top = 8,
                margin_bottom = 12,
                margin_start = 12,
                margin_end = 12
            };

            var empty_status = new Adw.StatusPage () {
                icon_name = "system-search-symbolic",
                title = "No Matching Commands",
                description = "Try a different keyword or clear the search filter."
            };
            empty_status.add_css_class ("compact");

            results_stack = new Gtk.Stack () {
                hexpand = true,
                vexpand = true
            };
            results_stack.add_named (scroller, "list");
            results_stack.add_named (empty_status, "empty");

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                if (keyval == Gdk.Key.Escape) {
                    close ();
                    return true;
                }
                if (keyval == Gdk.Key.Down) {
                    move_selection (1);
                    return true;
                }
                if (keyval == Gdk.Key.Up) {
                    move_selection (-1);
                    return true;
                }
                if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter) {
                    activate_selected_or_top ();
                    return true;
                }
                return false;
            });
            toolbar_view.add_controller (key_ctrl);

            toolbar_view.set_content (results_stack);
            this.set_child (toolbar_view);

            filter_commands ();
            GLib.Idle.add (() => {
                if (search_entry != null) {
                    search_entry.grab_focus ();
                }
                return GLib.Source.REMOVE;
            });
        }

        private void move_selection (int delta) {
            if (visible_commands.size == 0) return;
            var current = list_box.get_selected_row ();
            int idx = (current != null) ? current.get_index () : -1;
            int next_idx = idx + delta;
            if (next_idx < 0) next_idx = visible_commands.size - 1;
            if (next_idx >= visible_commands.size) next_idx = 0;

            var target = list_box.get_row_at_index (next_idx);
            if (target != null) {
                list_box.select_row (target);
                target.grab_focus ();
                search_entry.grab_focus ();
                search_entry.set_position (-1);
            }
        }

        private void activate_selected_or_top () {
            var row = list_box.get_selected_row () ?? list_box.get_row_at_index (0);
            if (row != null) {
                on_row_activated (row);
            }
        }

        private void filter_commands () {
            if (list_box == null) return;
            list_box.remove_all ();
            visible_commands.clear ();

            string query = (search_entry != null) ? search_entry.text.strip ().down () : "";
            string[] tokens = (query == "") ? new string[0] : query.split (" ");

            var scored = new Gee.ArrayList<ScoredCommand> ();
            foreach (var cmd in all_commands) {
                int score = score_command (cmd, query, tokens);
                if (score >= 0) {
                    scored.add (new ScoredCommand (cmd, score));
                }
            }

            if (query.length > 0) {
                scored.sort ((a, b) => {
                    return b.score - a.score;
                });
            }

            foreach (var entry in scored) {
                var cmd = entry.cmd;
                visible_commands.add (cmd);

                var row = new Adw.ActionRow () {
                    use_markup = false,
                    title = cmd.title,
                    subtitle = cmd.subtitle,
                    activatable = true
                };
                row.add_prefix (new Gtk.Image.from_icon_name (cmd.icon_name) { pixel_size = 18 });
                row.set_data<string> ("command_id", cmd.id);

                if (cmd.shortcut.length > 0) {
                    var accel_lbl = new Gtk.Label (cmd.shortcut) {
                        valign = Gtk.Align.CENTER,
                        css_classes = { "caption", "monospace", "command-shortcut-pill" }
                    };
                    row.add_suffix (accel_lbl);
                }

                var cat_badge = new Gtk.Label (cmd.category) {
                    css_classes = { "caption", "dim-label" },
                    valign = Gtk.Align.CENTER
                };
                row.add_suffix (cat_badge);

                list_box.append (row);
            }

            if (visible_commands.size > 0) {
                var first = list_box.get_row_at_index (0);
                if (first != null) {
                    list_box.select_row (first);
                }
                results_stack.visible_child_name = "list";
            } else {
                results_stack.visible_child_name = "empty";
            }
        }

        private static int score_command (PaletteCommand cmd, string query, string[] tokens) {
            if (query.length == 0) return 0;

            string title_l = cmd.title.down ();
            string sub_l = cmd.subtitle.down ();
            string cat_l = cmd.category.down ();
            string haystack = "%s %s %s %s".printf (title_l, sub_l, cat_l, cmd.id.down ());

            // 1. Multi-token substring check
            bool all_tokens_match = true;
            foreach (string raw_tok in tokens) {
                string tok = raw_tok.strip ();
                if (tok.length > 0 && !haystack.contains (tok)) {
                    all_tokens_match = false;
                    break;
                }
            }

            if (all_tokens_match) {
                int s = 100;
                if (title_l.has_prefix (query)) s += 150;
                else if (title_l.contains (query)) s += 80;
                else if (cat_l.contains (query)) s += 30;
                return s;
            }

            // 2. Fuzzy subsequence match on title
            int fuzzy = fuzzy_subsequence_score (query, title_l);
            if (fuzzy >= 0) return fuzzy;

            return -1;
        }

        private static int fuzzy_subsequence_score (string needle, string haystack) {
            if (needle.length == 0) return 0;
            int ni = 0;
            int score = 0;
            int consecutive = 0;
            unichar n_ch = 0;
            int n_idx = 0;
            if (!needle.get_next_char (ref n_idx, out n_ch)) return 0;

            int h_idx = 0;
            unichar h_ch = 0;
            while (haystack.get_next_char (ref h_idx, out h_ch)) {
                if (h_ch == n_ch) {
                    consecutive++;
                    score += 10 + consecutive * 4;
                    ni++;
                    if (!needle.get_next_char (ref n_idx, out n_ch)) {
                        return score;
                    }
                } else {
                    consecutive = 0;
                }
            }
            return -1;
        }

        private void on_row_activated (Gtk.ListBoxRow row) {
            int idx = row.get_index ();
            if (idx < 0 || idx >= visible_commands.size) return;
            var cmd = visible_commands[idx];
            close ();
            cmd.invoke ();
            command_triggered (cmd.id);
        }

        private class ScoredCommand : GLib.Object {
            public PaletteCommand cmd;
            public int score;

            public ScoredCommand (PaletteCommand cmd, int score) {
                this.cmd = cmd;
                this.score = score;
            }
        }
    }
}
